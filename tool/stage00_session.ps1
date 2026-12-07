[CmdletBinding()]
param(
    [Parameter(Mandatory)] [uri]$VmService,
    [Parameter(Mandatory)] [ValidateSet('Start', 'Stop', 'Probe', 'Library')] [string]$Action,
    [string]$Scenario = 'navigation',
    [string]$OutputFile = '.codex_tmp/stage00-metrics.json',
    [ValidateSet(0, 50, 500, 5000)] [int]$Files = 50,
    [ValidateSet('grid', 'list')] [string]$ViewMode = 'grid'
)

$ErrorActionPreference = 'Stop'
if (!$VmService.IsLoopback -or $VmService.Scheme -notin @('http', 'https')) {
    throw 'Use the local HTTP URI printed by flutter run.'
}
$serviceRoot = [uri]($VmService.GetLeftPart([UriPartial]::Path).TrimEnd('/') + '/')

function Invoke-StageVm([string]$Method, [hashtable]$Arguments = @{}) {
    $query = ($Arguments.GetEnumerator() | ForEach-Object {
        [uri]::EscapeDataString($_.Key) + '=' + [uri]::EscapeDataString([string]$_.Value)
    }) -join '&'
    $endpoint = [uri]::new($serviceRoot, "$Method`?$query")
    try {
        $response = Invoke-RestMethod -Uri $endpoint -TimeoutSec 10
    } catch {
        throw "VM service request '$Method' failed. Check that the local profile session is running."
    }
    if ($response.error) {
        throw "VM service request '$Method' was rejected ($($response.error.code))."
    }
    if ($null -ne $response.result) { return $response.result }
    return $response
}

$mainIsolate = $null
foreach ($isolate in (Invoke-StageVm 'getVM').isolates) {
    $candidate = Invoke-StageVm 'getIsolate' @{ isolateId = $isolate.id }
    if ($candidate.extensionRPCs -contains 'ext.organessonium.benchmarkStop') {
        $mainIsolate = $candidate
        break
    }
}
if (!$mainIsolate) { throw 'No Organessonium benchmark isolate was found.' }

$arguments = @{ isolateId = $mainIsolate.id }
if ($Action -eq 'Library') {
    if ($mainIsolate.extensionRPCs -notcontains 'ext.organessonium.fixtureLibrary') {
        throw 'Catalog changes are only available in the isolated fixture.'
    }
    $arguments.count = $Files
    $arguments.mode = $ViewMode
    Invoke-StageVm 'ext.organessonium.fixtureLibrary' $arguments
    return
}

if ($Action -eq 'Probe') {
    if ($mainIsolate.extensionRPCs -notcontains 'ext.organessonium.fixtureError') {
        throw 'The failure probe is only available in the isolated fixture.'
    }
    $result = Invoke-StageVm 'ext.organessonium.fixtureError' $arguments
    if ($result.scheduled) { 'Synthetic Dart failure scheduled.' }
    return
}

try {
    $memory = Invoke-StageVm 'getMemoryUsage' $arguments
    foreach ($field in @('heapUsage', 'heapCapacity', 'externalUsage')) {
        if ($null -ne $memory.$field) { $arguments[$field] = $memory.$field }
    }
} catch {
    Write-Warning 'The VM service did not provide a Dart heap sample.'
}

if ($Action -eq 'Start') {
    $arguments.scenario = $Scenario
    $result = Invoke-StageVm 'ext.organessonium.benchmarkStart' $arguments
    'Measurement started: ' + $result.started
    return
}

$result = Invoke-StageVm 'ext.organessonium.benchmarkStop' $arguments
$destination = [IO.Path]::GetFullPath($OutputFile)
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination)) | Out-Null
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $destination -Encoding utf8
'Measurement saved: ' + $destination
