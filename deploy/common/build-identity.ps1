# Общие проверки identity сборок.
#
# Зачем: stage-скрипты временно правят build.gradle.kts, AndroidManifest.xml
# и Runner.rc и восстанавливают их в finally. Если сборку убили, правка
# остаётся, и следующая "production" сборка молча получает stage identity.
# Эти проверки падают до сборки, показывая, какой файл восстановить.

function Get-AaptPath {
    $sdk = $env:ANDROID_HOME
    if (-not $sdk) { $sdk = $env:ANDROID_SDK_ROOT }
    if (-not $sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
    if (-not (Test-Path $sdk)) { return $null }

    $aapt = Get-ChildItem (Join-Path $sdk 'build-tools') -Recurse -Filter aapt.exe `
        -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending |
        Select-Object -First 1
    if ($aapt) { return $aapt.FullName }
    return $null
}

function Get-ApkPackageName {
    param([string]$Apk)

    $aapt = Get-AaptPath
    if (-not $aapt) { return $null }

    $line = & $aapt dump badging $Apk 2>$null |
        Select-String -Pattern "^package: name='([^']+)'" |
        Select-Object -First 1
    if (-not $line) { return $null }
    return $line.Matches[0].Groups[1].Value
}

function Assert-ApkPackage {
    param(
        [string]$Apk,
        [string]$Expected
    )

    $actual = Get-ApkPackageName -Apk $Apk
    if (-not $actual) {
        Write-Warning "aapt не найден или APK не прочитан — package не проверен: $Apk"
        return
    }
    if ($actual -ne $Expected) {
        throw "APK собран с package '$actual', ожидался '$Expected'. Проверьте applicationId и повторите сборку."
    }
    Write-Host "package=$actual"
}

function Assert-FileContains {
    param(
        [string]$Path,
        [string]$Needle,
        [string]$Hint
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "нет файла $Path"
    }
    $text = [IO.File]::ReadAllText($Path)
    if (-not $text.Contains($Needle)) {
        throw "в $Path нет '$Needle'. $Hint"
    }
}

function Assert-WindowsProductName {
    param(
        [string]$Exe,
        [string]$Expected
    )

    if (-not (Test-Path -LiteralPath $Exe)) {
        throw "нет файла $Exe"
    }
    $product = (Get-Item -LiteralPath $Exe).VersionInfo.ProductName
    if ($product -ne $Expected) {
        throw "ProductName='$product', ожидался '$Expected'. Проверьте Runner.rc и повторите сборку."
    }
    Write-Host "product=$product"
}
