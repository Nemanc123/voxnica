#Requires -Version 5.1
<#
    Собирает stage-APK с отдельным applicationId.

    Зачем: production-APK и stage-APK должны ставиться рядом на одном
    телефоне. Flutter не умеет менять applicationId через dart-define,
    поэтому скрипт временно правит build.gradle.kts и AndroidManifest.xml,
    собирает APK и восстанавливает файлы в finally.

    Запуск: powershell -ExecutionPolicy Bypass -File deploy\android\build-stage-apk.ps1
#>
[CmdletBinding()]
param(
    [string]$ApiUrl = 'https://stage.voxnica.su:8443/api/v1',
    [string]$Output
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$appDir = Join-Path $root 'app'
$gradle = Join-Path $appDir 'android\app\build.gradle.kts'
$manifest = Join-Path $appDir 'android\app\src\main\AndroidManifest.xml'
$pubspec = Join-Path $appDir 'pubspec.yaml'

foreach ($path in @($gradle, $manifest, $pubspec)) {
    if (-not (Test-Path $path)) { throw "нет $path" }
}

. (Join-Path $PSScriptRoot '..\common\build-identity.ps1')

# Если предыдущая stage-сборка была убита, файлы остались пропатченными.
# Не собираем поверх: сначала восстановить исходники.
Assert-FileContains $gradle 'applicationId = "com.voxnica.app"' `
    'build.gradle.kts уже пропатчен (осталась stage-сборка). Выполните: git checkout -- app/android/app/build.gradle.kts'
Assert-FileContains $manifest 'android:label="Voxnica"' `
    'AndroidManifest.xml уже пропатчен (осталась stage-сборка). Выполните: git checkout -- app/android/app/src/main/AndroidManifest.xml'

$versionLine = Get-Content -Encoding UTF8 $pubspec |
    Where-Object { $_ -match '^version:\s*' } |
    Select-Object -First 1
$match = [regex]::Match(
    $versionLine,
    '^version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:\+[0-9]+)?)'
)
if (-not $match.Success) { throw "не удалось прочитать версию из $pubspec" }
$fullVersion = $match.Groups[1].Value
$version = $fullVersion.Split('+')[0]

if (-not $Output) {
    $Output = Join-Path $root "dist\VoxnicaStage-$fullVersion.apk"
}

function Move-OldArtifact([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $archiveDir = Join-Path $root 'dist\archive'
    New-Item -ItemType Directory -Force -Path $archiveDir | Out-Null
    $base = [IO.Path]::GetFileNameWithoutExtension($Path)
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $archiveDir "$base-$stamp.apk"
    Move-Item -LiteralPath $Path -Destination $dest
    Write-Host "старый APK перемещён: $dest"
}

$gradleBytes = [IO.File]::ReadAllBytes($gradle)
$manifestBytes = [IO.File]::ReadAllBytes($manifest)
$gradleText = [Text.Encoding]::UTF8.GetString($gradleBytes)
$manifestText = [Text.Encoding]::UTF8.GetString($manifestBytes)

$patchedGradle = $gradleText.Replace(
    'applicationId = "com.voxnica.app"',
    'applicationId = "com.voxnica.app.stage"'
)
if ($patchedGradle -eq $gradleText) {
    throw 'не удалось заменить applicationId в build.gradle.kts'
}

$patchedManifest = $manifestText.Replace(
    'android:label="Voxnica"',
    'android:label="Voxnica Stage"'
)
if ($patchedManifest -eq $manifestText) {
    throw 'не удалось заменить android:label в AndroidManifest.xml'
}

Write-Host "Voxnica Stage APK $fullVersion, API_URL=$ApiUrl"

try {
    [IO.File]::WriteAllText($gradle, $patchedGradle, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($manifest, $patchedManifest, [Text.UTF8Encoding]::new($false))

    Push-Location $appDir
    try {
        flutter build apk --release `
            "--dart-define=API_URL=$ApiUrl" `
            "--dart-define=APP_ENV=stage"
        if ($LASTEXITCODE -ne 0) { throw "flutter build apk завершился с кодом $LASTEXITCODE" }
    }
    finally {
        Pop-Location
    }
}
finally {
    [IO.File]::WriteAllBytes($gradle, $gradleBytes)
    [IO.File]::WriteAllBytes($manifest, $manifestBytes)
}

$apk = Join-Path $appDir 'build\app\outputs\flutter-apk\app-release.apk'
if (-not (Test-Path $apk)) { throw "нет $apk" }
Assert-ApkPackage $apk 'com.voxnica.app.stage'

$outDir = Split-Path -Parent $Output
if ($outDir) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
Move-OldArtifact $Output
Copy-Item $apk $Output -Force
$size = (Get-Item $Output).Length
Write-Host "готово: $Output ($([math]::Round($size / 1MB)) МБ)"
