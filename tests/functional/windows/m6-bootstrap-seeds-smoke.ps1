param(
  [string]$NixBinDir = 'nix-current\bin'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location -Path $PSScriptRoot

function Assert-ElevatedAdmin {
  $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'This smoke must run from an elevated (Administrator) PowerShell session.'
  }
}

function Resolve-DaemonExe {
  param([Parameter(Mandatory = $true)][string]$BinDir)

  $preferred = Join-Path $BinDir 'nix-daemon-windows.exe'
  if (Test-Path $preferred) {
    return $preferred
  }

  $fallback = Join-Path $BinDir 'nix-daemon.exe'
  if (Test-Path $fallback) {
    return $fallback
  }

  $candidates = @($preferred, $fallback)
  throw "Could not find daemon binary. Checked: $($candidates -join ', ')"
}

function Assert-DaemonSupportsServiceFlags {
  param([Parameter(Mandatory = $true)][string]$DaemonPath)

  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $helpOutput = & $DaemonPath '--help' 2>&1 | Out-String
    $helpExit = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $old
  }

  if ($helpOutput -notmatch '--install-service' -or $helpOutput -notmatch '--uninstall-service') {
    throw "Daemon binary does not expose required service flags (--install-service/--uninstall-service). --help exit=${helpExit}: $DaemonPath"
  }
}

function Invoke-CapturedCommand {
  param(
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][string]$FilePath,
    [Parameter(Mandatory = $true)][string[]]$ArgumentList
  )

  Write-Host "=== $Label ==="
  Write-Host ("CMD: {0} {1}" -f $FilePath, ($ArgumentList -join ' '))

  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $output = & $FilePath @ArgumentList 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $old
  }

  Write-Host "EXIT=$exitCode"
  Write-Host $output
  if ($exitCode -ne 0) {
    throw "$Label failed with exit code $exitCode"
  }
  return $output
}

function Get-ServiceSnapshot {
  $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='nix-daemon'" -ErrorAction SilentlyContinue
  if (-not $service) {
    return $null
  }
  return $service
}

function Assert-ServiceInstalled {
  $service = Get-ServiceSnapshot
  if (-not $service) {
    throw 'Service nix-daemon was not found'
  }
  if ($service.State -ne 'Running') {
    throw "Expected nix-daemon service State=Running, got: $($service.State)"
  }
  if ($service.StartMode -ne 'Auto') {
    throw "Expected nix-daemon StartMode=Auto, got: $($service.StartMode)"
  }
  if ($service.StartName -ne 'LocalSystem') {
    throw "Expected nix-daemon StartName=LocalSystem, got: $($service.StartName)"
  }
}

function Get-BuildOutputPath {
  param([Parameter(Mandatory = $true)][string]$OutputText)

  $lines = ($OutputText -split "`r?`n") | Where-Object { $_.Trim().Length -gt 0 }
  $reversed = @($lines)
  [array]::Reverse($reversed)
  foreach ($line in $reversed) {
    $trim = $line.Trim()
    if ($trim -match '^[A-Za-z]:\\' -or $trim -match '^/[^ ]+') {
      return $trim
    }
  }
  throw 'Could not find build output path in nix-build output'
}

function Resolve-StorePathForHostAccess {
  param([Parameter(Mandatory = $true)][string]$StorePath)

  if ($StorePath -match '^/nix/store/') {
    return ($StorePath -replace '^/nix/store', 'C:\ProgramData\nix\store').Replace('/', '\')
  }
  return $StorePath
}

function Test-LocalUserAbsent {
  param([Parameter(Mandatory = $true)][string]$Name)

  try {
    $null = Get-LocalUser -Name $Name -ErrorAction Stop
    return $false
  }
  catch {
    return $true
  }
}

function Test-FirewallRulePresent {
  param([Parameter(Mandatory = $true)][string]$RuleName)

  try {
    $rule = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction Stop
    return $null -ne $rule
  }
  catch {
    return $false
  }
}

function Assert-ServiceTeardown {
  $afterUninstall = Get-ServiceSnapshot
  if ($afterUninstall) {
    throw "Expected service nix-daemon to be removed, but it still exists (State=$($afterUninstall.State))"
  }
  Write-Host 'ASSERT: service removed'

  if (-not (Test-LocalUserAbsent -Name 'nix-builder')) {
    throw 'Expected local user nix-builder to be removed'
  }
  Write-Host 'ASSERT: nix-builder user removed'

  if (Test-FirewallRulePresent -RuleName 'nix_builder_block_outbound') {
    throw 'Expected firewall rule nix_builder_block_outbound to be removed'
  }
  Write-Host 'ASSERT: firewall rule removed'
}

Assert-ElevatedAdmin

if (-not (Test-Path $NixBinDir)) {
  throw "Nix bin path not found: $NixBinDir"
}

$daemonExe = Resolve-DaemonExe -BinDir $NixBinDir
Assert-DaemonSupportsServiceFlags -DaemonPath $daemonExe
$nixBuildExe = Join-Path $NixBinDir 'nix-build.exe'
if (-not (Test-Path $nixBuildExe)) {
  throw "nix-build.exe not found at $nixBuildExe"
}

$vsHash = 'bf287d4f6e9ac7c97ec40c7a145d17da9c0af8c6178066205302e56d1840da66'
$vsUrl = 'https://download.visualstudio.microsoft.com/download/pr/5011a9cc-e8ef-42cb-ad72-87de1031accc/bf287d4f6e9ac7c97ec40c7a145d17da9c0af8c6178066205302e56d1840da66/vs_Setup.exe'
$runId = '{0}-{1}' -f ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$vsExprPath = Join-Path $PSScriptRoot "m6-vs-fod-$runId.nix"
$msysExprPath = Join-Path $PSScriptRoot "m6-msys-coreutils-$runId.nix"
$serviceInstalled = $false
$serviceRemoved = $false

$vsExpr = @'
builtins.derivation {
  name = "m6-vs-setup-__RUN_ID__";
  system = builtins.currentSystem;
  __noChroot = true;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows";
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [
    "/D"
    "/Q"
    "/C"
    "C:\\Windows\\System32\\curl.exe -fL __VS_URL__ -o \"%out%\""
  ];
  outputHashAlgo = "sha256";
  outputHashMode = "flat";
  outputHash = "__VS_HASH__";
}
'@

$msysExpr = @'
let
  msys2Runtime = builtins.derivation {
    name = "m6-msys2-runtime-__RUN_ID__.pkg.tar.zst";
    system = builtins.currentSystem;
    __noChroot = true;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    builder = "C:\\Windows\\System32\\cmd.exe";
    args = [
      "/D"
      "/Q"
      "/C"
      "C:\\Windows\\System32\\curl.exe -fL https://mirror.msys2.org/msys/x86_64/msys2-runtime-3.6.9-1-x86_64.pkg.tar.zst -o \"%out%\""
    ];
    outputHashAlgo = "sha256";
    outputHashMode = "flat";
    outputHash = "b7cf3a7a423b78c2fb6752859075381b7fa52ffad2d8d66778f49c04dcf50312";
  };
  gccLibs = builtins.derivation {
    name = "m6-gcc-libs-__RUN_ID__.pkg.tar.zst";
    system = builtins.currentSystem;
    __noChroot = true;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    builder = "C:\\Windows\\System32\\cmd.exe";
    args = [
      "/D"
      "/Q"
      "/C"
      "C:\\Windows\\System32\\curl.exe -fL https://mirror.msys2.org/msys/x86_64/gcc-libs-15.2.0-1-x86_64.pkg.tar.zst -o \"%out%\""
    ];
    outputHashAlgo = "sha256";
    outputHashMode = "flat";
    outputHash = "d77e7228e596283cb5fbdcba67bbf9c3abd4bc3e21fc225a9752c0c8cdc8b91d";
  };
  gmp = builtins.derivation {
    name = "m6-gmp-__RUN_ID__.pkg.tar.zst";
    system = builtins.currentSystem;
    __noChroot = true;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    builder = "C:\\Windows\\System32\\cmd.exe";
    args = [
      "/D"
      "/Q"
      "/C"
      "C:\\Windows\\System32\\curl.exe -fL https://mirror.msys2.org/msys/x86_64/gmp-6.3.0-2-x86_64.pkg.tar.zst -o \"%out%\""
    ];
    outputHashAlgo = "sha256";
    outputHashMode = "flat";
    outputHash = "f84536138e618d47a1df2da83916cfebbd449f159ffad52f994a71060a41cf34";
  };
  libiconv = builtins.derivation {
    name = "m6-libiconv-__RUN_ID__.pkg.tar.zst";
    system = builtins.currentSystem;
    __noChroot = true;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    builder = "C:\\Windows\\System32\\cmd.exe";
    args = [
      "/D"
      "/Q"
      "/C"
      "C:\\Windows\\System32\\curl.exe -fL https://mirror.msys2.org/msys/x86_64/libiconv-1.19-1-x86_64.pkg.tar.zst -o \"%out%\""
    ];
    outputHashAlgo = "sha256";
    outputHashMode = "flat";
    outputHash = "0fa55ea2a6ccf97cf8c58b24b2615815e15e16e6e4e888091c263c2c83c5313d";
  };
  libintl = builtins.derivation {
    name = "m6-libintl-__RUN_ID__.pkg.tar.zst";
    system = builtins.currentSystem;
    __noChroot = true;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    builder = "C:\\Windows\\System32\\cmd.exe";
    args = [
      "/D"
      "/Q"
      "/C"
      "C:\\Windows\\System32\\curl.exe -fL https://mirror.msys2.org/msys/x86_64/libintl-0.22.5-1-x86_64.pkg.tar.zst -o \"%out%\""
    ];
    outputHashAlgo = "sha256";
    outputHashMode = "flat";
    outputHash = "336d66b9d95cf9c1804958f8e260762a3e83bf158ed5981f783bc772a31073cf";
  };
  coreutils = builtins.derivation {
    name = "m6-coreutils-__RUN_ID__.pkg.tar.zst";
    system = builtins.currentSystem;
    __noChroot = true;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    builder = "C:\\Windows\\System32\\cmd.exe";
    args = [
      "/D"
      "/Q"
      "/C"
      "C:\\Windows\\System32\\curl.exe -fL https://mirror.msys2.org/msys/x86_64/coreutils-8.32-5-x86_64.pkg.tar.zst -o \"%out%\""
    ];
    outputHashAlgo = "sha256";
    outputHashMode = "flat";
    outputHash = "62dfee1c39fd15f99c39802b35e82643bc14fffc16d6c76d4001caa385ec77e3";
  };
in
builtins.derivation {
  name = "m6-msys-coreutils-smoke-__RUN_ID__";
  system = builtins.currentSystem;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows";
  PATHEXT = ".COM;.EXE;.BAT;.CMD";
  builder = "C:\\Windows\\System32\\cmd.exe";
  msys2_runtime = msys2Runtime;
  gcc_libs = gccLibs;
  gmp_pkg = gmp;
  libiconv_pkg = libiconv;
  libintl_pkg = libintl;
  coreutils_pkg = coreutils;
  args = [
    "/D"
    "/Q"
    "/C"
    "setlocal EnableExtensions && mkdir \"%out%\\usr\" && C:\\Windows\\System32\\tar.exe -xf \"%msys2_runtime%\" -C \"%out%\" && C:\\Windows\\System32\\tar.exe -xf \"%gcc_libs%\" -C \"%out%\" && C:\\Windows\\System32\\tar.exe -xf \"%gmp_pkg%\" -C \"%out%\" && C:\\Windows\\System32\\tar.exe -xf \"%libiconv_pkg%\" -C \"%out%\" && C:\\Windows\\System32\\tar.exe -xf \"%libintl_pkg%\" -C \"%out%\" && C:\\Windows\\System32\\tar.exe -xf \"%coreutils_pkg%\" -C \"%out%\" && \"%out%\\usr\\bin\\cat.exe\" --version > \"%out%\\coreutils-version.txt\""
  ];
}
'@

$vsExpr = $vsExpr -replace '__RUN_ID__', $runId
$vsExpr = $vsExpr -replace '__VS_URL__', $vsUrl
$vsExpr = $vsExpr -replace '__VS_HASH__', $vsHash
$msysExpr = $msysExpr -replace '__RUN_ID__', $runId

Set-Content -LiteralPath $vsExprPath -Value $vsExpr -Encoding Ascii
Set-Content -LiteralPath $msysExprPath -Value $msysExpr -Encoding Ascii

try {
  Invoke-CapturedCommand -Label '1) Uninstall cleanup (idempotent preflight)' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null

  Invoke-CapturedCommand -Label '2) Install service (dev mode)' -FilePath $daemonExe -ArgumentList @('--install-service', '--dev-mode') | Out-Null
  $serviceInstalled = $true
  Assert-ServiceInstalled
  Write-Host 'ASSERT: service exists, running, auto-start, LocalSystem'

  $oldRemote = $env:NIX_REMOTE
  try {
    $env:NIX_REMOTE = 'daemon'

    $vsBuildOutput = Invoke-CapturedCommand -Label '3) Build Visual Studio payload FOD through daemon' -FilePath $nixBuildExe -ArgumentList @(
      '--extra-experimental-features', 'windows-builder',
      '--no-out-link',
      $vsExprPath
    )

    $vsLogicalPath = Get-BuildOutputPath -OutputText $vsBuildOutput
    if ($vsLogicalPath -notlike '/nix/store/*') {
      throw "Expected logical /nix/store path for VS payload, got: $vsLogicalPath"
    }
    $vsHostPath = Resolve-StorePathForHostAccess -StorePath $vsLogicalPath
    if (-not (Test-Path -LiteralPath $vsHostPath -PathType Leaf)) {
      throw "VS payload output file not found: $vsLogicalPath => $vsHostPath"
    }
    $vsItem = Get-Item -LiteralPath $vsHostPath
    if ($vsItem.Length -ne 4459056) {
      throw "VS payload size mismatch: expected 4459056, got $($vsItem.Length)"
    }
    $vsActualHash = (Get-FileHash -LiteralPath $vsHostPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($vsActualHash -ne $vsHash) {
      throw "VS payload hash mismatch: expected $vsHash, got $vsActualHash"
    }
    Write-Host 'ASSERT: VS payload exists, size matches, hash matches'

    $msysBuildOutput = Invoke-CapturedCommand -Label '4) Build MSYS2 coreutils bootstrap closure through daemon' -FilePath $nixBuildExe -ArgumentList @(
      '--extra-experimental-features', 'windows-builder',
      '--no-out-link',
      $msysExprPath
    )

    $msysLogicalPath = Get-BuildOutputPath -OutputText $msysBuildOutput
    if ($msysLogicalPath -notlike '/nix/store/*') {
      throw "Expected logical /nix/store path for MSYS closure, got: $msysLogicalPath"
    }
    $msysHostPath = Resolve-StorePathForHostAccess -StorePath $msysLogicalPath
    if (-not (Test-Path -LiteralPath $msysHostPath -PathType Container)) {
      throw "MSYS closure output directory not found: $msysLogicalPath => $msysHostPath"
    }

    $msysDll = Join-Path $msysHostPath 'usr\bin\msys-2.0.dll'
    if (-not (Test-Path -LiteralPath $msysDll -PathType Leaf)) {
      throw "Expected file missing: $msysDll"
    }
    $catExe = Join-Path $msysHostPath 'usr\bin\cat.exe'
    if (-not (Test-Path -LiteralPath $catExe -PathType Leaf)) {
      throw "Expected file missing: $catExe"
    }
    $coreutilsVersion = Join-Path $msysHostPath 'coreutils-version.txt'
    if (-not (Test-Path -LiteralPath $coreutilsVersion -PathType Leaf)) {
      throw "Expected file missing: $coreutilsVersion"
    }
    $versionText = Get-Content -LiteralPath $coreutilsVersion -Raw
    if ($versionText -notmatch 'coreutils') {
      throw "Expected coreutils marker in version output, got: $versionText"
    }
    Write-Host 'ASSERT: MSYS closure contains msys-2.0.dll, cat.exe, and coreutils version output'
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  Invoke-CapturedCommand -Label '5) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  $serviceInstalled = $false
  Assert-ServiceTeardown
  $serviceRemoved = $true

  Write-Host 'M6 bootstrap seeds smoke passed.'
}
finally {
  Remove-Item -LiteralPath $vsExprPath -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $msysExprPath -Force -ErrorAction SilentlyContinue

  if ($serviceInstalled -and -not $serviceRemoved) {
    try {
      Invoke-CapturedCommand -Label 'Finalizer: uninstall service after failure' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
      Write-Host 'Finalizer: attempted service uninstall after failure path.'
    }
    catch {
      Write-Host "Finalizer warning: service uninstall failed: $($_.Exception.Message)"
    }
  }
}
