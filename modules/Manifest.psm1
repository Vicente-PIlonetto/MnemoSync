function Save-MnemoManifest {
    param([string]$BackupPath, [object[]]$Items, [long]$TotalBytes, [long]$FileCount)
    $os = if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) { Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue } else { $null }
    $manifest = [ordered]@{
        formato = 'MnemoSync'
        versaoFormato = 1
        data = (Get-Date).ToString('o')
        pc = $env:COMPUTERNAME
        usuario = $env:USERNAME
        perfilUsuario = $env:USERPROFILE
        windows = if ($os) { $os.Caption + ' ' + $os.Version } else { [Environment]::OSVersion.VersionString }
        tamanhoBytes = $TotalBytes
        numeroArquivos = $FileCount
        itens = @($Items)
    }
    $path = Join-Path $BackupPath 'manifest.json'
    $manifest | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $path -Encoding UTF8
    return $manifest
}

function Read-MnemoManifest {
    param([string]$BackupPath)
    $path = Join-Path $BackupPath 'manifest.json'
    $manifest = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-MnemoManifest -Manifest $manifest
    return $manifest
}

function Assert-MnemoManifest {
    param([object]$Manifest)
    if ($Manifest.formato -ne 'MnemoSync' -or [int]$Manifest.versaoFormato -ne 1) { throw 'Unrecognized backup format.' }
    foreach ($item in @($Manifest.itens)) {
        $relative = [string]$item.relativo
        $parts = @($relative -split '[\\/]')
        if ($relative -notmatch '^dados[\\/]' -or [IO.Path]::IsPathRooted($relative) -or $parts -contains '..') {
            throw 'The manifest contains an invalid path.'
        }
    }
}

Export-ModuleMember -Function Save-MnemoManifest, Read-MnemoManifest, Assert-MnemoManifest
