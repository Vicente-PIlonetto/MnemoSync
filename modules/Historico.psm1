function Get-MnemoHistory {
    param([string]$Root)
    $path = Join-Path $Root 'historico.json'
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    try { return @(Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { throw 'Could not read drive history.' }
}

function Add-MnemoHistory {
    param([string]$Root, [string]$Type, [string]$Result, [string]$BackupPath, [string]$LogPath, [string]$PendingPath = '')
    if (-not (Test-Path -LiteralPath $Root)) { New-Item -ItemType Directory -Path $Root -Force | Out-Null }
    $entries = @(Get-MnemoHistory -Root $Root)
    $entries += [pscustomobject]@{
        data = (Get-Date).ToString('o')
        pc = $env:COMPUTERNAME
        tipo = $Type
        resultado = $Result
        backup = Get-MnemoRelativePath -Root $Root -Path $BackupPath
        log = Get-MnemoRelativePath -Root $Root -Path $LogPath
        pendencias = Get-MnemoRelativePath -Root $Root -Path $PendingPath
    }
    $path = Join-Path $Root 'historico.json'
    $tmp = Join-Path $Root ('historico_{0}.tmp' -f [guid]::NewGuid().ToString('N'))
    ConvertTo-Json -InputObject @($entries) -Depth 8 | Set-Content -LiteralPath $tmp -Encoding UTF8
    if (Test-Path -LiteralPath $path) {
        if ($env:OS -eq 'Windows_NT') { [IO.File]::Replace($tmp, $path, $null) }
        else { Move-Item -LiteralPath $tmp -Destination $path -Force }
    }
    else { Move-Item -LiteralPath $tmp -Destination $path }
}

function Get-MnemoRelativePath {
    param([string]$Root, [string]$Path)
    if (-not $Path) { return '' }
    $prefix = $Root.TrimEnd('\') + '\'
    if ($Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return $Path.Substring($prefix.Length) }
    return $Path
}

function Resolve-MnemoHistoryPath {
    param([string]$Root, [string]$Path)
    if (-not $Path) { return '' }
    if ([IO.Path]::IsPathRooted($Path)) {
        $oldDrive = [IO.Path]::GetPathRoot($Path)
        $currentDrive = [IO.Path]::GetPathRoot($Root)
        if ($oldDrive -ne $currentDrive) { return (Join-Path $currentDrive $Path.Substring($oldDrive.Length)) }
        return $Path
    }
    return (Join-Path $Root $Path)
}

Export-ModuleMember -Function Get-MnemoHistory, Add-MnemoHistory, Resolve-MnemoHistoryPath
