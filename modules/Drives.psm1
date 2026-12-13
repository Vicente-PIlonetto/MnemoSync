Import-Module (Join-Path $PSScriptRoot 'Manifest.psm1')
Import-Module (Join-Path $PSScriptRoot 'Archive.psm1')
Import-Module (Join-Path $PSScriptRoot 'Historico.psm1')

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
                Display = ('{0}  {1}  ({2:N1} GB free)' -f $letter, $label, ($free / 1GB))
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

function Find-MnemoBackupsAtPath {
    param([string]$Path, [hashtable]$State)
    if (-not (Test-Path -LiteralPath $Path)) { throw ('Path does not exist: ' + $Path) }
    $full = [IO.Path]::GetFullPath($Path)
    $direct = Test-Path -LiteralPath $full -PathType Leaf
    if ($direct -and -not $full.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) { throw 'Select a .zip file or a folder.' }
    $candidates = @()
    if ($direct) { $candidates = @($full) }
    elseif (Test-Path -LiteralPath (Join-Path $full 'manifest.json') -PathType Leaf) { $candidates = @($full) }
    else {
        $candidates += @(Get-ChildItem -LiteralPath $full -File -Filter '*.zip' -ErrorAction Stop | ForEach-Object { $_.FullName })
        $candidates += @(Get-ChildItem -LiteralPath $full -Directory -ErrorAction Stop | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.json') -PathType Leaf } | ForEach-Object { $_.FullName })
    }
    if ($candidates.Count -eq 0) { throw ('No .zip files or folders with manifest.json in ' + $full + '.') }
    $found = @()
    $invalid = @()
    foreach ($candidate in $candidates) {
        if ($State -and $State.Cancel) { break }
        try {
            $manifest = if ($candidate.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) { Read-MnemoArchiveManifest -ArchivePath $candidate } else { Read-MnemoManifest -BackupPath $candidate }
            $root = Join-Path ([IO.Path]::GetPathRoot($candidate)) 'MnemoSync'
            $found += [pscustomobject]@{ Root=$root; Path=$candidate; Manifest=$manifest; Date=[datetime]$manifest.data }
        } catch {
            if ($direct -or $candidate -eq $full) { throw ('Cannot open ' + [IO.Path]::GetFileName($candidate) + ': ' + $_.Exception.Message) }
            $invalid += ([IO.Path]::GetFileName($candidate) + ': ' + $_.Exception.Message)
        }
    }
    if ($found.Count -eq 0 -and -not ($State -and $State.Cancel)) {
        throw ('No backups could be opened in ' + $full + '. ' + ($invalid -join '; '))
    }
    return @($found | Sort-Object Date -Descending)
}

function Invoke-MnemoFindBackupsAtPath {
    param([string]$Path, [hashtable]$State)
    try { $State.Result = [pscustomobject]@{ Backups = @(Find-MnemoBackupsAtPath -Path $Path -State $State) } }
    catch { $State.Error = $_.Exception.Message }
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

Export-ModuleMember -Function Get-MnemoDrives, Find-MnemoBackups, Invoke-MnemoFindBackups, Find-MnemoBackupsAtPath, Invoke-MnemoFindBackupsAtPath, Invoke-MnemoCheckDrive
