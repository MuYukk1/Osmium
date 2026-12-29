[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Architecture,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$SdkVersion
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$source = (Get-Location).ProviderPath
if ($env:EnvironmentInitialized -ne '1' -or $env:RepoRoot -ine $source -or
    $env:Platform -ine $Architecture -or $env:Configuration -ine 'Release') {
    throw 'WinUI build environment was not initialized for the requested target.'
}

function Get-WinUIBuildTool {
    param([string]$Uri, [string]$Destination, [string]$Hash, [string]$Algorithm)
    $oldPreference = $ProgressPreference
    try {
        $ProgressPreference = 'SilentlyContinue'
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try {
                Invoke-WebRequest -UseBasicParsing -Uri $Uri -OutFile $Destination -TimeoutSec 600
                break
            } catch {
                if ($attempt -eq 3) { throw }
            }
        }
    } finally { $ProgressPreference = $oldPreference }
    if ((Get-FileHash -LiteralPath $Destination -Algorithm $Algorithm).Hash -ine $Hash) {
        throw "Unexpected $Algorithm for $Uri"
    }
}

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$tools = Join-Path $source '.tools'
$null = New-Item -ItemType Directory -Path $tools -Force
$nuget = Join-Path $tools 'nuget.exe'
Get-WinUIBuildTool -Uri 'https://dist.nuget.org/win-x86-commandline/v8.0.1/nuget.exe' -Destination $nuget -Algorithm SHA256 -Hash '9D5477E6945035F9200391F20E42446590F8EAB173A0FEF5DD34C00E6F2E67B7'

Add-Type -AssemblyName System.IO.Compression.FileSystem
$sdks = [ordered]@{
    x64 = 'cce1dc5cfb2c5b73ddd9d3658f6009deb85be3a58dbec44a6dfe3910bb32b044ad2fc6bb28c77aded70c73270a204d207fe790dcb82ffca6c7b42c1335b51c21'
    x86 = 'b7c5aa90b8b87c86637afc94344ea7a1f5f1aeb65a28eed7c53c26b802be4e27d5c99ac2eecf42bd22f9457345b2049930304f1762f5ef07cf28e4a26cbab9b9'
}
foreach ($arch in $sdks.Keys) {
    $archive = Join-Path $tools "sdk-$arch.zip"
    $install = Join-Path $source '.dotnet'
    if ($arch -ceq 'x86') { $install = Join-Path $install 'x86' }
    $uri = "https://builds.dotnet.microsoft.com/dotnet/Sdk/$sdkVersion/dotnet-sdk-$sdkVersion-win-$arch.zip"
    Get-WinUIBuildTool -Uri $uri -Destination $archive -Hash $sdks[$arch] -Algorithm SHA512
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $install)
    Remove-Item -LiteralPath $archive -Force
}

$config = Join-Path $source 'NuGet.config'
$settings = @'
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <config>
    <clear />
    <add key="globalPackagesFolder" value=".\packages" />
    <add key="repositoryPath" value=".\packages" />
  </config>
  <fallbackPackageFolders><clear /></fallbackPackageFolders>
  <disabledPackageSources><clear /></disabledPackageSources>
  <packageSources>
    <clear />
    <add key="WinUI.Dependencies" value="https://pkgs.dev.azure.com/shine-oss/microsoft-ui-xaml/_packaging/WinUI-Dependencies/nuget/v3/index.json" />
    <add key="packagestore" value="PackageStore" />
  </packageSources>
</configuration>
'@
[IO.File]::WriteAllText($config, $settings, [Text.UTF8Encoding]::new($false))
$componentVersions = @'
<Project>
  <PropertyGroup>
    <MicrosoftWindowsAppSDKFoundationTransportPackagePackageVersion>2.6.6-experimental</MicrosoftWindowsAppSDKFoundationTransportPackagePackageVersion>
    <MicrosoftFrameworkUdkPackageVersion>2.6.6-experimentalm2</MicrosoftFrameworkUdkPackageVersion>
    <MicrosoftProjectReunionInteractiveExperiencesTransportPackagePackageVersion>2.6.6-experimental</MicrosoftProjectReunionInteractiveExperiencesTransportPackagePackageVersion>
    <MicrosoftWindowsAppSDKBasePackagePackageVersion>2.0.4</MicrosoftWindowsAppSDKBasePackagePackageVersion>
    <MicrosoftInternalWinUIDetailsPackageVersion>2.6.6-experimentalm2</MicrosoftInternalWinUIDetailsPackageVersion>
    <MicrosoftWindowsAppSDKFoundationPackagePackageVersion>2.3.12</MicrosoftWindowsAppSDKFoundationPackagePackageVersion>
    <MicrosoftWindowsAppSDKInteractiveExperiencesPackagePackageVersion>2.1.8</MicrosoftWindowsAppSDKInteractiveExperiencesPackagePackageVersion>
  </PropertyGroup>
</Project>
'@
[IO.File]::WriteAllText((Join-Path $source 'WindowsAppSDK.PackageVersion.props'), $componentVersions, [Text.UTF8Encoding]::new($false))
$packages = @('packages.config', 'packages.x86.config', 'packages.x64.config')
if ($Architecture -eq 'arm64') { $packages += 'packages.arm64.config' }
$packages += @(
    'controls\dev\dll\packages.config',
    'perf\packages.OSS.config',
    'eng\RestoreComponentDependencies.csproj',
    'eng\BuildGenXbfForMSBuild\BuildGenXbfForMSBuild.csproj',
    'XamlCompilerPublic.csproj'
)
foreach ($project in $packages) {
    $path = Join-Path $source $project
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing WinUI input $project" }
    Write-Output "Restoring WinUI dependencies for $project"
    & $nuget restore $path -ConfigFile $config -PackagesDirectory $env:NUGET_PACKAGES -NonInteractive -Verbosity quiet
    if ($LASTEXITCODE) { throw "WinUI dependency restore failed for $project" }
}
