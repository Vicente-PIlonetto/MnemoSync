$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $project 'modules/Restore.psm1') -Force
Import-Module (Join-Path $project 'modules/Drives.psm1') -Force
Import-Module (Join-Path $project 'modules/Backup.psm1') -Force
Import-Module (Join-Path $project 'modules/Archive.psm1') -Force
Import-Module (Join-Path $project 'modules/Historico.psm1') -Force
Import-Module (Join-Path $project 'modules/Log.psm1') -Force
Import-Module (Join-Path $project 'modules/Archive.psm1') -Force

if (-not (Get-Command robocopy.exe -ErrorAction SilentlyContinue)) {
    # No Linux, o teste usa uma cópia local com os mesmos códigos de retorno.
    $env:PATH = (Join-Path $PSScriptRoot 'fixtures') + [IO.Path]::PathSeparator + $env:PATH
}

function Assert-Mnemo {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function New-MnemoTestState {
    return [hashtable]::Synchronized(@{ Cancel=$false; Done=$false; Percent=0; Current=''; Error=''; Result=$null; AppStatuses=[hashtable]::Synchronized(@{}) })
}

$base = Join-Path ([IO.Path]::GetTempPath()) ('MnemoSyncLogic_' + [guid]::NewGuid().ToString('N'))
$drive = Join-Path $base 'drive'
$source = Join-Path $base 'source'
$target = Join-Path $base 'target'
$chosen = Join-Path $drive 'My backups'
New-Item -ItemType Directory -Path $source, $target, $chosen -Force | Out-Null
try {
    $sourceFile = Join-Path $source 'example.txt'
    'Conteudo original com acento: memória.' | Set-Content -LiteralPath $sourceFile -Encoding UTF8
    $item = New-MnemoItem -Id 'Teste' -Name 'Test folder' -Path $source -Relative 'dados\Teste'
    $archive = Join-Path $chosen 'Personal backup.zip'
    $state = New-MnemoTestState
    Invoke-MnemoBackup -Root $drive -Items @($item) -Wifi $false -State $state -SkipApps $true -ArchivePath $archive
    Assert-Mnemo ($state.Done -and -not $state.Error) ('Backup failed: ' + $state.Error)
    Assert-Mnemo ($state.Result.Errors -eq 0) ('Backup returned errors: ' + (Read-MnemoLog -Path $state.Result.Log))
    Assert-Mnemo (Test-Path -LiteralPath $archive -PathType Leaf) 'ZIP was not saved at the chosen path.'
    Assert-Mnemo (-not (Get-ChildItem -LiteralPath (Join-Path $drive 'MnemoSync') -Directory -Filter '_trabalho_*')) 'Backup left its temporary folder behind.'

    $manifest = Read-MnemoArchiveManifest -ArchivePath $archive
    Assert-Mnemo ($manifest.itens.Count -eq 1) 'Manifest does not contain the selected folder.'
    $backups = @(Find-MnemoBackups -Roots @($drive))
    Assert-Mnemo ($backups.Count -eq 1 -and $backups[0].Path -eq $archive) 'Restore discovery did not find the ZIP at the chosen path.'
    $byFile = @(Find-MnemoBackupsAtPath -Path $archive)
    Assert-Mnemo ($byFile.Count -eq 1 -and $byFile[0].Path -eq $archive) 'Selected ZIP was not found.'
    $invalidZip = Join-Path $chosen 'broken.zip'
    'not a ZIP' | Set-Content -LiteralPath $invalidZip
    $byFolder = @(Find-MnemoBackupsAtPath -Path $chosen)
    Assert-Mnemo ($byFolder.Count -eq 1 -and $byFolder[0].Path -eq $archive) 'Selected folder did not filter invalid ZIPs.'
    $emptyFolder = Join-Path $drive 'empty'
    New-Item -ItemType Directory -Path $emptyFolder | Out-Null
    $emptyScan = New-MnemoTestState
    Invoke-MnemoFindBackupsAtPath -Path $emptyFolder -State $emptyScan
    Assert-Mnemo ($emptyScan.Done -and $emptyScan.Error -match 'No \.zip files') 'Empty folder did not explain why no backup was found.'
    $scan = New-MnemoTestState
    Invoke-MnemoFindBackupsAtPath -Path $invalidZip -State $scan
    Assert-Mnemo ($scan.Done -and $scan.Error -match 'broken.zip:') 'Invalid selected ZIP did not name the bad file.'
    $invalidFolder = Join-Path $drive 'invalid'
    New-Item -ItemType Directory -Path $invalidFolder | Out-Null
    Copy-Item -LiteralPath $invalidZip -Destination $invalidFolder
    $scan = New-MnemoTestState
    Invoke-MnemoFindBackupsAtPath -Path $invalidFolder -State $scan
    Assert-Mnemo ($scan.Done -and $scan.Error -match 'broken.zip') 'Folder with an invalid ZIP did not name the bad file.'
    $unpacked = Join-Path $drive 'Unpacked backup'
    Expand-MnemoArchive -ArchivePath $archive -Destination $unpacked
    $byUnpacked = @(Find-MnemoBackupsAtPath -Path $unpacked)
    Assert-Mnemo ($byUnpacked.Count -eq 1 -and $byUnpacked[0].Path -eq $unpacked) 'Selected unpacked backup folder was not found.'

    $targetFile = Join-Path $target 'example.txt'
    'Existing file' | Set-Content -LiteralPath $targetFile -Encoding UTF8
    Assert-Mnemo (Test-MnemoConflicts -BackupPath $archive -Manifest $manifest -Items @($manifest.itens) -DestinationOverrides @{ Teste=$target }) 'Conflict was not detected.'
    $restored = New-MnemoTestState
    Invoke-MnemoRestore -BackupPath $archive -Manifest $manifest -Items @($manifest.itens) -AppIds @() -Wifi $false -Policy 'Pular' -State $restored -DestinationOverrides @{ Teste=$target } -WorkRoot (Join-Path $drive 'MnemoSync')
    Assert-Mnemo ($restored.Done -and -not $restored.Error) ('Skip restore failed: ' + $restored.Error)
    Assert-Mnemo ((Get-Content -LiteralPath $targetFile -Raw).Trim() -eq 'Existing file') 'Skip policy overwrote an existing file.'

    $restored = New-MnemoTestState
    Invoke-MnemoRestore -BackupPath $archive -Manifest $manifest -Items @($manifest.itens) -AppIds @() -Wifi $false -Policy 'Manter os dois' -State $restored -DestinationOverrides @{ Teste=$target } -WorkRoot (Join-Path $drive 'MnemoSync')
    Assert-Mnemo ($restored.Done -and -not $restored.Error) ('Keep-both restore failed: ' + $restored.Error)
    Assert-Mnemo ((Get-Content -LiteralPath $targetFile -Raw).Trim() -eq 'Conteudo original com acento: memória.') ('Keep-both did not restore the saved file. Found: ' + (Get-Content -LiteralPath $targetFile -Raw) + ' Log: ' + (Read-MnemoLog -Path $restored.Result.Log))
    Assert-Mnemo ((Get-ChildItem -LiteralPath $target -Filter '*antes do MnemoSync*').Count -eq 1) 'Keep-both did not preserve the existing file.'
    'Replace me' | Set-Content -LiteralPath $targetFile -Encoding UTF8
    $restored = New-MnemoTestState
    Invoke-MnemoRestore -BackupPath $archive -Manifest $manifest -Items @($manifest.itens) -AppIds @() -Wifi $false -Policy 'Substituir' -State $restored -DestinationOverrides @{ Teste=$target } -WorkRoot (Join-Path $drive 'MnemoSync')
    Assert-Mnemo ($restored.Done -and -not $restored.Error) ('Replace restore failed: ' + $restored.Error)
    Assert-Mnemo ((Get-Content -LiteralPath $targetFile -Raw).Trim() -eq 'Conteudo original com acento: memória.') 'Replace policy did not restore the saved file.'
    Assert-Mnemo ((@(Get-MnemoHistory -Root (Join-Path $drive 'MnemoSync'))).Count -eq 4) 'History did not record the backup and restores.'
    Assert-Mnemo (-not (Get-ChildItem -LiteralPath (Join-Path $drive 'MnemoSync') -Directory -Filter '_restauracao_*')) 'Restore left its temporary folder behind.'
    $env:MNEMOSYNC_TEST_ROBOCOPY_EXIT = '8'
    $warning = New-MnemoTestState
    Invoke-MnemoBackup -Root $drive -Items @($item) -Wifi $false -State $warning -SkipApps $true -ArchivePath (Join-Path $chosen 'Warning backup.zip')
    Assert-Mnemo ($warning.Done -and -not $warning.Error -and $warning.Result.Errors -eq 1) 'robocopy failure was not counted in backup.'
    Assert-Mnemo ($warning.Result.Reasons[0] -match 'robocopy failed with code 8') 'Backup summary did not explain the robocopy failure.'
    $warningRestore = New-MnemoTestState
    Invoke-MnemoRestore -BackupPath $archive -Manifest $manifest -Items @($manifest.itens) -AppIds @() -Wifi $false -Policy 'Pular' -State $warningRestore -DestinationOverrides @{ Teste=$target } -WorkRoot (Join-Path $drive 'MnemoSync')
    Assert-Mnemo ($warningRestore.Done -and -not $warningRestore.Error -and $warningRestore.Result.Errors -eq 1) 'robocopy failure was not counted in restore.'
    Assert-Mnemo ($warningRestore.Result.Reasons[0] -match 'robocopy failed with code 8') 'Restore summary did not explain the robocopy failure.'
    Write-Output 'OK: chosen ZIP/folder, failure reasons, manifest, restore choices, history, cleanup.'
} finally {
    Remove-Item Env:MNEMOSYNC_TEST_ROBOCOPY_EXIT -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
