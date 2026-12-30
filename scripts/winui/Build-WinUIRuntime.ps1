[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Architecture,
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory)][ValidateSet('2.7.0')][string]$Version
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$revision = '1b5b1a0ccc05ce5c8b5931dc303666975b57f498'
$architecture = $Architecture.ToLowerInvariant()
$sdkVersion = '8.0.428'
$patch = Join-Path $PSScriptRoot "$Version-graphics.patch"
$restore = Join-Path $PSScriptRoot 'Restore-WinUIInputs.ps1'
$releaseScratch = Join-Path $PSScriptRoot 'ReleaseScratch.targets'
$inputId = "$revision/$architecture/$((Get-FileHash -LiteralPath $patch).Hash)/$((Get-FileHash -LiteralPath $PSCommandPath).Hash)/$((Get-FileHash -LiteralPath $restore).Hash)/$((Get-FileHash -LiteralPath $releaseScratch).Hash)"
$target = [IO.Path]::GetFullPath($Destination)
$runtime = Join-Path $target 'Microsoft.ui.xaml.dll'
$manifest = Join-Path $target 'winui-build.json'
$license = Join-Path $target 'LICENSE.txt'
$notices = Join-Path $target 'NOTICE.txt'
$files = [ordered]@{
    'src/dxaml/xcp/dxaml/dllsrv/winrt/Microsoft.UI.Xaml.Common.rc' = @('c3ffa2f8b3665aa771a8ec0c2586debdbf527f7d', 'da9c442027a0a47676f02581bed3f9f0d5337bfd')
    'src/dxaml/xcp/plat/win/desktop/D3D11DeviceInstance.cpp' = @('197b2a97a6c0ca21d0e5bac1beae7084f498bce8', '420e8bde9c507e941fab274c3700c29355f079b4')
    'src/dxaml/xcp/components/animation/ConnectedAnimation.cpp' = @('4aaf1c4355a28f34b251877f394da00f3fb2bf1e', '9f457320e2919f22a7aecaa617aedade30b92470')
}

function Assert-WinUIArchitecture([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw 'Missing DOS header' }
        $reader.BaseStream.Position = 60
        $offset = $reader.ReadUInt32()
        if ($offset -lt 64 -or $offset -gt $reader.BaseStream.Length - 26) { throw 'Invalid PE offset' }
        $reader.BaseStream.Position = $offset
        $expected = if ($architecture -eq 'arm64') { 0xaa64 } else { 0x8664 }
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $expected) {
            throw "Invalid native WinUI binary for $architecture"
        }
        $reader.BaseStream.Position = $offset + 22
        if (($reader.ReadUInt16() -band 0x2000) -eq 0 -or $reader.ReadUInt16() -ne 0x20b) {
            throw 'Expected a 64-bit WinUI DLL'
        }
    } finally { $reader.Dispose() }
}

function Invoke-WinUIGit {
    & git -c core.autocrlf=false -c core.longpaths=true -c http.version=HTTP/1.1 @args
    if ($LASTEXITCODE -ne 0) { throw 'Unable to prepare the pinned WinUI source' }
}

if ((Test-Path -LiteralPath $manifest) -and (Test-Path -LiteralPath $runtime) -and
    (Test-Path -LiteralPath $license) -and (Test-Path -LiteralPath $notices)) {
    $existing = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
    if ($existing.source -ceq $inputId -and $existing.sha256 -ceq (Get-FileHash -LiteralPath $runtime).Hash) {
        Assert-WinUIArchitecture $runtime
        Write-Output "WinUI $Version $architecture graphics fixes already built"
        return
    }
}

$installer = [Environment]::GetFolderPath('ProgramFilesX86')
$vswhere = Join-Path $installer 'Microsoft Visual Studio\Installer\vswhere.exe'
if (!(Test-Path -LiteralPath $vswhere -PathType Leaf)) { throw 'WinUI requires Visual Studio 2022 or later with MSBuild and C++ tools.' }
$components = @('Microsoft.Component.MSBuild', 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64', 'Microsoft.VisualStudio.Component.VC.ATL')
$components += @('Microsoft.VisualStudio.Component.VC.Runtimes.x86.x64.Spectre', 'Microsoft.VisualStudio.Component.VC.ATL.Spectre')
if ($architecture -eq 'arm64') {
    $components += @('Microsoft.VisualStudio.Component.VC.Tools.ARM64', 'Microsoft.VisualStudio.Component.VC.ATL.ARM64',
        'Microsoft.VisualStudio.Component.VC.Runtimes.ARM64.Spectre', 'Microsoft.VisualStudio.Component.VC.ATL.ARM64.Spectre')
}
$vs = & $vswhere -products '*' -version '[17.0,18.0)' -latest -requires @components -property installationPath
if (!$vs) {
    $vs = & $vswhere -products '*' -version '[17.0,)' -prerelease -latest -requires @components -property installationPath
}
if ($LASTEXITCODE -ne 0 -or !$vs) {
    throw "Missing Visual Studio C++ components for WinUI ($architecture). Check the WinUI src/.vsconfig prerequisites, especially $($components -join ', ')."
}
$devcmd = Join-Path $vs 'Common7\Tools\VsDevCmd.bat'
if (!(Test-Path -LiteralPath $devcmd -PathType Leaf)) { throw 'Visual Studio developer command prompt not found.' }

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).ProviderPath.TrimEnd('\')
if ($env:GITHUB_ACTIONS -eq 'true' -and $env:RUNNER_TEMP -and (Test-Path -LiteralPath $env:RUNNER_TEMP -PathType Container)) {
    $runnerTemp = (Resolve-Path -LiteralPath $env:RUNNER_TEMP).ProviderPath.TrimEnd('\')
    $systemDrive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($tempRoot))
    $runnerDrive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($runnerTemp))
    if ($runnerDrive.AvailableFreeSpace -gt $systemDrive.AvailableFreeSpace) { $tempRoot = $runnerTemp }
    Write-Output "WinUI scratch $tempRoot. Free space in GiB: system=$([math]::Floor($systemDrive.AvailableFreeSpace / 1GB)), runner=$([math]::Floor($runnerDrive.AvailableFreeSpace / 1GB))"
}
$leaf = 'mux-' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
$scratch = Join-Path $tempRoot $leaf
$null = New-Item -Path $scratch -ItemType Directory
$oldCL = $env:CL
Push-Location -LiteralPath $scratch
try {
    $compress = Join-Path $env:SystemRoot 'System32\compact.exe'
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($scratch))
    $reduceSpace = $drive.AvailableFreeSpace -lt 48GB
    if ($reduceSpace -and (Test-Path -LiteralPath $compress) -and $drive.DriveFormat -eq 'NTFS') {
        & $compress /C /Q $scratch | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Temporary WinUI build compression was not available' }
    }
    Invoke-WinUIGit init --quiet
    Invoke-WinUIGit fetch --quiet --no-tags --depth=1 https://github.com/microsoft/microsoft-ui-xaml.git $revision
    if ((Invoke-WinUIGit rev-parse FETCH_HEAD) -cne $revision) { throw 'Unexpected WinUI source revision' }
    Invoke-WinUIGit checkout --quiet --detach $revision
    foreach ($name in $files.Keys) {
        if ((Invoke-WinUIGit rev-parse ":$name") -cne $files[$name][0]) { throw "WinUI source mismatch in $name" }
    }
    Invoke-WinUIGit apply --index --whitespace=error $patch
    if (@(Invoke-WinUIGit diff --cached --name-only).Count -ne $files.Count) { throw 'Unexpected WinUI changes' }
    foreach ($name in $files.Keys) {
        if ((Invoke-WinUIGit rev-parse ":$name") -cne $files[$name][1]) { throw "WinUI patch mismatch in $name" }
    }

    $parser = 'src/dxaml/xcp/core/Parser/CollectionInitializationStringParser.cpp'
    if ((Invoke-WinUIGit hash-object --no-filters $parser) -cne '17a9eb26cfd891b540870eae459eb3a744deeb6a') {
        throw 'Unexpected WinUI parser source'
    }
    $path = Join-Path $scratch $parser
    $text = [IO.File]::ReadAllText($path, [Text.Encoding]::GetEncoding(1252))
    [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
    if ((Invoke-WinUIGit hash-object --no-filters $parser) -cne '9f42d34ef9db0ddbe7c4cc497f97424e96c3b59e') {
        throw 'Unexpected WinUI parser encoding'
    }
    $source = Join-Path $scratch 'src'
    $init = Join-Path $source 'init.cmd'
    $lines = [IO.File]::ReadAllLines($init)
    $filtered = @($lines | Where-Object { $_ -notmatch 'GenerateTestPfx\.ps1|^xcopy .*winui\.natvis|^doskey /macrofile=' })
    if ($filtered.Count -ne $lines.Count - 3) { throw 'Unexpected WinUI initialization steps' }
    [IO.File]::WriteAllLines($init, [string[]]$filtered, [Text.UTF8Encoding]::new($false))
    if ($source -match '[\s&!()]') {
        $source = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($source).ShortPath
    }
    if ($source -match '[\s&!()]') { throw 'WinUI requires a Windows temporary path without spaces' }
    Set-Location -LiteralPath $source
    Copy-Item -LiteralPath $restore -Destination (Join-Path $source 'Restore-WinUIInputs.ps1')
    if ($reduceSpace) {
        $env:ForceImportAfterCppTargets = Join-Path $source 'ReleaseScratch.targets'
        Copy-Item -LiteralPath $releaseScratch -Destination $env:ForceImportAfterCppTargets
    }
    $env:OSMIUM_VSDEVCMD = $devcmd
    $env:NUGET_PACKAGES = Join-Path $source 'packages'
    $env:NUGET_HTTP_CACHE_PATH = Join-Path $source '.nuget-cache'
    $env:DOTNET_CLI_HOME = Join-Path $source '.cli-home'
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    $env:CL = '/MP2 /utf-8'
    $env:MSBUILDDISABLENODEREUSE = '1'
    $env:MSBuildSDKsPath = Join-Path $source ".dotnet\sdk\$sdkVersion\Sdks"
    $env:DOTNET_MSBUILD_SDK_RESOLVER_CLI_DIR = Join-Path $source '.dotnet'
    $env:MSBuildEnableWorkloadResolver = 'false'
    $env:MSBuildExtensionsPath = $null
    $env:MSBUILD_EXE_PATH = $null
    $env:VisualStudioVersion = $null
    $env:DevEnvDir = $null
    $env:EnvironmentInitialized = $null
    $steps = @(
        ('call "%OSMIUM_VSDEVCMD%" -no_logo -host_arch=amd64 -arch=' + $architecture),
        ('call init.cmd ' + $architecture + 'fre /envonly /nopgo /notitle'),
        ('powershell.exe -NoProfile -NonInteractive -File Restore-WinUIInputs.ps1 -Architecture ' + $architecture + ' -SdkVersion ' + $sdkVersion),
        'call Build.cmd mux /muxfinal /restore /b'
    )
    & $env:ComSpec /d /c ($steps -join ' && ')
    if ($LASTEXITCODE -ne 0) { throw "Native WinUI $architecture build failed" }
    $built = Join-Path $source "BuildOutput\packaging\Release\runtimes\win10-$architecture\native\Microsoft.ui.xaml.dll"
    if (!(Test-Path -LiteralPath $built -PathType Leaf)) {
        throw "WinUI produced no native runtime at $built. Check the MSBuild output above."
    }
    Assert-WinUIArchitecture $built
    $null = New-Item -Path $target -ItemType Directory -Force
    Copy-Item -LiteralPath $built -Destination $runtime -Force
    Copy-Item -LiteralPath (Join-Path $scratch 'LICENSE') -Destination $license -Force
    Copy-Item -LiteralPath (Join-Path $source 'NOTICE.md') -Destination $notices -Force
    $hash = (Get-FileHash -LiteralPath $runtime).Hash
    if ($hash -cne (Get-FileHash -LiteralPath $built).Hash) { throw 'WinUI copy did not match the build output' }
    $data = [ordered]@{ source = $inputId; sha256 = $hash; fixes = @(13474, 11532, 13037) } | ConvertTo-Json
    [IO.File]::WriteAllText($manifest, $data, [Text.UTF8Encoding]::new($false))
    Write-Output "WinUI $Version $architecture graphics runtime SHA256 $hash"
} finally {
    $env:CL = $oldCL
    Pop-Location
    $resolved = (Resolve-Path -LiteralPath $scratch).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -ieq $tempRoot -and
        [IO.Path]::GetFileName($resolved) -ceq $leaf -and $leaf -match '^mux-[0-9a-f]{12}$' -and
        !((Get-Item -LiteralPath $resolved -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $resolved -Force -Recurse -ErrorAction Continue
    }
}
