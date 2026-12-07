[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$Device,
    [ValidateSet('Profile', 'Smoke')] [string]$Mode = 'Profile',
    [ValidateSet(0, 50, 500, 5000)] [int]$Files = 50,
    [switch]$Thumbnails,
    [switch]$SlowReads,
    [switch]$Offline,
    [switch]$Transfers,
    [switch]$EmptyTransfers,
    [switch]$ExportFixture,
    [string]$VideoFixture
)

$ErrorActionPreference = 'Stop'
$package = 'com.matehfields.organessonium.stage00'
$isProfile = $Mode -eq 'Profile'
$target = if ($isProfile) { 'tool/stage00_main.dart' } else { 'integration_test/stage00_smoke_test.dart' }
$buildMode = if ($isProfile) { 'profile' } else { 'debug' }

$videoDefine = $null
if ($ExportFixture -and $isProfile) { throw 'ExportFixture requires Smoke mode.' }
if ($VideoFixture) {
    if ($isProfile) { throw 'VideoFixture is only supported in Smoke mode.' }
    $clip = Get-Item -LiteralPath $VideoFixture
    if ($clip.PSIsContainer -or $clip.Length -lt 1 -or $clip.Length -gt 3072) {
        throw 'Use the small synthetic clip from docs/testing_devices.md.'
    }
    $videoDefine = '--dart-define=STAGE00_VIDEO_FIXTURE=' +
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($clip.FullName))
}

Push-Location (Join-Path $PSScriptRoot '..')
try {
    if ($ExportFixture) {
        $api = & adb -s $Device shell getprop ro.build.version.sdk
        if ($LASTEXITCODE -ne 0 -or $api -notmatch '^\d+$' -or [int]$api -ge 29) {
            throw 'ExportFixture verifies the legacy Downloads path on Android 7 through 9.'
        }
    }
    $sdk = $env:ANDROID_HOME
    if (!$sdk) {
        $sdk = ((Get-Content -LiteralPath 'android/local.properties') -match '^sdk.dir=') -replace '^sdk.dir=', '' -replace '\\\\', '\'
    }
    $aapt = Get-ChildItem -Path (Join-Path $sdk 'build-tools') -Filter 'aapt2.exe' -Recurse |
        Sort-Object FullName -Descending | Select-Object -First 1
    if (!$aapt) { throw 'Android SDK aapt2 is required to verify the package before installing.' }

    $buildArguments = @('build', 'apk', "--$buildMode", '--target', $target)
    if ($isProfile) {
        $buildArguments += "--dart-define=STAGE00_FILES=$Files"
        if ($Thumbnails) { $buildArguments += '--dart-define=STAGE00_THUMBS=true' }
        if ($SlowReads) { $buildArguments += '--dart-define=STAGE00_SLOW_READS=true' }
        if ($Offline) { $buildArguments += '--dart-define=STAGE00_OFFLINE=true' }
        if ($Transfers) { $buildArguments += '--dart-define=STAGE00_TRANSFERS=true' }
    } elseif ($EmptyTransfers) {
        $buildArguments += '--dart-define=STAGE00_EMPTY_TRANSFERS=true'
    }
    if ($videoDefine) { $buildArguments += $videoDefine }
    if ($ExportFixture) { $buildArguments += '--dart-define=STAGE00_EXPORT_FIXTURE=true' }
    & flutter @buildArguments
    if ($LASTEXITCODE -ne 0) { throw 'The fixture APK did not build.' }
    $apk = "build/app/outputs/flutter-apk/app-$buildMode.apk"
    $manifest = & $aapt.FullName dump badging $apk
    if ($LASTEXITCODE -ne 0 -or !($manifest -match "^package: name='$([regex]::Escape($package))' ")) {
        throw 'The APK was not verified as the isolated Stage 00 package. Installation stopped.'
    }

    & adb -s $Device install -r $apk
    if ($LASTEXITCODE -ne 0) { throw 'ADB refused the isolated package update.' }
    if ($ExportFixture) {
        & adb -s $Device shell pm grant $package android.permission.READ_EXTERNAL_STORAGE
        if ($LASTEXITCODE -ne 0) { throw 'The isolated legacy export needs storage permission.' }
        & adb -s $Device shell pm grant $package android.permission.WRITE_EXTERNAL_STORAGE
        if ($LASTEXITCODE -ne 0) { throw 'The isolated legacy export needs storage permission.' }
    }
    & adb -s $Device shell am force-stop $package
    $launchArguments = @('shell', 'am', 'start', '-n', "$package/com.matehfields.organessonium.MainActivity")
    if ($isProfile) { $launchArguments += @('--ez', 'enable-dart-profiling', 'true') }
    & adb -s $Device @launchArguments
    if ($LASTEXITCODE -ne 0) { throw 'ADB could not start the isolated package.' }

    $uri = $null
    for ($attempt = 0; $attempt -lt 40 -and !$uri; $attempt++) {
        Start-Sleep -Milliseconds 500
        $fixturePid = (& adb -s $Device shell pidof $package).Trim()
        if (!$fixturePid) { continue }
        $lines = & adb -s $Device logcat -d "--pid=$fixturePid" -s flutter
        $found = [regex]::Match(($lines -join "`n"), 'Dart VM service is listening on (http://127\.0\.0\.1:\d+/[^\s]*)')
        if ($found.Success) { $uri = [uri]$found.Groups[1].Value }
    }
    if (!$uri) { throw 'The isolated app did not announce a Dart VM service.' }
    $localPort = (& adb -s $Device forward tcp:0 "tcp:$($uri.Port)").Trim()
    if ($LASTEXITCODE -ne 0 -or $localPort -notmatch '^\d+$') { throw 'Could not forward the fixture VM port.' }
    $localVm = [uri]::new("http://127.0.0.1:$localPort$($uri.AbsolutePath)")

    if ($isProfile) {
        "Local VM Service: $localVm"
    } else {
        try {
            & flutter drive --no-pub "--use-existing-app=$localVm" --driver tool/stage00_driver.dart --target $target
            if ($LASTEXITCODE -ne 0) { throw 'The isolated smoke test failed.' }
        } finally {
            & adb -s $Device forward --remove "tcp:$localPort"
        }
    }
} finally {
    Pop-Location
}
