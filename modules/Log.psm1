Import-Module (Join-Path $PSScriptRoot 'Archive.psm1')

function Write-MnemoLog {
    param([string]$Path, [string]$Message, [string]$Level = 'INFO')
    if ($Level -eq 'AVISO') { $Level = 'WARN' }
    if ($Level -eq 'ERRO') { $Level = 'ERROR' }
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $folder = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    Add-Content -LiteralPath $Path -Value $line -Encoding Unicode
    return $line
}

function Read-MnemoLog {
    param([string]$Path)
    if ($Path -match '^(.+\.zip)!(.+)$') {
        try { return (Read-MnemoArchiveEntry -ArchivePath $matches[1] -EntryPath $matches[2]) }
        catch { return 'File not found in backup.' }
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) { return [IO.File]::ReadAllText($Path) }
    return 'Log file not found.'
}

Export-ModuleMember -Function Write-MnemoLog, Read-MnemoLog
