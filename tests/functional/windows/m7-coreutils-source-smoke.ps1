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
    $captured = New-Object System.Collections.Generic.List[string]
    & $FilePath @ArgumentList 2>&1 | ForEach-Object {
      $line = "$_"
      $captured.Add($line)
      Write-Host $line
    }
    $exitCode = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $old
  }

  $output = $captured -join [Environment]::NewLine
  if ($output.Length -gt 0) {
    $output += [Environment]::NewLine
  }

  Write-Host "EXIT=$exitCode"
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

function Wait-ServiceAbsent {
  param([int]$TimeoutSeconds = 30)

  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    if (-not (Get-ServiceSnapshot)) {
      return
    }
    Start-Sleep -Milliseconds 500
  }

  $service = Get-ServiceSnapshot
  if ($service) {
    throw "Timed out waiting for nix-daemon service deletion (current State=$($service.State))"
  }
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

$runId = '{0}-{1}' -f ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$exprPath = Join-Path $PSScriptRoot "m7-coreutils-source-$runId.nix"
$serviceInstalled = $false
$serviceRemoved = $false

$coreutilsSha = '394024eda0a5955217ceda9cd1201e65dc8fa3aa29c2951135a49521d57c3cc3'
$packages = @(
  @{ id = 'msys2_runtime'; binding = 'msys2Runtime'; file = 'msys2-runtime-3.6.9-1-x86_64.pkg.tar.zst'; sha256 = 'b7cf3a7a423b78c2fb6752859075381b7fa52ffad2d8d66778f49c04dcf50312' }
  @{ id = 'bash'; binding = 'bashPkg'; file = 'bash-5.3.009-1-x86_64.pkg.tar.zst'; sha256 = 'e193b6e35c4b5397d3603960e4fa4600f2e0bce75ec8c090319e3b59f05d594a' }
  @{ id = 'coreutils'; binding = 'coreutilsPkg'; file = 'coreutils-8.32-5-x86_64.pkg.tar.zst'; sha256 = '62dfee1c39fd15f99c39802b35e82643bc14fffc16d6c76d4001caa385ec77e3' }
  @{ id = 'make'; binding = 'makePkg'; file = 'make-4.4.1-2-x86_64.pkg.tar.zst'; sha256 = '2408af61717dae87b00c855b132769a125c708907fc94a46bb16dae076113e5c' }
  @{ id = 'gcc'; binding = 'gccPkg'; file = 'gcc-15.2.0-1-x86_64.pkg.tar.zst'; sha256 = '1470497cced1a6b0ab23db0322474e668db470763b6353a545a749d5c5cff391' }
  @{ id = 'binutils'; binding = 'binutilsPkg'; file = 'binutils-2.46-2-x86_64.pkg.tar.zst'; sha256 = '009eb704fa22ec07a63cfc174ee3c5537a4f622039a649d0da35c8bb8f518f4a' }
  @{ id = 'tar'; binding = 'tarPkg'; file = 'tar-1.35-3-x86_64.pkg.tar.zst'; sha256 = '71983bed200c4026cdec157837d989728d3de65e8cf644e03876df41a0f1b7c4' }
  @{ id = 'xz'; binding = 'xzPkg'; file = 'xz-5.8.3-1-x86_64.pkg.tar.zst'; sha256 = '05a0cba55b1d302861e8152c7aa08fb35819af625d79c75bd8502b5e105cd657' }
  @{ id = 'sed'; binding = 'sedPkg'; file = 'sed-4.9-1-x86_64.pkg.tar.zst'; sha256 = '3748af28f69e946ec5a42e6670c9bbf6da7352dc93baaa537f69e99c5483b9fc' }
  @{ id = 'grep'; binding = 'grepPkg'; file = 'grep-1~3.0-7-x86_64.pkg.tar.zst'; sha256 = '2909b3bbef8d33d66980339fb7bd2d3d9145bae0f04191e6671df39868aea427' }
  @{ id = 'gawk'; binding = 'gawkPkg'; file = 'gawk-5.4.0-1-x86_64.pkg.tar.zst'; sha256 = '618c817ac25bf81d7541d7284cff2ab6043fcf966a1ffa5638ac698a4d985076' }
  @{ id = 'findutils'; binding = 'findutilsPkg'; file = 'findutils-4.10.0-2-x86_64.pkg.tar.zst'; sha256 = 'ed3ce5a8684156dd90c98e50e34cb988867ad1462efc3c6f58170ca244d7c161' }
  @{ id = 'diffutils'; binding = 'diffutilsPkg'; file = 'diffutils-3.12-1-x86_64.pkg.tar.zst'; sha256 = '7902c8ce3d4dd69a0f5e98dc9d5c83c17b23314ba486169db57ef6e2835ce3b6' }
  @{ id = 'gmp'; binding = 'gmpPkg'; file = 'gmp-6.3.0-2-x86_64.pkg.tar.zst'; sha256 = 'f84536138e618d47a1df2da83916cfebbd449f159ffad52f994a71060a41cf34' }
  @{ id = 'libiconv'; binding = 'libiconvPkg'; file = 'libiconv-1.19-1-x86_64.pkg.tar.zst'; sha256 = '0fa55ea2a6ccf97cf8c58b24b2615815e15e16e6e4e888091c263c2c83c5313d' }
  @{ id = 'libintl'; binding = 'libintlPkg'; file = 'libintl-0.22.5-1-x86_64.pkg.tar.zst'; sha256 = '336d66b9d95cf9c1804958f8e260762a3e83bf158ed5981f783bc772a31073cf' }
  @{ id = 'gcc_libs'; binding = 'gccLibsPkg'; file = 'gcc-libs-15.2.0-1-x86_64.pkg.tar.zst'; sha256 = 'd77e7228e596283cb5fbdcba67bbf9c3abd4bc3e21fc225a9752c0c8cdc8b91d' }
  @{ id = 'isl'; binding = 'islPkg'; file = 'isl-0.27-1-x86_64.pkg.tar.zst'; sha256 = 'cdd0a4ce0bf0d9e3f3eff2b770b8143e09e126a614de8b55bb5d30fc596b92d1' }
  @{ id = 'mpc'; binding = 'mpcPkg'; file = 'mpc-1.4.1-1-x86_64.pkg.tar.zst'; sha256 = '0f5073ec2e8be265854ee3c7cb1079b5e8e02264d53e659d8414988c6c182f16' }
  @{ id = 'mpfr'; binding = 'mpfrPkg'; file = 'mpfr-4.2.2-1-x86_64.pkg.tar.zst'; sha256 = '8f1b6c17c53e00494a488e03dfdf8fc742027ed03a5bd7b1b3a6a33f595a7498' }
  @{ id = 'zlib'; binding = 'zlibPkg'; file = 'zlib-1.3.2-1-x86_64.pkg.tar.zst'; sha256 = 'a04aa79996c57f0db936be66cf94326d7e67e9cd8dbffe4cf6e97693d0a1d9ef' }
  @{ id = 'msys2_runtime_devel'; binding = 'msys2RuntimeDevelPkg'; file = 'msys2-runtime-devel-3.6.9-1-x86_64.pkg.tar.zst'; sha256 = '2550405abd5e1703287ef2fff6bbd768cf92f9c8d593cfe5a6441c1836527aa6' }
  @{ id = 'w32api_runtime'; binding = 'w32apiRuntimePkg'; file = 'msys2-w32api-runtime-14.0.0.r0.g9b3dd0125-1-x86_64.pkg.tar.zst'; sha256 = 'a9c5c922f5191f7e73333ea2d5392811282387986b9cb7f94a7c9156f717d4b3' }
  @{ id = 'windows_default_manifest'; binding = 'windowsDefaultManifestPkg'; file = 'windows-default-manifest-6.4-2-x86_64.pkg.tar.zst'; sha256 = '865a33d80d4e88f9aee66a755c51fa4bb0d4241063fcf72e6d0738b7c90b6a33' }
  @{ id = 'zstd'; binding = 'zstdPkg'; file = 'zstd-1.5.7-1-x86_64.pkg.tar.zst'; sha256 = '7b8ab77828c5a1efe53ebc53e3ea9d719bfbd609bf4c810eaa88d626188ed407' }
  @{ id = 'liblzma'; binding = 'liblzmaPkg'; file = 'liblzma-5.8.3-1-x86_64.pkg.tar.zst'; sha256 = '63e778c1724dfa165394ca0c021ee399cffb7be7a1c8ff43ec2a1341aaf5d8fa' }
  @{ id = 'libpcre'; binding = 'libpcrePkg'; file = 'libpcre-8.45-5-x86_64.pkg.tar.zst'; sha256 = 'b4dc2eb7795cbacaa683101d720fa67f536262497a1d89934a58f5dab8d17d17' }
  @{ id = 'libreadline'; binding = 'libreadlinePkg'; file = 'libreadline-8.3.003-1-x86_64.pkg.tar.zst'; sha256 = 'f78e11a496010305fb80b6804518d5c1257794fc87bc8caaf8c4a65d7a983dec' }
  @{ id = 'libzstd'; binding = 'libzstdPkg'; file = 'libzstd-1.5.7-1-x86_64.pkg.tar.zst'; sha256 = '5e370b2e725a0a7e5ff58d84653c9a0cd5a10b9cfe930f2d949a28ad2a11c1f2' }
  @{ id = 'ncurses'; binding = 'ncursesPkg'; file = 'ncurses-6.6-1-x86_64.pkg.tar.zst'; sha256 = '15748b99784cdafc4916c21f81a55d46b93f59b7c92840acc14ea7717df1c42f' }
)

$pkgBindings = @()
$bootstrapSeedAttrs = @()
$seedAttrs = @()
$bootstrapPackageIds = @(
  'msys2_runtime',
  'gcc_libs',
  'libiconv',
  'libintl',
  'libreadline',
  'ncurses',
  'liblzma',
  'libzstd',
  'zlib',
  'zstd',
  'xz',
  'bash',
  'coreutils',
  'tar',
  'sed'
)
$bootstrapExtractSteps = @()
$seedExtractSteps = @()

foreach ($pkg in $packages) {
  $pkgBindings += @"
  $($pkg.binding) = fetchFlat {
    name = "m7-$(($pkg.id) -replace '_', '-').pkg.tar.zst";
    url = "https://mirror.msys2.org/msys/x86_64/$($pkg.file)";
    sha256 = "$($pkg.sha256)";
  };
"@
  if ($bootstrapPackageIds -contains $pkg.id) {
    $bootstrapSeedAttrs += "  pkg_$($pkg.id) = $($pkg.binding);"
    $bootstrapExtractSteps += "echo M7 bootstrap seed extracting $($pkg.id): $($pkg.file)"
    if ($pkg.id -eq 'ncurses') {
      $bootstrapExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% --exclude=usr/lib/terminfo/* --exclude=usr/share/terminfo/* --exclude=usr/share/*"
    }
    elseif ($pkg.id -eq 'gcc') {
      $bootstrapExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% --exclude=usr/share/* --exclude=usr/lib/gcc/*/*/include/c++/* --exclude=usr/lib/gcc/*/*/include/objc/* --exclude=usr/lib/gcc/*/*/include/objc --exclude=usr/lib/gcc/*/*/plugin/* --exclude=usr/lib/gcc/*/*/finclude/* --exclude=usr/bin/*++*.exe --exclude=usr/bin/g++.exe --exclude=usr/bin/c++.exe"
    }
    else {
      $bootstrapExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% --exclude=usr/share/*"
    }
  }
  $seedAttrs += "  pkg_$($pkg.id) = $($pkg.binding);"
  $seedExtractSteps += "echo M7 seed extracting $($pkg.id): $($pkg.file)"
  if ($pkg.id -eq 'ncurses') {
    $seedExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% --exclude=usr/lib/terminfo/* --exclude=usr/share/terminfo/* --exclude=usr/share/*"
  }
  elseif ($pkg.id -eq 'gcc') {
    $seedExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% --exclude=usr/share/* --exclude=usr/lib/gcc/*/*/include/c++/* --exclude=usr/lib/gcc/*/*/include/objc/* --exclude=usr/lib/gcc/*/*/include/objc --exclude=usr/lib/gcc/*/*/plugin/* --exclude=usr/lib/gcc/*/*/finclude/* --exclude=usr/bin/*++*.exe --exclude=usr/bin/g++.exe --exclude=usr/bin/c++.exe"
  }
  elseif ($pkg.id -eq 'w32api_runtime') {
    $seedExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% --exclude=usr/share/* --exclude=usr/lib/w32api/lib*.a"
    $seedExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% usr/lib/w32api/libadvapi32.a usr/lib/w32api/libshell32.a usr/lib/w32api/libuser32.a usr/lib/w32api/libkernel32.a usr/lib/w32api/libuuid.a usr/lib/w32api/libntdll.a usr/lib/w32api/libws2_32.a usr/lib/w32api/libpsapi.a usr/lib/w32api/libbcrypt.a usr/lib/w32api/libcrypt32.a"
  }
  else {
    $seedExtractSteps += "C:\\Windows\\System32\\tar.exe -xf %pkg_$($pkg.id)% -C %out% --exclude=usr/share/*"
  }
}

$bootstrapSeedSteps = @(
  'setlocal EnableExtensions',
  'echo M7 bootstrap seed script started',
  'mkdir %out%\usr',
  'mkdir %out%\tmp'
) + $bootstrapExtractSteps + @(
  '%out%\usr\bin\bash.exe --version > %out%\bootstrap-seed-version.txt'
)
$bootstrapSeedScript = ($bootstrapSeedSteps | ForEach-Object { "$_ || exit /b 1" }) -join "`r`n"

$seedSteps = @(
  'setlocal EnableExtensions',
  'echo M7 seed script started',
  'mkdir %out%\usr',
  'mkdir %out%\tmp',
  'echo M7 seed extracting with Windows tar',
  'set "PATH=C:\Windows\System32;C:\Windows"',
  'set "MSYS=winsymlinks:nativestrict"',
  'set "MSYS2_ARG_CONV_EXCL=*"'
) + $seedExtractSteps + @(
  'set "gccInclude=%out%\usr\lib\gcc\x86_64-pc-cygwin\15.2.0\include"',
  'if exist "%gccInclude%\*intrin.h" del /q "%gccInclude%\*intrin.h"',
  'if exist "%gccInclude%\avx*.h" del /q "%gccInclude%\avx*.h"',
  'if exist "%gccInclude%\amx*.h" del /q "%gccInclude%\amx*.h"',
  'if exist "%gccInclude%\bmi*.h" del /q "%gccInclude%\bmi*.h"',
  'if exist "%gccInclude%\emmintrin.h" del /q "%gccInclude%\emmintrin.h"',
  'if exist "%gccInclude%\xmmintrin.h" del /q "%gccInclude%\xmmintrin.h"',
  'if exist "%gccInclude%\pmmintrin.h" del /q "%gccInclude%\pmmintrin.h"',
  'if exist "%gccInclude%\tmmintrin.h" del /q "%gccInclude%\tmmintrin.h"',
  'if exist "%gccInclude%\smmintrin.h" del /q "%gccInclude%\smmintrin.h"',
  'if exist "%gccInclude%\wmmintrin.h" del /q "%gccInclude%\wmmintrin.h"',
  'if exist "%gccInclude%\immintrin.h" del /q "%gccInclude%\immintrin.h"',
  'if exist "%gccInclude%\x86gprintrin.h" del /q "%gccInclude%\x86gprintrin.h"',
  'echo M7 seed pruned gcc intrinsic headers',
  'if exist "%out%\usr\lib\w32api\lib*.a" dir /b "%out%\usr\lib\w32api\lib*.a"',
  'if exist "%out%\usr\lib\w32api\libwkssvc.a" (echo M7 seed unexpected w32api libwkssvc.a present & exit /b 1)',
  '%bootstrapSeed%\usr\bin\bash.exe --version > %out%\seed-version.txt'
)
$seedScript = ($seedSteps | ForEach-Object { "$_ || exit /b 1" }) -join "`r`n"
$bootstrapSeedAttrText = $bootstrapSeedAttrs -join "`n"
$seedAttrText = $seedAttrs -join "`n"
$pkgBindingText = ($pkgBindings -join "`n") -replace '__RUN_ID__', $runId

$sourceScript = @'
set -euxo pipefail
export PATH=/usr/bin
export MSYSTEM=MSYS
top="$(cygpath -u "$NIX_BUILD_TOP")"
out_u="$(cygpath -u "$out")"
src_tar="$(cygpath -u "$coreutils_src")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
tar -xJf "$src_tar" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M7 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/lib/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  echo "M7 localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M7 headerless PoC: disable Cygwin Win32 locale fallback" "$top/src/lib/localcharset.c"; then
  echo "M7 localcharset patch failed: marker missing"
  exit 1
fi
localename_before="$(grep -c "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c" || true)"
if test "$localename_before" -eq 0; then
  echo "M7 localename patch failed: expected WinNLS guard not found"
  exit 1
fi
sed -i "s/defined WINDOWS_NATIVE || defined __CYGWIN__/defined WINDOWS_NATIVE/g" "$top/src/lib/localename-unsafe.c"
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
  echo "M7 localename patch failed: __CYGWIN__ guard still present"
  exit 1
fi
echo "M7 patched coreutils gnulib Cygwin Win32 locale fallbacks for headerless PoC"
if ! grep -q "#include <string.h>" "$top/src/lib/mbbuf.h"; then
  sed -i "/^#include <stddef.h>$/a #include <string.h>" "$top/src/lib/mbbuf.h"
  echo "M7 patched mbbuf.h to include <string.h> for memmove declaration"
fi
if ! grep -q "M7 headerless PoC: pthread errno fallback" "$top/src/lib/pthread-mutex.c"; then
  sed -i '/^#include <pthread.h>$/a\
#include <errno.h>\
#ifndef ENOTSUP\
# define ENOTSUP EINVAL\
#endif\
/* M7 headerless PoC: pthread errno fallback */' "$top/src/lib/pthread-mutex.c"
fi
if ! grep -q "^#include <errno.h>$" "$top/src/lib/pthread-mutex.c"; then
  echo "M7 pthread-mutex patch failed: errno include missing"
  exit 1
fi
if ! grep -q "M7 headerless PoC: pthread errno fallback" "$top/src/lib/pthread-mutex.c"; then
  echo "M7 pthread-mutex patch failed: marker missing"
  exit 1
fi
echo "M7 patched pthread-mutex errno fallback for headerless PoC"
cd "$top/build"
which gcc || true
gcc --version || true
gcc -v || true
which ld || true
ld --version || true
ls -la /usr/lib /usr/lib/gcc/x86_64-pc-cygwin/15.2.0 /usr/x86_64-pc-cygwin/lib 2>/dev/null || true
cat > "$top/build/m7-cc-probe.c" <<'EOF'
int main(void){return 0;}
EOF
if gcc -v "$top/build/m7-cc-probe.c" -o "$top/build/m7-cc-probe.exe"; then
  :
else
  probe_status=$?
  echo 'M7 gcc probe failed'
  exit "$probe_status"
fi
export ac_cv_header_windows_h=no
export gl_cv_header_windows_h=no
if ! "$top/src/configure" --build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --without-libgmp --without-libintl-prefix --without-libiconv-prefix --without-selinux --enable-no-install-program=uptime; then
  echo 'M7 configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
mkdir -p "$top/build/lib"
cat > "$top/build/lib/windows.h" <<'EOF'
#ifndef M7_WINDOWS_H_STUB
#define M7_WINDOWS_H_STUB
#ifndef WINAPI
# define WINAPI
#endif
#ifndef CALLBACK
# define CALLBACK
#endif
typedef int BOOL;
typedef unsigned int UINT;
typedef unsigned long DWORD;
typedef unsigned short WORD;
typedef unsigned short LANGID;
typedef unsigned long LCID;
#ifndef DRIVE_UNKNOWN
# define DRIVE_UNKNOWN 0
#endif
#ifndef DRIVE_NO_ROOT_DIR
# define DRIVE_NO_ROOT_DIR 1
#endif
#ifndef DRIVE_REMOVABLE
# define DRIVE_REMOVABLE 2
#endif
#ifndef DRIVE_FIXED
# define DRIVE_FIXED 3
#endif
#ifndef DRIVE_REMOTE
# define DRIVE_REMOTE 4
#endif
#ifndef DRIVE_CDROM
# define DRIVE_CDROM 5
#endif
#ifndef DRIVE_RAMDISK
# define DRIVE_RAMDISK 6
#endif
UINT WINAPI GetDriveTypeA(const char *);
#ifndef GetDriveType
# define GetDriveType GetDriveTypeA
#endif
static inline unsigned int GetACP(void) { return 65001u; }
#endif
EOF
make V=1 lib/locale.h lib/string.h lib/stdio.h lib/sys/types.h lib/sys/stat.h lib/fnmatch.h lib/stdcountof.h lib/stddef.h lib/stdbit.h lib/unistr.h lib/unitypes.h lib/unicase.h lib/uninorm.h lib/unictype.h lib/uniwidth.h lib/fts_.h lib/selinux/selinux.h lib/selinux/context.h lib/selinux/label.h lib/uchar.h lib/wchar.h lib/time.h lib/obstack.h lib/pthread.h
BUILT_SOURCES_LIST=$(
  awk '
    /^[[:space:]]*BUILT_SOURCES[[:space:]]*([+:]?=)/ {
      line = $ 0
      sub(/^[[:space:]]*BUILT_SOURCES[[:space:]]*([+:]?=)[[:space:]]*/, "", line)
      while (1) {
        cont = (line ~ /\\[[:space:]]*$/)
        sub(/\\[[:space:]]*$/, "", line)
        print line
        if (!cont) break
        if (getline <= 0) break
        line = $ 0
      }
    }
  ' Makefile \
    | tr ' \t' '\n' \
    | sed -e '/^$/d' -e 's/\r$//' \
    | grep -E '^(lib|src)/' \
    | grep -Ev '[$()%]' \
    | sort -u
)
if test -n "$BUILT_SOURCES_LIST"; then
  # shellcheck disable=SC2086
  make V=1 $BUILT_SOURCES_LIST
else
  echo "M7 prebuild warning: BUILT_SOURCES list empty after parse"
fi
test -f lib/locale.h
test -f lib/string.h
test -f lib/stdio.h
test -f lib/sys/types.h
test -f lib/sys/stat.h
test -f lib/fnmatch.h
test -f lib/stdcountof.h
test -f lib/stddef.h
test -f lib/stdbit.h
test -f lib/unistr.h
test -f lib/unitypes.h
test -f lib/unicase.h
test -f lib/uninorm.h
test -f lib/unictype.h
test -f lib/uniwidth.h
test -f lib/fts_.h
test -f lib/selinux/selinux.h
test -f lib/selinux/context.h
test -f lib/selinux/label.h
test -f lib/uchar.h
test -f lib/wchar.h
test -f lib/time.h
test -f lib/obstack.h
test -f lib/pthread.h
grep -n 'setlocale_null.h' lib/locale.h || true
grep -n 'streq' lib/string.h | head || true
grep -n 'vaszprintf\|vfzprintf' lib/stdio.h | head || true
grep -n 'off64_t' lib/sys/types.h | head || true
grep -n 'S_TYPEISTMO' lib/sys/stat.h || true
grep -n 'FNM_EXTMATCH' lib/fnmatch.h | head || true
grep -n 'stdc_countof\|stdcountof' lib/stdcountof.h | head || true
grep -n 'gl_unreachable' lib/stddef.h | head || true
grep -n 'stdc_' lib/stdbit.h | head || true
grep -n 'unistr' lib/unistr.h | head || true
grep -n 'uint.*_t\|uc_' lib/unitypes.h | head || true
grep -n 'u8_tolower\|uc_tolower' lib/unicase.h | head || true
grep -n 'u8_normalize\|uninorm' lib/uninorm.h | head || true
grep -n 'uc_is' lib/unictype.h | head || true
grep -n 'u8_width\|uc_width' lib/uniwidth.h | head || true
grep -n 'FTS' lib/fts_.h | head || true
grep -n 'getfilecon\|is_selinux_enabled\|security_context_t' lib/selinux/selinux.h lib/selinux/context.h lib/selinux/label.h | head || true
grep -n 'mbszero' lib/uchar.h lib/wchar.h | head || true
grep -n 'timezone_t' lib/time.h | head || true
grep -n 'obstack' lib/obstack.h | head || true
grep -n 'PTHREAD_MUTEX_STALLED\|PTHREAD_MUTEX_ROBUST' lib/pthread.h | head || true
test -f lib/configmake.h
test -f src/version.h
test -f src/version.c
grep -n 'PACKAGE_VERSION\|Version' src/version.h src/version.c | head || true
echo 'M7 generated header presence before make'
for p in lib/config.h config.h lib/setlocale_null.h lib/sys/stat.h lib/string.h lib/locale.h; do
  if test -f "$p"; then
    echo "present: $p"
  else
    echo "missing: $p"
  fi
done
make V=1 -j$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2) CPPFLAGS="-include $top/src/lib/arg-nonnull.h -I$top/build/lib -I$top/src/lib" src/true.exe src/printf.exe
cp src/true.exe src/printf.exe "$out_u/usr/bin/"
"$out_u/usr/bin/printf.exe" --version > "$out_u/coreutils-source-version.txt"
{
  echo coreutils-src-sha256=__COREUTILS_SHA__
  echo gcc-version=$(gcc --version | head -1)
  echo make-version=$(make --version | head -1)
} > "$out_u/build-provenance.txt"
# Coreutils' generated files include read-only artifacts; make the build tree
# removable before the daemon performs post-build cleanup.
chmod -R u+w "$top" || true
'@
$sourceScript = $sourceScript -replace '__COREUTILS_SHA__', $coreutilsSha

$bootstrapSeedScriptEscaped = $bootstrapSeedScript.Replace("''", "'''")
$seedScriptEscaped = $seedScript.Replace("''", "'''")
$sourceScriptEscaped = $sourceScript.Replace("''", "'''")

$exprTemplate = @'
let
  fetchFlat = { name, url, sha256 }:
    builtins.derivation {
      inherit name;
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
        "C:\\Windows\\System32\\curl.exe -fL ${url} -o %out%"
      ];
      outputHashAlgo = "sha256";
      outputHashMode = "flat";
      outputHash = sha256;
    };

  coreutilsSrc = fetchFlat {
    name = "m7-coreutils-9.11.tar.xz";
    url = "https://ftp.gnu.org/gnu/coreutils/coreutils-9.11.tar.xz";
    sha256 = "__COREUTILS_SHA__";
  };

__PKG_BINDINGS__

  bootstrapSeed = builtins.derivation {
    name = "m7-msys2-bootstrap-seed";
    system = builtins.currentSystem;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    PATHEXT = ".COM;.EXE;.BAT;.CMD";
    builder = "C:\\Windows\\System32\\cmd.exe";
__BOOTSTRAP_SEED_ATTRS__
    passAsFile = [ "bootstrapSeedScript" ];
    bootstrapSeedScript = ''
__BOOTSTRAP_SEED_SCRIPT__
'';
    args = [
      "/D"
      "/Q"
      "/C"
      "copy /Y %bootstrapSeedScriptPath% %TEMP%\\m7-bootstrap-seed-script.cmd >NUL && call %TEMP%\\m7-bootstrap-seed-script.cmd && del /q %TEMP%\\m7-bootstrap-seed-script.cmd"
    ];
  };

  seed = builtins.derivation {
    name = "m7-msys2-build-seed";
    system = builtins.currentSystem;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    PATHEXT = ".COM;.EXE;.BAT;.CMD";
    builder = "C:\\Windows\\System32\\cmd.exe";
__SEED_ATTRS__
    bootstrapSeed = bootstrapSeed;
    passAsFile = [ "seedScript" ];
    seedScript = ''
__SEED_SCRIPT__
'';
    args = [
      "/D"
      "/Q"
      "/C"
      "copy /Y %seedScriptPath% %TEMP%\\m7-seed-script.cmd >NUL && call %TEMP%\\m7-seed-script.cmd && del /q %TEMP%\\m7-seed-script.cmd"
    ];
  };
in
builtins.derivation {
  name = "m7-coreutils-source-smoke";
  system = builtins.currentSystem;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows";
  PATHEXT = ".COM;.EXE;.BAT;.CMD";
  builder = "C:\\Windows\\System32\\cmd.exe";
  seed = seed;
  coreutils_src = coreutilsSrc;
  passAsFile = [ "sourceScript" ];
  sourceScript = ''
__SOURCE_SCRIPT__
'';
  args = [
    "/D"
    "/Q"
    "/C"
    "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %sourceScriptPath%"
  ];
}
'@

$expr = $exprTemplate -replace '__RUN_ID__', $runId
$expr = $expr -replace '__COREUTILS_SHA__', $coreutilsSha
$expr = $expr -replace '__PKG_BINDINGS__', $pkgBindingText
$expr = $expr -replace '__BOOTSTRAP_SEED_ATTRS__', $bootstrapSeedAttrText
$expr = $expr -replace '__BOOTSTRAP_SEED_SCRIPT__', $bootstrapSeedScriptEscaped
$expr = $expr -replace '__SEED_ATTRS__', $seedAttrText
$expr = $expr -replace '__SEED_SCRIPT__', $seedScriptEscaped
$expr = $expr -replace '__SOURCE_SCRIPT__', $sourceScriptEscaped

Set-Content -LiteralPath $exprPath -Value $expr -Encoding Ascii

try {
  Invoke-CapturedCommand -Label '1) Uninstall cleanup (idempotent preflight)' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  Wait-ServiceAbsent

  Invoke-CapturedCommand -Label '2) Install service (dev mode)' -FilePath $daemonExe -ArgumentList @('--install-service', '--dev-mode') | Out-Null
  $serviceInstalled = $true
  Assert-ServiceInstalled
  Write-Host 'ASSERT: service exists, running, auto-start, LocalSystem'

  $oldRemote = $env:NIX_REMOTE
  try {
    $env:NIX_REMOTE = 'daemon'

    $buildOutput = Invoke-CapturedCommand -Label '3) Build source-coreutils smoke through daemon' -FilePath $nixBuildExe -ArgumentList @(
      '--extra-experimental-features', 'windows-builder',
      '--max-jobs', '1',
      '--no-out-link',
      $exprPath
    )

    $logicalPath = Get-BuildOutputPath -OutputText $buildOutput
    if ($logicalPath -notlike '/nix/store/*') {
      throw "Expected logical /nix/store path for smoke output, got: $logicalPath"
    }
    $hostPath = Resolve-StorePathForHostAccess -StorePath $logicalPath
    if (-not (Test-Path -LiteralPath $hostPath -PathType Container)) {
      throw "Smoke output directory not found: $logicalPath => $hostPath"
    }

    $trueExe = Join-Path $hostPath 'usr\bin\true.exe'
    $printfExe = Join-Path $hostPath 'usr\bin\printf.exe'
    $versionPath = Join-Path $hostPath 'coreutils-source-version.txt'
    $provenancePath = Join-Path $hostPath 'build-provenance.txt'

    if (-not (Test-Path -LiteralPath $trueExe -PathType Leaf)) {
      throw "Expected file missing: $trueExe"
    }
    if (-not (Test-Path -LiteralPath $printfExe -PathType Leaf)) {
      throw "Expected file missing: $printfExe"
    }
    if (-not (Test-Path -LiteralPath $versionPath -PathType Leaf)) {
      throw "Expected file missing: $versionPath"
    }
    if (-not (Test-Path -LiteralPath $provenancePath -PathType Leaf)) {
      throw "Expected file missing: $provenancePath"
    }

    $versionText = Get-Content -LiteralPath $versionPath -Raw
    if ($versionText -notmatch '\(GNU coreutils\)\s+9\.11') {
      throw "Expected '(GNU coreutils) 9.11' marker in source version output, got: $versionText"
    }

    $provenanceText = Get-Content -LiteralPath $provenancePath -Raw
    if ($provenanceText -notmatch [Regex]::Escape("coreutils-src-sha256=$coreutilsSha")) {
      throw "Expected source SHA marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^gcc-version=') {
      throw "Expected gcc-version line in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^make-version=') {
      throw "Expected make-version line in provenance output, got: $provenanceText"
    }
    Write-Host 'ASSERT: source-built true.exe and printf.exe exist with expected version/provenance markers'
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  Invoke-CapturedCommand -Label '4) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  $serviceInstalled = $false
  Assert-ServiceTeardown
  $serviceRemoved = $true

  Write-Host 'M7 coreutils source smoke passed.'
}
finally {
  Remove-Item -LiteralPath $exprPath -Force -ErrorAction SilentlyContinue

  if ($serviceInstalled -and -not $serviceRemoved) {
    Invoke-CapturedCommand -Label 'Finalizer: uninstall service after failure' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
    Wait-ServiceAbsent
    Assert-ServiceTeardown
    $serviceRemoved = $true
    Write-Host 'Finalizer: attempted service uninstall after failure path.'
  }
}
