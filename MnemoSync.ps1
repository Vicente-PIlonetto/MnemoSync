param([switch]$Teste)

$ErrorActionPreference = 'Stop'
$modules = Join-Path $PSScriptRoot 'modules'
foreach ($name in @('Log','Drives','Manifest','Historico','Apps','Backup','Restore')) {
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
    Invoke-MnemoBackup -Root $drive -Items @($item) -Wifi $false -State $state -SkipApps $true
    if ($state.Error -or -not $state.Result -or $state.Result.Result -eq 'Cancelado') { throw ('Falha no backup de teste: ' + $state.Error) }
    $backup = $state.Result.Backup
    $manifest = Read-MnemoManifest -BackupPath $backup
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
$script:form.BackColor = [System.Drawing.Color]::White
$script:job = $null
$script:knownBackups = @()

function New-MnemoLabel {
    param([string]$Text, [int]$X, [int]$Y, [int]$Width = 800, [int]$Height = 28, [int]$Size = 10)
    $control = New-Object System.Windows.Forms.Label
    $control.Text = $Text
    $control.Location = New-Object System.Drawing.Point($X, $Y)
    $control.Size = New-Object System.Drawing.Size($Width, $Height)
    $control.Font = New-Object System.Drawing.Font('Segoe UI', $Size)
    return $control
}

function New-MnemoButton {
    param([string]$Text, [int]$X, [int]$Y, [int]$Width = 180)
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.Location = New-Object System.Drawing.Point($X, $Y)
    $button.Size = New-Object System.Drawing.Size($Width, 38)
    $button.FlatStyle = 'System'
    return $button
}

function New-MnemoPage {
    param([string]$Title)
    $script:form.Controls.Clear()
    $script:form.Controls.Add((New-MnemoLabel -Text $Title -X 24 -Y 18 -Width 830 -Height 43 -Size 18))
    if ($Title -ne 'MnemoSync') {
        $back = New-MnemoButton -Text 'Voltar' -X 24 -Y 550 -Width 110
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
    if ($Pending -and (Test-Path -LiteralPath $Pending)) { $text += "`r`n`r`nFalta fazer à mão:`r`n" + (Get-Content -LiteralPath $Pending -Raw -Encoding UTF8) }
    Show-MnemoText -Title 'Detalhes' -Text $text
}

function Start-MnemoWorker {
    param([string]$ModuleName, [string]$FunctionName, [object[]]$Arguments, [hashtable]$State, [scriptblock]$OnDone)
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
    [void]$ps.AddScript($code).AddArgument($modules).AddArgument($ModuleName).AddArgument($FunctionName).AddArgument($Arguments)
    $handle = $ps.BeginInvoke()
    $script:job = [pscustomobject]@{ PowerShell=$ps; Runspace=$runspace; Handle=$handle; State=$State; OnDone=$OnDone }
}

$script:timer = New-Object System.Windows.Forms.Timer
$script:timer.Interval = 250
$script:timer.Add_Tick({
    if (-not $script:job) { return }
    $state = $script:job.State
    if ($script:progressText) { $script:progressText.Text = [string]$state.Current }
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
    $job.PowerShell.Dispose()
    $job.Runspace.Dispose()
    & $job.OnDone $state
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

function Show-MnemoHome {
    $script:progressText = $null
    $script:progressBar = $null
    $script:appList = $null
    New-MnemoPage -Title 'MnemoSync'
    $script:form.Controls.Add((New-MnemoLabel -Text 'A memória do seu PC' -X 26 -Y 64 -Width 800 -Size 11))
    $backup = New-MnemoButton -Text 'Fazer backup' -X 280 -Y 190 -Width 320
    $restore = New-MnemoButton -Text 'Restaurar' -X 280 -Y 255 -Width 320
    $history = New-MnemoButton -Text 'Histórico' -X 280 -Y 320 -Width 320
    $backup.Add_Click({ Show-MnemoBackup })
    $restore.Add_Click({ Show-MnemoRestore })
    $history.Add_Click({ Show-MnemoHistory })
    $script:form.Controls.AddRange(@($backup,$restore,$history))
    $script:knownBackups = @(Find-MnemoBackups -Roots @((Get-MnemoDrives -IncludeAll | ForEach-Object { $_.Root })))
    if ($script:knownBackups.Count -gt 0) {
        $latest = $script:knownBackups[0]
        $drive = [IO.Path]::GetPathRoot($latest.Path).TrimEnd('\')
        $date = $latest.Date.ToString('dd/MM/yyyy')
        $script:form.Controls.Add((New-MnemoLabel -Text ('Backup encontrado em {0} ({1}, {2})' -f $drive, $latest.Manifest.pc, $date) -X 24 -Y 470 -Width 830))
    }
    $script:form.Controls.Add((New-MnemoLabel -Text 'Versão 1.0' -X 24 -Y 562 -Width 300))
}

function Update-MnemoBackupTotal {
    param([int]$ChangingIndex = -1, [bool]$NewChecked = $false)
    $sum = [long]0
    for ($i=0; $i -lt $script:backupItems.Count; $i++) {
        $checked = $script:backupChecks.GetItemChecked($i)
        if ($i -eq $ChangingIndex) { $checked = $NewChecked }
        if ($checked) { $sum += [long]$script:backupItems[$i].tamanhoBytes }
    }
    $script:backupTotal.Text = ('Total estimado: {0:N2} GB (mais 10% de margem no HD)' -f ($sum / 1GB))
}

function Show-MnemoBackup {
    New-MnemoPage -Title 'Fazer backup'
    $script:backupDrives = @(Get-MnemoDrives)
    $script:backupItems = @(Get-MnemoDefaultItems)
    $script:form.Controls.Add((New-MnemoLabel -Text 'HD de destino' -X 24 -Y 70))
    $drive = New-Object System.Windows.Forms.ComboBox
    $drive.DropDownStyle = 'DropDownList'
    $drive.Location = New-Object System.Drawing.Point(24, 100)
    $drive.Size = New-Object System.Drawing.Size(830, 30)
    foreach ($d in $script:backupDrives) { [void]$drive.Items.Add($d.Display) }
    if ($drive.Items.Count -eq 1) { $drive.SelectedIndex = 0 }
    $script:backupDrive = $drive
    $script:form.Controls.Add($drive)
    $script:form.Controls.Add((New-MnemoLabel -Text 'O que salvar' -X 24 -Y 148))
    $checks = New-Object System.Windows.Forms.CheckedListBox
    $checks.CheckOnClick = $true
    $checks.Location = New-Object System.Drawing.Point(24, 180)
    $checks.Size = New-Object System.Drawing.Size(830, 255)
    foreach ($item in $script:backupItems) { [void]$checks.Items.Add(('{0} ({1:N2} GB)' -f $item.nome, ($item.tamanhoBytes / 1GB)), $true) }
    $script:wifiIndex = $checks.Items.Add('Redes Wi-Fi salvas', $true)
    $script:appsIndex = $checks.Items.Add('Lista de programas', $true)
    $script:backupChecks = $checks
    $checks.Add_ItemCheck({
        param($sender,$e)
        if ($e.Index -eq $script:appsIndex) { $e.NewValue = [System.Windows.Forms.CheckState]::Checked; return }
        Update-MnemoBackupTotal -ChangingIndex $e.Index -NewChecked ($e.NewValue -eq [System.Windows.Forms.CheckState]::Checked)
    })
    $script:form.Controls.Add($checks)
    $script:backupTotal = New-MnemoLabel -Text '' -X 24 -Y 452 -Width 650
    $script:form.Controls.Add($script:backupTotal)
    Update-MnemoBackupTotal
    $add = New-MnemoButton -Text 'Adicionar pasta' -X 24 -Y 490 -Width 180
    $add.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($dialog.ShowDialog() -ne 'OK') { return }
        $path = $dialog.SelectedPath
        if ($script:backupDrives | Where-Object { $path.StartsWith((Join-Path $_.Root 'MnemoSync'), [StringComparison]::OrdinalIgnoreCase) }) {
            [System.Windows.Forms.MessageBox]::Show('Essa pasta fica dentro de um backup do MnemoSync.', 'MnemoSync') | Out-Null
            return
        }
        $id = 'Custom:' + [guid]::NewGuid().ToString('N')
        $relative = 'dados\Adicionais\' + $id.Replace(':','_')
        $item = New-MnemoItem -Id $id -Name ([IO.Path]::GetFileName($path.TrimEnd('\'))) -Path $path -Relative $relative
        $script:backupItems += $item
        $script:backupChecks.Items.Insert($script:wifiIndex, ('{0} ({1:N2} GB)' -f $item.nome, ($item.tamanhoBytes / 1GB)))
        $script:backupChecks.SetItemChecked($script:wifiIndex, $true)
        $script:wifiIndex++
        $script:appsIndex++
        Update-MnemoBackupTotal
    })
    $script:form.Controls.Add($add)
    $start = New-MnemoButton -Text 'Começar backup' -X 674 -Y 550 -Width 180
    $start.Add_Click({ Start-MnemoBackupFromForm })
    $script:form.Controls.Add($start)
    if ($script:backupDrives.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show('Nenhum HD externo foi encontrado.', 'MnemoSync') | Out-Null }
}

function Start-MnemoBackupFromForm {
    if ($script:backupDrive.SelectedIndex -lt 0) { [System.Windows.Forms.MessageBox]::Show('Escolha o HD de destino.', 'MnemoSync') | Out-Null; return }
    $drive = $script:backupDrives[$script:backupDrive.SelectedIndex]
    $selected = @()
    for ($i=0; $i -lt $script:backupItems.Count; $i++) { if ($script:backupChecks.GetItemChecked($i)) { $selected += $script:backupItems[$i] } }
    $base = Join-Path $drive.Root 'MnemoSync'
    foreach ($item in $selected) {
        if ($base.StartsWith(($item.origem.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
            [System.Windows.Forms.MessageBox]::Show('Uma pasta escolhida contém a pasta de backup do HD. Retire essa pasta da lista.', 'MnemoSync') | Out-Null
            return
        }
    }
    $bytes = [long]0
    foreach ($item in $selected) { $bytes += [long]$item.tamanhoBytes }
    $required = [long][math]::Ceiling($bytes * 1.1)
    if ($drive.FreeBytes -lt $required) {
        $missing = ($required - $drive.FreeBytes) / 1GB
        [System.Windows.Forms.MessageBox]::Show(('Espaço insuficiente no HD. Faltam {0:N2} GB.' -f $missing), 'MnemoSync') | Out-Null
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
    Start-MnemoWorker -ModuleName 'Backup' -FunctionName 'Invoke-MnemoBackup' -Arguments @($drive.Root, $selected, [bool]$wifi, $state) -State $state -OnDone $done
}

function Show-MnemoRestore {
    New-MnemoPage -Title 'Restaurar'
    $script:knownBackups = @(Find-MnemoBackups -Roots @((Get-MnemoDrives -IncludeAll | ForEach-Object { $_.Root })))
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
    $start.Add_Click({ Start-MnemoRestoreFromForm })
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
    $script:appIds = @(Read-MnemoWingetIds -Path (Join-Path $backup.Path 'apps\winget.json'))
    $installed = @()
    if (Test-MnemoWinget) {
        $current = Join-Path $backup.Path 'apps\winget_atual.json'
        $inspectLog = Join-Path $backup.Path 'apps\consulta.txt'
        try { $installed = @(Get-MnemoInstalledWingetIds -Path $current -LogPath $inspectLog) } catch { $installed = @() }
    }
    foreach ($id in $script:appIds) {
        $already = $installed -contains $id
        $status = if ($already) { 'já instalado' } else { 'aguardando' }
        [void]$script:appList.Items.Add(($id + ' — ' + $status), (-not $already))
    }
    $script:dataItems = @($backup.Manifest.itens)
    foreach ($item in $script:dataItems) { [void]$script:dataList.Items.Add($item.nome, $true) }
    $script:wifiCheck.Checked = @(Get-ChildItem -LiteralPath (Join-Path $backup.Path 'wifi') -Filter '*.xml' -ErrorAction SilentlyContinue).Count -gt 0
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
    Start-MnemoWorker -ModuleName 'Restore' -FunctionName 'Invoke-MnemoRestore' -Arguments @($backup.Path, $backup.Manifest, $items, $apps, $wifi, $policy, $state) -State $state -OnDone $done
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
        if ($pending -and (Test-Path -LiteralPath $pending)) { $box.Text += "`r`n`r`nFalta fazer à mão:`r`n" + (Get-Content -LiteralPath $pending -Raw -Encoding UTF8) }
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
    if ($Pending -and (Test-Path -LiteralPath $Pending)) {
        $details = Get-Content -LiteralPath $Pending -Raw -Encoding UTF8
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
