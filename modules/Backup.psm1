Import-Module (Join-Path $PSScriptRoot 'Log.psm1')
Import-Module (Join-Path $PSScriptRoot 'Manifest.psm1')
Import-Module (Join-Path $PSScriptRoot 'Apps.psm1')
Import-Module (Join-Path $PSScriptRoot 'Historico.psm1')
Import-Module (Join-Path $PSScriptRoot 'Archive.psm1')

function Get-MnemoFolder {
    param([string]$Id)
    switch ($Id) {
        'Desktop' { return [Environment]::GetFolderPath('Desktop') }
        'Documents' { return [Environment]::GetFolderPath('MyDocuments') }
        'Pictures' { return [Environment]::GetFolderPath('MyPictures') }
        'Videos' { return [Environment]::GetFolderPath('MyVideos') }
        'Music' { return [Environment]::GetFolderPath('MyMusic') }
        'Downloads' {
            $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
            $value = (Get-ItemProperty -Path $key -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
            if ($value) { return [Environment]::ExpandEnvironmentVariables($value) }
            return (Join-Path $env:USERPROFILE 'Downloads')
        }
        'Chrome' { return (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data') }
        'Edge' { return (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data') }
        'Firefox' { return (Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles') }
        'Roaming' { return $env:APPDATA }
    }
    return ''
}

function Measure-MnemoItem {
    param([string]$Path, [string[]]$ExcludedPaths = @(), [hashtable]$State)
    $bytes = [long]0
    $count = [long]0
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $file = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
        if ($file) { $bytes = [long]$file.Length; $count = 1 }
    } elseif (Test-Path -LiteralPath $Path -PathType Container) {
        Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
            if ($State -and $State.Cancel) { throw [OperationCanceledException]::new() }
            $file = $_
            $skip = $false
            foreach ($excluded in $ExcludedPaths) {
                if ($file.FullName.StartsWith(($excluded.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) { $skip = $true; break }
            }
            if (-not $skip) { $bytes += [long]$file.Length; $count++ }
        }
    }
    return [pscustomobject]@{ Bytes = $bytes; Files = $count }
}

function New-MnemoItem {
    param([string]$Id, [string]$Name, [string]$Path, [string]$Relative, [string[]]$ExcludedPaths = @(), [hashtable]$State)
    $size = Measure-MnemoItem -Path $Path -ExcludedPaths $ExcludedPaths -State $State
    return [pscustomobject]@{
        id = $Id; nome = $Name; origem = $Path; relativo = $Relative
        tamanhoBytes = [long]$size.Bytes; numeroArquivos = [long]$size.Files
        excluidos = @($ExcludedPaths)
    }
}

function Get-MnemoExtraItems {
    param([object[]]$KnownItems, [hashtable]$State)
    if (-not $env:USERPROFILE -or -not (Test-Path -LiteralPath $env:USERPROFILE -PathType Container)) { return @() }
    $skipAttributes = [int][IO.FileAttributes]::Hidden -bor [int][IO.FileAttributes]::System -bor [int][IO.FileAttributes]::ReparsePoint
    $items = @()
    foreach ($dir in @(Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($State -and $State.Cancel) { break }
        if ($dir.Name -eq 'AppData' -or $dir.Name.StartsWith('.') -or (([int]$dir.Attributes -band $skipAttributes) -ne 0)) { continue }
        $path = $dir.FullName.TrimEnd('\')
        $insideKnown = @($KnownItems | Where-Object { $path.Equals($_.origem.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or $path.StartsWith(($_.origem.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase) })
        if ($insideKnown.Count -gt 0) { continue }
        $excluded = @($KnownItems | Where-Object { $_.origem.StartsWith(($path + '\'), [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { [string]$_.origem })
        $items += New-MnemoItem -Id ('Extra:' + $dir.Name) -Name ('Other folder: ' + $dir.Name) -Path $path -Relative ('dados\Adicionais\' + $dir.Name) -ExcludedPaths $excluded -State $State
    }
    return $items
}

function Get-MnemoDefaultItems {
    param([hashtable]$State)
    $names = [ordered]@{ Desktop='Desktop'; Documents='Documents'; Pictures='Pictures'; Videos='Videos'; Music='Music'; Downloads='Downloads' }
    $items = @()
    foreach ($id in $names.Keys) {
        if ($State -and $State.Cancel) { return $items }
        $path = Get-MnemoFolder -Id $id
        if ($path -and (Test-Path -LiteralPath $path -PathType Container)) {
            if ($State) { $State.Current = 'Checking ' + $names[$id] + '...' }
            $items += New-MnemoItem -Id $id -Name $names[$id] -Path $path -Relative ('dados\' + $id) -State $State
        }
    }
    if ($State -and $State.Cancel) { return $items }
    if ($State) { $State.Current = 'Checking other folders...' }
    $items += @(Get-MnemoExtraItems -KnownItems $items -State $State)
    if ($State -and $State.Cancel) { return $items }
    $firefox = Get-MnemoFolder -Id 'Firefox'
    $firefoxDirs = if ($firefox -and (Test-Path -LiteralPath $firefox -PathType Container)) { @(Get-ChildItem -LiteralPath $firefox -Directory -ErrorAction SilentlyContinue) } else { @() }
    $roaming = Get-MnemoFolder -Id 'Roaming'
    if ($roaming -and (Test-Path -LiteralPath $roaming -PathType Container)) {
        $firefoxProfiles = @($firefoxDirs | ForEach-Object { [string]$_.FullName })
        if ($State) { $State.Current = 'Checking program settings...' }
        $items += New-MnemoItem -Id 'Roaming' -Name 'Program settings' -Path $roaming -Relative 'dados\Roaming' -ExcludedPaths $firefoxProfiles -State $State
    }
    foreach ($browser in @('Chrome', 'Edge')) {
        if ($State -and $State.Cancel) { return $items }
        $base = Get-MnemoFolder -Id $browser
        if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })) {
            if ($State -and $State.Cancel) { return $items }
            $id = $browser + ':' + $dir.Name
            if ($State) { $State.Current = 'Checking ' + $browser + '...' }
            $items += New-MnemoItem -Id $id -Name ($browser + ' - ' + $dir.Name) -Path $dir.FullName -Relative ('dados\' + $browser + '\' + $dir.Name) -State $State
        }
    }
    foreach ($dir in $firefoxDirs) {
        if ($State -and $State.Cancel) { return $items }
        if ($State) { $State.Current = 'Checking Firefox...' }
        $items += New-MnemoItem -Id ('Firefox:' + $dir.Name) -Name ('Firefox - ' + $dir.Name) -Path $dir.FullName -Relative ('dados\Firefox\' + $dir.Name) -State $State
    }
    return $items
}

function Invoke-MnemoDiscoverItems {
    param([hashtable]$State)
    try { $State.Result = [pscustomobject]@{ Items = @(Get-MnemoDefaultItems -State $State) } }
    catch { $State.Error = $_.Exception.Message }
    finally { $State.Done = $true }
}

function Invoke-MnemoMeasureCustom {
    param([string]$Id, [string]$Name, [string]$Path, [string]$Relative, [hashtable]$State)
    try { $State.Result = [pscustomobject]@{ Item = (New-MnemoItem -Id $Id -Name $Name -Path $Path -Relative $Relative -State $State) } }
    catch { $State.Error = $_.Exception.Message }
    finally { $State.Done = $true }
}

function Invoke-MnemoRobocopy {
    param([string]$Source, [string]$Destination, [string]$LogPath, [hashtable]$State, [string[]]$Extra = @())
    if (-not (Test-Path -LiteralPath $Source -PathType Container)) { return 8 }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $args = @('"' + $Source + '"', '"' + $Destination + '"', '/E', '/COPY:DAT', '/R:1', '/W:1', '/XJ', '/MT:8', '/NP', '/UNILOG+:"' + $LogPath + '"') + $Extra
    $process = Start-Process -FilePath 'robocopy.exe' -ArgumentList $args -PassThru -NoNewWindow
    while (-not $process.WaitForExit(250)) {
        if ($State.Cancel) { $process.Kill(); $process.WaitForExit(); return 16 }
    }
    return [int]$process.ExitCode
}

function Invoke-MnemoBackup {
    param([string]$Root, [object[]]$Items, [bool]$Wifi, [hashtable]$State, [bool]$SkipApps = $false, [string]$ArchivePath = '')
    $started = Get-Date
    $base = Join-Path $Root 'MnemoSync'
    New-Item -ItemType Directory -Path $base -Force | Out-Null
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
    $name = 'BACKUP_{0}_{1}' -f (($env:COMPUTERNAME -replace '[^A-Za-z0-9_-]', '_')), $stamp
    if ($ArchivePath) { $backup = Join-Path $base ('_trabalho_' + [guid]::NewGuid().ToString('N')) }
    else {
        $backup = Join-Path $base $name
        $suffix = 2
        while (Test-Path -LiteralPath $backup) { $backup = Join-Path $base ($name + '_' + $suffix); $suffix++ }
    }
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    $log = Join-Path $backup 'logs\backup.txt'
    New-Item -ItemType Directory -Path (Split-Path -Parent $log) -Force | Out-Null
    $State.LogPath = $log
    $State.BackupPath = $backup
    $errors = 0
    $reasons = @()
    $saved = @()
    $total = [long]0
    $files = [long]0
    try {
        Write-MnemoLog -Path $log -Message 'Backup started.' | Out-Null
        if (-not $SkipApps) {
            $State.Current = 'Saving installed programs list...'
            try {
                $apps = Export-MnemoApps -BackupPath $backup -LogPath $log
                if (-not $apps.WingetOk) { $reason = 'winget could not export the app list. The registry app list was saved.'; Write-MnemoLog -Path $log -Level 'AVISO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
            } catch { $reason = 'App list: ' + $_.Exception.Message; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
        }
        if ($Wifi -and -not $State.Cancel) {
            $State.Current = 'Saving Wi-Fi networks...'
            $wifiPath = Join-Path $backup 'wifi'
            New-Item -ItemType Directory -Path $wifiPath -Force | Out-Null
            try {
                $output = & netsh.exe wlan export profile key=clear "folder=$wifiPath" 2>&1
                foreach ($line in @($output)) { Write-MnemoLog -Path $log -Message ([string]$line) | Out-Null }
                if ($LASTEXITCODE -ne 0) { $reason = 'Wi-Fi export failed (netsh code ' + $LASTEXITCODE + ').'; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
            } catch { $reason = 'Wi-Fi export: ' + $_.Exception.Message; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
        }
        $index = 0
        foreach ($item in $Items) {
            if ($State.Cancel) { break }
            $index++
            $State.Current = 'Copying ' + $item.nome + '...'
            $State.Percent = [int](80 * ($index - 1) / [math]::Max(1, $Items.Count))
            $dest = Join-Path $backup $item.relativo
            try {
                $extra = @()
                if ($item.excluidos) { $extra = @('/XD') + @($item.excluidos | ForEach-Object { '"' + $_ + '"' }) }
                $code = Invoke-MnemoRobocopy -Source $item.origem -Destination $dest -LogPath $log -State $State -Extra $extra
                Write-MnemoLog -Path $log -Message ('{0}: robocopy returned {1}.' -f $item.nome, $code) | Out-Null
                $verified = $code -lt 8
                if (-not $verified) { $reason = $item.nome + ': robocopy failed with code ' + $code + '.'; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
                if ($State.Cancel) { break }
                $State.Current = 'Checking ' + $item.nome + '...'
                $size = Measure-MnemoItem -Path $dest
                if ($verified) {
                    $original = Measure-MnemoItem -Path $item.origem -ExcludedPaths @($item.excluidos) -State $State
                    if ($original.Files -ne $size.Files -or $original.Bytes -ne $size.Bytes) {
                        $verified = $false
                        $reason = ('{0}: file count source {1}, backup {2}; size source {3} bytes, backup {4} bytes.' -f $item.nome, $original.Files, $size.Files, $original.Bytes, $size.Bytes)
                        Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null
                        $reasons += $reason
                        $errors++
                    }
                }
                $saved += [pscustomobject]@{ id=$item.id; nome=$item.nome; origem=$item.origem; relativo=$item.relativo; tamanhoBytes=[long]$size.Bytes; numeroArquivos=[long]$size.Files; verificado=[bool]$verified; excluidos=@($item.excluidos) }
                $total += [long]$size.Bytes
                $files += [long]$size.Files
            } catch { if ($State.Cancel) { break }; $reason = $item.nome + ': ' + $_.Exception.Message; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
        }
        $result = if ($State.Cancel) { 'Cancelled' } elseif ($errors -gt 0) { 'Finished with warnings' } else { 'Finished' }
        if (-not $State.Cancel) { Save-MnemoManifest -BackupPath $backup -Items $saved -TotalBytes $total -FileCount $files | Out-Null }
        Write-MnemoLog -Path $log -Message ('Result: {0}. {1} files, {2:N2} GB, {3} errors.' -f $result, $files, ($total / 1GB), $errors) | Out-Null
        $storedBackup = $backup
        $storedLog = $log
        if ($ArchivePath -and -not $State.Cancel) {
            $State.Current = 'Compressing backup...'
            $State.Percent = 85
            $tempArchive = Join-Path $base ('_arquivo_' + [guid]::NewGuid().ToString('N') + '.tmp')
            Save-MnemoArchive -Source $backup -ArchivePath $tempArchive
            $State.Current = 'Checking ZIP...'
            Test-MnemoArchive -Source $backup -ArchivePath $tempArchive -State $State
            [IO.File]::Move($tempArchive, $ArchivePath)
            $storedBackup = $ArchivePath
            $storedLog = $ArchivePath + '!logs/backup.txt'
        }
        Add-MnemoHistory -Root $base -Type 'backup' -Result $result -BackupPath $storedBackup -LogPath $storedLog
        $State.Result = [pscustomobject]@{ Result=$result; Items=@($saved | Where-Object { $_.verificado }).Count; Partial=@($saved | Where-Object { -not $_.verificado }).Count; Files=$files; Bytes=$total; Errors=$errors; Reasons=@($reasons); Seconds=[int]((Get-Date)-$started).TotalSeconds; Log=$storedLog; Backup=$storedBackup }
        if ($ArchivePath -and -not $State.Cancel) { Remove-Item -LiteralPath $backup -Recurse -Force }
    } catch {
        if ($State.Cancel) {
            try { Add-MnemoHistory -Root $base -Type 'backup' -Result 'Cancelled' -BackupPath $backup -LogPath $log } catch {}
            $State.Result = [pscustomobject]@{ Result='Cancelled'; Items=0; Partial=0; Files=$files; Bytes=$total; Errors=$errors; Reasons=@(); Seconds=[int]((Get-Date)-$started).TotalSeconds; Log=$log; Backup=$backup }
        } else {
            $State.Error = $_.Exception.Message
            try { Write-MnemoLog -Path $log -Level 'ERRO' -Message $_.Exception.Message | Out-Null; Add-MnemoHistory -Root $base -Type 'backup' -Result 'Failed' -BackupPath $backup -LogPath $log } catch {}
        }
    } finally { $State.Percent = 100; $State.Done = $true }
}

Export-ModuleMember -Function Get-MnemoFolder, Measure-MnemoItem, New-MnemoItem, Get-MnemoDefaultItems, Invoke-MnemoDiscoverItems, Invoke-MnemoMeasureCustom, Invoke-MnemoRobocopy, Invoke-MnemoBackup
