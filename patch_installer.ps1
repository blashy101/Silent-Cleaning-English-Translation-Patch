param(
    [ValidateSet('Install', 'Restore')][string]$Action = 'Install',
    [string]$GameFolder
)

$ErrorActionPreference = 'Stop'
$DataName = 'Kao-Game Windows 64-bit_Data'
$Payload = Join-Path $PSScriptRoot 'patch_data'

function FileHash([string]$Path) {
    if (-not [IO.File]::Exists($Path)) { throw "Required file is missing: $Path" }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function ChooseGame([string]$Requested) {
    if (-not $Requested -and [IO.Directory]::Exists((Join-Path $PSScriptRoot $DataName))) {
        $Requested = $PSScriptRoot
    }
    if (-not $Requested) {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        try {
            $dialog.Description = 'Select the game folder containing the EXE and Kao-Game Windows 64-bit_Data.'
            $dialog.ShowNewFolderButton = $false
            if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                throw 'No game folder was selected. Nothing was changed.'
            }
            $Requested = $dialog.SelectedPath
        } finally { $dialog.Dispose() }
    }
    $game = [IO.Path]::GetFullPath($Requested)
    if (([IO.DirectoryInfo]::new($game)).Name -ieq $DataName) {
        $game = [IO.Directory]::GetParent($game).FullName
    }
    if (-not [IO.Directory]::Exists((Join-Path $game $DataName))) {
        throw "Select the game folder containing $DataName."
    }
    return $game
}

function CopyExactly([IO.Stream]$InputStream, [IO.Stream]$OutputStream, [UInt64]$Length, [byte[]]$Buffer) {
    [UInt64]$remaining = $Length
    while ($remaining -gt 0) {
        $amount = [int][Math]::Min([double]$remaining, [double]$Buffer.Length)
        $read = $InputStream.Read($Buffer, 0, $amount)
        if ($read -le 0) { throw 'A source or patch file ended unexpectedly.' }
        $OutputStream.Write($Buffer, 0, $read)
        $remaining -= [UInt64]$read
    }
}

function ApplyDelta([string]$Source, [string]$Patch, [string]$Output, $Row) {
    $sourceStream = $null; $patchStream = $null; $gzip = $null; $reader = $null; $outputStream = $null
    try {
        $sourceStream = [IO.File]::Open($Source, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        $patchStream = [IO.File]::OpenRead($Patch)
        $gzip = [IO.Compression.GZipStream]::new($patchStream, [IO.Compression.CompressionMode]::Decompress)
        $reader = [IO.BinaryReader]::new($gzip)
        if ([BitConverter]::ToString($reader.ReadBytes(8)) -ne '53-48-5A-44-50-30-31-00') { throw 'Invalid patch header.' }
        [UInt64]$sourceSize = $reader.ReadUInt64()
        [UInt64]$targetSize = $reader.ReadUInt64()
        $sourceHashBytes = $reader.ReadBytes(32); $targetHashBytes = $reader.ReadBytes(32)
        if ($sourceHashBytes.Length -ne 32 -or $targetHashBytes.Length -ne 32) { throw 'Incomplete patch header.' }
        $sourceHash = [BitConverter]::ToString($sourceHashBytes).Replace('-', '').ToLowerInvariant()
        $targetHash = [BitConverter]::ToString($targetHashBytes).Replace('-', '').ToLowerInvariant()
        [UInt32]$recordCount = $reader.ReadUInt32()
        if ($sourceSize -ne [UInt64]$Row.original_size -or $targetSize -ne [UInt64]$Row.patched_size -or
            $sourceHash -ne $Row.original_sha256 -or $targetHash -ne $Row.patched_sha256 -or
            $sourceStream.Length -ne [long]$sourceSize -or $recordCount -ne [UInt32]$Row.records) {
            throw "Patch header does not match $($Row.name)."
        }
        $outputStream = [IO.File]::Open($Output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $buffer = New-Object byte[] 1048576
        [UInt64]$written = 0
        for ([UInt32]$i = 0; $i -lt $recordCount; $i++) {
            $mode = $reader.ReadByte()
            [UInt64]$offset = $reader.ReadUInt64()
            [UInt64]$length = $reader.ReadUInt64()
            if ($length -gt ($targetSize - $written)) { throw 'Patch output is longer than expected.' }
            if ($mode -eq 0) {
                if ($offset -gt $sourceSize -or $length -gt ($sourceSize - $offset)) { throw 'Patch source range is invalid.' }
                $null = $sourceStream.Seek([long]$offset, [IO.SeekOrigin]::Begin)
                CopyExactly $sourceStream $outputStream $length $buffer
            } elseif ($mode -eq 1) {
                if ($offset -ne $written) { throw 'Patch output position is invalid.' }
                CopyExactly $gzip $outputStream $length $buffer
            } else { throw 'Unknown patch operation.' }
            $written += $length
        }
        if ($written -ne $targetSize -or $gzip.ReadByte() -ne -1) { throw 'Patch size does not match the expected output.' }
    } finally {
        if ($outputStream) { $outputStream.Dispose() }
        if ($reader) { $reader.Dispose() } elseif ($gzip) { $gzip.Dispose() }
        if ($patchStream) { $patchStream.Dispose() }
        if ($sourceStream) { $sourceStream.Dispose() }
    }
    if ((FileHash $Output) -ne $Row.patched_sha256) { throw "Patched file verification failed: $($Row.name)" }
}

function SaveJournal([string]$Path, $Journal) {
    $Journal | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function ReplaceFile([string]$Source, [string]$Destination) {
    for ($attempt = 0; $attempt -lt 9; $attempt++) {
        try {
            # PowerShell can coerce $null to an empty string for .NET string
            # arguments. NullString passes a real null for the optional backup.
            [IO.File]::Replace($Source, $Destination, [System.Management.Automation.Language.NullString]::Value)
            return
        }
        catch {
            $cause = $_.Exception.GetBaseException()
            if (-not ($cause -is [IO.IOException]) -or $attempt -eq 8) { throw }
            if ($attempt -eq 0) { Write-Host 'A file is temporarily in use; retrying...' }
            Start-Sleep -Milliseconds 400
        }
    }
}

function InstallPatch([string]$Game, $Manifest) {
    $data = Join-Path $Game $DataName
    $rows = @($Manifest.files)
    $allOriginal = $true; $allPatched = $true; $unexpected = New-Object 'System.Collections.Generic.List[string]'
    foreach ($row in $rows) {
        if ([IO.Path]::GetFileName([string]$row.name) -cne [string]$row.name -or
            [IO.Path]::GetFileName([string]$row.patch_file) -cne [string]$row.patch_file) { throw 'Invalid patch manifest path.' }
        $current = FileHash (Join-Path $data $row.name)
        if ($current -ne $row.original_sha256) { $allOriginal = $false }
        if ($current -ne $row.patched_sha256) { $allPatched = $false }
        if ($current -ne $row.original_sha256 -and $current -ne $row.patched_sha256) { $unexpected.Add($row.name) }
    }
    if ($allPatched) { Write-Host 'This complete English patch is already installed.'; return }
    if (-not $allOriginal) {
        $details = if ($unexpected.Count) { $unexpected -join ', ' } else { 'a mixture of original and patched files' }
        throw "The game files are not the supported clean version ($details). Restore or verify the original game files, then try again. Nothing was changed."
    }
    foreach ($row in $rows) {
        $patch = Join-Path $Payload $row.patch_file
        if ((FileHash $patch) -ne $row.patch_sha256) { throw "Patch data is missing or changed: $($row.patch_file)" }
    }
    $stage = Join-Path $data ('.shizuka_stage_' + [Guid]::NewGuid().ToString('N'))
    $backup = $null; $journalPath = $null; $journal = $null
    $installed = New-Object 'System.Collections.Generic.List[object]'
    try {
        [IO.Directory]::CreateDirectory($stage) | Out-Null
        foreach ($row in $rows) {
            Write-Host "Preparing and verifying $($row.name)..."
            ApplyDelta (Join-Path $data $row.name) (Join-Path $Payload $row.patch_file) (Join-Path $stage $row.name) $row
        }
        foreach ($row in $rows) {
            if ((FileHash (Join-Path $data $row.name)) -ne $row.original_sha256) { throw "The game file changed during preparation: $($row.name)" }
        }
        $backupRoot = Join-Path $Game '_Shizuka_English_Backups'
        $backup = Join-Path $backupRoot ('Release_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + [Guid]::NewGuid().ToString('N').Substring(0,8))
        [IO.Directory]::CreateDirectory($backup) | Out-Null
        $journalPath = Join-Path $backup 'release_backup_manifest.json'
        $journal = [ordered]@{ format_version = 1; status = 'preparing'; game_data_dir = $DataName; files = $rows }
        SaveJournal $journalPath $journal
        Write-Host 'Backing up the original game files...'
        foreach ($row in $rows) {
            $back = Join-Path $backup $row.name
            [IO.File]::Copy((Join-Path $data $row.name), $back, $false)
            if ((FileHash $back) -ne $row.original_sha256) { throw "Backup verification failed: $($row.name)" }
        }
        $journal.status = 'backup_complete'; SaveJournal $journalPath $journal
        foreach ($row in $rows) {
            if ((FileHash (Join-Path $data $row.name)) -ne $row.original_sha256) { throw "The game file changed during backup: $($row.name)" }
        }
        $journal.status = 'installing'; SaveJournal $journalPath $journal
        Write-Host 'Installing the verified patch...'
        foreach ($row in $rows) {
            ReplaceFile (Join-Path $stage $row.name) (Join-Path $data $row.name)
            $installed.Add($row)
        }
        foreach ($row in $rows) {
            if ((FileHash (Join-Path $data $row.name)) -ne $row.patched_sha256) { throw "Installed file verification failed: $($row.name)" }
        }
        $journal.status = 'installed'; SaveJournal $journalPath $journal
        Write-Host ''
        Write-Host 'English patch installed and verified.'
        Write-Host "Backup: $backup"
    } catch {
        $problem = $_.Exception.Message
        $rollbackErrors = New-Object 'System.Collections.Generic.List[string]'
        for ($i = $installed.Count - 1; $i -ge 0; $i--) {
            $row = $installed[$i]
            try {
                $temp = Join-Path $stage ('restore_' + $row.name)
                [IO.File]::Copy((Join-Path $backup $row.name), $temp, $false)
                ReplaceFile $temp (Join-Path $data $row.name)
                if ((FileHash (Join-Path $data $row.name)) -ne $row.original_sha256) { throw 'Restored file did not verify.' }
            } catch { $rollbackErrors.Add("$($row.name): $($_.Exception.Message)") }
        }
        if ($journal) {
            $journal.status = if ($rollbackErrors.Count) { 'rollback_incomplete' } else { 'rolled_back' }
            try { SaveJournal $journalPath $journal } catch { }
        }
        if ($rollbackErrors.Count) {
            throw "Installation failed: $problem`nAutomatic rollback was incomplete. Your backup is at $backup`n$($rollbackErrors -join '; ')"
        }
        if ($installed.Count -eq 0) { throw "Installation did not complete; no game files were replaced. $problem" }
        throw "Installation did not complete. Replaced files were restored. $problem"
    } finally {
        if ([IO.Directory]::Exists($stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function RestorePatch([string]$Game) {
    $data = Join-Path $Game $DataName
    $backupRoot = Join-Path $Game '_Shizuka_English_Backups'
    if (-not [IO.Directory]::Exists($backupRoot)) { throw 'No release patch backup was found in this game folder.' }
    $folders = @(Get-ChildItem -LiteralPath $backupRoot -Directory -Filter 'Release_*' | Sort-Object Name -Descending)
    $backup = $null; $journal = $null
    foreach ($folder in $folders) {
        $candidate = Join-Path $folder.FullName 'release_backup_manifest.json'
        if (-not [IO.File]::Exists($candidate)) { continue }
        try { $item = Get-Content -LiteralPath $candidate -Raw -Encoding UTF8 | ConvertFrom-Json }
        catch { continue }
        if ($item.format_version -eq 1 -and $item.game_data_dir -ceq $DataName -and
            @('installed', 'installing', 'rollback_incomplete', 'restoring') -contains $item.status) {
            $backup = $folder.FullName; $journal = $item; break
        }
    }
    if (-not $backup) { throw 'No unrestored release patch backup was found.' }
    $rows = @($journal.files)
    if ($rows.Count -ne 4) { throw 'Backup manifest is incomplete.' }
    foreach ($row in $rows) {
        if ([IO.Path]::GetFileName([string]$row.name) -cne [string]$row.name) { throw 'Invalid backup path.' }
        if ((FileHash (Join-Path $backup $row.name)) -ne $row.original_sha256) { throw "Backup is missing or has changed: $($row.name)" }
        $current = FileHash (Join-Path $data $row.name)
        if ($current -ne $row.original_sha256 -and $current -ne $row.patched_sha256) {
            throw "The current game file has changed since installation: $($row.name). Nothing was restored."
        }
    }
    $journalPath = Join-Path $backup 'release_backup_manifest.json'
    $journal.status = 'restoring'; SaveJournal $journalPath $journal
    $stage = Join-Path $data ('.shizuka_restore_' + [Guid]::NewGuid().ToString('N'))
    try {
        [IO.Directory]::CreateDirectory($stage) | Out-Null
        foreach ($row in $rows) {
            $destination = Join-Path $data $row.name
            if ((FileHash $destination) -eq $row.original_sha256) { continue }
            Write-Host "Restoring $($row.name)..."
            $temp = Join-Path $stage $row.name
            [IO.File]::Copy((Join-Path $backup $row.name), $temp, $false)
            if ((FileHash $temp) -ne $row.original_sha256) { throw "Restore copy failed verification: $($row.name)" }
            ReplaceFile $temp $destination
            if ((FileHash $destination) -ne $row.original_sha256) { throw "Restored file failed verification: $($row.name)" }
        }
        $journal.status = 'restored'; SaveJournal $journalPath $journal
        Write-Host 'Original game files restored and verified.'
    } catch {
        throw "Restore did not complete. Your backup remains at $backup. Run the restore batch file again. $($_.Exception.Message)"
    } finally {
        if ([IO.Directory]::Exists($stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

try {
    $game = ChooseGame $GameFolder
    Write-Host "Game folder: $game"
    Write-Host 'Close the game before continuing.'
    if ($Action -eq 'Install') {
        $manifest = Get-Content -LiteralPath (Join-Path $Payload 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($manifest.format_version -ne 1 -or $manifest.game_data_dir -cne $DataName -or @($manifest.files).Count -ne 4) {
            throw 'The patch manifest is missing or invalid.'
        }
        $expectedNames = @('resources.assets', 'sharedassets0.assets', 'sharedassets3.assets', 'sharedassets0.resource')
        $actualNames = @($manifest.files | ForEach-Object { $_.name } | Sort-Object)
        if (($actualNames -join '|') -cne ((@($expectedNames | Sort-Object)) -join '|')) { throw 'The patch manifest file list is invalid.' }
        InstallPatch $game $manifest
    } else { RestorePatch $game }
    exit 0
} catch {
    Write-Host ''
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'If Windows denies access, close the game and try Run as administrator.'
    exit 1
}
