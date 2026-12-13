Import-Module (Join-Path $PSScriptRoot 'Archive.psm1')

function Test-MnemoWinget {
    return [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
}

function Open-MnemoWingetStore {
    Start-Process 'ms-windows-store://pdp/?ProductId=9NBLGGH4NNS1'
}

function Get-MnemoRegistryApps {
    $paths = @(
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'Registry::HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $apps = foreach ($path in $paths) {
        Get-ItemProperty -Path $path -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent } | ForEach-Object {
            [pscustomobject]@{ Nome = [string]$_.DisplayName; Versao = [string]$_.DisplayVersion; Editor = [string]$_.Publisher }
        }
    }
    return @($apps | Sort-Object Nome, Versao, Editor -Unique)
}

function Read-MnemoWingetIds {
    param([string]$Path)
    if ($Path -notmatch '^(.+\.zip)!(.+)$' -and -not (Test-Path -LiteralPath $Path)) { return @() }
    try {
        $content = if ($Path -match '^(.+\.zip)!(.+)$') { Read-MnemoArchiveEntry -ArchivePath $matches[1] -EntryPath $matches[2] } else { Get-Content -LiteralPath $Path -Raw -Encoding UTF8 }
        $json = $content | ConvertFrom-Json
        $ids = foreach ($source in @($json.Sources)) { foreach ($package in @($source.Packages)) { if ($package.PackageIdentifier) { [string]$package.PackageIdentifier } } }
        return @($ids | Sort-Object -Unique)
    } catch { return @() }
}

function Export-MnemoWinget {
    param([string]$Path, [string]$LogPath)
    if (-not (Test-MnemoWinget)) {
        '{"Sources":[]}' | Set-Content -LiteralPath $Path -Encoding UTF8
        return $false
    }
    $output = & winget.exe export --output $Path --accept-source-agreements 2>&1
    foreach ($line in @($output)) { Add-Content -LiteralPath $LogPath -Value ([string]$line) -Encoding Unicode }
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $Path)) {
        '{"Sources":[]}' | Set-Content -LiteralPath $Path -Encoding UTF8
        return $false
    }
    return $true
}

function Export-MnemoApps {
    param([string]$BackupPath, [string]$LogPath)
    $folder = Join-Path $BackupPath 'apps'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $wingetPath = Join-Path $folder 'winget.json'
    $wingetOk = Export-MnemoWinget -Path $wingetPath -LogPath $LogPath
    $ids = @(Read-MnemoWingetIds -Path $wingetPath)
    $apps = @(Get-MnemoRegistryApps)
    $allPath = Join-Path $folder 'todos_programas.csv'
    if ($apps.Count) { $apps | Export-Csv -LiteralPath $allPath -NoTypeInformation -Encoding UTF8 }
    else { '"Nome","Versao","Editor"' | Set-Content -LiteralPath $allPath -Encoding UTF8 }
    $manual = foreach ($app in $apps) {
        $name = ($app.Nome -replace '[^a-zA-Z0-9]', '').ToLowerInvariant()
        $matched = $false
        foreach ($id in $ids) {
            $part = (($id -split '\.')[-1] -replace '[^a-zA-Z0-9]', '').ToLowerInvariant()
            $full = ($id -replace '[^a-zA-Z0-9]', '').ToLowerInvariant()
            if ($part.Length -ge 4 -and ($name -eq $part -or $name -eq $full)) { $matched = $true; break }
        }
        if (-not $matched) { $app }
    }
    $manualPath = Join-Path $folder 'manuais.csv'
    if (@($manual).Count) { @($manual) | Export-Csv -LiteralPath $manualPath -NoTypeInformation -Encoding UTF8 }
    else { '"Nome","Versao","Editor"' | Set-Content -LiteralPath $manualPath -Encoding UTF8 }
    return [pscustomobject]@{ WingetOk = $wingetOk; WingetCount = $ids.Count; ManualCount = @($manual).Count }
}

function Get-MnemoInstalledWingetIds {
    param([string]$Path, [string]$LogPath)
    if (-not (Test-MnemoWinget)) { return @() }
    $ok = Export-MnemoWinget -Path $Path -LogPath $LogPath
    if (-not $ok) { return @() }
    return @(Read-MnemoWingetIds -Path $Path)
}

function Install-MnemoApp {
    param([string]$Id, [string]$LogPath)
    if ($Id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw 'Invalid app ID.' }
    $output = & winget.exe install --id $Id -e --silent --accept-package-agreements --accept-source-agreements 2>&1
    foreach ($line in @($output)) { Add-Content -LiteralPath $LogPath -Value ([string]$line) -Encoding Unicode }
    if ($LASTEXITCODE -ne 0) {
        $detail = [string]($output | Select-Object -Last 1)
        throw ('winget could not install ' + $Id + ' (code ' + $LASTEXITCODE + '). ' + $detail)
    }
    return $true
}

Export-ModuleMember -Function Test-MnemoWinget, Open-MnemoWingetStore, Get-MnemoRegistryApps, Read-MnemoWingetIds, Export-MnemoApps, Get-MnemoInstalledWingetIds, Install-MnemoApp
