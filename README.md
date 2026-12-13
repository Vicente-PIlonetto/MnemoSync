# MnemoSync

MnemoSync records which files were saved, where they came from, which programs were installed, and what happened during each backup and restore. That record stays on the backup drive. After Windows is reinstalled, MnemoSync uses it to restore selected files and list the work left to do by hand.

MnemoSync runs on Windows 10 and 11. It uses Windows PowerShell 5.1 and WinForms for the interface, robocopy for files, and winget for programs. A backup is one ZIP file at the path you choose on a drive other than C:.

## Run

1. Run `MnemoSync.exe`. `Iniciar.bat` runs the PowerShell script from the project folder.
2. Approve the Windows administrator prompt.
3. Connect a backup drive. For a backup, choose the ZIP location and select the folders to save.
4. For a restore, choose a ZIP file or its folder, click **Find backups**, and select a backup from the list.

Restore leaves installed programs unchecked. Reinstalling programs requires internet access. If winget is missing, MnemoSync can open the App Installer page in Microsoft Store.

## Screen wireframes

These diagrams show the screen layout. They are not screenshots.

![MnemoSync home screen](assets/wireframes/home.svg)

![Backup screen with ZIP path and selected folders](assets/wireframes/backup.svg)

![Restore screen with apps and files](assets/wireframes/restore.svg)

![History screen with a log and manual steps](assets/wireframes/history.svg)

## What is saved

- Selected Desktop, Documents, Pictures, Videos, Music, and Downloads folders. Other visible folders in the user profile are listed too. You can add folders. Nested folders are counted once.
- Selected program settings from `AppData\Roaming`. They may contain account data.
- Selected Chrome, Edge, and Firefox profiles. Close browsers and Outlook before backup so their files can be copied.
- Saved Wi-Fi profiles, if selected. The XML files can contain plain text passwords. Keep the backup drive secure.
- A winget export, a CSV of installed programs from the registry, and a CSV of programs not matched to winget IDs.
- A manifest, logs, restore reports, and history on the drive.

## What is not saved

MnemoSync does not save license keys, serial numbers, drivers, installers, installed programs, or Windows itself. Programs outside winget are listed for manual installation. Some winget programs may also be listed there if their registry names differ from the package IDs. Files locked by running programs and browser sign-in state may be missing from the backup.

## Backup format

The ZIP contains `manifest.json`, `apps\winget.json`, `apps\todos_programas.csv`, `apps\manuais.csv`, `wifi\*.xml`, `dados\`, `logs\`, and `relatorios\`. The ZIP is saved at the chosen path. `X:\MnemoSync\` on the same drive holds `historico.json` and temporary work folders. A valid manifest has `"formato": "MnemoSync"` and `"versaoFormato": 1`. Each saved item has a `verificado` flag. Failed copies and file count or size differences mark an item incomplete; such items start unchecked on Restore. MnemoSync reads the ZIP and compares every file with the temporary copy before moving it to the chosen path. The drive needs space for the uncompressed files and the ZIP while backup runs.

Restore asks once how to handle existing files: **Skip**, **Replace**, or **Keep both**. With **Keep both**, the existing file is renamed before copying the saved one. Logs and reports are available in **History**.

## Local test

On Windows, run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\MnemoSync.ps1 -Teste`. It backs up an example folder locally, restores it, and compares the files. No external drive or administrator rights are needed.

`tests/Logic.ps1` checks backup, restore, conflict choices, error messages, history, and temporary folder cleanup. On Windows it uses robocopy. On Linux it uses a test copy fixture, so that run does not check WinForms or Windows PowerShell 5.1.
