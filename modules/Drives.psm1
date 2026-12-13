Import-Module (Join-Path $PSScriptRoot 'Manifest.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Archive.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Historico.psm1') -Force

function Get-MnemoDrives {
    param([switch]$IncludeAll)
    $result = @()
    foreach ($disk in [IO.DriveInfo]::GetDrives()) {
        if ($disk.DriveType -notin @([IO.DriveType]::Fixed, [IO.DriveType]::Removable)) { continue }
        if (-not $IncludeAll -and $disk.Name -eq 'C:\') { continue }
        try {
            if (-not $disk.IsReady) { continue }
            $letter = $disk.Name.TrimEnd('\')
            $label = [string]$disk.VolumeLabel
            $free = [long]$disk.AvailableFreeSpace
            $result += [pscustomobject]@{
                Root = $disk.Name
                Letter = $letter
                Label = $label
                FreeBytes = $free
                DriveType = [int]$disk.DriveType
                Display = ('{0}  {1}  ({2:N1} GB livres)' -f $letter, $label, ($free / 1GB))
            }
        } catch { continue }
    }
    return $result
}

function Find-MnemoBackups {
    param([string[]]$Roots, [hashtable]$State)
    $found = @()
    $seen = @{}
    foreach ($root in $Roots) {
        if ($State -and $State.Cancel) { break }
        $base = Join-Path $root 'MnemoSync'
        if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $base -Directory -Filter 'BACKUP_*' -ErrorAction SilentlyContinue)) {
            if ($State -and $State.Cancel) { break }
            $path = Join-Path $dir.FullName 'manifest.json'
            if (-not (Test-Path -LiteralPath $path)) { continue }
            try {
                $manifest = Read-MnemoManifest -BackupPath $dir.FullName
                $found += [pscustomobject]@{ Root = $base; Path = $dir.FullName; Manifest = $manifest; Date = [datetime]$manifest.data }
                $seen[$dir.FullName] = $true
            } catch { continue }
        }
        foreach ($file in @(Get-ChildItem -LiteralPath $base -File -Filter 'BACKUP_*.zip' -ErrorAction SilentlyContinue)) {
            if ($State -and $State.Cancel) { break }
            if ($seen.ContainsKey($file.FullName)) { continue }
            try {
                $manifest = Read-MnemoArchiveManifest -ArchivePath $file.FullName
                $found += [pscustomobject]@{ Root=$base; Path=$file.FullName; Manifest=$manifest; Date=[datetime]$manifest.data }
                $seen[$file.FullName] = $true
            } catch { continue }
        }
        try { $history = @(Get-MnemoHistory -Root $base) } catch { $history = @() }
        foreach ($entry in $history) {
            if ($State -and $State.Cancel) { break }
            if ($entry.tipo -ne 'backup' -or -not $entry.backup) { continue }
            $path = Resolve-MnemoHistoryPath -Root $base -Path ([string]$entry.backup)
            if (-not $path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase) -or $seen.ContainsKey($path) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            try {
                $manifest = Read-MnemoArchiveManifest -ArchivePath $path
                $found += [pscustomobject]@{ Root=$base; Path=$path; Manifest=$manifest; Date=[datetime]$manifest.data }
                $seen[$path] = $true
            } catch { continue }
        }
    }
    return @($found | Sort-Object Date -Descending)
}

function Invoke-MnemoFindBackups {
    param([hashtable]$State)
    try {
        $roots = @(Get-MnemoDrives -IncludeAll | ForEach-Object { $_.Root })
        $State.Result = [pscustomobject]@{ Backups = @(Find-MnemoBackups -Roots $roots -State $State) }
    } catch { $State.Error = $_.Exception.Message }
    finally { $State.Done = $true }
}

function Invoke-MnemoCheckDrive {
    param([string]$Path, [hashtable]$State)
    try {
        $root = if ([IO.Path]::IsPathRooted($Path)) { [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path)) } else { '' }
        $drives = @(Get-MnemoDrives)
        $selected = $drives | Where-Object { $_.Root -eq $root } | Select-Object -First 1
        $State.Result = [pscustomobject]@{ Root=$root; Drives=$drives; Drive=$selected }
    } catch { $State.Error = $_.Exception.Message }
    finally { $State.Done = $true }
}

Export-ModuleMember -Function Get-MnemoDrives, Find-MnemoBackups, Invoke-MnemoFindBackups, Invoke-MnemoCheckDrive
