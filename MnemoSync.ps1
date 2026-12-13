param([switch]$Teste)

$ErrorActionPreference = 'Stop'
$modules = Join-Path $PSScriptRoot 'modules'
foreach ($name in @('Archive','Log','Drives','Manifest','Historico','Apps','Backup','Restore')) {
    Import-Module (Join-Path $modules ($name + '.psm1')) -Force
}

function Invoke-MnemoTest {
    $base = Join-Path $env:TEMP ('MnemoSyncTeste_' + [guid]::NewGuid().ToString('N'))
    $source = Join-Path $base 'exemplo'
    $target = Join-Path $base 'restaurado'
    $drive = Join-Path $base 'hd_local'
    New-Item -ItemType Directory -Path $source, $target, $drive -Force | Out-Null
    'Arquivo de teste do MnemoSync.' | Set-Content -LiteralPath (Join-Path $source 'exemplo.txt') -Encoding UTF8
    $item = New-MnemoItem -Id 'Teste' -Name 'Pasta de exemplo' -Path $source -Relative 'dados\Teste'
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null })
    $archive = Join-Path (Join-Path $drive 'MnemoSync') 'BACKUP_TESTE.zip'
    Invoke-MnemoBackup -Root $drive -Items @($item) -Wifi $false -State $state -SkipApps $true -ArchivePath $archive
    if ($state.Error -or -not $state.Result -or $state.Result.Result -eq 'Cancelado') { throw ('Falha no backup de teste: ' + $state.Error) }
    $backup = $state.Result.Backup
    $manifest = Read-MnemoArchiveManifest -ArchivePath $backup
    $state2 = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null; AppStatuses=[hashtable]::Synchronized(@{}) })
    Invoke-MnemoRestore -BackupPath $backup -Manifest $manifest -Items @($manifest.itens) -AppIds @() -Wifi $false -Policy 'Pular' -State $state2 -DestinationOverrides @{ Test=$target }
    if ($state2.Error -or -not (Test-Path -LiteralPath (Join-Path $target 'exemplo.txt'))) { throw ('Falha na restauração de teste: ' + $state2.Error) }
    $original = Get-Content -LiteralPath (Join-Path $source 'exemplo.txt') -Raw
    $restored = Get-Content -LiteralPath (Join-Path $target 'exemplo.txt') -Raw
    if ($original -ne $restored) { throw 'O arquivo restaurado é diferente do original.' }
    Write-Host ('Teste concluído. Arquivos em: ' + $base)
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
        [System.Windows.Forms.MessageBox]::Show('O MnemoSync precisa de permissão de administrador.', 'MnemoSync') | Out-Null
    }
    exit
}

$script:form = New-Object System.Windows.Forms.Form
$script:form.Text = 'MnemoSync'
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
        $back = New-MnemoButton -Text 'Voltar' -X 24 -Y 550 -Width 110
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
    $copy = New-MnemoButton -Text 'Copiar' -X 674 -Y 550 -Width 180
    $copy.Add_Click({ if ($box.Text) { [System.Windows.Forms.Clipboard]::SetText($box.Text) } }.GetNewClosure())
    $script:form.Controls.Add($copy)
}

function Show-MnemoDetails {
    param([string]$Path, [string]$Pending = '')
    $text = Read-MnemoLog -Path $Path
    if ($Pending) { $text += "`r`n`r`nFalta fazer à mão:`r`n" + (Read-MnemoLog -Path $Pending) }
    Show-MnemoText -Title 'Detalhes' -Text $text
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
Import-Module (Join-Path $ModuleDir ($ModuleName + '.psm1')) -Force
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
        $script:progressText.Text = if ($state.Cancel) { 'Cancelando...' } else { [string]$state.Current }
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
    if (-not $state.Error -and -not $state.Result) { $state.Error = 'O trabalho terminou sem resultado. Verifique o HD e tente novamente.' }
    $job.PowerShell.Dispose()
    $job.Runspace.Dispose()
    & ($job.OnDone) $state
})
$script:timer.Start()

function Show-MnemoProgress {
    param([string]$Title, [hashtable]$State)
    New-MnemoPage -Title $Title
    foreach ($control in @($script:form.Controls)) { if ($control -is [System.Windows.Forms.Button] -and $control.Text -eq 'Voltar') { $script:form.Controls.Remove($control) } }
    $script:progressText = New-MnemoLabel -Text 'Preparando...' -X 24 -Y 110 -Width 820
    $script:form.Controls.Add($script:progressText)
    $script:progressBar = New-Object System.Windows.Forms.ProgressBar
    $script:progressBar.Location = New-Object System.Drawing.Point(24, 155)
    $script:progressBar.Size = New-Object System.Drawing.Size(830, 30)
    $script:form.Controls.Add($script:progressBar)
    if ($Title -eq 'Restauração em andamento') {
        $script:appList = New-Object System.Windows.Forms.ListBox
        $script:appList.Location = New-Object System.Drawing.Point(24, 215)
        $script:appList.Size = New-Object System.Drawing.Size(830, 305)
        foreach ($id in $script:appIds) { [void]$script:appList.Items.Add(($id + ' — aguardando')) }
        $script:form.Controls.Add($script:appList)
    } else { $script:appList = $null }
    $cancel = New-MnemoButton -Text 'Cancelar' -X 674 -Y 550 -Width 180
    $cancel.Add_Click({ $State.Cancel = $true; $cancel.Enabled = $false; $script:progressText.Text = 'Cancelando...' }.GetNewClosure())
    $script:form.Controls.Add($cancel)
}

function Show-MnemoLoading {
    param([string]$Title, [string]$Message, [hashtable]$State)
    New-MnemoPage -Title $Title
    foreach ($control in @($script:form.Controls)) {
        if ($control -is [System.Windows.Forms.Button] -and $control.Text -eq 'Voltar') { $script:form.Controls.Remove($control) }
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
    $cancel = New-MnemoButton -Text 'Cancelar' -X 674 -Y 550 -Width 180
    $cancel.Add_Click({ $State.Cancel = $true; $cancel.Enabled = $false; $script:progressText.Text = 'Cancelando busca...' }.GetNewClosure())
    $script:form.Controls.Add($cancel)
}

function Show-MnemoHome {
    $script:progressText = $null
    $script:progressBar = $null
    $script:appList = $null
    New-MnemoPage -Title 'MnemoSync'
    $script:form.Controls.Add((New-MnemoLabel -Text 'A memória do seu PC' -X 26 -Y 78 -Width 800 -Size 11))
    $backup = New-MnemoButton -Text 'Fazer backup' -X 205 -Y 170 -Width 490
    $restore = New-MnemoButton -Text 'Restaurar' -X 205 -Y 255 -Width 490
    $history = New-MnemoButton -Text 'Histórico' -X 205 -Y 340 -Width 490
    $backup.Add_Click({ Invoke-MnemoUi { Show-MnemoBackup } })
    $restore.Add_Click({ Invoke-MnemoUi { Show-MnemoRestore } })
    $history.Add_Click({ Invoke-MnemoUi { Show-MnemoHistory } })
    $script:form.Controls.AddRange(@($backup,$restore,$history))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Escolha o que salvar e onde guardar o arquivo.' -X 205 -Y 211 -Width 490 -Size 9))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Recupere arquivos e programas de um backup.' -X 205 -Y 296 -Width 490 -Size 9))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Veja o que foi feito e abra os registros.' -X 205 -Y 381 -Width 490 -Size 9))
    $script:homeButtons = @($backup, $restore, $history)
    foreach ($button in $script:homeButtons) { $button.Enabled = $false }
    $script:homeStatus = New-MnemoLabel -Text 'Procurando backups...' -X 24 -Y 470 -Width 830
    $script:form.Controls.Add($script:homeStatus)
    $script:homeBar = New-Object System.Windows.Forms.ProgressBar
    $script:homeBar.Location = New-Object System.Drawing.Point(24, 505)
    $script:homeBar.Size = New-Object System.Drawing.Size(830, 12)
    $script:homeBar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    $script:homeBar.MarqueeAnimationSpeed = 35
    $script:form.Controls.Add($script:homeBar)
    $script:form.Controls.Add((New-MnemoLabel -Text 'Versão 1.0.3' -X 24 -Y 562 -Width 300))
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Procurando backups...'; Error=''; Result=$null })
    $done = {
        param($finished)
        $script:homeBar.Visible = $false
        foreach ($button in $script:homeButtons) { $button.Enabled = $true }
        if ($finished.Error) { $script:homeStatus.Text = 'Não foi possível procurar backups.'; return }
        $script:knownBackups = @($finished.Result.Backups)
        if ($script:knownBackups.Count -eq 0) { $script:homeStatus.Text = 'Nenhum backup encontrado.'; return }
        $latest = $script:knownBackups[0]
        $drive = [IO.Path]::GetPathRoot($latest.Path).TrimEnd('\')
        $date = $latest.Date.ToString('dd/MM/yyyy')
        $script:homeStatus.Text = 'Backup encontrado em {0} ({1}, {2})' -f $drive, $latest.Manifest.pc, $date
    }
    Start-MnemoWorker -ModuleName 'Drives' -FunctionName 'Invoke-MnemoFindBackups' -Parameters @{ State=$state } -State $state -OnDone $done
}

function Update-MnemoBackupTotal {
    param([int]$ChangingIndex = -1, [bool]$NewChecked = $false)
    $sum = [long]0
    for ($i=0; $i -lt $script:backupItems.Count; $i++) {
        $checked = $script:backupChecks.GetItemChecked($i)
        if ($i -eq $ChangingIndex) { $checked = $NewChecked }
        if ($checked) { $sum += [long]$script:backupItems[$i].tamanhoBytes }
    }
    $script:backupTotal.Text = ('Dados escolhidos: {0:N2} GB. Espaço necessário no HD: até {1:N2} GB.' -f ($sum / 1GB), ($sum * 2.1 / 1GB))
}

function Format-MnemoSize {
    param([long]$Bytes)
    if ($Bytes -lt 1MB) { return ('{0:N0} KB' -f [math]::Ceiling($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N2} GB' -f ($Bytes / 1GB))
}

function Show-MnemoBackup {
    if ($script:job) { return }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Procurando pastas e calculando tamanhos...'; Error=''; Result=$null })
    Show-MnemoLoading -Title 'Fazer backup' -Message 'Procurando pastas e calculando tamanhos...' -State $state
    $done = {
        param($finished)
        if ($finished.Cancel) { Show-MnemoHome; return }
        if ($finished.Error) { Show-MnemoText -Title 'Não foi possível listar as pastas' -Text $finished.Error; return }
        $script:backupItems = @($finished.Result.Items)
        $script:backupDrives = @(Get-MnemoDrives)
        Show-MnemoBackupItems
    }
    Start-MnemoWorker -ModuleName 'Backup' -FunctionName 'Invoke-MnemoDiscoverItems' -Parameters @{ State=$state } -State $state -OnDone $done
}

function Show-MnemoBackupItems {
    New-MnemoPage -Title 'Fazer backup'
    $script:progressText = $null
    $script:form.Controls.Add((New-MnemoLabel -Text '1. Onde salvar' -X 24 -Y 72 -Width 800 -Bold $true))
    $path = New-Object System.Windows.Forms.TextBox
    $path.Location = New-Object System.Drawing.Point(24, 105)
    $path.Size = New-Object System.Drawing.Size(650, 30)
    $path.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $script:backupPath = $path
    $script:form.Controls.Add($path)
    $browse = New-MnemoButton -Text 'Escolher...' -X 686 -Y 101 -Width 168
    $browse.Add_Click({
        $dialog = New-Object System.Windows.Forms.SaveFileDialog
        $dialog.Title = 'Escolha o arquivo do backup'
        $dialog.Filter = 'Backup do MnemoSync (*.zip)|*.zip'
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
    $script:form.Controls.Add((New-MnemoLabel -Text 'Escolha a pasta e o nome do arquivo .zip em outra unidade além de C:.' -X 24 -Y 142 -Width 830 -Size 9))
    $script:form.Controls.Add((New-MnemoLabel -Text ('2. O que salvar ({0} itens; role a lista para ver todos)' -f ($script:backupItems.Count + 2)) -X 24 -Y 171 -Width 830 -Bold $true))
    $checks = New-Object System.Windows.Forms.CheckedListBox
    $checks.CheckOnClick = $true
    $checks.Location = New-Object System.Drawing.Point(24, 204)
    $checks.Size = New-Object System.Drawing.Size(830, 230)
    $checks.BackColor = [System.Drawing.Color]::White
    foreach ($item in $script:backupItems) { [void]$checks.Items.Add(('{0} ({1})' -f $item.nome, (Format-MnemoSize -Bytes $item.tamanhoBytes)), $true) }
    $script:wifiIndex = $checks.Items.Add('Redes Wi-Fi salvas', $true)
    $script:appsIndex = $checks.Items.Add('Lista de programas', $true)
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
    $add = New-MnemoButton -Text 'Adicionar pasta' -X 24 -Y 485 -Width 180
    $add.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($dialog.ShowDialog() -ne 'OK') { return }
        $path = $dialog.SelectedPath
        if ($script:backupDrives | Where-Object { $path.StartsWith((Join-Path $_.Root 'MnemoSync'), [StringComparison]::OrdinalIgnoreCase) }) {
            [System.Windows.Forms.MessageBox]::Show('Essa pasta fica dentro de um backup do MnemoSync.', 'MnemoSync') | Out-Null
            return
        }
        Invoke-MnemoUi { Start-MnemoAddFolder -Path $path }
    })
    $script:backupAdd = $add
    $script:form.Controls.Add($add)
    $script:driveStatus = New-MnemoLabel -Text 'Escolha o arquivo .zip.' -X 220 -Y 485 -Width 440 -Height 28 -Size 9
    $script:form.Controls.Add($script:driveStatus)
    $script:driveBar = New-Object System.Windows.Forms.ProgressBar
    $script:driveBar.Location = New-Object System.Drawing.Point(220, 517)
    $script:driveBar.Size = New-Object System.Drawing.Size(440, 12)
    $script:driveBar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    $script:driveBar.MarqueeAnimationSpeed = 35
    $script:driveBar.Visible = $false
    $script:form.Controls.Add($script:driveBar)
    $start = New-MnemoButton -Text 'Começar backup' -X 674 -Y 550 -Width 180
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
        $script:driveStatus.Text = 'Verificando unidade...'
        $script:driveBar.Visible = $true
        $script:driveCheckTimer.Stop()
        $script:driveCheckTimer.Start()
    })
    if ($script:backupDrives.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show('Nenhuma unidade além de C: foi encontrada.', 'MnemoSync') | Out-Null }
}

function Start-MnemoCheckDrive {
    if ($script:job) { return }
    $script:backupPath.Enabled = $false
    $script:backupBrowse.Enabled = $false
    $script:backupAdd.Enabled = $false
    $script:backupBack = @($script:form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'Voltar' })
    foreach ($button in $script:backupBack) { $button.Enabled = $false }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Verificando unidade...'; Error=''; Result=$null })
    $done = {
        param($finished)
        $script:backupPath.Enabled = $true
        $script:backupBrowse.Enabled = $true
        $script:backupAdd.Enabled = $true
        foreach ($button in $script:backupBack) { $button.Enabled = $true }
        $script:driveBar.Visible = $false
        if ($finished.Error) { $script:driveStatus.Text = 'Não foi possível verificar a unidade.'; return }
        $script:backupDrives = @($finished.Result.Drives)
        $root = $finished.Result.Root
        $drive = $finished.Result.Drive
        if (-not $root) { $script:driveStatus.Text = 'Escolha o caminho completo do arquivo .zip.'; return }
        if (-not $drive) { $script:driveStatus.Text = ('{0} não está disponível para backup.' -f $root.TrimEnd('\')); return }
        if ([IO.Path]::GetExtension($script:backupPath.Text) -ne '.zip') {
            $script:driveStatus.Text = 'O arquivo precisa terminar em .zip.'
            return
        }
        if (-not (Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($script:backupPath.Text)) -PathType Container)) {
            $script:driveStatus.Text = 'A pasta escolhida não foi encontrada.'
            return
        }
        $script:driveStatus.Text = ('{0} selecionado. {1} livres.' -f $drive.Letter, (Format-MnemoSize -Bytes $drive.FreeBytes))
        $script:backupStart.Enabled = $true
    }
    Start-MnemoWorker -ModuleName 'Drives' -FunctionName 'Invoke-MnemoCheckDrive' -Parameters @{ Path=$script:backupPath.Text; State=$state } -State $state -OnDone $done
}

function Start-MnemoAddFolder {
    param([string]$Path)
    if ($script:job) { return }
    $script:statusBeforeFolder = $script:driveStatus.Text
    $script:startBeforeFolder = $script:backupStart.Enabled
    $script:driveStatus.Text = 'Calculando tamanho da pasta...'
    $script:driveBar.Visible = $true
    $script:backupPath.Enabled = $false
    $script:backupBrowse.Enabled = $false
    $script:backupAdd.Enabled = $false
    $script:backupStart.Enabled = $false
    $script:backupChecks.Enabled = $false
    $script:backupBack = @($script:form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'Voltar' })
    foreach ($button in $script:backupBack) { $button.Enabled = $false }
    $id = 'Custom:' + [guid]::NewGuid().ToString('N')
    $name = [IO.Path]::GetFileName($Path.TrimEnd('\'))
    $relative = 'dados\Adicionais\' + $id.Replace(':','_')
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Calculando tamanho da pasta...'; Error=''; Result=$null })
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
        if ($finished.Error) { [System.Windows.Forms.MessageBox]::Show(('Não foi possível calcular a pasta: ' + $finished.Error), 'MnemoSync') | Out-Null; return }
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
    catch { [System.Windows.Forms.MessageBox]::Show('Escolha o caminho do arquivo .zip.', 'MnemoSync') | Out-Null; return }
    if (-not ([IO.Path]::GetExtension($archivePath)).Equals('.zip', [StringComparison]::OrdinalIgnoreCase)) { [System.Windows.Forms.MessageBox]::Show('O arquivo precisa terminar em .zip.', 'MnemoSync') | Out-Null; return }
    $script:backupDrives = @(Get-MnemoDrives)
    $selectedRoot = [IO.Path]::GetPathRoot($archivePath)
    $drive = $script:backupDrives | Where-Object { $selectedRoot -eq $_.Root } | Select-Object -First 1
    if (-not $drive) { [System.Windows.Forms.MessageBox]::Show(('A unidade {0} não está disponível para backup. Escolha outra unidade além de C:.' -f $selectedRoot), 'MnemoSync') | Out-Null; return }
    $archiveFolder = [IO.Path]::GetDirectoryName($archivePath)
    if (-not (Test-Path -LiteralPath $archiveFolder -PathType Container)) {
        [System.Windows.Forms.MessageBox]::Show('A pasta escolhida não foi encontrada.', 'MnemoSync') | Out-Null
        return
    }
    if (Test-Path -LiteralPath $archivePath) { [System.Windows.Forms.MessageBox]::Show('Já existe um backup com esse nome. Escolha outro arquivo.', 'MnemoSync') | Out-Null; return }
    $selected = @()
    for ($i=0; $i -lt $script:backupItems.Count; $i++) { if ($script:backupChecks.GetItemChecked($i)) { $selected += $script:backupItems[$i] } }
    $base = Join-Path $drive.Root 'MnemoSync'
    foreach ($item in $selected) {
        if ($base.StartsWith(($item.origem.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
            [System.Windows.Forms.MessageBox]::Show('Uma pasta escolhida contém a pasta de backup do HD. Retire essa pasta da lista.', 'MnemoSync') | Out-Null
            return
        }
        if ($archiveFolder.Equals($item.origem.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or $archiveFolder.StartsWith(($item.origem.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
            [System.Windows.Forms.MessageBox]::Show(('A pasta do arquivo .zip fica dentro de ' + $item.nome + '. Escolha outra pasta.'), 'MnemoSync') | Out-Null
            return
        }
    }
    $bytes = [long]0
    foreach ($item in $selected) { $bytes += [long]$item.tamanhoBytes }
    $required = [long][math]::Ceiling($bytes * 2.1)
    if ($drive.FreeBytes -lt $required) {
        $missing = ($required - $drive.FreeBytes) / 1GB
        [System.Windows.Forms.MessageBox]::Show(('Espaço insuficiente em {0}. Faltam {1:N2} GB.' -f $drive.Letter, $missing), 'MnemoSync') | Out-Null
        return
    }
    $open = @(Get-Process -Name chrome,msedge,firefox,OUTLOOK -ErrorAction SilentlyContinue)
    if ($open.Count -gt 0) {
        $answer = [System.Windows.Forms.MessageBox]::Show('Outlook ou navegadores estão abertos. Quer tentar fechá-los antes do backup?', 'MnemoSync', 'YesNoCancel', 'Warning')
        if ($answer -eq 'Cancel') { return }
        if ($answer -eq 'Yes') { foreach ($process in $open) { [void]$process.CloseMainWindow() } }
    }
    if (-not (Test-MnemoWinget)) {
        $answer = [System.Windows.Forms.MessageBox]::Show('O winget não foi encontrado. A lista do registro será salva. Quer abrir o Instalador de Aplicativo na Microsoft Store?', 'MnemoSync', 'YesNo', 'Information')
        if ($answer -eq 'Yes') { Open-MnemoWingetStore }
    }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null })
    Show-MnemoProgress -Title 'Backup em andamento' -State $state
    $wifi = $script:backupChecks.GetItemChecked($script:wifiIndex)
    $done = {
        param($finished)
        if ($finished.Error) { Show-MnemoText -Title 'Backup não concluído' -Text $finished.Error; return }
        $r = $finished.Result
        $text = ("{0}`r`n{1} itens salvos`r`n{2} arquivos`r`n{3:N2} GB`r`n{4} segundo(s)`r`n{5} erro(s)" -f $r.Result, $r.Items, $r.Files, ($r.Bytes / 1GB), $r.Seconds, $r.Errors)
        Show-MnemoResult -Title 'Backup concluído' -Summary $text -Log $r.Log
    }
    Start-MnemoWorker -ModuleName 'Backup' -FunctionName 'Invoke-MnemoBackup' -Parameters @{ Root=$drive.Root; Items=$selected; Wifi=[bool]$wifi; State=$state; ArchivePath=$archivePath } -State $state -OnDone $done
}

function Show-MnemoRestore {
    if ($script:job) { return }
    $state = [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Current='Procurando backups...'; Error=''; Result=$null })
    Show-MnemoLoading -Title 'Restaurar' -Message 'Procurando backups...' -State $state
    $done = {
        param($finished)
        if ($finished.Cancel) { Show-MnemoHome; return }
        if ($finished.Error) { Show-MnemoText -Title 'Não foi possível procurar backups' -Text $finished.Error; return }
        $script:knownBackups = @($finished.Result.Backups)
        Show-MnemoRestoreItems
    }
    Start-MnemoWorker -ModuleName 'Drives' -FunctionName 'Invoke-MnemoFindBackups' -Parameters @{ State=$state } -State $state -OnDone $done
}

function Show-MnemoRestoreItems {
    New-MnemoPage -Title 'Restaurar'
    $script:progressText = $null
    $script:form.Controls.Add((New-MnemoLabel -Text 'Backup encontrado' -X 24 -Y 66))
    $script:restoreCombo = New-Object System.Windows.Forms.ComboBox
    $script:restoreCombo.DropDownStyle = 'DropDownList'
    $script:restoreCombo.Location = New-Object System.Drawing.Point(24, 94)
    $script:restoreCombo.Size = New-Object System.Drawing.Size(830, 30)
    foreach ($backup in $script:knownBackups) {
        $label = '{0} — {1} — {2:N2} GB' -f $backup.Manifest.pc, $backup.Date.ToString('dd/MM/yyyy HH:mm'), ([long]$backup.Manifest.tamanhoBytes / 1GB)
        [void]$script:restoreCombo.Items.Add($label)
    }
    $script:restoreCombo.Add_SelectedIndexChanged({ Update-MnemoRestoreSelection })
    $script:form.Controls.Add($script:restoreCombo)
    $script:form.Controls.Add((New-MnemoLabel -Text 'Programas' -X 24 -Y 145 -Width 370))
    $script:form.Controls.Add((New-MnemoLabel -Text 'Dados' -X 454 -Y 145 -Width 370))
    $script:appList = New-Object System.Windows.Forms.CheckedListBox
    $script:appList.CheckOnClick = $true
    $script:appList.Location = New-Object System.Drawing.Point(24, 177)
    $script:appList.Size = New-Object System.Drawing.Size(390, 290)
    $script:form.Controls.Add($script:appList)
    $script:dataList = New-Object System.Windows.Forms.CheckedListBox
    $script:dataList.CheckOnClick = $true
    $script:dataList.Location = New-Object System.Drawing.Point(454, 177)
    $script:dataList.Size = New-Object System.Drawing.Size(400, 290)
    $script:form.Controls.Add($script:dataList)
    $script:wifiCheck = New-Object System.Windows.Forms.CheckBox
    $script:wifiCheck.Text = 'Restaurar redes Wi-Fi'
    $script:wifiCheck.Location = New-Object System.Drawing.Point(454, 483)
    $script:wifiCheck.Size = New-Object System.Drawing.Size(300, 28)
    $script:form.Controls.Add($script:wifiCheck)
    $start = New-MnemoButton -Text 'Começar restauração' -X 654 -Y 550 -Width 200
    $start.Add_Click({ Invoke-MnemoUi { Start-MnemoRestoreFromForm } })
    $script:form.Controls.Add($start)
    if ($script:knownBackups.Count -gt 0) { $script:restoreCombo.SelectedIndex = 0 }
    else { [System.Windows.Forms.MessageBox]::Show('Nenhum backup do MnemoSync foi encontrado.', 'MnemoSync') | Out-Null }
}

function Update-MnemoRestoreSelection {
    $index = $script:restoreCombo.SelectedIndex
    if ($index -lt 0) { return }
    $backup = $script:knownBackups[$index]
    $script:selectedBackup = $backup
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
        $status = if ($already) { 'já instalado' } else { 'aguardando' }
        [void]$script:appList.Items.Add(($id + ' — ' + $status), (-not $already))
    }
    $script:dataItems = @($backup.Manifest.itens)
    foreach ($item in $script:dataItems) { [void]$script:dataList.Items.Add($item.nome, $true) }
    if ($backup.Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) {
        $script:wifiCheck.Checked = @((Get-MnemoArchiveEntries -ArchivePath $backup.Path) | Where-Object { $_ -match '^wifi/.+\.xml$' }).Count -gt 0
    } else {
        $script:wifiCheck.Checked = @(Get-ChildItem -LiteralPath (Join-Path $backup.Path 'wifi') -Filter '*.xml' -ErrorAction SilentlyContinue).Count -gt 0
    }
    if (-not (Test-MnemoWinget) -and $script:appIds.Count -gt 0) {
        $answer = [System.Windows.Forms.MessageBox]::Show('O winget não foi encontrado. Quer abrir o Instalador de Aplicativo na Microsoft Store?', 'MnemoSync', 'YesNo', 'Information')
        if ($answer -eq 'Yes') { Open-MnemoWingetStore }
    }
}

function Select-MnemoConflictPolicy {
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = 'Arquivos repetidos'
    $dialog.Size = New-Object System.Drawing.Size(485, 195)
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $dialog.Controls.Add((New-MnemoLabel -Text 'Há arquivos com o mesmo nome no destino. O que fazer com todos eles?' -X 18 -Y 20 -Width 445 -Height 48))
    $x = 18
    foreach ($choice in @('Pular','Substituir','Manter os dois')) {
        $button = New-MnemoButton -Text $choice -X $x -Y 82 -Width 140
        $value = $choice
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
    Show-MnemoProgress -Title 'Restauração em andamento' -State $state
    $done = {
        param($finished)
        if ($finished.Error) { Show-MnemoText -Title 'Restauração não concluída' -Text $finished.Error; return }
        $r = $finished.Result
        $text = ("{0}`r`n{1} programa(s) instalado(s)`r`n{2} item(ns) restaurado(s)`r`n{3} segundo(s)`r`n{4} erro(s)" -f $r.Result, $r.Installed, $r.Restored, $r.Seconds, $r.Errors)
        Show-MnemoResult -Title 'Restauração concluída' -Summary $text -Log $r.Log -Pending $r.PendingPath
    }
    Start-MnemoWorker -ModuleName 'Restore' -FunctionName 'Invoke-MnemoRestore' -Parameters @{ BackupPath=$backup.Path; Manifest=$backup.Manifest; Items=$items; AppIds=$apps; Wifi=$wifi; Policy=$policy; State=$state } -State $state -OnDone $done
}

function Show-MnemoHistory {
    New-MnemoPage -Title 'Histórico'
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
        $label = '{0}  {1}  {2}  {3}' -f ([datetime]$entry.data).ToString('dd/MM/yyyy HH:mm'), $entry.pc, $entry.tipo, $entry.resultado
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
        if ($pending) { $box.Text += "`r`n`r`nFalta fazer à mão:`r`n" + (Read-MnemoLog -Path $pending) }
    }.GetNewClosure())
    $copy = New-MnemoButton -Text 'Copiar' -X 674 -Y 550 -Width 180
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
        $script:form.Controls.Add((New-MnemoLabel -Text ('Falta fazer à mão:' + "`r`n" + $details) -X 380 -Y 95 -Width 470 -Height 380))
    }
    $button = New-MnemoButton -Text 'Ver detalhes' -X 674 -Y 550 -Width 180
    $button.Add_Click({ Show-MnemoDetails -Path $Log -Pending $Pending }.GetNewClosure())
    $script:form.Controls.Add($button)
}

$script:form.Add_FormClosing({
    param($sender,$e)
    if ($script:job) {
        $script:job.State.Cancel = $true
        $e.Cancel = $true
        [System.Windows.Forms.MessageBox]::Show('Aguarde o trabalho atual parar antes de fechar.', 'MnemoSync') | Out-Null
    }
})
Show-MnemoHome
[void][System.Windows.Forms.Application]::Run($script:form)
