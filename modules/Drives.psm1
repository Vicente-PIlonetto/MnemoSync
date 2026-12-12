Import-Module (Join-Path $PSScriptRoot 'Manifest.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Archive.psm1') -Force

function Get-MnemoDrives {
    param([switch]$IncludeAll)
    $result = @()
    foreach ($disk in @(Get-CimInstance Win32_LogicalDisk -ErrorAction SilentlyContinue)) {
        if (-not $disk.DeviceID -or ($disk.DeviceID -eq 'C:' -and -not $IncludeAll)) { continue }
        if (-not $IncludeAll) {
            if ($disk.DriveType -notin @(2, 3)) { continue }
            if ($disk.DriveType -eq 3) {
                $external = $false
                try {
                    $driveLetter = $disk.DeviceID.TrimEnd(':')
                    $storageDisk = Get-Partition -DriveLetter $driveLetter -ErrorAction SilentlyContinue | Get-Disk -ErrorAction SilentlyContinue
                    if ($storageDisk.BusType -in @('USB', 'SD', 'FireWire')) { $external = $true }
                    foreach ($partition in @(Get-CimAssociatedInstance -InputObject $disk -Association Win32_LogicalDiskToPartition -ErrorAction Stop)) {
                        foreach ($physical in @(Get-CimAssociatedInstance -InputObject $partition -Association Win32_DiskDriveToDiskPartition -ErrorAction Stop)) {
                            if ($physical.InterfaceType -eq 'USB' -or $physical.PNPDeviceID -like 'USBSTOR*') { $external = $true }
                        }
                    }
                } catch {}
                if (-not $external) { continue }
            }
        }
        if ($disk.DriveType -eq 5 -or $disk.DriveType -eq 4) { continue }
        $root = $disk.DeviceID + '\'
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $result += [pscustomobject]@{
            Root = $root
            Letter = $disk.DeviceID
            Label = [string]$disk.VolumeName
            FreeBytes = [long]$disk.FreeSpace
            DriveType = [int]$disk.DriveType
            Display = ('{0}  {1}  ({2:N1} GB livres)' -f $disk.DeviceID, $disk.VolumeName, ($disk.FreeSpace / 1GB))
        }
    }
    return $result
}

function Find-MnemoBackups {
    param([string[]]$Roots)
    $found = @()
    foreach ($root in $Roots) {
        $base = Join-Path $root 'MnemoSync'
        if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $base -Directory -Filter 'BACKUP_*' -ErrorAction SilentlyContinue)) {
            $path = Join-Path $dir.FullName 'manifest.json'
            if (-not (Test-Path -LiteralPath $path)) { continue }
            try {
                $manifest = Read-MnemoManifest -BackupPath $dir.FullName
                $found += [pscustomobject]@{ Root = $base; Path = $dir.FullName; Manifest = $manifest; Date = [datetime]$manifest.data }
            } catch { continue }
        }
        foreach ($file in @(Get-ChildItem -LiteralPath $base -File -Filter 'BACKUP_*.zip' -ErrorAction SilentlyContinue)) {
            try {
                $manifest = Read-MnemoArchiveManifest -ArchivePath $file.FullName
                $found += [pscustomobject]@{ Root=$base; Path=$file.FullName; Manifest=$manifest; Date=[datetime]$manifest.data }
            } catch { continue }
        }
    }
    return @($found | Sort-Object Date -Descending)
}

Export-ModuleMember -Function Get-MnemoDrives, Find-MnemoBackups
