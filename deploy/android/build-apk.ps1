#Requires -Version 5.1
<#
    Собирает production-APK с версией в имени файла.

    Запуск: powershell -ExecutionPolicy Bypass -File deploy\android\build-apk.ps1
#>
[CmdletBinding()]
param(
    [string]$ApiUrl = 'https://chat.voxnica.su/api/v1',
    [string]$Output,
    [switch]$AllowDebugSigning
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$appDir = Join-Path $root 'app'
$pubspec = Join-Path $appDir 'pubspec.yaml'
$gradle = Join-Path $appDir 'android\app\build.gradle.kts'
$manifest = Join-Path $appDir 'android\app\src\main\AndroidManifest.xml'
$keyProps = Join-Path $appDir 'android\key.properties'

if (-not (Test-Path $keyProps)) {
    if (-not $AllowDebugSigning) {
        throw "нет $keyProps. Создайте release keystore и key.properties или запустите с -AllowDebugSigning только для внутренней debug-сборки."
    }
    Write-Warning 'key.properties отсутствует: APK будет debug-подписан. Для публикации это не годится.'
}

. (Join-Path $PSScriptRoot '..\common\build-identity.ps1')

if (-not (Test-Path $pubspec)) { throw "нет $pubspec" }

# Защита от незавершённой stage-сборки: она временно меняет эти файлы.
Assert-FileContains $gradle 'applicationId = "com.voxnica.app"' `
    'Похоже, осталась правка stage-сборки. Выполните: git checkout -- app/android/app/build.gradle.kts'
Assert-FileContains $manifest 'android:label="Voxnica"' `
    'Похоже, осталась правка stage-сборки. Выполните: git checkout -- app/android/app/src/main/AndroidManifest.xml'

$versionLine = Get-Content -Encoding UTF8 $pubspec |
    Where-Object { $_ -match '^version:\s*' } |
    Select-Object -First 1
$match = [regex]::Match(
    $versionLine,
    '^version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:\+[0-9]+)?)'
)
if (-not $match.Success) { throw "не удалось прочитать версию из $pubspec" }
$fullVersion = $match.Groups[1].Value

if (-not $Output) {
    $Output = Join-Path $root "dist\Voxnica-$fullVersion.apk"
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

Write-Host "Voxnica APK $fullVersion, API_URL=$ApiUrl"

Push-Location $appDir
try {
    flutter build apk --release `
        "--dart-define=API_URL=$ApiUrl" `
        "--dart-define=APP_ENV=prod"
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk завершился с кодом $LASTEXITCODE" }
}
finally {
    Pop-Location
}

$apk = Join-Path $appDir 'build\app\outputs\flutter-apk\app-release.apk'
if (-not (Test-Path $apk)) { throw "нет $apk" }
Assert-ApkPackage $apk 'com.voxnica.app'

$outDir = Split-Path -Parent $Output
if ($outDir) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
Move-OldArtifact $Output
Copy-Item $apk $Output -Force
$size = (Get-Item $Output).Length
Write-Host "готово: $Output ($([math]::Round($size / 1MB)) МБ)"
