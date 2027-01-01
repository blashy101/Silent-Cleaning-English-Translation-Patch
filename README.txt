SHIZUKA ENGLISH PATCH

This standalone Windows patch includes the translated graphics, the sprite
clipping fixes, the English intro subtitles, and the additional notes, timer,
tutorial and pause-menu text from the final builds supplied for this release.
It uses your game's own files and intro audio. No API key, translation toolkit,
Python installation, FFmpeg download or internet connection is required.

INSTALL

1. Close the game.
2. Extract the entire ZIP into a folder. Keep patch_data and
   patch_installer.ps1 beside the two .bat files.
3. Double-click INSTALL_ENGLISH_PATCH.bat.
4. Select the game's main folder: the one containing the game's EXE and the
   folder named "Kao-Game Windows 64-bit_Data". If the patch was extracted
   directly into the game folder, it will detect the folder automatically.
5. Wait until "English patch installed and verified" appears. Start the game.

You can also drag the game folder onto INSTALL_ENGLISH_PATCH.bat. The installer
needs write access to the game folder; if Windows denies access, right-click the
batch file and select Run as administrator.

The installer checks the game files against the specific game version used for
the translation. It prepares and verifies all replacement files first, saves
verified originals inside the game's _Shizuka_English_Backups folder, and then
installs the patch. It will report if this exact patch is already installed.
Allow enough free space on the game drive for the backup and staged files.

RESTORE

Run RESTORE_ORIGINAL_FILES.bat and select the same game folder. The restore
tool uses the backup made by this release installer. It checks the files and
will stop if another modification has changed them since installation.

If you previously installed the toolkit builds directly, this release installer
may report that the completed patch is already installed, without making a new
backup. Your previous toolkit backups remain in _Shizuka_English_Backups.
To install from another game build or older patch, first restore or verify the
original game files, then run the installer again.

If an operation is interrupted, close the game and run the restore batch file.
The backup is kept in the game folder. If an error remains, send the error text.
