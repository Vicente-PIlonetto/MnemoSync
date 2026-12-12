# MnemoSync

Formatting a PC can erase the details people need to put it back together. MnemoSync keeps a record of the files, their original locations, installed programs, and each backup and restore operation on the backup drive. The user chooses what to save or restore; the program remembers the rest.

MnemoSync runs on Windows 10 and 11 with Windows PowerShell 5.1, WinForms, robocopy, and the Windows Package Manager (`winget`). It copies selected folders to an external drive, exports installed program lists, and restores data to the current user's folders. Programs listed by winget can be installed from the internet one at a time. A manual follow-up report is kept with the backup.

## Run

1. Copy the `MnemoSync` folder to the PC and run `Iniciar.bat`.
2. Approve the Windows administrator prompt.
3. Connect an external drive and choose **Fazer backup**, **Restaurar**, or **Histórico**.

The app looks for existing backups when it opens. During restore, it selects the newest valid backup and marks programs already installed on the current PC. If winget is missing, MnemoSync offers to open the Microsoft Store page for App Installer. Internet access is needed to reinstall programs.

## What is saved

- Selected Desktop, Documents, Pictures, Videos, Music, and Downloads folders, plus any folders added by the user.
- Selected Chrome, Edge, and Firefox profile folders. Close browsers and Outlook before copying files that they may have open.
- Saved Wi-Fi profiles, if selected. Their XML files can contain passwords in plain text because Windows exports them with `key=clear`. Keep the drive secure.
- A winget export, a CSV list from the current user and machine uninstall registry keys, and a CSV list of programs that could not be matched to a winget package ID.
- A manifest, logs, manual follow-up reports, and backup and restore history on the drive.

## What is not saved

MnemoSync does not save license keys or serial numbers, drivers, program installers, or the installed programs themselves. Programs outside winget are listed for manual installation. Some programs available through winget may also appear on the manual list when their registry name does not match the package ID. Browser sign-in state and files locked by running programs are not guaranteed to restore. The backup does not include Windows itself.

## Backup format

All program files on the drive are under `X:\MnemoSync\`. Each backup has a folder named `BACKUP_<PC>_<yyyy-MM-dd_HHmm>` and contains `manifest.json`, `apps\winget.json`, `apps\todos_programas.csv`, `apps\manuais.csv`, `wifi\*.xml`, `dados\`, `logs\`, and `relatorios\`. The root `historico.json` records each operation. A valid manifest has `"formato": "MnemoSync"` and `"versaoFormato": 1`.

Restore asks once how to handle files that already exist: skip them, replace them, or keep both. With **Manter os dois**, the existing file is renamed before the saved file is copied. MnemoSync does not delete user files. Logs and reports can be read from **Histórico**.

## Local test

On Windows, run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\MnemoSync.ps1 -Teste`. This creates an example file, backs it up to a local test folder, restores it to another local folder, and compares the contents. The test path is printed at the end. It does not need an external drive or administrator rights.
