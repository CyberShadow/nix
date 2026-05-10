param(
  [string]$NixBinDir = 'nix-current\bin',
  [switch]$GenerateOnly
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location -Path $PSScriptRoot
. (Join-Path $PSScriptRoot 'windows-bootstrap-smoke-common.ps1')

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
    if ($trim -match "^'?(\/nix\/store\/[^'\s]+)'?$") {
      return $matches[1]
    }
    if ($trim -match '^"([A-Za-z]:\\ProgramData\\nix\\store\\[^"]+)"(?:\s+(?:cached|downloaded)|\s+\((?:cached|downloaded)\))?$') {
      return $matches[1]
    }
    if ($trim -match '^([A-Za-z]:\\ProgramData\\nix\\store\\(?:[^\\\r\n]+\\)*[^\\\s"'']+)(?:\s+(?:cached|downloaded)|\s+\((?:cached|downloaded)\))?$') {
      return $matches[1]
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

if (-not $GenerateOnly) {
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
}

$runId = '{0}-{1}' -f ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$exprPath = Join-Path $PSScriptRoot "m16-gnum4-chained-source-$runId.nix"
$serviceInstalled = $false
$serviceRemoved = $false

$sedSrcSha = '6e226b732e1cd739464ad6862bd1a1aba42d7982922da7a53519631d24975181'
$makeSrcSha = 'dd16fb1d67bfab79a72f5e8390735c49e3e8e70b4945a15ab1f81ddb78658fb3'
$grepSrcSha = '2649b27c0e90e632eadcd757be06c6e9a4f48d941de51e7c0f83ff76408a07b9'
$diffSrcSha = '7c8b7f9fc8609141fdea9cece85249d308624391ff61dedaf528fcb337727dfd'
$seedMakeVersion = '4.4.1-2'
$seedGrepVersion = '1~3.0-7'
$seedDiffutilsVersion = '3.12-1'
$gawkSrcSha = '3dd430f0cd3b4428c6c3f6afc021b9cd3c1f8c93f7a688dc268ca428a90b4ac1'
$gawkSrcUrl = 'https://ftp.gnu.org/gnu/gawk/gawk-5.4.0.tar.xz'
$gawkSourceVersion = '5.4.0'
$seedGawkVersion = '5.4.0-1'
$findutilsSrcSha = '1387e0b67ff247d2abde998f90dfbf70c1491391a59ddfecb8ae698789f0a4f5'
$findutilsSrcUrl = 'https://ftp.gnu.org/gnu/findutils/findutils-4.10.0.tar.xz'
$findutilsSourceVersion = '4.10.0'
$seedFindutilsVersion = '4.10.0-2'
$m4SrcSha = 'f25c6ab51548a73a75558742fb031e0625d6485fe5f9155949d6486a2408ab66'
$m4SrcUrl = 'https://ftp.gnu.org/gnu/m4/m4-1.4.21.tar.xz'
$m4SourceVersion = '1.4.21'
$seedFinalizationSteps = @(
  'echo M16 seed clearing read-only/hidden/system attributes under %out%',
  'if exist "%out%\*" C:\Windows\System32\attrib.exe -R -H -S "%out%\*" /S /D',
  'if exist "%out%\" C:\Windows\System32\attrib.exe -R -H -S "%out%" /D',
  'if exist "%out%\usr\include\utime.h" del /q /f "%out%\usr\include\utime.h"',
  'if exist "%out%\usr\include\utime.h" (echo M16 seed failed to prune problematic header utime.h & exit /b 1)',
  'set "m16SeedAttrProbe=%out%\tmp\m16-seed-attr-probe.txt"',
  'echo ok> "%m16SeedAttrProbe%"',
  'if not exist "%m16SeedAttrProbe%" (echo M16 seed failed to create writable probe under %out% & exit /b 1)',
  'del /q "%m16SeedAttrProbe%"',
  'if exist "%m16SeedAttrProbe%" (echo M16 seed failed to delete writable probe under %out% & exit /b 1)'
)
$seedFragments = New-Msys2SeedFragments -LabelPrefix 'M16' -PackageNamePrefix 'm16' -Packages (Get-Msys2BootstrapSmokePackages -IncludeGzip) -PruneGccCpp -SeedFinalizationSteps $seedFinalizationSteps
$bootstrapSeedAttrText = $seedFragments.BootstrapSeedAttrs
$seedAttrText = $seedFragments.SeedAttrs
$pkgBindingText = $seedFragments.PackageBindings
$bootstrapSeedScript = $seedFragments.BootstrapSeedScript
$seedScript = $seedFragments.SeedScript
$seedScript = $seedScript.Replace(
  'C:\Windows\System32\tar.exe -xf %pkg_w32api_runtime% -C %out% --exclude=usr/share/* --exclude=usr/lib/w32api/lib*.a || exit /b 1',
  'C:\Windows\System32\tar.exe -xf %pkg_w32api_runtime% -C %out% --exclude=usr/share/* --exclude=usr/include/w32api/* --exclude=usr/lib/w32api/lib*.a || exit /b 1'
)
$seedScript = $seedScript -replace '(?m)^(C:\\Windows\\System32\\tar\\.exe -xf %pkg_w32api_runtime% -C %out% --exclude=usr/share/\\* )(?!.*--exclude=usr/include/w32api/\\*)(.*)$', '$1--exclude=usr/include/w32api/* $2'

$sedSourceScript = Get-WindowsBootstrapM8SedSourceScript -SedSrcSha $sedSrcSha
$makeSourceScript = Get-WindowsBootstrapM9MakeSourceScript -MakeSrcSha $makeSrcSha -SeedMakeVersion $seedMakeVersion
$grepSourceScript = Get-WindowsBootstrapM10GrepSourceScript -GrepSrcSha $grepSrcSha -SeedGrepVersion $seedGrepVersion -SeedMakeVersion $seedMakeVersion
$diffSourceScript = Get-WindowsBootstrapM12DiffutilsSourceScript -DiffutilsSrcSha $diffSrcSha -SeedDiffutilsVersion $seedDiffutilsVersion -SeedGawkVersion $seedGawkVersion
$gawkSourceScript = Get-WindowsBootstrapM13GawkSourceScript -GawkSrcUrl $gawkSrcUrl -GawkSrcSha $gawkSrcSha -GawkSourceVersion $gawkSourceVersion -SeedGawkVersion $seedGawkVersion
$findutilsSourceScript = Get-WindowsBootstrapM14FindutilsSourceScript -FindutilsSrcUrl $findutilsSrcUrl -FindutilsSrcSha $findutilsSrcSha -FindutilsSourceVersion $findutilsSourceVersion -SeedFindutilsVersion $seedFindutilsVersion

$m4SourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
m4_src_u="$(/usr/bin/cygpath -u "$m4_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
m9make_u="$(/usr/bin/cygpath -u "$m9Make")"
m10grep_u="$(/usr/bin/cygpath -u "$m10Grep")"
m12diff_u="$(/usr/bin/cygpath -u "$m12Diffutils")"
m13gawk_u="$(/usr/bin/cygpath -u "$m13Gawk")"
m14findutils_u="$(/usr/bin/cygpath -u "$m14Findutils")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m14findutils_u/usr/bin:$m13gawk_u/usr/bin:$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin"
selected_sed="$(command -v sed)"
selected_make="$(command -v make)"
selected_grep="$(command -v grep)"
selected_diff="$(command -v diff)"
selected_cmp="$(command -v cmp)"
selected_awk="$(command -v awk)"
selected_gawk="$(command -v gawk)"
selected_find="$(command -v find)"
selected_xargs="$(command -v xargs)"
selected_sed_version="$("$selected_sed" --version | head -1)"
selected_make_version="$("$selected_make" --version | head -1)"
selected_grep_version="$("$selected_grep" --version | head -1)"
selected_diff_version="$("$selected_diff" --version | head -1)"
selected_cmp_version="$("$selected_cmp" --version | head -1)"
selected_awk_version="$("$selected_awk" --version 2>/dev/null | head -1 || true)"
selected_gawk_version="$("$selected_gawk" --version 2>/dev/null | head -1 || true)"
selected_find_version="$("$selected_find" --version | head -1)"
selected_xargs_version="$("$selected_xargs" --version | head -1)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M16 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M16 chained make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
if [[ "$selected_grep" != "$m10grep_u"* ]]; then
  echo "M16 chained grep assertion failed: selected grep path '$selected_grep' is not under '$m10grep_u'"
  exit 1
fi
if [[ "$selected_diff" != "$m12diff_u"* ]]; then
  echo "M16 chained diff assertion failed: selected diff path '$selected_diff' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_cmp" != "$m12diff_u"* ]]; then
  echo "M16 chained cmp assertion failed: selected cmp path '$selected_cmp' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_awk" != "$m13gawk_u"* ]]; then
  echo "M16 chained awk assertion failed: selected awk path '$selected_awk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_gawk" != "$m13gawk_u"* ]]; then
  echo "M16 chained gawk assertion failed: selected gawk path '$selected_gawk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_find" != "$m14findutils_u"* ]]; then
  echo "M16 chained find assertion failed: selected find path '$selected_find' is not under '$m14findutils_u'"
  exit 1
fi
if [[ "$selected_xargs" != "$m14findutils_u"* ]]; then
  echo "M16 chained xargs assertion failed: selected xargs path '$selected_xargs' is not under '$m14findutils_u'"
  exit 1
fi
if [[ ! "$selected_sed_version" =~ ^(.*/)?sed(\.exe)?[[:space:]]+\(GNU[[:space:]]+sed\)[[:space:]]+4\.9[[:space:]]*$ ]]; then
  echo "M16 chained sed assertion failed: expected GNU sed 4.9, got '$selected_sed_version'"
  exit 1
fi
if [[ ! "$selected_make_version" =~ GNU[[:space:]]+Make[[:space:]]+4\.4\.1 ]]; then
  echo "M16 chained make assertion failed: expected GNU Make 4.4.1, got '$selected_make_version'"
  exit 1
fi
if [[ ! "$selected_grep_version" =~ ^(.*/)?grep(\.exe)?[[:space:]]+\(GNU[[:space:]]+grep\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M16 chained grep assertion failed: expected GNU grep 3.12, got '$selected_grep_version'"
  exit 1
fi
if [[ ! "$selected_diff_version" =~ ^(.*/)?diff(\.exe)?[[:space:]]+\(GNU[[:space:]]+diffutils\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M16 chained diff assertion failed: expected GNU diffutils 3.12, got '$selected_diff_version'"
  exit 1
fi
if [[ ! "$selected_cmp_version" =~ ^(.*/)?cmp(\.exe)?[[:space:]]+\(GNU[[:space:]]+diffutils\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M16 chained cmp assertion failed: expected GNU diffutils 3.12, got '$selected_cmp_version'"
  exit 1
fi
if [[ ! "$selected_find_version" =~ ^(.*/)?find(\.exe)?[[:space:]]+\(GNU[[:space:]]+findutils\)[[:space:]]+4\.10\.0([[:space:]].*)?$ ]]; then
  echo "M16 chained find assertion failed: expected GNU findutils 4.10.0, got '$selected_find_version'"
  exit 1
fi
if [[ ! "$selected_xargs_version" =~ ^(.*/)?xargs(\.exe)?[[:space:]]+\(GNU[[:space:]]+findutils\)[[:space:]]+4\.10\.0([[:space:]].*)?$ ]]; then
  echo "M16 chained xargs assertion failed: expected GNU findutils 4.10.0, got '$selected_xargs_version'"
  exit 1
fi
tar -xJf "$m4_src_u" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M16 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/lib/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  echo "M16 localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M16 headerless PoC: disable Cygwin Win32 locale fallback" "$top/src/lib/localcharset.c"; then
  echo "M16 localcharset patch failed: marker missing"
  exit 1
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
  sed -i "s/defined WINDOWS_NATIVE || defined __CYGWIN__/defined WINDOWS_NATIVE \\/\\* M16 headerless PoC: strip Cygwin WinNLS branch *\\//g" "$top/src/lib/localename-unsafe.c"
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
  echo "M16 localename patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M16 headerless PoC: strip Cygwin WinNLS branch" "$top/src/lib/localename-unsafe.c"; then
  echo "M16 localename patch failed: marker missing"
  exit 1
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/execute.c"; then
  sed -i "s@^# if defined _WIN32 || defined __CYGWIN__\$@# if defined _WIN32 || (defined __CYGWIN__ \&\& !defined __MSYS__) /* M16 PoC: avoid extended_environ link gap on MSYS */@g" "$top/src/lib/execute.c"
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/execute.c"; then
  echo "M16 execute patch failed: extended_environ guard still unchanged"
  exit 1
fi
if ! grep -q "M16 PoC: avoid extended_environ link gap on MSYS" "$top/src/lib/execute.c"; then
  echo "M16 execute patch failed: marker missing"
  exit 1
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/spawn-pipe.c"; then
  sed -i "s@^# if defined _WIN32 || defined __CYGWIN__\$@# if defined _WIN32 || (defined __CYGWIN__ \&\& !defined __MSYS__) /* M16 PoC: avoid extended_environ link gap on MSYS */@g" "$top/src/lib/spawn-pipe.c"
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/spawn-pipe.c"; then
  echo "M16 spawn-pipe patch failed: extended_environ guard still unchanged"
  exit 1
fi
if ! grep -q "M16 PoC: avoid extended_environ link gap on MSYS" "$top/src/lib/spawn-pipe.c"; then
  echo "M16 spawn-pipe patch failed: marker missing"
  exit 1
fi
cd "$top/build"
which gcc || true
gcc --version || true
"$selected_make" --version || true
"$selected_grep" --version || true
"$selected_diff" --version || true
"$selected_cmp" --version || true
"$selected_awk" --version || true
"$selected_gawk" --version || true
"$selected_find" --version || true
"$selected_xargs" --version || true
gcc -dM -E - < /dev/null > "$top/build/m4-predefined-macros.txt"
has_win32=no
has_msys=no
has_cygwin=no
if grep -Eq '^#define[[:space:]]+_WIN32[[:space:]]+1$' "$top/build/m4-predefined-macros.txt"; then
  has_win32=yes
fi
if grep -Eq '^#define[[:space:]]+__MSYS__[[:space:]]+1$' "$top/build/m4-predefined-macros.txt"; then
  has_msys=yes
fi
if grep -Eq '^#define[[:space:]]+__CYGWIN__[[:space:]]+1$' "$top/build/m4-predefined-macros.txt"; then
  has_cygwin=yes
fi
if [ "$has_win32" = yes ] && [ "$has_msys" = no ] && [ "$has_cygwin" = no ]; then
  echo "M16 compile environment appears native-Windows-only (_WIN32 without __MSYS__/__CYGWIN__)"
  exit 1
fi
export CONFIG_SHELL=/usr/bin/sh
export SHELL=/usr/bin/sh
export CC=gcc
export CFLAGS='-std=gnu17 -g -O2'
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --without-libsigsegv --without-libintl-prefix --without-libiconv-prefix --disable-dependency-tracking --with-syscmd-shell=/usr/bin/sh --enable-cross-guesses=conservative"
if ! "$top/src/configure" $configure_flags; then
  echo 'M16 m4 configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
if "$selected_make" V=1 -j"$build_jobs" -C lib all && "$selected_make" V=1 -j"$build_jobs" -C src m4.exe; then
  echo "M16 built m4.exe via targeted lib/all and src/m4.exe (tests subtree intentionally skipped)"
elif "$selected_make" V=1 -j"$build_jobs" -C src m4.exe; then
  echo "M16 built m4.exe via src/m4.exe fallback target"
else
  echo "M16 m4 targeted build failed"
  exit 1
fi
if [ -f src/m4.exe ]; then
  cp src/m4.exe "$out_u/usr/bin/m4.exe"
elif [ -f m4.exe ]; then
  cp m4.exe "$out_u/usr/bin/m4.exe"
else
  echo "M16 m4 build failed: m4.exe missing after build"
  exit 1
fi
cp /usr/bin/sh.exe "$out_u/usr/bin/sh.exe"
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
"$out_u/usr/bin/m4.exe" --version > "$out_u/m4-source-version.txt"
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m9make_store_path="$(printf '%s\n' "$m9make_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m10grep_store_path="$(printf '%s\n' "$m10grep_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m12diff_store_path="$(printf '%s\n' "$m12diff_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m13gawk_store_path="$(printf '%s\n' "$m13gawk_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m14findutils_store_path="$(printf '%s\n' "$m14findutils_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo m4-src-url="__M4_SRC_URL__"
  echo m4-src-sha256=__M4_SRC_SHA__
  echo m4-source-version="__M4_SOURCE_VERSION__"
  echo m4-configure-flags="$configure_flags"
  echo m4-cflags="$CFLAGS"
  echo m4-cache-variables=none
  echo m8sed-store-path="$m8sed_store_path"
  echo m9make-store-path="$m9make_store_path"
  echo m10grep-store-path="$m10grep_store_path"
  echo m12diffutils-store-path="$m12diff_store_path"
  echo m13gawk-store-path="$m13gawk_store_path"
  echo m14findutils-store-path="$m14findutils_store_path"
  echo selected-sed-path="$selected_sed"
  echo selected-sed-version="$selected_sed_version"
  echo selected-make-path="$selected_make"
  echo selected-make-version="$selected_make_version"
  echo selected-grep-path="$selected_grep"
  echo selected-grep-version="$selected_grep_version"
  echo selected-diff-path="$selected_diff"
  echo selected-diff-version="$selected_diff_version"
  echo selected-cmp-path="$selected_cmp"
  echo selected-cmp-version="$selected_cmp_version"
  echo selected-awk-path="$selected_awk"
  echo selected-awk-version="$selected_awk_version"
  echo selected-gawk-path="$selected_gawk"
  echo selected-gawk-version="$selected_gawk_version"
  echo selected-find-path="$selected_find"
  echo selected-find-version="$selected_find_version"
  echo selected-xargs-path="$selected_xargs"
  echo selected-xargs-version="$selected_xargs_version"
  echo m4-predefs-has-win32="$has_win32"
  echo m4-predefs-has-msys="$has_msys"
  echo m4-predefs-has-cygwin="$has_cygwin"
  echo m4-localcharset-patch="M16 headerless PoC: disable Cygwin Win32 locale fallback"
  echo m4-localename-patch="M16 headerless PoC: strip Cygwin WinNLS branch"
  echo m4-extended-environ-msys-workaround="M16 PoC: avoid extended_environ link gap on MSYS"
  echo m4-build-scope=targeted-lib-and-src-m4-only
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-binutils-version="$(ld --version | head -1)"
  echo seed-runtime-msys-dll=/usr/bin/msys-2.0.dll
  echo runtime-shell=sh.exe
  echo runtime-tmp-path=/tmp
  echo seed-m4-package=not-used
  echo seed-bzip2-package=not-used
  echo runtime-dll=msys-2.0.dll
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$m4SourceScript = $m4SourceScript.Replace('__M4_SRC_URL__', $m4SrcUrl)
$m4SourceScript = $m4SourceScript.Replace('__M4_SRC_SHA__', $m4SrcSha)
$m4SourceScript = $m4SourceScript.Replace('__M4_SOURCE_VERSION__', $m4SourceVersion)

$bootstrapSeedScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $bootstrapSeedScript
$seedScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $seedScript
$predecessorDerivationsText = New-WindowsBootstrapPredecessorDerivationsNix `
  -Through Findutils `
  -SedSourceScript $sedSourceScript `
  -MakeSourceScript $makeSourceScript `
  -GrepSourceScript $grepSourceScript `
  -DiffSourceScript $diffSourceScript `
  -GawkSourceScript $gawkSourceScript `
  -FindutilsSourceScript $findutilsSourceScript
$m4SourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $m4SourceScript

$exprTemplate = @'
let
  common = import ./windows-bootstrap-smoke-common.nix;
  inherit (common) fetchFlat;

  sedSrc = fetchFlat {
    name = "m8-sed-4.9.tar.xz";
    url = "https://ftp.gnu.org/gnu/sed/sed-4.9.tar.xz";
    sha256 = "__SED_SRC_SHA__";
  };

  makeSrc = fetchFlat {
    name = "make-4.4.1.tar.gz";
    url = "https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz";
    sha256 = "__MAKE_SRC_SHA__";
  };

  grepSrc = fetchFlat {
    name = "grep-3.12.tar.xz";
    url = "https://ftp.gnu.org/gnu/grep/grep-3.12.tar.xz";
    sha256 = "__GREP_SRC_SHA__";
  };

  diffSrc = fetchFlat {
    name = "diffutils-3.12.tar.xz";
    url = "https://ftp.gnu.org/gnu/diffutils/diffutils-3.12.tar.xz";
    sha256 = "__DIFF_SRC_SHA__";
  };

  gawkSrc = fetchFlat {
    name = "gawk-__GAWK_SOURCE_VERSION__.tar.xz";
    url = "__GAWK_SRC_URL__";
    sha256 = "__GAWK_SRC_SHA__";
  };

  findutilsSrc = fetchFlat {
    name = "findutils-__FINDUTILS_SOURCE_VERSION__.tar.xz";
    url = "__FINDUTILS_SRC_URL__";
    sha256 = "__FINDUTILS_SRC_SHA__";
  };

  m4Src = fetchFlat {
    name = "m4-__M4_SOURCE_VERSION__.tar.xz";
    url = "__M4_SRC_URL__";
    sha256 = "__M4_SRC_SHA__";
  };

__PKG_BINDINGS__

  bootstrapSeed = common.mkWindowsCmdDerivation {
    name = "m16-msys2-bootstrap-seed";
    attrs = {
__BOOTSTRAP_SEED_ATTRS__
      bootstrapSeedScript = ''
__BOOTSTRAP_SEED_SCRIPT__
'';
    };
    passAsFile = [ "bootstrapSeedScript" ];
    command = "copy /Y %bootstrapSeedScriptPath% %TEMP%\\m16-bootstrap-seed-script.cmd >NUL && call %TEMP%\\m16-bootstrap-seed-script.cmd && del /q %TEMP%\\m16-bootstrap-seed-script.cmd";
  };

  seed = common.mkWindowsCmdDerivation {
    name = "m16-msys2-build-seed";
    attrs = {
__SEED_ATTRS__
      bootstrapSeed = bootstrapSeed;
      seedScript = ''
__SEED_SCRIPT__
'';
    };
    passAsFile = [ "seedScript" ];
    command = "copy /Y %seedScriptPath% %TEMP%\\m16-seed-script.cmd >NUL && call %TEMP%\\m16-seed-script.cmd && del /q %TEMP%\\m16-seed-script.cmd";
  };

__PREDECESSOR_DERIVATIONS__
in
common.mkWindowsCmdDerivation {
  name = "m16-gnum4-chained-source-smoke";
  attrs = {
    seed = seed;
    m8Sed = m8Sed;
    m9Make = m9Make;
    m10Grep = m10Grep;
    m12Diffutils = m12Diffutils;
    m13Gawk = m13Gawk;
    m14Findutils = m14Findutils;
    m4_src = m4Src;
    m4SourceScript = ''
__M16_M4_SOURCE_SCRIPT__
'';
  };
  passAsFile = [ "m4SourceScript" ];
  command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m14Findutils%\\usr\\bin;%m13Gawk%\\usr\\bin;%m12Diffutils%\\usr\\bin;%m10Grep%\\usr\\bin;%m9Make%\\usr\\bin;%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %m4SourceScriptPath%";
}
'@

$expr = $exprTemplate.Replace('__SED_SRC_SHA__', $sedSrcSha)
$expr = $expr.Replace('__MAKE_SRC_SHA__', $makeSrcSha)
$expr = $expr.Replace('__GREP_SRC_SHA__', $grepSrcSha)
$expr = $expr.Replace('__DIFF_SRC_SHA__', $diffSrcSha)
$expr = $expr.Replace('__GAWK_SRC_URL__', $gawkSrcUrl)
$expr = $expr.Replace('__GAWK_SRC_SHA__', $gawkSrcSha)
$expr = $expr.Replace('__GAWK_SOURCE_VERSION__', $gawkSourceVersion)
$expr = $expr.Replace('__FINDUTILS_SRC_URL__', $findutilsSrcUrl)
$expr = $expr.Replace('__FINDUTILS_SRC_SHA__', $findutilsSrcSha)
$expr = $expr.Replace('__FINDUTILS_SOURCE_VERSION__', $findutilsSourceVersion)
$expr = $expr.Replace('__M4_SRC_URL__', $m4SrcUrl)
$expr = $expr.Replace('__M4_SRC_SHA__', $m4SrcSha)
$expr = $expr.Replace('__M4_SOURCE_VERSION__', $m4SourceVersion)
$expr = $expr.Replace('__PKG_BINDINGS__', $pkgBindingText)
$expr = $expr.Replace('__BOOTSTRAP_SEED_ATTRS__', $bootstrapSeedAttrText)
$expr = $expr.Replace('__BOOTSTRAP_SEED_SCRIPT__', $bootstrapSeedScriptEscaped)
$expr = $expr.Replace('__SEED_ATTRS__', $seedAttrText)
$expr = $expr.Replace('__SEED_SCRIPT__', $seedScriptEscaped)
$expr = $expr.Replace('__PREDECESSOR_DERIVATIONS__', $predecessorDerivationsText)
$expr = $expr.Replace('__M16_M4_SOURCE_SCRIPT__', $m4SourceScriptEscaped)

Set-Content -LiteralPath $exprPath -Value $expr -Encoding Ascii

if ($GenerateOnly) {
  Write-Output $exprPath
  return
}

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

    $buildOutput = Invoke-CapturedCommand -Label '3) Build chained source sed -> make -> grep -> diffutils -> gawk -> findutils -> m4 smoke through daemon' -FilePath $nixBuildExe -ArgumentList @(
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

    $m4Exe = Join-Path $hostPath 'usr\bin\m4.exe'
    $shellExe = Join-Path $hostPath 'usr\bin\sh.exe'
    $msysDll = Join-Path $hostPath 'usr\bin\msys-2.0.dll'
    $m4VersionPath = Join-Path $hostPath 'm4-source-version.txt'
    $provenancePath = Join-Path $hostPath 'build-provenance.txt'
    if (-not (Test-Path -LiteralPath $m4Exe -PathType Leaf)) {
      throw "Expected file missing: $m4Exe"
    }
    if (-not (Test-Path -LiteralPath $shellExe -PathType Leaf)) {
      throw "Expected file missing: $shellExe"
    }
    if (-not (Test-Path -LiteralPath $msysDll -PathType Leaf)) {
      throw "Expected file missing: $msysDll"
    }
    if (-not (Test-Path -LiteralPath $m4VersionPath -PathType Leaf)) {
      throw "Expected file missing: $m4VersionPath"
    }
    if (-not (Test-Path -LiteralPath $provenancePath -PathType Leaf)) {
      throw "Expected file missing: $provenancePath"
    }

    $m4VersionOutput = Invoke-CapturedCommand -Label '3b) m4 --version smoke' -FilePath $m4Exe -ArgumentList @('--version')
    if ($m4VersionOutput -notmatch '(?im)\bm4\s+\(GNU M4\)\s+1\.4\.21\b') {
      throw "Expected GNU m4 1.4.21 marker in m4 --version output, got: $m4VersionOutput"
    }
    $m4VersionFileText = Get-Content -LiteralPath $m4VersionPath -Raw
    if ($m4VersionFileText -notmatch '(?im)\bm4\s+\(GNU M4\)\s+1\.4\.21\b') {
      throw "Expected GNU m4 1.4.21 marker in m4-source-version.txt, got: $m4VersionFileText"
    }

    $runtimeTmpDir = Join-Path $hostPath 'tmp'
    if (-not (Test-Path -LiteralPath $runtimeTmpDir -PathType Container)) {
      New-Item -ItemType Directory -Path $runtimeTmpDir -Force | Out-Null
    }
    if (-not (Test-Path -LiteralPath $runtimeTmpDir -PathType Container)) {
      throw "Expected runtime tmp directory to exist: $runtimeTmpDir"
    }

    $scratchDir = Join-Path $env:TEMP ("m16-gnum4-smoke-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null
    try {
      $defineInput = Join-Path $scratchDir 'define-input.m4'
      $defineOverrideInput = Join-Path $scratchDir 'define-override-input.m4'
      $defsFile = Join-Path $scratchDir 'defs.m4'
      $mainFile = Join-Path $scratchDir 'main.m4'
      $changequoteInput = Join-Path $scratchDir 'changequote-input.m4'
      $syscmdInput = Join-Path $scratchDir 'syscmd-input.m4'
      $esyscmdInput = Join-Path $scratchDir 'esyscmd-input.m4'
      $ifdefInput = Join-Path $scratchDir 'ifdef-input.m4'

      Set-Content -LiteralPath $defineInput -Value @'
define(`WORD', `m16-ok')WORD
'@ -Encoding Ascii
      Set-Content -LiteralPath $defineOverrideInput -Value @'
NAME
'@ -Encoding Ascii
      Set-Content -LiteralPath $defsFile -Value @'
define(`INCWORD', `m16-ok')
'@ -Encoding Ascii
      Set-Content -LiteralPath $mainFile -Value @'
include(`defs.m4')INCWORD
'@ -Encoding Ascii
      Set-Content -LiteralPath $changequoteInput -Value @'
changequote([,])define([A],[42])A
'@ -Encoding Ascii
      Set-Content -LiteralPath $syscmdInput -Value @'
syscmd(`printf sys-ok')
'@ -Encoding Ascii
      Set-Content -LiteralPath $esyscmdInput -Value @'
esyscmd(`printf capture-ok')
'@ -Encoding Ascii
      Set-Content -LiteralPath $ifdefInput -Value @'
ifdef(`__windows__', `native-branch', `msys-branch')
'@ -Encoding Ascii

      $defineOutput = (Invoke-CapturedCommand -Label '3c) m4 define expansion smoke' -FilePath $m4Exe -ArgumentList @($defineInput)).Trim()
      if ($defineOutput -ne 'm16-ok') {
        throw "Expected define expansion m16-ok, got: $defineOutput"
      }

      $defineOverrideOutput = (Invoke-CapturedCommand -Label '3d) m4 -D define override smoke' -FilePath $m4Exe -ArgumentList @('-DNAME=m16-ok', $defineOverrideInput)).Trim()
      if ($defineOverrideOutput -ne 'm16-ok') {
        throw "Expected -D override expansion m16-ok, got: $defineOverrideOutput"
      }

      $includeOutput = (Invoke-CapturedCommand -Label '3e) m4 include-path smoke' -FilePath $m4Exe -ArgumentList @('-I', $scratchDir, $mainFile)).Trim()
      if ($includeOutput -ne 'm16-ok') {
        throw "Expected include expansion m16-ok, got: $includeOutput"
      }

      $changequoteOutput = (Invoke-CapturedCommand -Label '3f) m4 changequote smoke' -FilePath $m4Exe -ArgumentList @($changequoteInput)).Trim()
      if ($changequoteOutput -ne '42') {
        throw "Expected changequote expansion 42, got: $changequoteOutput"
      }

      $syscmdOutput = (Invoke-CapturedCommand -Label '3g) m4 syscmd smoke' -FilePath $m4Exe -ArgumentList @($syscmdInput)).Trim()
      if ($syscmdOutput -notmatch 'sys-ok') {
        throw "Expected syscmd output marker sys-ok, got: $syscmdOutput"
      }

      $esyscmdOutput = (Invoke-CapturedCommand -Label '3h) m4 esyscmd smoke' -FilePath $m4Exe -ArgumentList @($esyscmdInput)).Trim()
      if ($esyscmdOutput -ne 'capture-ok') {
        throw "Expected esyscmd output capture-ok, got: $esyscmdOutput"
      }

      $ifdefOutput = (Invoke-CapturedCommand -Label '3i) m4 ifdef __windows__ smoke' -FilePath $m4Exe -ArgumentList @($ifdefInput)).Trim()
      if ($ifdefOutput -eq 'native-branch') {
        throw "Expected __windows__ native branch to stay inactive for MSYS build, got: $ifdefOutput"
      }
      if ($ifdefOutput -ne 'msys-branch') {
        throw "Expected ifdef fallback branch msys-branch, got: $ifdefOutput"
      }
    }
    finally {
      Remove-Item -LiteralPath $scratchDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $provenanceText = Get-Content -LiteralPath $provenancePath -Raw
    if ($provenanceText -notmatch [Regex]::Escape("m4-src-url=$m4SrcUrl")) {
      throw "Expected m4 source URL marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("m4-src-sha256=$m4SrcSha")) {
      throw "Expected m4 source SHA marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("m4-source-version=$m4SourceVersion")) {
      throw "Expected m4 source version marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-configure-flags=.*--disable-nls' -or $provenanceText -notmatch '(?im)^m4-configure-flags=.*--without-libsigsegv' -or $provenanceText -notmatch '(?im)^m4-configure-flags=.*--with-syscmd-shell=/usr/bin/sh') {
      throw "Expected m4 configure flags markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-cflags=-std=gnu17 -g -O2$') {
      throw "Expected m4 CFLAGS marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-cache-variables=none$') {
      throw "Expected m4-cache-variables=none marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m8sed-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m9make-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m10grep-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m12diffutils-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m13gawk-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m14findutils-store-path=/nix/store/') {
      throw "Expected predecessor store-path markers through m14 findutils in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^seed-m4-package=not-used$' -or $provenanceText -notmatch '(?im)^seed-bzip2-package=not-used$') {
      throw "Expected seed m4/bzip2 non-usage markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^runtime-dll=msys-2\.0\.dll$' -or $provenanceText -notmatch '(?im)^seed-runtime-msys-dll=/usr/bin/msys-2\.0\.dll$') {
      throw "Expected runtime DLL markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^runtime-shell=sh\.exe$') {
      throw "Expected runtime shell marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^runtime-tmp-path=/tmp$') {
      throw "Expected runtime tmp path marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-predefs-has-win32=' -or $provenanceText -notmatch '(?im)^m4-predefs-has-msys=' -or $provenanceText -notmatch '(?im)^m4-predefs-has-cygwin=') {
      throw "Expected predefined-macro markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-localcharset-patch=M16 headerless PoC: disable Cygwin Win32 locale fallback$') {
      throw "Expected localcharset patch marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-localename-patch=M16 headerless PoC: strip Cygwin WinNLS branch$') {
      throw "Expected localename patch marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-extended-environ-msys-workaround=M16 PoC: avoid extended_environ link gap on MSYS$') {
      throw "Expected extended_environ MSYS workaround marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m4-build-scope=targeted-lib-and-src-m4-only$') {
      throw "Expected targeted m4 build scope marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^seed-gcc-version=' -or $provenanceText -notmatch '(?im)^seed-binutils-version=') {
      throw "Expected seed GCC/binutils markers in provenance output, got: $provenanceText"
    }

    $m8SedPathMatch = [Regex]::Match($provenanceText, '(?im)^m8sed-store-path=(.+)$')
    $m9MakePathMatch = [Regex]::Match($provenanceText, '(?im)^m9make-store-path=(.+)$')
    $m10GrepPathMatch = [Regex]::Match($provenanceText, '(?im)^m10grep-store-path=(.+)$')
    $m12DiffPathMatch = [Regex]::Match($provenanceText, '(?im)^m12diffutils-store-path=(.+)$')
    $m13GawkPathMatch = [Regex]::Match($provenanceText, '(?im)^m13gawk-store-path=(.+)$')
    $m14FindutilsPathMatch = [Regex]::Match($provenanceText, '(?im)^m14findutils-store-path=(.+)$')
    $selectedSedPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-sed-path=(.+)$')
    $selectedMakePathMatch = [Regex]::Match($provenanceText, '(?im)^selected-make-path=(.+)$')
    $selectedGrepPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-grep-path=(.+)$')
    $selectedDiffPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-diff-path=(.+)$')
    $selectedCmpPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-cmp-path=(.+)$')
    $selectedAwkPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-awk-path=(.+)$')
    $selectedGawkPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-gawk-path=(.+)$')
    $selectedFindPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-find-path=(.+)$')
    $selectedXargsPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-xargs-path=(.+)$')
    if (-not $m8SedPathMatch.Success -or -not $m9MakePathMatch.Success -or -not $m10GrepPathMatch.Success -or -not $m12DiffPathMatch.Success -or -not $m13GawkPathMatch.Success -or -not $m14FindutilsPathMatch.Success -or -not $selectedSedPathMatch.Success -or -not $selectedMakePathMatch.Success -or -not $selectedGrepPathMatch.Success -or -not $selectedDiffPathMatch.Success -or -not $selectedCmpPathMatch.Success -or -not $selectedAwkPathMatch.Success -or -not $selectedGawkPathMatch.Success -or -not $selectedFindPathMatch.Success -or -not $selectedXargsPathMatch.Success) {
      throw "Expected predecessor store paths and selected tool paths in provenance output, got: $provenanceText"
    }
    $NormalizeStorePath = {
      param([Parameter(Mandatory = $true)][string]$PathText)

      $normalized = $PathText.Trim().Replace('\', '/')
      $normalized = $normalized -ireplace '^/cygdrive/c/programdata/nix/store', '/nix/store'
      $normalized = $normalized -ireplace '^/c/programdata/nix/store', '/nix/store'
      $normalized = $normalized -ireplace '^c:/programdata/nix/store', '/nix/store'
      return $normalized
    }
    $m8SedPathNorm = & $NormalizeStorePath $m8SedPathMatch.Groups[1].Value.Trim()
    $m9MakePathNorm = & $NormalizeStorePath $m9MakePathMatch.Groups[1].Value.Trim()
    $m10GrepPathNorm = & $NormalizeStorePath $m10GrepPathMatch.Groups[1].Value.Trim()
    $m12DiffPathNorm = & $NormalizeStorePath $m12DiffPathMatch.Groups[1].Value.Trim()
    $m13GawkPathNorm = & $NormalizeStorePath $m13GawkPathMatch.Groups[1].Value.Trim()
    $m14FindutilsPathNorm = & $NormalizeStorePath $m14FindutilsPathMatch.Groups[1].Value.Trim()
    $selectedSedPathNorm = & $NormalizeStorePath $selectedSedPathMatch.Groups[1].Value.Trim()
    $selectedMakePathNorm = & $NormalizeStorePath $selectedMakePathMatch.Groups[1].Value.Trim()
    $selectedGrepPathNorm = & $NormalizeStorePath $selectedGrepPathMatch.Groups[1].Value.Trim()
    $selectedDiffPathNorm = & $NormalizeStorePath $selectedDiffPathMatch.Groups[1].Value.Trim()
    $selectedCmpPathNorm = & $NormalizeStorePath $selectedCmpPathMatch.Groups[1].Value.Trim()
    $selectedAwkPathNorm = & $NormalizeStorePath $selectedAwkPathMatch.Groups[1].Value.Trim()
    $selectedGawkPathNorm = & $NormalizeStorePath $selectedGawkPathMatch.Groups[1].Value.Trim()
    $selectedFindPathNorm = & $NormalizeStorePath $selectedFindPathMatch.Groups[1].Value.Trim()
    $selectedXargsPathNorm = & $NormalizeStorePath $selectedXargsPathMatch.Groups[1].Value.Trim()
    if ($selectedSedPathNorm -notlike "$m8SedPathNorm/usr/bin/sed*" -or $selectedMakePathNorm -notlike "$m9MakePathNorm/usr/bin/make*" -or $selectedGrepPathNorm -notlike "$m10GrepPathNorm/usr/bin/grep*" -or $selectedDiffPathNorm -notlike "$m12DiffPathNorm/usr/bin/diff*" -or $selectedCmpPathNorm -notlike "$m12DiffPathNorm/usr/bin/cmp*" -or $selectedAwkPathNorm -notlike "$m13GawkPathNorm/usr/bin/awk*" -or $selectedGawkPathNorm -notlike "$m13GawkPathNorm/usr/bin/gawk*" -or $selectedFindPathNorm -notlike "$m14FindutilsPathNorm/usr/bin/find*" -or $selectedXargsPathNorm -notlike "$m14FindutilsPathNorm/usr/bin/xargs*") {
      throw "Expected selected tool paths to resolve to the recorded source-built predecessor outputs, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-sed-version=.*GNU sed.*4\.9' -or $provenanceText -notmatch '(?im)^selected-make-version=.*GNU Make.*4\.4\.1' -or $provenanceText -notmatch '(?im)^selected-grep-version=.*GNU grep.*3\.12' -or $provenanceText -notmatch '(?im)^selected-diff-version=.*GNU diffutils.*3\.12' -or $provenanceText -notmatch '(?im)^selected-cmp-version=.*GNU diffutils.*3\.12' -or $provenanceText -notmatch '(?im)^selected-awk-version=.*GNU Awk.*5\.4\.0' -or $provenanceText -notmatch '(?im)^selected-gawk-version=.*GNU Awk.*5\.4\.0' -or $provenanceText -notmatch '(?im)^selected-find-version=.*GNU findutils.*4\.10\.0' -or $provenanceText -notmatch '(?im)^selected-xargs-version=.*GNU findutils.*4\.10\.0') {
      throw "Expected selected predecessor tool version markers in provenance output, got: $provenanceText"
    }

    Write-Host 'ASSERT: source-built m4.exe exists with expected version, behavior, predecessor selection through m14 findutils, and provenance markers'
    Write-Host ("M16 output path: {0}" -f $logicalPath)
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  Invoke-CapturedCommand -Label '4) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  $serviceInstalled = $false
  Assert-ServiceTeardown
  $serviceRemoved = $true

  Write-Host 'M16 GNU m4 chained source smoke passed.'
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
