Import-Module (Join-Path $PSScriptRoot 'Manifest.psm1')

function Initialize-MnemoArchive {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
}

function Save-MnemoArchive {
    param([string]$Source, [string]$ArchivePath)
    Initialize-MnemoArchive
    if (Test-Path -LiteralPath $ArchivePath) { throw 'A backup with this name already exists.' }
    [IO.Compression.ZipFile]::CreateFromDirectory($Source, $ArchivePath, [IO.Compression.CompressionLevel]::Optimal, $false)
}

function Expand-MnemoArchive {
    param([string]$ArchivePath, [string]$Destination)
    Initialize-MnemoArchive
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $prefix = [IO.Path]::GetFullPath($Destination).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        foreach ($entry in $zip.Entries) {
            $full = [IO.Path]::GetFullPath((Join-Path $Destination $entry.FullName))
            if (-not $full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'The backup contains an invalid path.' }
        }
    } finally { $zip.Dispose() }
    [IO.Compression.ZipFile]::ExtractToDirectory($ArchivePath, $Destination)
}

function Get-MnemoArchiveEntries {
    param([string]$ArchivePath)
    Initialize-MnemoArchive
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try { return @($zip.Entries | ForEach-Object { $_.FullName }) }
    finally { $zip.Dispose() }
}

function Read-MnemoArchiveEntry {
    param([string]$ArchivePath, [string]$EntryPath)
    Initialize-MnemoArchive
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        $entry = $zip.GetEntry($EntryPath.Replace('\', '/'))
        if (-not $entry) { throw ('File missing from backup: ' + $EntryPath) }
        $reader = [IO.StreamReader]::new($entry.Open(), [Text.Encoding]::UTF8, $true)
        try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
}

function Add-MnemoArchiveFile {
    param([string]$ArchivePath, [string]$FilePath, [string]$EntryPath)
    Initialize-MnemoArchive
    $zip = [IO.Compression.ZipFile]::Open($ArchivePath, [IO.Compression.ZipArchiveMode]::Update)
    try {
        $name = $EntryPath.Replace('\', '/')
        if ($zip.GetEntry($name)) { throw ('File already exists in backup: ' + $name) }
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $FilePath, $name, [IO.Compression.CompressionLevel]::Optimal)
    } finally { $zip.Dispose() }
}

function Read-MnemoArchiveManifest {
    param([string]$ArchivePath)
    $manifest = Read-MnemoArchiveEntry -ArchivePath $ArchivePath -EntryPath 'manifest.json' | ConvertFrom-Json
    Assert-MnemoManifest -Manifest $manifest
    return $manifest
}

Export-ModuleMember -Function Initialize-MnemoArchive, Save-MnemoArchive, Expand-MnemoArchive, Get-MnemoArchiveEntries, Read-MnemoArchiveEntry, Add-MnemoArchiveFile, Read-MnemoArchiveManifest
