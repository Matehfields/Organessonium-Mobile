param(
    [Parameter(Mandatory = $true)]
    [string]$DesktopRoot,
    [string]$Dart = 'C:\flutter\bin\dart.bat'
)
$ErrorActionPreference = 'Stop'
$taskRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$desktopProject = (Resolve-Path (Join-Path $DesktopRoot 'Organessonium/Organessonium/Organessonium.csproj')).Path
$output = Join-Path $taskRoot 'build/metadata-interop'
New-Item -ItemType Directory -Path $output -Force | Out-Null
$source = [System.Security.SecurityElement]::Escape((Join-Path $PSScriptRoot 'metadata_interop/Program.cs'))
$reference = [System.Security.SecurityElement]::Escape($desktopProject)
$project = Join-Path $output 'MetadataInterop.csproj'
@"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net10.0-windows10.0.19041.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings><Nullable>enable</Nullable>
    <UseWPF>true</UseWPF><RuntimeIdentifier>win-x64</RuntimeIdentifier><SelfContained>true</SelfContained>
  </PropertyGroup>
  <ItemGroup><Compile Include="$source" Link="Program.cs" /><ProjectReference Include="$reference" /></ItemGroup>
</Project>
"@ | Set-Content -LiteralPath $project -Encoding utf8
Push-Location $taskRoot
try {
    & $Dart run tool/metadata_interop.dart encode (Join-Path $output 'dart.json')
    if ($LASTEXITCODE -ne 0) { throw 'Dart encoding failed.' }
    & dotnet run --project $project -c Release -p:PublishSingleFile=false "-p:PublishDir=$(Join-Path $output 'desktop-publish/')" -- (Join-Path $output 'dart.json') (Join-Path $output 'csharp.json') (Join-Path $output 'key-vector.json')
    if ($LASTEXITCODE -ne 0) { throw 'C# interoperability failed.' }
    & $Dart run tool/metadata_interop.dart verify (Join-Path $output 'csharp.json')
    if ($LASTEXITCODE -ne 0) { throw 'Dart verification failed.' }
    Copy-Item -LiteralPath (Join-Path $output 'key-vector.json') -Destination (Join-Path $taskRoot 'test/fixtures/metadata-key-vector.json')
} finally { Pop-Location }
