Import-Module (Join-Path $PSScriptRoot 'Log.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Backup.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Apps.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Historico.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Archive.psm1') -Force

function Resolve-MnemoDestination {
    param([object]$Item, [object]$Manifest)
    $id = [string]$Item.id
    if ($id -match '^(Chrome|Edge|Firefox):(.+)$') { return (Join-Path (Get-MnemoFolder -Id $matches[1]) $matches[2]) }
    $known = Get-MnemoFolder -Id $id
    if ($known) { return $known }
    $old = [string]$Manifest.perfilUsuario
    $original = [string]$Item.origem
    if ($old -and $original.StartsWith(($old.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
        return (Join-Path $env:USERPROFILE $original.Substring($old.TrimEnd('\').Length + 1))
    }
    if ($original -and (Test-Path -LiteralPath ([IO.Path]::GetPathRoot($original)))) { return $original }
    return ''
}

function Test-MnemoConflicts {
    param([string]$BackupPath, [object]$Manifest, [object[]]$Items)
    $archive = $BackupPath.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)
    if ($archive) { $entries = @(Get-MnemoArchiveEntries -ArchivePath $BackupPath) }
    foreach ($item in $Items) {
        $target = Resolve-MnemoDestination -Item $item -Manifest $Manifest
        if (-not $target) { continue }
        if ($archive) {
            $prefix = $item.relativo.Replace('\', '/').TrimEnd('/') + '/'
            foreach ($entry in $entries) {
                if ($entry.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and -not $entry.EndsWith('/')) {
                    $relative = $entry.Substring($prefix.Length).Replace('/', '\')
                    if (Test-Path -LiteralPath (Join-Path $target $relative)) { return $true }
                }
            }
            continue
        }
        $source = Join-Path $BackupPath $item.relativo
        if (-not (Test-Path -LiteralPath $source)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $source -Recurse -File -Force -ErrorAction SilentlyContinue)) {
            $relative = $file.FullName.Substring($source.TrimEnd('\').Length + 1)
            if (Test-Path -LiteralPath (Join-Path $target $relative)) { return $true }
        }
    }
    return $false
}

function Rename-MnemoConflicts {
    param([string]$Source, [string]$Target, [string]$LogPath)
    foreach ($file in @(Get-ChildItem -LiteralPath $Source -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $relative = $file.FullName.Substring($Source.TrimEnd('\').Length + 1)
        $existing = Join-Path $Target $relative
        if (-not (Test-Path -LiteralPath $existing -PathType Leaf)) { continue }
        $folder = Split-Path -Parent $existing
        $stem = [IO.Path]::GetFileNameWithoutExtension($existing)
        $ext = [IO.Path]::GetExtension($existing)
        $n = 1
        do {
            $other = Join-Path $folder ('{0} (antes do MnemoSync {1}){2}' -f $stem, $n, $ext)
            $n++
        } while (Test-Path -LiteralPath $other)
        try { Move-Item -LiteralPath $existing -Destination $other -ErrorAction Stop; Write-MnemoLog -Path $LogPath -Message ('Arquivo anterior mantido: ' + $other) | Out-Null }
        catch { Write-MnemoLog -Path $LogPath -Level 'ERRO' -Message $_.Exception.Message | Out-Null }
    }
}

function Invoke-MnemoRestore {
    param([string]$BackupPath, [object]$Manifest, [object[]]$Items, [string[]]$AppIds, [bool]$Wifi, [string]$Policy, [hashtable]$State, [hashtable]$DestinationOverrides = @{})
    $started = Get-Date
    $root = if ($BackupPath.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) {
        Join-Path ([IO.Path]::GetPathRoot($BackupPath)) 'MnemoSync'
    } else { Split-Path -Parent $BackupPath }
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    $archivePath = ''
    if ($BackupPath.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) {
        $archivePath = $BackupPath
        $State.Current = 'Abrindo backup compactado...'
        $BackupPath = Join-Path $root ('_restauracao_' + [guid]::NewGuid().ToString('N'))
        Expand-MnemoArchive -ArchivePath $archivePath -Destination $BackupPath
    }
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
    $name = $stamp
    $suffix = 2
    while ((Test-Path -LiteralPath (Join-Path $BackupPath ('logs\restauracao_' + $name + '.txt'))) -or (Test-Path -LiteralPath (Join-Path $BackupPath ('relatorios\pendencias_' + $name + '.txt')))) {
        $name = $stamp + '_' + $suffix
        $suffix++
    }
    $log = Join-Path $BackupPath ('logs\restauracao_' + $name + '.txt')
    $pendingPath = Join-Path $BackupPath ('relatorios\pendencias_' + $name + '.txt')
    New-Item -ItemType Directory -Path (Split-Path -Parent $log) -Force | Out-Null
    New-Item -ItemType Directory -Path (Split-Path -Parent $pendingPath) -Force | Out-Null
    $State.LogPath = $log
    $pending = @()
    $errors = 0
    $restored = 0
    $installed = 0
    try {
        Write-MnemoLog -Path $log -Message 'Restauração iniciada.' | Out-Null
        $manualPath = Join-Path $BackupPath 'apps\manuais.csv'
        if (Test-Path -LiteralPath $manualPath) {
            foreach ($app in @(Import-Csv -LiteralPath $manualPath -Encoding UTF8)) {
                if ($app.Nome) { $pending += ('Instalar à mão: {0} {1} {2}' -f $app.Nome, $app.Versao, $app.Editor).Trim() }
            }
        }
        $step = 0
        $steps = [math]::Max(1, ($AppIds.Count + $Items.Count + [int]$Wifi))
        foreach ($id in $AppIds) {
            if ($State.Cancel) { break }
            $State.Current = 'Instalando ' + $id + '...'
            $State.AppStatuses[$id] = 'instalando'
            try {
                if (Install-MnemoApp -Id $id -LogPath $log) { $State.AppStatuses[$id] = 'instalado'; $installed++ }
                else { $State.AppStatuses[$id] = 'falhou'; $pending += ('Instalar à mão: ' + $id); $errors++ }
            } catch { $State.AppStatuses[$id] = 'falhou'; $pending += ('Instalar à mão: ' + $id); Write-MnemoLog -Path $log -Level 'ERRO' -Message $_.Exception.Message | Out-Null; $errors++ }
            $step++; $State.Percent = [int](100 * $step / $steps)
        }
        foreach ($item in $Items) {
            if ($State.Cancel) { break }
            $State.Current = 'Restaurando ' + $item.nome + '...'
            $source = Join-Path $BackupPath $item.relativo
            $target = if ($DestinationOverrides.ContainsKey([string]$item.id)) { $DestinationOverrides[[string]$item.id] } else { Resolve-MnemoDestination -Item $item -Manifest $Manifest }
            if ($target -and $target.StartsWith(($root.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) { $target = '' }
            if (-not $target -or -not (Test-Path -LiteralPath $source -PathType Container)) {
                $pending += ('Restaurar à mão: ' + $item.nome + ' (' + $item.origem + ')')
                Write-MnemoLog -Path $log -Level 'ERRO' -Message ('Destino ou origem não disponível: ' + $item.nome) | Out-Null
                $errors++; $step++; continue
            }
            try {
                if ($Policy -eq 'Manter os dois') { Rename-MnemoConflicts -Source $source -Target $target -LogPath $log }
                $extra = if ($Policy -eq 'Pular' -or $Policy -eq 'Manter os dois') { @('/XC','/XN','/XO') } else { @('/IS','/IT') }
                $code = Invoke-MnemoRobocopy -Source $source -Destination $target -LogPath $log -State $State -Extra $extra
                Write-MnemoLog -Path $log -Message ('{0}: robocopy retornou {1}.' -f $item.nome, $code) | Out-Null
                if ($code -ge 8) { $errors++; $pending += ('Conferir arquivos: ' + $item.nome) } else { $restored++ }
            } catch { Write-MnemoLog -Path $log -Level 'ERRO' -Message $_.Exception.Message | Out-Null; $pending += ('Conferir arquivos: ' + $item.nome); $errors++ }
            $step++; $State.Percent = [int](100 * $step / $steps)
        }
        if ($Wifi -and -not $State.Cancel) {
            $State.Current = 'Restaurando redes Wi-Fi...'
            foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $BackupPath 'wifi') -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
                try {
                    $output = & netsh.exe wlan add profile "filename=$($file.FullName)" 2>&1
                    foreach ($line in @($output)) { Write-MnemoLog -Path $log -Message ([string]$line) | Out-Null }
                    if ($LASTEXITCODE -ne 0) { $pending += ('Importar rede Wi-Fi: ' + $file.Name); $errors++ }
                } catch { $pending += ('Importar rede Wi-Fi: ' + $file.Name); Write-MnemoLog -Path $log -Level 'ERRO' -Message $_.Exception.Message | Out-Null; $errors++ }
            }
        }
        $result = if ($State.Cancel) { 'Cancelado' } elseif ($errors -gt 0) { 'Concluído com avisos' } else { 'Concluído' }
        if ($pending.Count -eq 0) { $pending = @('Nenhuma pendência registrada.') }
        $pending | Set-Content -LiteralPath $pendingPath -Encoding UTF8
        Write-MnemoLog -Path $log -Message ('Resultado: {0}. {1} programa(s) instalado(s), {2} item(ns) restaurado(s), {3} erro(s).' -f $result, $installed, $restored, $errors) | Out-Null
        $storedBackup = $BackupPath
        $storedLog = $log
        $storedPending = $pendingPath
        if ($archivePath) {
            $State.Current = 'Guardando registro da restauração...'
            $logEntry = 'logs/restauracao_' + $name + '.txt'
            $pendingEntry = 'relatorios/pendencias_' + $name + '.txt'
            Add-MnemoArchiveFile -ArchivePath $archivePath -FilePath $log -EntryPath $logEntry
            Add-MnemoArchiveFile -ArchivePath $archivePath -FilePath $pendingPath -EntryPath $pendingEntry
            $storedBackup = $archivePath
            $storedLog = $archivePath + '!' + $logEntry
            $storedPending = $archivePath + '!' + $pendingEntry
        }
        Add-MnemoHistory -Root $root -Type 'restauração' -Result $result -BackupPath $storedBackup -LogPath $storedLog -PendingPath $storedPending
        $State.Result = [pscustomobject]@{ Result=$result; Installed=$installed; Restored=$restored; Errors=$errors; Pending=$pending.Count; PendingPath=$storedPending; Log=$storedLog; Seconds=[int]((Get-Date)-$started).TotalSeconds }
        if ($archivePath) { Remove-Item -LiteralPath $BackupPath -Recurse -Force }
    } catch {
        $State.Error = $_.Exception.Message
        try { Write-MnemoLog -Path $log -Level 'ERRO' -Message $_.Exception.Message | Out-Null; Add-MnemoHistory -Root $root -Type 'restauração' -Result 'Falhou' -BackupPath $BackupPath -LogPath $log -PendingPath $pendingPath } catch {}
    } finally { $State.Percent = 100; $State.Done = $true }
}

Export-ModuleMember -Function Resolve-MnemoDestination, Test-MnemoConflicts, Invoke-MnemoRestore
