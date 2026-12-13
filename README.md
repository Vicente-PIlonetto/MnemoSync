# MnemoSync

Formatting a PC can erase the details people need to put it back together. MnemoSync keeps a record of the files, their original locations, installed programs, and each backup and restore operation on the backup drive. The user chooses what to save or restore; the program remembers the rest.

MnemoSync runs on Windows 10 and 11 with Windows PowerShell 5.1, WinForms, robocopy, and the Windows Package Manager (`winget`). It copies selected folders into one ZIP file on a drive other than C:, exports installed program lists, and restores data to the current user's folders. Programs listed by winget can be installed from the internet one at a time. A manual follow-up report is kept with the backup.

## Run

1. Run `MnemoSync.exe`. It contains the application and does not extract files. `Iniciar.bat` starts the script version from the project folder.
2. Approve the Windows administrator prompt.
3. Connect a backup drive and choose **Create backup**, **Restore**, or **History**. On the backup screen, choose the folder and ZIP filename, then select the data to include. The ZIP is saved at the exact path chosen on a local or removable drive other than C:.
4. To restore, choose the ZIP file or the folder containing backups, click **Find backups**, then select the backup you want. MnemoSync searches only the location you choose.

During restore, MnemoSync marks programs already installed on the current PC. If winget is missing, it offers to open the Microsoft Store page for App Installer. Internet access is needed to reinstall programs. The EXE uses Windows PowerShell 5.1 included with Windows 10 and 11.

## Screen wireframes

These wireframes show the current layout and labels. They are not screenshots of a Windows run.

![MnemoSync home screen](assets/wireframes/home.svg)

![Backup screen with ZIP path and selected folders](assets/wireframes/backup.svg)

![Restore screen with apps and files](assets/wireframes/restore.svg)

![History screen with a log and manual steps](assets/wireframes/history.svg)

## What is saved

- Selected Desktop, Documents, Pictures, Videos, Music, and Downloads folders. MnemoSync also lists other visible folders directly under the current user profile, such as OneDrive or project folders, and lets the user add more folders. When a detected folder contains a known folder, the known folder is copied only once.
- Selected roaming program settings from `AppData\Roaming`. These settings may contain private account data; keep the backup drive secure.
- Selected Chrome, Edge, and Firefox profile folders. Close browsers and Outlook before copying files that they may have open.
- Saved Wi-Fi profiles, if selected. Their XML files can contain passwords in plain text because Windows exports them with `key=clear`. Keep the drive secure.
- A winget export, a CSV list from the current user and machine uninstall registry keys, and a CSV list of programs that could not be matched to a winget package ID.
- A manifest, logs, manual follow-up reports, and backup and restore history on the drive.

## What is not saved

MnemoSync does not save license keys or serial numbers, drivers, program installers, or the installed programs themselves. Programs outside winget are listed for manual installation. Some programs available through winget may also appear on the manual list when their registry name does not match the package ID. Browser sign-in state and files locked by running programs are not guaranteed to restore. The backup does not include Windows itself.

## Backup format

The ZIP is saved in the folder selected by the user. It contains `manifest.json`, `apps\winget.json`, `apps\todos_programas.csv`, `apps\manuais.csv`, `wifi\*.xml`, `dados\`, `logs\`, and `relatorios\`. MnemoSync keeps `historico.json` and temporary work folders under `X:\MnemoSync\` on the same drive. The history records the ZIP path. A valid manifest has `"formato": "MnemoSync"` and `"versaoFormato": 1`. Temporary folders are removed when the operation succeeds. The drive needs space for the uncompressed copy and the ZIP while the backup runs.

Restore asks once how to handle files that already exist: skip them, replace them, or keep both. With **Keep both**, the existing file is renamed before the saved file is copied. MnemoSync does not delete user files. Logs and reports can be read from **History**.

## Local test

On Windows, run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\MnemoSync.ps1 -Teste`. This creates an example file, backs it up to a local test folder, restores it to another local folder, and compares the contents. The test path is printed at the end. It does not need an external drive or administrator rights.

`tests/Logic.ps1` also checks a ZIP saved in a chosen folder, explicit ZIP and folder selection, error reasons for invalid backups and failed copies, restore conflict choices, history, and temporary folder cleanup. On Windows it uses robocopy. On Linux it uses a test copy fixture; that run does not verify WinForms or Windows PowerShell 5.1.
