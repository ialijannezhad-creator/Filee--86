<# 
.SYNOPSIS
  Builds the Windows installer Filee-<version>-win-Setup.exe (Filee's own, src/Filee.Setup) and, with -Portable, the
  portable zip, into -OutputDir.

.DESCRIPTION
  Without -PublishDir the app is published first (Release, self-contained, -p:FileeRelease=true) into
  publish/win-x64, together with the Windows 11 Explorer menu extension (build-explorer-menu.ps1), the bundled
  small engines rhwp and 7-Zip and the Microsoft C++ runtime DLLs next to rhwp.exe and Filee.exe
  (fetch-engines.ps1); the large engines are downloaded by the app (engines.json).

  Setup itself (src/Filee.Setup) is published as one self-contained, trimmed program (no .NET needed on the PC);
  build/tools/make-setup.cs appends the publish folder to it as an LZMA payload with a SHA-256 manifest, and the
  engines Setup offers from EngineDownloads. The portable zip adds filee.portable beside Filee.exe; the installer
  payload does not include this marker.

.PARAMETER Runtime
  win-x64 (default) or win-arm64. The ARM64 build (Filee-<version>-win-arm64-Setup.exe and -Portable.zip) has an ARM64
  Setup, Explorer menu DLL, rhwp, 7-Zip and Unhwp library (fetch-engines.ps1 -Runtime win-arm64, which fails while
  the ARM64 rhwp and Unhwp builds are not pinned yet). They link the C runtime statically: no Microsoft C++ runtime
  DLLs are copied. With -PublishDir and -SetupProgram from an ARM64 build it signs and packs on an x64 PC too
  (build/sign-release.ps1); -CheckOnly runs the ARM64 Setup, so it needs Windows on ARM.

.PARAMETER CertificateThumbprint
  Signs the release (build/sign-windows.ps1): the programs in the publish folder that come unsigned, the Setup
  program (it becomes uninstall.exe) and, after the payload is appended, Setup.exe. The release workflow builds
  without it; build/sign-release.ps1 signs its output on a PC signed in to SimplySign.

.PARAMETER CheckOnly
  Builds Setup around a stub app (fast compression) and runs it in a sandbox: install, update and uninstall into a
  scratch folder with its own registry file, nothing on the PC is touched (CI).

.EXAMPLE
  pwsh build/build-installer.ps1
  pwsh build/build-installer.ps1 -Version 2.0.0 -Portable
  pwsh build/build-installer.ps1 -Version 2.0.0 -Portable -PublishDir app -SetupProgram Filee.Setup.exe -CertificateThumbprint <sha1>
  pwsh build/build-installer.ps1 -CheckOnly
#>
[CmdletBinding()]
param(
    [string]$Version,
    [string]$PublishDir,
    [string]$SetupProgram,
    [string]$OutputDir = (Join-Path $PSScriptRoot '..\Releases'),
    [switch]$Portable,
    [string]$CertificateThumbprint,
    [switch]$CheckOnly,
    [ValidateSet('win-x64', 'win-arm64', 'win-x86')][string]$Runtime = 'win-x64'
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$cache = Join-Path $PSScriptRoot '.cache'

function Invoke-Checked([string]$what, [scriptblock]$command) {
    & $command
    if ($LASTEXITCODE -ne 0) { throw "$what failed with exit code $LASTEXITCODE" }
}

if (-not $Version) {
    $Version = ([xml](Get-Content (Join-Path $root 'Directory.Build.props'))).Project.PropertyGroup.Version | Where-Object { $_ } | Select-Object -First 1
}
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$OutputDir = (Resolve-Path $OutputDir).Path

if ($CheckOnly) {
    $check = Join-Path $cache 'installer-check'
    Remove-Item $check -Recurse -Force -ErrorAction SilentlyContinue
    $PublishDir = Join-Path $check 'app'
    New-Item -ItemType Directory -Force -Path (Join-Path $PublishDir 'cli'), (Join-Path $PublishDir 'engines\rhwp') | Out-Null
    Set-Content (Join-Path $PublishDir 'Filee.exe') 'stub' -NoNewline
    Set-Content (Join-Path $PublishDir 'cli\filee.cmd') "@`"%~dp0..\filee-cli.exe`" %*" -Encoding ascii
    Set-Content (Join-Path $PublishDir 'engines\rhwp\rhwp.exe') 'stub' -NoNewline
    $OutputDir = $check
}
elseif (-not $PublishDir) {
    $PublishDir = Join-Path $root "publish\$Runtime"
    Remove-Item $PublishDir -Recurse -Force -ErrorAction SilentlyContinue
    $native = @()
    if ($Runtime -eq 'win-x86') {
        $natives = Join-Path $cache 'win-x86-native'
        $rhwp = Join-Path $natives 'rhwp\rhwp.exe'
        $unhwp = Join-Path $natives 'unhwp\unhwp.dll'
        foreach ($file in $rhwp, $unhwp) {
            if (-not (Test-Path $file)) { throw "The x86 native engine is missing: $file. Run build/build-native.py with --target i686-pc-windows-msvc first." }
        }
        $native = @("-p:UnhwpNativeLibrary=$unhwp")
    }
    elseif ($Runtime -eq 'win-arm64') {
        $natives = Join-Path $cache 'win-arm64-native'
        & (Join-Path $PSScriptRoot 'fetch-engines.ps1') -Runtime $Runtime -Only unhwp -Destination $natives
        $native = @("-p:UnhwpNativeLibrary=$(Join-Path $natives 'unhwp\unhwp.dll')")
    }
    $readyToRun = if ($Runtime -eq 'win-x86') { 'false' } else { 'true' }
    Invoke-Checked 'dotnet publish' {
        dotnet publish (Join-Path $root 'src\Filee.App\Filee.App.csproj') -c Release -r $Runtime --self-contained `
            "-p:Version=$Version" "-p:PublishReadyToRun=$readyToRun" -p:FileeRelease=true @native -o $PublishDir
    }
    Invoke-Checked 'dotnet publish (cli)' {
        dotnet publish (Join-Path $root 'src\Filee.Cli\Filee.Cli.csproj') -c Release -r $Runtime --self-contained `
            "-p:Version=$Version" "-p:PublishReadyToRun=$readyToRun" -p:FileeRelease=true @native -o $PublishDir
    }
    Get-ChildItem $PublishDir -Filter 'lib*.pdb' | Remove-Item
    New-Item -ItemType Directory -Force -Path (Join-Path $PublishDir 'cli') | Out-Null
    Set-Content (Join-Path $PublishDir 'cli\filee.cmd') "@`"%~dp0..\filee-cli.exe`" %*" -Encoding ascii
    if ($Runtime -eq 'win-x86') {
        $rhwpDestination = Join-Path $PublishDir 'engines\rhwp'
        New-Item -ItemType Directory -Force -Path $rhwpDestination | Out-Null
        Copy-Item -Path (Join-Path $cache 'win-x86-native\rhwp\*') -Destination $rhwpDestination -Recurse -Force
        & (Join-Path $PSScriptRoot 'fetch-engines.ps1') -Runtime $Runtime -Only 7zip -Destination (Join-Path $PublishDir 'engines')
    }
    else {
        $architecture = $Runtime.Substring(4)
        & (Join-Path $PSScriptRoot 'build-explorer-menu.ps1') -Destination $PublishDir -Version $Version -Architecture $architecture
        $runtimeTo = @{}
        if ($Runtime -eq 'win-x64') { $runtimeTo = @{ RuntimeTo = $PublishDir } }
        & (Join-Path $PSScriptRoot 'fetch-engines.ps1') -Runtime $Runtime -Only rhwp, 7zip -Destination (Join-Path $PublishDir 'engines') @runtimeTo
    }
}
$PublishDir = (Resolve-Path $PublishDir).Path
if (-not (Test-Path (Join-Path $PublishDir 'Filee.exe'))) { throw "Filee.exe is missing in $PublishDir" }
if (-not $CheckOnly) {
    $required = if ($Runtime -eq 'win-x64') { 'vcruntime140.dll', 'engines\rhwp\msvcp140.dll', 'engines\rhwp\vcruntime140.dll' } elseif ($Runtime -eq 'win-arm64') { @('unhwp.dll') } elseif ($Runtime -eq 'win-x86') { @('unhwp.dll', 'engines\rhwp\rhwp.exe') } else { @() }
    foreach ($dll in $required) {
        if (-not (Test-Path (Join-Path $PublishDir $dll))) { throw "$dll is missing in $PublishDir (see fetch-engines.ps1)" }
    }
    foreach ($file in 'uninstall.exe', 'uninstall.json', 'unins000.exe') {
        if (Test-Path (Join-Path $PublishDir $file)) { throw "$file must not be in $PublishDir" }
    }
}

if (-not $SetupProgram) {
    $setupFolder = Join-Path $cache 'setup'
    Remove-Item $setupFolder -Recurse -Force -ErrorAction SilentlyContinue
    Invoke-Checked 'dotnet publish (setup)' {
        dotnet publish (Join-Path $root 'src\Filee.Setup\Filee.Setup.csproj') -c Release -r $Runtime -p:FileeSetupPublish=true `
            "-p:Version=$Version" -o $setupFolder
    }
    $SetupProgram = Join-Path $setupFolder 'Filee.Setup.exe'
}
$SetupProgram = (Resolve-Path $SetupProgram).Path

$sign = if ($CertificateThumbprint -and -not $CheckOnly) { Join-Path $PSScriptRoot 'sign-windows.ps1' }
if ($sign) {
    & $sign -Path $PublishDir, $SetupProgram -CertificateThumbprint $CertificateThumbprint
}

$prefix = if ($Runtime -eq 'win-x64') { "Filee-$Version-win" } else { "Filee-$Version-$Runtime" }
$setupExe = Join-Path $OutputDir "$prefix-Setup.exe"
Write-Host "pack installer $Version"
$fast = @(if ($CheckOnly) { '--fast' })
Push-Location $root
try {
    # MSVC's x86 developer environment prepends the 32-bit dotnet host to PATH. The packer itself must run as
    # a host-architecture process: otherwise it can select the x64 hostfxr from DOTNET_ROOT and fail with
    # 0x800700C1 before the x86 payload is packed. Use the x64 host explicitly on 64-bit Windows.
    $dotnetExe = if ($env:ProgramW6432) { Join-Path $env:ProgramW6432 'dotnet\dotnet.exe' } else { (Get-Command dotnet).Source }
    if (-not (Test-Path $dotnetExe)) { throw "The .NET host was not found: $dotnetExe" }
    # dotnet run launches a generated apphost; make sure that child resolves the same x64 hostfxr,
    # rather than the x86 dotnet host prepended by the MSVC developer environment.
    $dotnetDirectory = Split-Path $dotnetExe -Parent
    $previousPath = $env:PATH
    $previousDotnetRoot = $env:DOTNET_ROOT
    $previousDotnetRootX64 = $env:DOTNET_ROOT_X64
    $previousDotnetRootX86 = $env:DOTNET_ROOT_X86
    $previousDotnetHostPath = $env:DOTNET_HOST_PATH
    $previousMSBuildRuntimeType = $env:MSBuildRuntimeType
    try {
        $env:PATH = "$dotnetDirectory;$previousPath"
        $env:DOTNET_ROOT = $dotnetDirectory
        $env:DOTNET_ROOT_X64 = $dotnetDirectory
        # MSVC's x86 environment may export an x86 DOTNET_HOST_PATH / DOTNET_ROOT_X86.
        # The packer is a host tool and must execute with the runner's x64 .NET host,
        # independently of the x86 target payload being assembled.
        $env:DOTNET_HOST_PATH = $dotnetExe
        Remove-Item Env:DOTNET_ROOT_X86 -ErrorAction SilentlyContinue
        Remove-Item Env:MSBuildRuntimeType -ErrorAction SilentlyContinue
        # The native HWP build uses the x86 MSVC environment. Force the file-based packer project itself to AnyCPU so its DLL can be loaded by the x64 host process.
        Invoke-Checked 'make-setup' { & $dotnetExe run --no-cache -p:UseAppHost=false -p:Platform=AnyCPU -p:PlatformTarget=AnyCPU build/tools/make-setup.cs -- $SetupProgram $PublishDir $Version $setupExe "--runtime=$Runtime" @fast }
    }
    finally {
        $env:PATH = $previousPath
        if ($null -eq $previousDotnetRoot) { Remove-Item Env:DOTNET_ROOT -ErrorAction SilentlyContinue } else { $env:DOTNET_ROOT = $previousDotnetRoot }
        if ($null -eq $previousDotnetRootX64) { Remove-Item Env:DOTNET_ROOT_X64 -ErrorAction SilentlyContinue } else { $env:DOTNET_ROOT_X64 = $previousDotnetRootX64 }
        if ($null -eq $previousDotnetRootX86) { Remove-Item Env:DOTNET_ROOT_X86 -ErrorAction SilentlyContinue } else { $env:DOTNET_ROOT_X86 = $previousDotnetRootX86 }
        if ($null -eq $previousDotnetHostPath) { Remove-Item Env:DOTNET_HOST_PATH -ErrorAction SilentlyContinue } else { $env:DOTNET_HOST_PATH = $previousDotnetHostPath }
        if ($null -eq $previousMSBuildRuntimeType) { Remove-Item Env:MSBuildRuntimeType -ErrorAction SilentlyContinue } else { $env:MSBuildRuntimeType = $previousMSBuildRuntimeType }
    }
}
finally {
    Pop-Location
}
if (-not (Test-Path $setupExe)) { throw "make-setup did not write $setupExe" }
if ($sign) {
    & $sign -Path $setupExe -CertificateThumbprint $CertificateThumbprint
}

if ($CheckOnly) {
    $sandbox = Join-Path $check 'sandbox'
    function Invoke-Setup([string]$exe, [string[]]$arguments) {
        $process = Start-Process -FilePath $exe -ArgumentList ($arguments + @('/VERYSILENT', '/SUPPRESSMSGBOXES', "/SANDBOX=`"$sandbox`"")) -Wait -PassThru
        if ($process.ExitCode -ne 0) {
            Get-ChildItem (Join-Path $sandbox 'Temp') -Filter '*.log' -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_.FullName }
            throw "$(Split-Path $exe -Leaf) $arguments failed with exit code $($process.ExitCode)"
        }
    }
    $installed = Join-Path $sandbox 'Program Files\Filee'
    Invoke-Setup $setupExe @('/MERGETASKS=desktopicon')
    foreach ($file in 'Filee.exe', 'cli\filee.cmd', 'engines\rhwp\rhwp.exe', 'uninstall.exe', 'uninstall.json') {
        if (-not (Test-Path (Join-Path $installed $file))) { throw "Setup did not install $file" }
    }
    $registry = Get-Content (Join-Path $sandbox 'registry.json') -Raw
    if ($registry -notmatch 'C8686E06-8327-40A2-B0F7-3DEDD61D9248\}_is1' -or $registry -notmatch 'uninstall\.exe') { throw 'Setup did not write the uninstall entry' }
    if (-not (Test-Path (Join-Path $sandbox 'Public\Desktop\Filee.lnk'))) { throw 'Setup did not create the desktop shortcut' }
    Invoke-Setup $setupExe @()
    Invoke-Setup (Join-Path $installed 'uninstall.exe') @()
    if (Test-Path $installed) { throw "The uninstaller left $installed" }
    if ((Get-Content (Join-Path $sandbox 'registry.json') -Raw) -match '_is1') { throw 'The uninstaller left the uninstall entry' }
    Write-Host "Setup installs, updates and uninstalls (sandbox: $sandbox)"
    return
}

$files = @($setupExe)
if ($Portable) {
    $zip = Join-Path $OutputDir "$prefix-Portable.zip"
    Remove-Item $zip -ErrorAction SilentlyContinue
    Write-Host "zip  $zip"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($PublishDir, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
    $archive = [System.IO.Compression.ZipFile]::Open($zip, [System.IO.Compression.ZipArchiveMode]::Update)
    try {
        if (-not $archive.GetEntry('filee.portable')) { $null = $archive.CreateEntry('filee.portable') }
    }
    finally { $archive.Dispose() }
    $files += $zip
}

$sums = Join-Path $OutputDir $(if ($Runtime -eq 'win-x64') { "Filee-$Version-SHA256SUMS.txt" } else { "$prefix-SHA256SUMS.txt" })
$files | ForEach-Object { "$((Get-FileHash $_ -Algorithm SHA256).Hash.ToLowerInvariant())  $(Split-Path $_ -Leaf)" } |
    Set-Content $sums -Encoding ascii
Get-Item ($files + $sums) | Format-Table Name, Length
