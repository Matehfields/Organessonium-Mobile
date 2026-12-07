[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$Device,
    [Parameter(Mandatory)] [string]$Apk,
    [Parameter(Mandatory)] [string]$OutputDirectory,
    [ValidateRange(1, 10)] [int]$Repetitions = 3,
    [ValidateSet(0, 50, 500, 5000)] [int[]]$Files = @(500, 5000),
    [ValidateSet('grid', 'list')] [string]$ViewMode = 'grid'
)

$ErrorActionPreference = 'Stop'
$fixture = 'com.matehfields.organessonium.stage00'
$apkPath = (Resolve-Path -LiteralPath $Apk).Path
$output = [IO.Path]::GetFullPath($OutputDirectory)
$session = Join-Path $PSScriptRoot 'stage00_session.ps1'

function Invoke-Device([string[]]$Command) {
    $result = & adb -s $Device @Command
    if ($LASTEXITCODE -ne 0) { throw "ADB command failed ($($Command[0]))." }
    return $result
}

function Assert-FixtureForeground {
    $activities = Invoke-Device @('shell', 'dumpsys', 'activity', 'activities')
    $window = Invoke-Device @('shell', 'dumpsys', 'window', 'policy')
    if (!($activities -match 'ResumedActivity.*com\.matehfields\.organessonium\.stage00/') -or
        ($window -match 'showing=true|mIsShowing=true')) {
        throw 'The unlocked fixture must stay in the foreground.'
    }
}

function Read-Conditions {
    $battery = Invoke-Device @('shell', 'dumpsys', 'battery')
    $connectivity = Invoke-Device @('shell', 'dumpsys', 'connectivity')
    return [ordered]@{
        battery = @($battery -match '^\s*(AC powered|USB powered|status|level|temperature):')
        defaultNetwork = [bool]($connectivity -match 'Active default network: \d+')
        wifiEnabled = [string](Invoke-Device @('shell', 'settings', 'get', 'global', 'wifi_on'))
        airplaneMode = [string](Invoke-Device @('shell', 'settings', 'get', 'global', 'airplane_mode_on'))
    }
}

function Read-CpuTicks([string]$ProcessId) {
    $stat = [string](& adb -s $Device shell cat "/proc/$ProcessId/stat" 2>$null)
    if ($LASTEXITCODE -ne 0 -or $stat -notmatch '^\d+ \(.+\) ') { return $null }
    $fields = $stat.Substring($stat.LastIndexOf(')') + 2).Split(' ', [StringSplitOptions]::RemoveEmptyEntries)
    if ($fields.Count -lt 13) { return $null }
    return [long]$fields[11] + [long]$fields[12]
}

$sdk = $env:ANDROID_HOME
if (!$sdk) {
    $properties = Join-Path $PSScriptRoot '../android/local.properties'
    $sdk = ((Get-Content -LiteralPath $properties) -match '^sdk.dir=') -replace '^sdk.dir=', '' -replace '\\\\', '\'
}
$aapt = Get-ChildItem (Join-Path $sdk 'build-tools') -Filter 'aapt2.exe' -Recurse |
    Sort-Object FullName -Descending | Select-Object -First 1
if (!$aapt) { throw 'Android SDK aapt2 is required.' }
$manifest = & $aapt.FullName dump badging $apkPath
if ($LASTEXITCODE -ne 0 -or !($manifest -match "^package: name='$([regex]::Escape($fixture))' ")) {
    throw 'Expected the isolated fixture APK.'
}
$archive = [IO.Compression.ZipFile]::OpenRead($apkPath)
try {
    if (!($archive.Entries.FullName -match '^lib/[^/]+/libapp\.so$')) {
        throw 'Expected an AOT Profile fixture APK.'
    }
} finally {
    $archive.Dispose()
}
$display = Invoke-Device @('shell', 'dumpsys', 'window', 'displays')
if (!($display -match '\bcur=1080x1920\b')) { throw 'This gesture sequence uses a 1080 × 1920 portrait viewport.' }
[IO.Directory]::CreateDirectory($output) | Out-Null
Invoke-Device @('install', '-r', $apkPath) | Out-Host
Invoke-Device @('shell', 'am', 'force-stop', $fixture) | Out-Null
Invoke-Device @('shell', 'am', 'start', '-n', "$fixture/com.matehfields.organessonium.MainActivity",
    '--ez', 'enable-dart-profiling', 'true') | Out-Null

$vm = $null
for ($attempt = 0; $attempt -lt 30 -and !$vm; $attempt++) {
    Start-Sleep -Milliseconds 600
    $processId = [string](& adb -s $Device shell pidof $fixture)
    if ($processId -notmatch '^\d+$') { continue }
    $log = Invoke-Device @('logcat', '-d', "--pid=$processId", '-s', 'flutter')
    $match = [regex]::Match(($log -join "`n"), 'Dart VM [Ss]ervice[^\r\n]*(http://127\.0\.0\.1:\d+/[^\s]*)')
    if ($match.Success) { $vm = [uri]$match.Groups[1].Value }
}
if (!$vm) { throw 'No profile VM service was found for the fixture.' }
$forwardPort = [string](Invoke-Device @('forward', 'tcp:0', "tcp:$($vm.Port)"))
if ($forwardPort -notmatch '^\d+$') { throw 'Unable to forward the fixture VM service.' }
$localVm = [uri]"http://127.0.0.1:$forwardPort$($vm.AbsolutePath)"
try {
    Assert-FixtureForeground
    $deviceInfo = [ordered]@{
        model = [string](Invoke-Device @('shell', 'getprop', 'ro.product.model'))
        android = [string](Invoke-Device @('shell', 'getprop', 'ro.build.version.release'))
        density = @(Invoke-Device @('shell', 'wm', 'density'))
        fontScale = [string](Invoke-Device @('shell', 'settings', 'get', 'system', 'font_scale'))
        apkSha256 = (Get-FileHash -LiteralPath $apkPath -Algorithm SHA256).Hash
    }
    $deviceInfo | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output 'device.json') -Encoding utf8
    & $session -VmService $localVm -Action Stop -OutputFile (Join-Path $output 'startup.json')
    foreach ($round in 1..$Repetitions) {
        foreach ($count in $Files) {
            Assert-FixtureForeground
            Invoke-Device @('shell', 'input', 'tap', '130', '1810') | Out-Null
            & $session -VmService $localVm -Action Library -Files $count -ViewMode $ViewMode | Out-Null
            Start-Sleep -Seconds 2
            $name = "$ViewMode-$count-$round"
            $before = Read-Conditions
            & $session -VmService $localVm -Action Start -Scenario $name
            $cpuStart = Read-CpuTicks $processId
            Invoke-Device @('shell', 'for i in 1 2 3 4; do input swipe 520 1440 520 720 360; input swipe 520 720 520 1440 360; input swipe 930 990 150 990 420; input swipe 150 990 930 990 420; done') | Out-Null
            Start-Sleep -Seconds 2
            $cpuEnd = Read-CpuTicks $processId
            Assert-FixtureForeground
            & $session -VmService $localVm -Action Stop -OutputFile (Join-Path $output "$name.json")
            $observations = [ordered]@{
                before = $before
                after = Read-Conditions
                cpuTicks = if ($null -ne $cpuStart -and $null -ne $cpuEnd) { $cpuEnd - $cpuStart }
                memory = @((Invoke-Device @('shell', 'dumpsys', 'meminfo', $fixture)) -match '^\s*(TOTAL|Native Heap|Dalvik Heap)\s')
            }
            $observations | ConvertTo-Json -Depth 4 |
                Set-Content -LiteralPath (Join-Path $output "$name-device.json") -Encoding utf8
        }
    }
} finally {
    Invoke-Device @('forward', '--remove', "tcp:$forwardPort") | Out-Null
}
