param([switch]$Teste)

$ErrorActionPreference = 'Stop'
$modules = Join-Path $PSScriptRoot 'modules'
foreach ($name in @('Archive','Log','Drives','Manifest','Historico','Apps','Backup','Restore')) {
    Import-Module (Join-Path $modules ($name + '.psm1'))
}

function Invoke-MnemoTest {
    $base = Join-Path $env:TEMP ('MnemoSyncTeste_' + [guid]::NewGuid().ToString('N'))
    $source = Join-Path $base 'exemplo'
    $target = Join-Path $base 'restaurado'
    $drive = Join-Path $base 'hd_local'
    New-Item -ItemType Directory -Path $source, $target, $drive -Force | Out-Null
    'MnemoSync test file.' | Set-Content -LiteralPath (Join-Path $source 'example.txt') -Encoding UTF8
    $item = New-MnemoItem -Id 'Test' -Name 'Test folder' -Path $source -Relative 'dados\Test'
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null })
    $selectedFolder = Join-Path $drive 'selected folder'
    New-Item -ItemType Directory -Path $selectedFolder -Force | Out-Null
    $archive = Join-Path $selectedFolder 'BACKUP_TESTE.zip'
    Invoke-MnemoBackup -Root $drive -Items @($item) -Wifi $false -State $state -SkipApps $true -ArchivePath $archive
    if ($state.Error -or -not $state.Result -or $state.Result.Result -eq 'Cancelled') { throw ('Test backup failed: ' + $state.Error) }
    $backup = $state.Result.Backup
    $manifest = Read-MnemoArchiveManifest -ArchivePath $backup
    $found = @(Find-MnemoBackups -Roots @($drive))
    if ($found.Count -ne 1 -or $found[0].Path -ne $backup) { throw 'The selected ZIP was not found in history.' }
    $selected = @(Find-MnemoBackupsAtPath -Path $selectedFolder)
    if ($selected.Count -ne 1 -or $selected[0].Path -ne $backup) { throw 'The selected folder did not find the ZIP.' }
    $selected = @(Find-MnemoBackupsAtPath -Path $backup)
    if ($selected.Count -ne 1 -or $selected[0].Path -ne $backup) { throw 'The selected ZIP could not be opened.' }
    $state2 = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null; AppStatuses=[hashtable]::Synchronized(@{}) })
    Invoke-MnemoRestore -BackupPath $backup -Manifest $manifest -Items @($manifest.itens) -AppIds @() -Wifi $false -Policy 'Pular' -State $state2 -DestinationOverrides @{ Test=$target } -WorkRoot (Join-Path $drive 'MnemoSync')
    if ($state2.Error -or -not (Test-Path -LiteralPath (Join-Path $target 'example.txt'))) { throw ('Test restore failed: ' + $state2.Error) }
    $original = Get-Content -LiteralPath (Join-Path $source 'example.txt') -Raw
    $restored = Get-Content -LiteralPath (Join-Path $target 'example.txt') -Raw
    if ($original -ne $restored) { throw 'The restored file differs from the original.' }
    Write-Host ('Test passed. Files: ' + $base)
}

if ($Teste) { Invoke-MnemoTest; exit 0 }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        Start-Process -FilePath 'powershell.exe' -ArgumentList $arguments -Verb RunAs | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show('MnemoSync needs administrator access.', 'MnemoSync') | Out-Null
    }
    exit
}

try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MnemoSyncTaskbar {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
}
'@
    [void][MnemoSyncTaskbar]::SetCurrentProcessExplicitAppUserModelID('VicentePIlonetto.MnemoSync')
} catch {}

$script:form = New-Object System.Windows.Forms.Form
$script:form.Text = 'MnemoSync'
$script:form.ShowIcon = $true
$script:form.ShowInTaskbar = $true
$script:form.Size = New-Object System.Drawing.Size(900, 650)
$script:form.MinimumSize = New-Object System.Drawing.Size(900, 650)
$script:form.StartPosition = 'CenterScreen'
$script:form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$script:form.BackColor = [System.Drawing.Color]::FromArgb(246, 248, 251)
try {
    if ($env:MNEMOSYNC_LAUNCHER -and (Test-Path -LiteralPath $env:MNEMOSYNC_LAUNCHER)) {
        $script:form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($env:MNEMOSYNC_LAUNCHER)
    } elseif ($PSScriptRoot) {
        $iconPath = Join-Path $PSScriptRoot 'assets\MnemoSync.ico'
        if (Test-Path -LiteralPath $iconPath) { $script:form.Icon = [System.Drawing.Icon]::new($iconPath) }
    }
} catch {}
$script:job = $null
$script:knownBackups = @()

function New-MnemoLabel {
    param([string]$Text, [int]$X, [int]$Y, [int]$Width = 800, [int]$Height = 28, [int]$Size = 10, [bool]$Bold = $false)
    $control = New-Object System.Windows.Forms.Label
    $control.Text = $Text
    $control.Location = New-Object System.Drawing.Point($X, $Y)
    $control.Size = New-Object System.Drawing.Size($Width, $Height)
    $style = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    $control.Font = New-Object System.Drawing.Font('Segoe UI', $Size, $style)
    $control.ForeColor = [System.Drawing.Color]::FromArgb(42, 53, 68)
    return $control
}

function New-MnemoButton {
    param([string]$Text, [int]$X, [int]$Y, [int]$Width = 180)
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.Location = New-Object System.Drawing.Point($X, $Y)
    $button.Size = New-Object System.Drawing.Size($Width, 38)
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 0
    $button.BackColor = [System.Drawing.Color]::FromArgb(34, 74, 125)
    $button.ForeColor = [System.Drawing.Color]::White
    $button.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $button
}

function Invoke-MnemoUi {
    param([scriptblock]$Action)
    try { & $Action }
    catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.ToString(), 'MnemoSync', 'OK', 'Error') | Out-Null }
}

function New-MnemoPage {
    param([string]$Title)
    if ($script:driveCheckTimer) {
        $script:driveCheckTimer.Stop()
        $script:driveCheckTimer.Dispose()
        $script:driveCheckTimer = $null
    }
    $script:form.Controls.Clear()
    $header = New-Object System.Windows.Forms.Panel
    $header.Location = New-Object System.Drawing.Point(0, 0)
    $header.Size = New-Object System.Drawing.Size(900, 56)
    $header.BackColor = [System.Drawing.Color]::FromArgb(29, 54, 86)
    $titleLabel = New-MnemoLabel -Text $Title -X 24 -Y 11 -Width 820 -Height 38 -Size 18 -Bold $true
    $titleLabel.ForeColor = [System.Drawing.Color]::White
    $header.Controls.Add($titleLabel)
    $script:form.Controls.Add($header)
    if ($Title -ne 'MnemoSync') {
        $back = New-MnemoButton -Text 'Back' -X 24 -Y 550 -Width 110
        $back.BackColor = [System.Drawing.Color]::FromArgb(225, 230, 236)
        $back.ForeColor = [System.Drawing.Color]::FromArgb(42, 53, 68)
        $back.Add_Click({ Show-MnemoHome })
        $script:form.Controls.Add($back)
    }
}

function Show-MnemoText {
    param([string]$Title, [string]$Text)
    New-MnemoPage -Title $Title
    $box = New-Object System.Windows.Forms.TextBox
    $box.Multiline = $true
    $box.ReadOnly = $true
    $box.ScrollBars = 'Both'
    $box.WordWrap = $false
    $box.Location = New-Object System.Drawing.Point(24, 75)
    $box.Size = New-Object System.Drawing.Size(830, 455)
    $box.Text = $Text
    $script:form.Controls.Add($box)
    $copy = New-MnemoButton -Text 'Copy' -X 674 -Y 550 -Width 180
    $copy.Add_Click({ if ($box.Text) { [System.Windows.Forms.Clipboard]::SetText($box.Text) } }.GetNewClosure())
    $script:form.Controls.Add($copy)
}

function Show-MnemoDetails {
    param([string]$Path, [string]$Pending = '')
    $text = Read-MnemoLog -Path $Path
    if ($Pending) { $text += "`r`n`r`nManual steps:`r`n" + (Read-MnemoLog -Path $Pending) }
    Show-MnemoText -Title 'Details' -Text $text
}

function Start-MnemoWorker {
    param([string]$ModuleName, [string]$FunctionName, [hashtable]$Parameters, [hashtable]$State, [scriptblock]$OnDone)
    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.ApartmentState = 'STA'
    $runspace.ThreadOptions = 'ReuseThread'
    $runspace.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $runspace
    $code = @'
param($ModuleDir, $ModuleName, $Name, $Values)
Import-Module (Join-Path $ModuleDir ($ModuleName + '.psm1'))
& $Name @Values
'@
    [void]$ps.AddScript($code).AddArgument($modules).AddArgument($ModuleName).AddArgument($FunctionName).AddArgument($Parameters)
    $handle = $ps.BeginInvoke()
    $script:job = [pscustomobject]@{ PowerShell=$ps; Runspace=$runspace; Handle=$handle; State=$State; OnDone=$OnDone }
}

$script:timer = New-Object System.Windows.Forms.Timer
$script:timer.Interval = 250
$script:timer.Add_Tick({
    if (-not $script:job) { return }
    $state = $script:job.State
    if ($script:progressText) {
        $script:progressText.Text = if ($state.Cancel) { 'Cancelling...' } else { [string]$state.Current }
    }
    if ($script:progressBar) { $script:progressBar.Value = [math]::Min(100, [math]::Max(0, [int]$state.Percent)) }
    if ($script:appList -and $state.AppStatuses) {
        for ($i=0; $i -lt $script:appList.Items.Count; $i++) {
            $id = $script:appIds[$i]
            if ($state.AppStatuses.ContainsKey($id)) { $script:appList.Items[$i] = ($id + ' — ' + $state.AppStatuses[$id]) }
        }
    }
    if (-not $state.Done -and -not $script:job.Handle.IsCompleted) { return }
    $job = $script:job
    $script:job = $null
    try { $job.PowerShell.EndInvoke($job.Handle) | Out-Null } catch { $state.Error = $_.Exception.Message }
    if (-not $state.Error -and -not $state.Result -and $job.PowerShell.Streams.Error.Count -gt 0) {
        $state.Error = [string]$job.PowerShell.Streams.Error[0]
    }
    if (-not $state.Error -and -not $state.Result) { $state.Error = 'The task finished without a result. Check the drive and try again.' }
    $job.PowerShell.Dispose()
    $job.Runspace.Dispose()
    & ($job.OnDone) $state
})
$script:timer.Start()

function Show-MnemoProgress {
    param([string]$Title, [hashtable]$State)
    New-MnemoPage -Title $Title
    foreach ($control in @($script:form.Controls)) { if ($control -is [System.Windows.Forms.Button] -and $control.Text -eq 'Back') { $script:form.Controls.Remove($control) } }
    $script:progressText = New-MnemoLabel -Text 'Preparing...' -X 24 -Y 110 -Width 820
    $script:form.Controls.Add($script:progressText)
    $script:progressBar = New-Object System.Windows.Forms.ProgressBar
    $script:progressBar.Location = New-Object System.Drawing.Point(24, 155)
    $script:progressBar.Size = New-Object System.Drawing.Size(830, 30)
    $script:form.Controls.Add($script:progressBar)
    if ($Title -eq 'Restoring backup') {
        $script:appList = New-Object System.Windows.Forms.ListBox
        $script:appList.Location = New-Object System.Drawing.Point(24, 215)
        $script:appList.Size = New-Object System.Drawing.Size(830, 305)
        foreach ($id in $script:appIds) { [void]$script:appList.Items.Add(($id + ' — waiting')) }
        $script:form.Controls.Add($script:appList)
    } else { $script:appList = $null }
    $cancel = New-MnemoButton -Text 'Cancel' -X 674 -Y 550 -Width 180
    $cancel.Add_Click({ $State.Cancel = $true; $cancel.Enabled = $false; $script:progressText.Text = 'Cancelling...' }.GetNewClosure())
    $script:form.Controls.Add($cancel)
}

function Show-MnemoLoading {
    param([string]$Title, [string]$Message, [hashtable]$State)
    New-MnemoPage -Title $Title
    foreach ($control in @($script:form.Controls)) {
        if ($control -is [System.Windows.Forms.Button] -and $control.Text -eq 'Back') { $script:form.Controls.Remove($control) }
    }
    $script:progressBar = $null
    $script:appList = $null
    $script:progressText = New-MnemoLabel -Text $Message -X 24 -Y 150 -Width 830 -Height 36 -Size 11
    $script:form.Controls.Add($script:progressText)
    $bar = New-Object System.Windows.Forms.ProgressBar
    $bar.Location = New-Object System.Drawing.Point(24, 200)
    $bar.Size = New-Object System.Drawing.Size(830, 24)
    $bar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    $bar.MarqueeAnimationSpeed = 35
    $script:form.Controls.Add($bar)
    $cancel = New-MnemoButton -Text 'Cancel' -X 674 -Y 550 -Width 180
    $cancel.Add_Click({ $State.Cancel = $true; $cancel.Enabled = $false; $script:progressText.Text = 'Stopping search...' }.GetNewClosure())
    $script:form.Controls.Add($cancel)
}

function Show-MnemoHome {
    $script:progressText = $null
    $script:progressBar = $null
    $script:appList = $null
    New-MnemoPage -Title 'MnemoSync'
    $script:form.Controls.Add((New-MnemoLabel -Text 'Backup and restore for Windows' -X 26 -Y 78 -Width 800 -Size 11))
    $backup = New-MnemoButton -Text 'Create backup' -X 205 -Y 170 -Width 490
    $restore = New-MnemoButton -Text 'Restore' -X 205 -Y 255 -Width 490
    $history = New-MnemoButton -Text 'History' -X 205 -Y 340 -Width 490
    $backup.Add_Click({ Invoke-MnemoUi { Show-MnemoBackup } })
    $restore.Add_Click({ Invoke-MnemoUi { Show-MnemoRestore } })
    $history.Add_Click({ Invoke-MnemoUi { Show-MnemoHistory } })
    $script:form.Controls.AddRange(@($backup,$restore,$history))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Save selected folders in a ZIP file.' -X 205 -Y 211 -Width 490 -Size 9))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Copy files back and reinstall apps with winget.' -X 205 -Y 296 -Width 490 -Size 9))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Open logs and restore reports.' -X 205 -Y 381 -Width 490 -Size 9))
    $script:knownBackups = @()
    $script:form.Controls.Add((New-MnemoLabel -Text 'Restore accepts a backup ZIP or a folder containing backups.' -X 24 -Y 470 -Width 830))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Version 1.0.8' -X 24 -Y 562 -Width 300))
}

function Update-MnemoBackupTotal {
    param([int]$ChangingIndex = -1, [bool]$NewChecked = $false)
    $sum = [long]0
    for ($i=0; $i -lt $script:backupItems.Count; $i++) {
        $checked = $script:backupChecks.GetItemChecked($i)
        if ($i -eq $ChangingIndex) { $checked = $NewChecked }
        if ($checked) { $sum += [long]$script:backupItems[$i].tamanhoBytes }
    }
    $script:backupTotal.Text = ('Selected: {0:N2} GB. Space needed on the drive: up to {1:N2} GB.' -f ($sum / 1GB), ($sum * 2.1 / 1GB))
}

function Format-MnemoSize {
    param([long]$Bytes)
    if ($Bytes -lt 1MB) { return ('{0:N0} KB' -f [math]::Ceiling($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N2} GB' -f ($Bytes / 1GB))
}

function Show-MnemoBackup {
    if ($script:job) { return }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Finding folders and calculating sizes...'; Error=''; Result=$null })
    Show-MnemoLoading -Title 'Create backup' -Message 'Finding folders and calculating sizes...' -State $state
    $done = {
        param($finished)
        if ($finished.Cancel) { Show-MnemoHome; return }
        if ($finished.Error) { Show-MnemoText -Title 'Could not list folders' -Text $finished.Error; return }
        $script:backupItems = @($finished.Result.Items)
        $script:backupDrives = @(Get-MnemoDrives)
        Show-MnemoBackupItems
    }
    Start-MnemoWorker -ModuleName 'Backup' -FunctionName 'Invoke-MnemoDiscoverItems' -Parameters @{ State=$state } -State $state -OnDone $done
}

function Show-MnemoBackupItems {
    New-MnemoPage -Title 'Create backup'
    $script:progressText = $null
    $script:form.Controls.Add((New-MnemoLabel -Text '1. Save the ZIP file' -X 24 -Y 72 -Width 800 -Bold $true))
    $path = New-Object System.Windows.Forms.TextBox
    $path.Location = New-Object System.Drawing.Point(24, 105)
    $path.Size = New-Object System.Drawing.Size(650, 30)
    $path.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $script:backupPath = $path
    $script:form.Controls.Add($path)
    $browse = New-MnemoButton -Text 'Browse...' -X 686 -Y 101 -Width 168
    $browse.Add_Click({
        $dialog = New-Object System.Windows.Forms.SaveFileDialog
        $dialog.Title = 'Choose backup file'
        $dialog.Filter = 'MnemoSync backup (*.zip)|*.zip'
        $dialog.DefaultExt = 'zip'
        $dialog.FileName = 'BACKUP_{0}_{1}.zip' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HHmm')
        if ($script:backupDrives.Count -eq 1) { $dialog.InitialDirectory = $script:backupDrives[0].Root }
        if ($script:backupPath.Text) {
            $parent = [IO.Path]::GetDirectoryName($script:backupPath.Text)
            if (Test-Path -LiteralPath $parent -PathType Container) { $dialog.InitialDirectory = $parent }
            $dialog.FileName = [IO.Path]::GetFileName($script:backupPath.Text)
        }
        if ($dialog.ShowDialog() -eq 'OK') { $script:backupPath.Text = $dialog.FileName }
    })
    $script:backupBrowse = $browse
    $script:form.Controls.Add($browse)
    $script:form.Controls.Add((New-MnemoLabel -Text 'Choose the ZIP location and name. C: is not supported.' -X 24 -Y 142 -Width 830 -Size 9))
    $script:form.Controls.Add((New-MnemoLabel -Text ('2. Files and settings ({0} items; scroll for more)' -f ($script:backupItems.Count + 2)) -X 24 -Y 171 -Width 830 -Bold $true))
    $checks = New-Object System.Windows.Forms.CheckedListBox
    $checks.CheckOnClick = $true
    $checks.Location = New-Object System.Drawing.Point(24, 204)
    $checks.Size = New-Object System.Drawing.Size(830, 230)
    $checks.BackColor = [System.Drawing.Color]::White
    foreach ($item in $script:backupItems) { [void]$checks.Items.Add(('{0} ({1})' -f $item.nome, (Format-MnemoSize -Bytes $item.tamanhoBytes)), $true) }
    $script:wifiIndex = $checks.Items.Add('Saved Wi-Fi networks', $true)
    $script:appsIndex = $checks.Items.Add('Installed programs list', $true)
    $script:backupChecks = $checks
    $checks.Add_ItemCheck({
        param($sender,$e)
        if ($e.Index -eq $script:appsIndex) { $e.NewValue = [System.Windows.Forms.CheckState]::Checked; return }
        Update-MnemoBackupTotal -ChangingIndex $e.Index -NewChecked ($e.NewValue -eq [System.Windows.Forms.CheckState]::Checked)
    })
    $script:form.Controls.Add($checks)
    $script:backupTotal = New-MnemoLabel -Text '' -X 24 -Y 449 -Width 650
    $script:form.Controls.Add($script:backupTotal)
    Update-MnemoBackupTotal
    $add = New-MnemoButton -Text 'Add folder' -X 24 -Y 485 -Width 180
    $add.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($dialog.ShowDialog() -ne 'OK') { return }
        $path = $dialog.SelectedPath
        if ($script:backupDrives | Where-Object { $path.StartsWith((Join-Path $_.Root 'MnemoSync'), [StringComparison]::OrdinalIgnoreCase) }) {
            [System.Windows.Forms.MessageBox]::Show('This folder is inside a MnemoSync backup.', 'MnemoSync') | Out-Null
            return
        }
        Invoke-MnemoUi { Start-MnemoAddFolder -Path $path }
    })
    $script:backupAdd = $add
    $script:form.Controls.Add($add)
    $script:driveStatus = New-MnemoLabel -Text 'Choose the ZIP file.' -X 220 -Y 485 -Width 440 -Height 28 -Size 9
    $script:form.Controls.Add($script:driveStatus)
    $script:driveBar = New-Object System.Windows.Forms.ProgressBar
    $script:driveBar.Location = New-Object System.Drawing.Point(220, 517)
    $script:driveBar.Size = New-Object System.Drawing.Size(440, 12)
    $script:driveBar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    $script:driveBar.MarqueeAnimationSpeed = 35
    $script:driveBar.Visible = $false
    $script:form.Controls.Add($script:driveBar)
    $start = New-MnemoButton -Text 'Start backup' -X 674 -Y 550 -Width 180
    $start.Enabled = [bool]$script:backupPath.Text
    $start.Add_Click({ Invoke-MnemoUi { Start-MnemoBackupFromForm } })
    $script:backupStart = $start
    $script:form.Controls.Add($start)
    $script:driveCheckTimer = New-Object System.Windows.Forms.Timer
    $script:driveCheckTimer.Interval = 350
    $script:driveCheckTimer.Add_Tick({
        $script:driveCheckTimer.Stop()
        Invoke-MnemoUi { Start-MnemoCheckDrive }
    })
    $script:backupPath.Add_TextChanged({
        $script:backupStart.Enabled = $false
        $script:backupAdd.Enabled = $false
        $script:backupBrowse.Enabled = $false
        $script:driveStatus.Text = 'Checking drive...'
        $script:driveBar.Visible = $true
        $script:driveCheckTimer.Stop()
        $script:driveCheckTimer.Start()
    })
    if ($script:backupDrives.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show('No drive other than C: was found.', 'MnemoSync') | Out-Null }
}

function Start-MnemoCheckDrive {
    if ($script:job) { return }
    $script:backupPath.Enabled = $false
    $script:backupBrowse.Enabled = $false
    $script:backupAdd.Enabled = $false
    $script:backupBack = @($script:form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'Back' })
    foreach ($button in $script:backupBack) { $button.Enabled = $false }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Checking drive...'; Error=''; Result=$null })
    $done = {
        param($finished)
        $script:backupPath.Enabled = $true
        $script:backupBrowse.Enabled = $true
        $script:backupAdd.Enabled = $true
        foreach ($button in $script:backupBack) { $button.Enabled = $true }
        $script:driveBar.Visible = $false
        if ($finished.Error) { $script:driveStatus.Text = 'Drive check failed: ' + $finished.Error; [System.Windows.Forms.MessageBox]::Show($script:driveStatus.Text, 'MnemoSync') | Out-Null; return }
        $script:backupDrives = @($finished.Result.Drives)
        $root = $finished.Result.Root
        $drive = $finished.Result.Drive
        if (-not $root) { $script:driveStatus.Text = 'Choose the full path for the ZIP file.'; return }
        if (-not $drive) {
            $script:driveStatus.Text = if ($root -eq 'C:\') { 'C: cannot be used for backup. Choose another drive.' } else { ('{0} is not ready or is not a local drive.' -f $root.TrimEnd('\')) }
            return
        }
        if ([IO.Path]::GetExtension($script:backupPath.Text) -ne '.zip') {
            $script:driveStatus.Text = 'The file name must end in .zip.'
            return
        }
        if (-not (Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($script:backupPath.Text)) -PathType Container)) {
            $script:driveStatus.Text = 'The selected folder was not found.'
            return
        }
        $script:driveStatus.Text = ('{0} selected. {1} free.' -f $drive.Letter, (Format-MnemoSize -Bytes $drive.FreeBytes))
        $script:backupStart.Enabled = $true
    }
    Start-MnemoWorker -ModuleName 'Drives' -FunctionName 'Invoke-MnemoCheckDrive' -Parameters @{ Path=$script:backupPath.Text; State=$state } -State $state -OnDone $done
}

function Start-MnemoAddFolder {
    param([string]$Path)
    if ($script:job) { return }
    $script:statusBeforeFolder = $script:driveStatus.Text
    $script:startBeforeFolder = $script:backupStart.Enabled
    $script:driveStatus.Text = 'Calculating folder size...'
    $script:driveBar.Visible = $true
    $script:backupPath.Enabled = $false
    $script:backupBrowse.Enabled = $false
    $script:backupAdd.Enabled = $false
    $script:backupStart.Enabled = $false
    $script:backupChecks.Enabled = $false
    $script:backupBack = @($script:form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'Back' })
    foreach ($button in $script:backupBack) { $button.Enabled = $false }
    $id = 'Custom:' + [guid]::NewGuid().ToString('N')
    $name = [IO.Path]::GetFileName($Path.TrimEnd('\'))
    $relative = 'dados\Adicionais\' + $id.Replace(':','_')
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Calculating folder size...'; Error=''; Result=$null })
    $done = {
        param($finished)
        $script:backupPath.Enabled = $true
        $script:backupBrowse.Enabled = $true
        $script:backupAdd.Enabled = $true
        $script:backupStart.Enabled = $script:startBeforeFolder
        $script:backupChecks.Enabled = $true
        foreach ($button in $script:backupBack) { $button.Enabled = $true }
        $script:driveBar.Visible = $false
        $script:driveStatus.Text = $script:statusBeforeFolder
        if ($finished.Error) { [System.Windows.Forms.MessageBox]::Show(('Could not calculate folder size: ' + $finished.Error), 'MnemoSync') | Out-Null; return }
        $item = $finished.Result.Item
        $script:backupItems += $item
        $script:backupChecks.Items.Insert($script:wifiIndex, ('{0} ({1})' -f $item.nome, (Format-MnemoSize -Bytes $item.tamanhoBytes)))
        $script:backupChecks.SetItemChecked($script:wifiIndex, $true)
        $script:wifiIndex++
        $script:appsIndex++
        Update-MnemoBackupTotal
    }
    Start-MnemoWorker -ModuleName 'Backup' -FunctionName 'Invoke-MnemoMeasureCustom' -Parameters @{ Id=$id; Name=$name; Path=$Path; Relative=$relative; State=$state } -State $state -OnDone $done
}

function Start-MnemoBackupFromForm {
    try { $archivePath = [IO.Path]::GetFullPath($script:backupPath.Text) }
    catch { [System.Windows.Forms.MessageBox]::Show('Choose a ZIP file path.', 'MnemoSync') | Out-Null; return }
    if (-not ([IO.Path]::GetExtension($archivePath)).Equals('.zip', [StringComparison]::OrdinalIgnoreCase)) { [System.Windows.Forms.MessageBox]::Show('The file name must end in .zip.', 'MnemoSync') | Out-Null; return }
    $script:backupDrives = @(Get-MnemoDrives)
    $selectedRoot = [IO.Path]::GetPathRoot($archivePath)
    $drive = $script:backupDrives | Where-Object { $selectedRoot -eq $_.Root } | Select-Object -First 1
    if (-not $drive) { [System.Windows.Forms.MessageBox]::Show(('Drive {0} is not available for backup. Choose a drive other than C:.' -f $selectedRoot), 'MnemoSync') | Out-Null; return }
    $archiveFolder = [IO.Path]::GetDirectoryName($archivePath)
    if (-not (Test-Path -LiteralPath $archiveFolder -PathType Container)) {
        [System.Windows.Forms.MessageBox]::Show('The selected folder was not found.', 'MnemoSync') | Out-Null
        return
    }
    if (Test-Path -LiteralPath $archivePath) { [System.Windows.Forms.MessageBox]::Show('A backup with this name already exists. Choose another file.', 'MnemoSync') | Out-Null; return }
    $selected = @()
    for ($i=0; $i -lt $script:backupItems.Count; $i++) { if ($script:backupChecks.GetItemChecked($i)) { $selected += $script:backupItems[$i] } }
    $base = Join-Path $drive.Root 'MnemoSync'
    foreach ($item in $selected) {
        if ($base.StartsWith(($item.origem.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
            [System.Windows.Forms.MessageBox]::Show('A selected folder contains the drive backup folder. Remove it from the list.', 'MnemoSync') | Out-Null
            return
        }
        if ($archiveFolder.Equals($item.origem.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or $archiveFolder.StartsWith(($item.origem.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
            [System.Windows.Forms.MessageBox]::Show(('The ZIP folder is inside ' + $item.nome + '. Choose another folder.'), 'MnemoSync') | Out-Null
            return
        }
    }
    $bytes = [long]0
    foreach ($item in $selected) { $bytes += [long]$item.tamanhoBytes }
    $required = [long][math]::Ceiling($bytes * 2.1)
    if ($drive.FreeBytes -lt $required) {
        $missing = ($required - $drive.FreeBytes) / 1GB
        [System.Windows.Forms.MessageBox]::Show(('Not enough space on {0}. Need {1:N2} GB more.' -f $drive.Letter, $missing), 'MnemoSync') | Out-Null
        return
    }
    $open = @(Get-Process -Name chrome,msedge,firefox,OUTLOOK -ErrorAction SilentlyContinue)
    if ($open.Count -gt 0) {
        $answer = [System.Windows.Forms.MessageBox]::Show('Outlook or a browser is open. Try to close them before backup?', 'MnemoSync', 'YesNoCancel', 'Warning')
        if ($answer -eq 'Cancel') { return }
        if ($answer -eq 'Yes') { foreach ($process in $open) { [void]$process.CloseMainWindow() } }
    }
    if (-not (Test-MnemoWinget)) {
        $answer = [System.Windows.Forms.MessageBox]::Show('winget was not found. The registry app list will be saved. Open App Installer in Microsoft Store?', 'MnemoSync', 'YesNo', 'Information')
        if ($answer -eq 'Yes') { Open-MnemoWingetStore }
    }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null })
    Show-MnemoProgress -Title 'Creating backup' -State $state
    $wifi = $script:backupChecks.GetItemChecked($script:wifiIndex)
    $done = {
        param($finished)
        if ($finished.Error) {
            $text = $finished.Error
            if ($finished.LogPath) { $text += "`r`n`r`n" + (Read-MnemoLog -Path $finished.LogPath) }
            Show-MnemoText -Title 'Backup failed' -Text $text
            return
        }
        $r = $finished.Result
        $text = ("{0}`r`n{1} items checked`r`n{2} files in ZIP`r`n{3:N2} GB`r`n{4} seconds`r`n{5} errors" -f $r.Result, $r.Items, $r.Files, ($r.Bytes / 1GB), $r.Seconds, $r.Errors)
        if ($r.Partial -eq 1) { $text += "`r`n1 item incomplete" }
        elseif ($r.Partial -gt 1) { $text += ("`r`n{0} items incomplete" -f $r.Partial) }
        if ($r.Reasons.Count -gt 0) { $text += "`r`n`r`nFirst error:`r`n" + $r.Reasons[0]; if ($r.Reasons.Count -gt 1) { $text += "`r`nOther errors are in the log." } }
        Show-MnemoResult -Title 'Backup finished' -Summary $text -Log $r.Log
    }
    Start-MnemoWorker -ModuleName 'Backup' -FunctionName 'Invoke-MnemoBackup' -Parameters @{ Root=$drive.Root; Items=$selected; Wifi=[bool]$wifi; State=$state; ArchivePath=$archivePath } -State $state -OnDone $done
}

function Show-MnemoRestore {
    if ($script:job) { return }
    Show-MnemoRestoreItems
}

function Show-MnemoRestoreItems {
    New-MnemoPage -Title 'Restore'
    $script:progressText = $null
    $script:progressBar = $null
    $script:knownBackups = @()
    $script:selectedBackup = $null
    $script:form.Controls.Add((New-MnemoLabel -Text '1. Choose a backup ZIP or its folder' -X 24 -Y 68 -Width 830 -Bold $true))
    $script:restorePath = New-Object System.Windows.Forms.TextBox
    $script:restorePath.Location = New-Object System.Drawing.Point(24, 100)
    $script:restorePath.Size = New-Object System.Drawing.Size(470, 30)
    $script:form.Controls.Add($script:restorePath)
    $script:restoreFolder = New-MnemoButton -Text 'Browse folder' -X 506 -Y 96 -Width 166
    $script:restoreFolder.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Choose the folder containing the backup ZIP.'
        if ($dialog.ShowDialog($script:form) -eq 'OK') { $script:restorePath.Text = $dialog.SelectedPath }
    })
    $script:form.Controls.Add($script:restoreFolder)
    $script:restoreFile = New-MnemoButton -Text 'Browse ZIP' -X 684 -Y 96 -Width 170
    $script:restoreFile.Add_Click({
        $dialog = New-Object System.Windows.Forms.OpenFileDialog
        $dialog.Title = 'Choose a MnemoSync backup ZIP'
        $dialog.Filter = 'ZIP files (*.zip)|*.zip'
        $dialog.CheckFileExists = $true
        if ($dialog.ShowDialog($script:form) -eq 'OK') { $script:restorePath.Text = $dialog.FileName }
    })
    $script:form.Controls.Add($script:restoreFile)
    $script:restoreSearch = New-MnemoButton -Text 'Find backups' -X 24 -Y 143 -Width 180
    $script:restoreSearch.Add_Click({ Invoke-MnemoUi { Start-MnemoSearchChosenPath } })
    $script:form.Controls.Add($script:restoreSearch)
    $script:restoreStatus = New-MnemoLabel -Text 'Choose a ZIP file or folder, then find backups.' -X 220 -Y 150 -Width 634 -Height 28 -Size 9
    $script:form.Controls.Add($script:restoreStatus)
    $script:restoreBar = New-Object System.Windows.Forms.ProgressBar
    $script:restoreBar.Location = New-Object System.Drawing.Point(24, 184)
    $script:restoreBar.Size = New-Object System.Drawing.Size(830, 8)
    $script:restoreBar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    $script:restoreBar.MarqueeAnimationSpeed = 35
    $script:restoreBar.Visible = $false
    $script:form.Controls.Add($script:restoreBar)
    $script:form.Controls.Add((New-MnemoLabel -Text '2. Select a backup' -X 24 -Y 195 -Width 830 -Bold $true))
    $script:restoreCombo = New-Object System.Windows.Forms.ComboBox
    $script:restoreCombo.DropDownStyle = 'DropDownList'
    $script:restoreCombo.Location = New-Object System.Drawing.Point(24, 225)
    $script:restoreCombo.Size = New-Object System.Drawing.Size(830, 30)
    $script:restoreCombo.Enabled = $false
    $script:restoreCombo.Add_SelectedIndexChanged({ Invoke-MnemoUi { Update-MnemoRestoreSelection } })
    $script:form.Controls.Add($script:restoreCombo)
    $script:form.Controls.Add((New-MnemoLabel -Text 'Apps' -X 24 -Y 275 -Width 370))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Files' -X 454 -Y 275 -Width 370))
    $script:appList = New-Object System.Windows.Forms.CheckedListBox
    $script:appList.CheckOnClick = $true
    $script:appList.Location = New-Object System.Drawing.Point(24, 303)
    $script:appList.Size = New-Object System.Drawing.Size(390, 190)
    $script:form.Controls.Add($script:appList)
    $script:dataList = New-Object System.Windows.Forms.CheckedListBox
    $script:dataList.CheckOnClick = $true
    $script:dataList.Location = New-Object System.Drawing.Point(454, 303)
    $script:dataList.Size = New-Object System.Drawing.Size(400, 190)
    $script:form.Controls.Add($script:dataList)
    $script:wifiCheck = New-Object System.Windows.Forms.CheckBox
    $script:wifiCheck.Text = 'Restore Wi-Fi networks'
    $script:wifiCheck.Location = New-Object System.Drawing.Point(454, 505)
    $script:wifiCheck.Size = New-Object System.Drawing.Size(300, 28)
    $script:wifiCheck.Enabled = $false
    $script:form.Controls.Add($script:wifiCheck)
    $script:restoreStart = New-MnemoButton -Text 'Start restore' -X 654 -Y 550 -Width 200
    $script:restoreStart.Enabled = $false
    $script:restoreStart.Add_Click({ Invoke-MnemoUi { Start-MnemoRestoreFromForm } })
    $script:form.Controls.Add($script:restoreStart)
    $script:restorePath.Add_TextChanged({ Reset-MnemoRestoreSelection })
}

function Reset-MnemoRestoreSelection {
    $script:selectedBackup = $null
    $script:knownBackups = @()
    $script:restoreCombo.Items.Clear()
    $script:restoreCombo.Enabled = $false
    $script:appList.Items.Clear()
    $script:dataList.Items.Clear()
    $script:wifiCheck.Checked = $false
    $script:wifiCheck.Enabled = $false
    $script:restoreStart.Enabled = $false
    $script:restoreStatus.Text = 'Choose Find backups to check this location.'
}

function Start-MnemoSearchChosenPath {
    if ($script:job) { return }
    $path = $script:restorePath.Text.Trim()
    if (-not $path) { $script:restoreStatus.Text = 'Choose a ZIP file or folder first.'; return }
    Reset-MnemoRestoreSelection
    $script:restorePath.Enabled = $false
    $script:restoreFolder.Enabled = $false
    $script:restoreFile.Enabled = $false
    $script:restoreSearch.Enabled = $false
    $script:restoreBar.Visible = $true
    $script:restoreStatus.Text = 'Checking selected location...'
    $script:progressText = $script:restoreStatus
    $script:restoreBack = @($script:form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'Back' })
    foreach ($button in $script:restoreBack) { $button.Enabled = $false }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Checking selected location...'; Error=''; Result=$null })
    $done = {
        param($finished)
        $script:progressText = $null
        $script:restoreBar.Visible = $false
        $script:restorePath.Enabled = $true
        $script:restoreFolder.Enabled = $true
        $script:restoreFile.Enabled = $true
        $script:restoreSearch.Enabled = $true
        foreach ($button in $script:restoreBack) { $button.Enabled = $true }
        if ($finished.Error) { $script:restoreStatus.Text = 'Backup search failed.'; [System.Windows.Forms.MessageBox]::Show(('Backup search failed: ' + $finished.Error), 'MnemoSync') | Out-Null; return }
        $script:knownBackups = @($finished.Result.Backups)
        if ($script:knownBackups.Count -eq 0) { $script:restoreStatus.Text = 'No backups found. Check the selected path.'; return }
        foreach ($backup in $script:knownBackups) {
            $label = '{0} — {1} — {2:N2} GB — {3}' -f $backup.Manifest.pc, $backup.Date.ToString('dd/MM/yyyy HH:mm'), ([long]$backup.Manifest.tamanhoBytes / 1GB), [IO.Path]::GetFileName($backup.Path)
            [void]$script:restoreCombo.Items.Add($label)
        }
        $script:restoreCombo.Enabled = $true
        $script:restoreStatus.Text = if ($script:knownBackups.Count -eq 1) { '1 backup found. Select it below.' } else { ('{0} backups found. Select one below.' -f $script:knownBackups.Count) }
    }
    Start-MnemoWorker -ModuleName 'Drives' -FunctionName 'Invoke-MnemoFindBackupsAtPath' -Parameters @{ Path=$path; State=$state } -State $state -OnDone $done
}

function Update-MnemoRestoreSelection {
    $index = $script:restoreCombo.SelectedIndex
    if ($index -lt 0) { return }
    $backup = $script:knownBackups[$index]
    $script:selectedBackup = $backup
    $script:restoreStart.Enabled = $false
    $script:appList.Items.Clear()
    $script:dataList.Items.Clear()
    $wingetPath = if ($backup.Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) { $backup.Path + '!apps/winget.json' } else { Join-Path $backup.Path 'apps\winget.json' }
    $script:appIds = @(Read-MnemoWingetIds -Path $wingetPath)
    $installed = @()
    if (Test-MnemoWinget) {
        $current = Join-Path $backup.Root 'winget_atual.json'
        $inspectLog = Join-Path $backup.Root 'consulta_programas.txt'
        try { $installed = @(Get-MnemoInstalledWingetIds -Path $current -LogPath $inspectLog) } catch { $installed = @() }
    }
    foreach ($id in $script:appIds) {
        $already = $installed -contains $id
        $status = if ($already) { 'already installed' } else { 'waiting' }
        [void]$script:appList.Items.Add(($id + ' — ' + $status), (-not $already))
    }
    $script:dataItems = @($backup.Manifest.itens)
    foreach ($item in $script:dataItems) {
        $complete = -not ($item.PSObject.Properties['verificado'] -and -not $item.verificado)
        $label = if ($complete) { $item.nome } else { $item.nome + ' (incomplete backup)' }
        [void]$script:dataList.Items.Add($label, $complete)
    }
    if ($backup.Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) {
        $script:wifiCheck.Checked = @((Get-MnemoArchiveEntries -ArchivePath $backup.Path) | Where-Object { $_ -match '^wifi/.+\.xml$' }).Count -gt 0
    } else {
        $script:wifiCheck.Checked = @(Get-ChildItem -LiteralPath (Join-Path $backup.Path 'wifi') -Filter '*.xml' -ErrorAction SilentlyContinue).Count -gt 0
    }
    if (-not (Test-MnemoWinget) -and $script:appIds.Count -gt 0) {
        $answer = [System.Windows.Forms.MessageBox]::Show('winget was not found. Open App Installer in Microsoft Store?', 'MnemoSync', 'YesNo', 'Information')
        if ($answer -eq 'Yes') { Open-MnemoWingetStore }
    }
    $script:wifiCheck.Enabled = $true
    $script:restoreStart.Enabled = $true
}

function Select-MnemoConflictPolicy {
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = 'Files already exist'
    $dialog.Size = New-Object System.Drawing.Size(485, 195)
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $dialog.Controls.Add((New-MnemoLabel -Text 'Some files already exist. What should happen to all of them?' -X 18 -Y 20 -Width 445 -Height 48))
    $x = 18
    foreach ($choice in @(@{ Text='Skip'; Value='Pular' }, @{ Text='Replace'; Value='Substituir' }, @{ Text='Keep both'; Value='Manter os dois' })) {
        $button = New-MnemoButton -Text $choice.Text -X $x -Y 82 -Width 140
        $value = $choice.Value
        $button.Add_Click({ $dialog.Tag = $value; $dialog.Close() }.GetNewClosure())
        $dialog.Controls.Add($button)
        $x += 150
    }
    [void]$dialog.ShowDialog($script:form)
    return [string]$dialog.Tag
}

function Start-MnemoRestoreFromForm {
    if (-not $script:selectedBackup) { return }
    $items = @()
    for ($i=0; $i -lt $script:dataItems.Count; $i++) { if ($script:dataList.GetItemChecked($i)) { $items += $script:dataItems[$i] } }
    $apps = @()
    for ($i=0; $i -lt $script:appIds.Count; $i++) { if ($script:appList.GetItemChecked($i)) { $apps += $script:appIds[$i] } }
    $policy = 'Pular'
    if (Test-MnemoConflicts -BackupPath $script:selectedBackup.Path -Manifest $script:selectedBackup.Manifest -Items $items) {
        $policy = Select-MnemoConflictPolicy
        if (-not $policy) { return }
    }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null; AppStatuses=[hashtable]::Synchronized(@{}) })
    $backup = $script:selectedBackup
    $wifi = [bool]$script:wifiCheck.Checked
    $script:appIds = $apps
    Show-MnemoProgress -Title 'Restoring backup' -State $state
    $done = {
        param($finished)
        if ($finished.Error) { Show-MnemoText -Title 'Restore failed' -Text $finished.Error; return }
        $r = $finished.Result
        $text = ("{0}`r`n{1} apps installed`r`n{2} items restored`r`n{3} seconds`r`n{4} errors" -f $r.Result, $r.Installed, $r.Restored, $r.Seconds, $r.Errors)
        if ($r.Reasons.Count -gt 0) { $text += "`r`n`r`nFirst error:`r`n" + $r.Reasons[0]; if ($r.Reasons.Count -gt 1) { $text += "`r`nOther errors are in the log." } }
        Show-MnemoResult -Title 'Restore finished' -Summary $text -Log $r.Log -Pending $r.PendingPath
    }
    Start-MnemoWorker -ModuleName 'Restore' -FunctionName 'Invoke-MnemoRestore' -Parameters @{ BackupPath=$backup.Path; Manifest=$backup.Manifest; Items=$items; AppIds=$apps; Wifi=$wifi; Policy=$policy; State=$state } -State $state -OnDone $done
}

function Show-MnemoHistory {
    New-MnemoPage -Title 'History'
    $script:historyItems = @()
    foreach ($drive in @(Get-MnemoDrives -IncludeAll)) {
        $root = Join-Path $drive.Root 'MnemoSync'
        if (-not (Test-Path -LiteralPath $root)) { continue }
        try { foreach ($entry in @(Get-MnemoHistory -Root $root)) { $script:historyItems += [pscustomobject]@{ Root=$root; Entry=$entry } } }
        catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'MnemoSync') | Out-Null }
    }
    $script:historyItems = @($script:historyItems | Sort-Object { [datetime]$_.Entry.data } -Descending)
    $list = New-Object System.Windows.Forms.ListBox
    $list.Location = New-Object System.Drawing.Point(24, 75)
    $list.Size = New-Object System.Drawing.Size(830, 170)
    foreach ($item in $script:historyItems) {
        $entry = $item.Entry
        $type = if ($entry.tipo -eq 'restauração') { 'Restore' } elseif ($entry.tipo -eq 'backup') { 'Backup' } else { [string]$entry.tipo }
        $result = switch ([string]$entry.resultado) { 'Concluído' { 'Finished' } 'Concluído com avisos' { 'Finished with warnings' } 'Cancelado' { 'Cancelled' } 'Falhou' { 'Failed' } default { [string]$entry.resultado } }
        $label = '{0}  {1}  {2}  {3}' -f ([datetime]$entry.data).ToString('dd/MM/yyyy HH:mm'), $entry.pc, $type, $result
        [void]$list.Items.Add($label)
    }
    $script:form.Controls.Add($list)
    $box = New-Object System.Windows.Forms.TextBox
    $box.Multiline = $true
    $box.ReadOnly = $true
    $box.ScrollBars = 'Both'
    $box.WordWrap = $false
    $box.Location = New-Object System.Drawing.Point(24, 265)
    $box.Size = New-Object System.Drawing.Size(830, 265)
    $script:form.Controls.Add($box)
    $list.Add_SelectedIndexChanged({
        if ($list.SelectedIndex -lt 0) { return }
        $item = $script:historyItems[$list.SelectedIndex]
        $log = Resolve-MnemoHistoryPath -Root $item.Root -Path $item.Entry.log
        $pending = Resolve-MnemoHistoryPath -Root $item.Root -Path $item.Entry.pendencias
        $box.Text = Read-MnemoLog -Path $log
        if ($pending) { $box.Text += "`r`n`r`nManual steps:`r`n" + (Read-MnemoLog -Path $pending) }
    }.GetNewClosure())
    $copy = New-MnemoButton -Text 'Copy' -X 674 -Y 550 -Width 180
    $copy.Add_Click({ if ($box.Text) { [System.Windows.Forms.Clipboard]::SetText($box.Text) } }.GetNewClosure())
    $script:form.Controls.Add($copy)
}

function Show-MnemoResult {
    param([string]$Title, [string]$Summary, [string]$Log, [string]$Pending = '')
    New-MnemoPage -Title $Title
    $label = New-MnemoLabel -Text $Summary -X 24 -Y 95 -Width 350 -Height 350 -Size 11
    $script:form.Controls.Add($label)
    if ($Pending) {
        $details = Read-MnemoLog -Path $Pending
        $script:form.Controls.Add((New-MnemoLabel -Text ('Manual steps:' + "`r`n" + $details) -X 380 -Y 95 -Width 470 -Height 380))
    }
    $button = New-MnemoButton -Text 'View log' -X 674 -Y 550 -Width 180
    $button.Add_Click({ Show-MnemoDetails -Path $Log -Pending $Pending }.GetNewClosure())
    $script:form.Controls.Add($button)
}

$script:form.Add_FormClosing({
    param($sender,$e)
    if ($script:job) {
        $script:job.State.Cancel = $true
        $e.Cancel = $true
        [System.Windows.Forms.MessageBox]::Show('Wait for the current task to stop before closing.', 'MnemoSync') | Out-Null
    }
})
Show-MnemoHome
[void][System.Windows.Forms.Application]::Run($script:form)
