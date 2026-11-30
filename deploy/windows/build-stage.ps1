<#
.SYNOPSIS
    Собирает stage-сборку Voxnica для Windows и отдельный установщик.

.DESCRIPTION
    Отличия от production-сборки:
      - API_URL по умолчанию https://stage.voxnica.su:8443/api/v1;
      - APP_ENV=stage — отдельные ключи сессии и настроек;
      - AppId/папка/exe отдельные, production-клиент не закрывается.

.PARAMETER ApiUrl
    Адрес stage API.

.PARAMETER SkipBuild
    Не пересобирать Flutter, взять уже готовый build\windows\x64\runner\Release.

.PARAMETER IsccPath
    Путь к ISCC.exe.
#>

[CmdletBinding()]
param(
    [string]$ApiUrl = 'https://stage.voxnica.su:8443/api/v1',
    [switch]$SkipBuild,
    [string]$IsccPath
)

$ErrorActionPreference = 'Stop'

$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$appDir = Join-Path $root 'app'
$pubspec = Join-Path $appDir 'pubspec.yaml'
$releaseDir = Join-Path $appDir 'build\windows\x64\runner\Release'
$issFile = Join-Path $PSScriptRoot 'voxnica-stage.iss'
$distDir = Join-Path $root 'dist'

. (Join-Path $PSScriptRoot '..\common\build-identity.ps1')

function Get-AppFullVersion {
    param([string]$Path)

    $line = Select-String -Path $Path -Pattern '^version:\s*(\S+)' | Select-Object -First 1
    if (-not $line) { throw "в $Path нет строки version:" }

    return $line.Matches[0].Groups[1].Value
}

function Find-Iscc {
    param([string]$Explicit)

    if ($Explicit) {
        if (-not (Test-Path $Explicit)) { throw "ISCC.exe не найден: $Explicit" }
        return $Explicit
    }

    $candidates = @(
        'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
        'C:\Program Files\Inno Setup 6\ISCC.exe',
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }

    $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    throw 'ISCC.exe не найден. Установите Inno Setup 6: winget install -e --id JRSoftware.InnoSetup'
}

$fullVersion = Get-AppFullVersion -Path $pubspec
$version = $fullVersion.Split('+')[0]
$buildSuffix = if ($fullVersion.Contains('+')) { '+' + $fullVersion.Split('+')[1] } else { '' }
Write-Host "Voxnica Stage $fullVersion"

if (-not $SkipBuild) {
    Write-Host "сборка Flutter stage, API_URL=$ApiUrl, APP_ENV=stage"

    # ProductName в VERSIONINFO задаёт каталог данных path_provider:
    # company\product. Без этого stage и production делили бы
    # %APPDATA%\Voxnica\Voxnica и могли затирать настройки друг друга.
    $runnerRc = Join-Path $appDir 'windows\runner\Runner.rc'
    if (-not (Test-Path $runnerRc)) { throw "нет $runnerRc" }
    Assert-FileContains $runnerRc 'VALUE "ProductName", "Voxnica"' `
        'Runner.rc уже пропатчен (осталась stage-сборка). Выполните: git checkout -- app/windows/runner/Runner.rc'
    $originalRunner = [IO.File]::ReadAllText($runnerRc)
    $patchedRunner = $originalRunner.Replace(
        'VALUE "ProductName", "Voxnica"',
        'VALUE "ProductName", "Voxnica Stage"'
    )
    $patchedRunner = $patchedRunner.Replace(
        'VALUE "FileDescription", "Voxnica"',
        'VALUE "FileDescription", "Voxnica Stage"'
    )
    if ($patchedRunner -eq $originalRunner) {
        throw 'не удалось заменить ProductName в Runner.rc'
    }

    Push-Location $appDir
    try {
        [IO.File]::WriteAllText(
            $runnerRc,
            $patchedRunner,
            [Text.UTF8Encoding]::new($false)
        )
        flutter build windows --release `
            "--dart-define=API_URL=$ApiUrl" `
            "--dart-define=APP_ENV=stage"
        if ($LASTEXITCODE -ne 0) { throw "flutter build windows завершился с кодом $LASTEXITCODE" }
    }
    finally {
        [IO.File]::WriteAllText(
            $runnerRc,
            $originalRunner,
            [Text.UTF8Encoding]::new($false)
        )
        Pop-Location
    }
}
else {
    $releaseExe = Join-Path $releaseDir 'voxnica.exe'
    if (-not (Test-Path $releaseExe)) {
        throw "нет $releaseExe — сначала соберите release/stage"
    }
    $product = (Get-Item $releaseExe).VersionInfo.ProductName
    if ($product -ne 'Voxnica Stage') {
        throw "Release собран не для stage (ProductName='$product'). Уберите -SkipBuild."
    }
}

$releaseExe = Join-Path $releaseDir 'voxnica.exe'
if (-not (Test-Path $releaseExe)) {
    throw "нет $releaseExe — сначала соберите release/stage"
}
Assert-WindowsProductName $releaseExe 'Voxnica Stage'

$iscc = Find-Iscc -Explicit $IsccPath
New-Item -ItemType Directory -Force -Path $distDir | Out-Null

Write-Host "Inno Setup: $iscc"
$isccArgs = @("/DAppVersion=$version")
if ($buildSuffix) { $isccArgs += "/DAppOutputSuffix=$buildSuffix" }
& $iscc @isccArgs $issFile
if ($LASTEXITCODE -ne 0) { throw "ISCC завершился с кодом $LASTEXITCODE" }

$setup = Join-Path $distDir "VoxnicaStageSetup-$version$buildSuffix.exe"
if (-not (Test-Path $setup)) { throw "установщик не появился: $setup" }

$sizeMb = [math]::Round((Get-Item $setup).Length / 1MB, 1)
Write-Host "готово: $setup ($sizeMb МБ)"
