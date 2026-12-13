Import-Module (Join-Path $PSScriptRoot 'Log.psm1')
Import-Module (Join-Path $PSScriptRoot 'Backup.psm1')
Import-Module (Join-Path $PSScriptRoot 'Apps.psm1')
Import-Module (Join-Path $PSScriptRoot 'Historico.psm1')
Import-Module (Join-Path $PSScriptRoot 'Archive.psm1')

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
    param([string]$BackupPath, [object]$Manifest, [object[]]$Items, [hashtable]$DestinationOverrides = @{})
    $archive = $BackupPath.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)
    if ($archive) { $entries = @(Get-MnemoArchiveEntries -ArchivePath $BackupPath) }
    foreach ($item in $Items) {
        $target = if ($DestinationOverrides.ContainsKey([string]$item.id)) { $DestinationOverrides[[string]$item.id] } else { Resolve-MnemoDestination -Item $item -Manifest $Manifest }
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
        try { Move-Item -LiteralPath $existing -Destination $other -ErrorAction Stop; Write-MnemoLog -Path $LogPath -Message ('Existing file preserved: ' + $other) | Out-Null }
        catch { Write-MnemoLog -Path $LogPath -Level 'ERRO' -Message $_.Exception.Message | Out-Null }
    }
}

function Invoke-MnemoRestore {
    param([string]$BackupPath, [object]$Manifest, [object[]]$Items, [string[]]$AppIds, [bool]$Wifi, [string]$Policy, [hashtable]$State, [hashtable]$DestinationOverrides = @{}, [string]$WorkRoot = '')
    $started = Get-Date
    $root = if ($WorkRoot) { $WorkRoot } else { Join-Path ([IO.Path]::GetPathRoot($BackupPath)) 'MnemoSync' }
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    $archivePath = ''
    if ($BackupPath.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) {
        $archivePath = $BackupPath
        $State.Current = 'Opening ZIP backup...'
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
    $reasons = @()
    $restored = 0
    $installed = 0
    try {
        Write-MnemoLog -Path $log -Message 'Restore started.' | Out-Null
        $manualPath = Join-Path $BackupPath 'apps\manuais.csv'
        if (Test-Path -LiteralPath $manualPath) {
            foreach ($app in @(Import-Csv -LiteralPath $manualPath -Encoding UTF8)) {
                if ($app.Nome) { $pending += ('Install manually: {0} {1} {2}' -f $app.Nome, $app.Versao, $app.Editor).Trim() }
            }
        }
        $step = 0
        $steps = [math]::Max(1, ($AppIds.Count + $Items.Count + [int]$Wifi))
        foreach ($id in $AppIds) {
            if ($State.Cancel) { break }
            $State.Current = 'Installing ' + $id + '...'
            $State.AppStatuses[$id] = 'installing'
            try {
                if (Install-MnemoApp -Id $id -LogPath $log) { $State.AppStatuses[$id] = 'installed'; $installed++ }
                else { $State.AppStatuses[$id] = 'failed'; $pending += ('Install manually: ' + $id); $reason = 'winget could not install ' + $id + '.'; $reasons += $reason; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $errors++ }
            } catch { $State.AppStatuses[$id] = 'failed'; $pending += ('Install manually: ' + $id); $reason = $_.Exception.Message; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
            $step++; $State.Percent = [int](100 * $step / $steps)
        }
        foreach ($item in $Items) {
            if ($State.Cancel) { break }
            $State.Current = 'Restoring ' + $item.nome + '...'
            $source = Join-Path $BackupPath $item.relativo
            $target = if ($DestinationOverrides.ContainsKey([string]$item.id)) { $DestinationOverrides[[string]$item.id] } else { Resolve-MnemoDestination -Item $item -Manifest $Manifest }
            if ($target -and $target.StartsWith(($root.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) { $target = '' }
            if (-not $target -or -not (Test-Path -LiteralPath $source -PathType Container)) {
                $pending += ('Restore manually: ' + $item.nome + ' (' + $item.origem + ')')
                $reason = if (-not (Test-Path -LiteralPath $source -PathType Container)) { 'Saved files missing for ' + $item.nome + ': ' + $source } else { 'Destination unavailable for ' + $item.nome + '.' }
                Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null
                $reasons += $reason
                $errors++; $step++; continue
            }
            try {
                if ($Policy -eq 'Manter os dois') { Rename-MnemoConflicts -Source $source -Target $target -LogPath $log }
                $extra = if ($Policy -eq 'Pular' -or $Policy -eq 'Manter os dois') { @('/XC','/XN','/XO') } else { @('/IS','/IT') }
                $code = Invoke-MnemoRobocopy -Source $source -Destination $target -LogPath $log -State $State -Extra $extra
                Write-MnemoLog -Path $log -Message ('{0}: robocopy returned {1}.' -f $item.nome, $code) | Out-Null
                if ($code -ge 8) { $reason = $item.nome + ': robocopy failed with code ' + $code + '.'; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++; $pending += ('Check files: ' + $item.nome) } else { $restored++ }
            } catch { $reason = $item.nome + ': ' + $_.Exception.Message; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $pending += ('Check files: ' + $item.nome); $errors++ }
            $step++; $State.Percent = [int](100 * $step / $steps)
        }
        if ($Wifi -and -not $State.Cancel) {
            $State.Current = 'Restoring Wi-Fi networks...'
            foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $BackupPath 'wifi') -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
                try {
                    $output = & netsh.exe wlan add profile "filename=$($file.FullName)" 2>&1
                    foreach ($line in @($output)) { Write-MnemoLog -Path $log -Message ([string]$line) | Out-Null }
                    if ($LASTEXITCODE -ne 0) { $reason = 'Wi-Fi import failed for ' + $file.Name + ' (netsh code ' + $LASTEXITCODE + ').'; Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $pending += ('Import Wi-Fi network: ' + $file.Name); $errors++ }
                } catch { $reason = 'Wi-Fi import ' + $file.Name + ': ' + $_.Exception.Message; $pending += ('Import Wi-Fi network: ' + $file.Name); Write-MnemoLog -Path $log -Level 'ERRO' -Message $reason | Out-Null; $reasons += $reason; $errors++ }
            }
        }
        $result = if ($State.Cancel) { 'Cancelled' } elseif ($errors -gt 0) { 'Finished with warnings' } else { 'Finished' }
        if ($pending.Count -eq 0) { $pending = @('No manual steps needed.') }
        $pending | Set-Content -LiteralPath $pendingPath -Encoding UTF8
        Write-MnemoLog -Path $log -Message ('Result: {0}. {1} apps installed, {2} items restored, {3} errors.' -f $result, $installed, $restored, $errors) | Out-Null
        $storedBackup = $BackupPath
        $storedLog = $log
        $storedPending = $pendingPath
        if ($archivePath) {
            $State.Current = 'Saving restore record...'
            $logEntry = 'logs/restauracao_' + $name + '.txt'
            $pendingEntry = 'relatorios/pendencias_' + $name + '.txt'
            Add-MnemoArchiveFile -ArchivePath $archivePath -FilePath $log -EntryPath $logEntry
            Add-MnemoArchiveFile -ArchivePath $archivePath -FilePath $pendingPath -EntryPath $pendingEntry
            $storedBackup = $archivePath
            $storedLog = $archivePath + '!' + $logEntry
            $storedPending = $archivePath + '!' + $pendingEntry
        }
        Add-MnemoHistory -Root $root -Type 'restore' -Result $result -BackupPath $storedBackup -LogPath $storedLog -PendingPath $storedPending
        $State.Result = [pscustomobject]@{ Result=$result; Installed=$installed; Restored=$restored; Errors=$errors; Reasons=@($reasons); Pending=$pending.Count; PendingPath=$storedPending; Log=$storedLog; Seconds=[int]((Get-Date)-$started).TotalSeconds }
        if ($archivePath) { Remove-Item -LiteralPath $BackupPath -Recurse -Force }
    } catch {
        $State.Error = $_.Exception.Message
        try { Write-MnemoLog -Path $log -Level 'ERRO' -Message $_.Exception.Message | Out-Null; Add-MnemoHistory -Root $root -Type 'restore' -Result 'Failed' -BackupPath $BackupPath -LogPath $log -PendingPath $pendingPath } catch {}
    } finally { $State.Percent = 100; $State.Done = $true }
}

Export-ModuleMember -Function Resolve-MnemoDestination, Test-MnemoConflicts, Invoke-MnemoRestore
