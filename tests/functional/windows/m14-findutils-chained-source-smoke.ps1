param(
  [string]$NixBinDir = 'nix-current\bin'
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
$exprPath = Join-Path $PSScriptRoot "m14-findutils-chained-source-$runId.nix"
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
$seedFinalizationSteps = @(
  'echo M14 seed clearing read-only/hidden/system attributes under %out%',
  'if exist "%out%\*" C:\Windows\System32\attrib.exe -R -H -S "%out%\*" /S /D',
  'if exist "%out%\" C:\Windows\System32\attrib.exe -R -H -S "%out%" /D',
  'set "m14SeedAttrProbe=%out%\tmp\m14-seed-attr-probe.txt"',
  'echo ok> "%m14SeedAttrProbe%"',
  'if not exist "%m14SeedAttrProbe%" (echo M14 seed failed to create writable probe under %out% & exit /b 1)',
  'del /q "%m14SeedAttrProbe%"',
  'if exist "%m14SeedAttrProbe%" (echo M14 seed failed to delete writable probe under %out% & exit /b 1)'
)
$seedFragments = New-Msys2SeedFragments -LabelPrefix 'M14' -PackageNamePrefix 'm14' -Packages (Get-Msys2BootstrapSmokePackages -IncludeGzip) -PruneGccCpp -SeedFinalizationSteps $seedFinalizationSteps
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

$sedSourceScript = @'
set -euxo pipefail
export PATH=/usr/bin
export MSYSTEM=MSYS
top="$(cygpath -u "$NIX_BUILD_TOP")"
out_u="$(cygpath -u "$out")"
src_tar="$(cygpath -u "$sed_src")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
tar -xJf "$src_tar" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M8 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/lib/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  echo "M8 localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M8 headerless PoC: disable Cygwin Win32 locale fallback" "$top/src/lib/localcharset.c"; then
  echo "M8 localcharset patch failed: marker missing"
  exit 1
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
  sed -i "s/defined WINDOWS_NATIVE || defined __CYGWIN__/defined WINDOWS_NATIVE/g" "$top/src/lib/localename-unsafe.c"
  if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
    echo "M8 localename patch failed: __CYGWIN__ guard still present"
    exit 1
  fi
  echo "M8 patched sed gnulib localename WinNLS guard for headerless PoC"
fi
echo "M8 patched sed gnulib localcharset Cygwin Win32 locale fallback for headerless PoC"
cd "$top/build"
which gcc || true
gcc --version || true
make --version || true
export ac_cv_header_windows_h=no
export gl_cv_header_windows_h=no
if ! "$top/src/configure" --build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls; then
  echo 'M8 configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
make V=1 -j$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2) sed/sed.exe
cp sed/sed.exe "$out_u/usr/bin/sed.exe"
"$out_u/usr/bin/sed.exe" --version > "$out_u/sed-source-version.txt"
{
  echo sed-src-sha256=__SED_SRC_SHA__
  echo gcc-version=$(gcc --version | head -1)
  echo make-version=$(make --version | head -1)
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$sedSourceScript = $sedSourceScript -replace '__SED_SRC_SHA__', $sedSrcSha

$makeSourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
make_src_u="$(/usr/bin/cygpath -u "$make_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m8sed_u/usr/bin:$PATH"
selected_sed="$(command -v sed)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M12 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
selected_sed_version="$("$selected_sed" --version | head -1)"
tar -xzf "$make_src_u" -C "$top/src" --strip-components=1
cd "$top/build"
configure_extra_without_guile=
if "$top/src/configure" --help | grep -q -- '--without-guile'; then
  configure_extra_without_guile=--without-guile
fi
existing_cflags="$(printenv CFLAGS 2>/dev/null || true)"
if [ -n "$existing_cflags" ]; then
  export CFLAGS="-std=gnu17 $existing_cflags"
else
  export CFLAGS="-std=gnu17"
fi
if ! SED="$selected_sed" "$top/src/configure" --build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --disable-load --disable-posix-spawn $configure_extra_without_guile; then
  echo 'M12 make configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
make V=1 -j$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)
cp make.exe "$out_u/usr/bin/make.exe"
"$out_u/usr/bin/make.exe" --version > "$out_u/make-source-version.txt"
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo make-src-sha256=__MAKE_SRC_SHA__
  echo m8sed-store-path="$m8sed_store_path"
  echo selected-sed-path="$selected_sed"
  echo selected-sed-version="$selected_sed_version"
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-make-version="$(make --version | head -1)"
  echo seed-packaged-make-version="__SEED_MAKE_VERSION__"
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$makeSourceScript = $makeSourceScript -replace '__MAKE_SRC_SHA__', $makeSrcSha
$makeSourceScript = $makeSourceScript -replace '__SEED_MAKE_VERSION__', $seedMakeVersion

$grepSourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
grep_src_u="$(/usr/bin/cygpath -u "$grep_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
m9make_u="$(/usr/bin/cygpath -u "$m9Make")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin"
selected_sed="$(command -v sed)"
selected_make="$(command -v make)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M12 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M12 chained make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
selected_sed_version="$("$selected_sed" --version | head -1)"
selected_make_version="$("$selected_make" --version | head -1)"
if [[ ! "$selected_sed_version" =~ ^(.*/)?sed(\.exe)?[[:space:]]+\(GNU[[:space:]]+sed\)[[:space:]]+4\.9[[:space:]]*$ ]]; then
  echo "M12 chained sed assertion failed: expected GNU sed 4.9, got '$selected_sed_version'"
  exit 1
fi
if [[ ! "$selected_make_version" =~ GNU[[:space:]]+Make[[:space:]]+4\.4\.1 ]]; then
  echo "M12 chained make assertion failed: expected GNU Make 4.4.1, got '$selected_make_version'"
  exit 1
fi
tar -xJf "$grep_src_u" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M10 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/lib/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  echo "M10 localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
cd "$top/build"
export ac_cv_header_windows_h=no
export gl_cv_header_windows_h=no
export gl_cv_clean_version_stddef=yes
export CFLAGS="-std=gnu17 -g -O2 -DGNULIB_REGEX_SINGLE_THREAD"
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --disable-perl-regexp --without-libintl-prefix --without-libiconv-prefix"
if ! SED="$selected_sed" MAKE="$selected_make" "$top/src/configure" $configure_flags; then
  echo 'M12 grep configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
if "$selected_make" V=1 -j"$build_jobs" -C lib && "$selected_make" V=1 -j"$build_jobs" -C src grep.exe; then
  :
else
  "$selected_make" V=1 -j"$build_jobs"
fi
if [ ! -f src/grep.exe ]; then
  echo "M12 grep build failed: src/grep.exe missing after build"
  exit 1
fi
cp src/grep.exe "$out_u/usr/bin/grep.exe"
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
"$out_u/usr/bin/grep.exe" --version > "$out_u/grep-source-version.txt"
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m9make_store_path="$(printf '%s\n' "$m9make_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo grep-src-sha256=__GREP_SRC_SHA__
  echo m8sed-store-path="$m8sed_store_path"
  echo m9make-store-path="$m9make_store_path"
  echo selected-sed-path="$selected_sed"
  echo selected-sed-version="$selected_sed_version"
  echo selected-make-path="$selected_make"
  echo selected-make-version="$selected_make_version"
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-packaged-grep-version="__SEED_GREP_VERSION__"
  echo seed-packaged-make-version="__SEED_MAKE_VERSION__"
  echo seed-runtime-msys-dll=/usr/bin/msys-2.0.dll
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$grepSourceScript = $grepSourceScript -replace '__GREP_SRC_SHA__', $grepSrcSha
$grepSourceScript = $grepSourceScript -replace '__SEED_GREP_VERSION__', $seedGrepVersion
$grepSourceScript = $grepSourceScript -replace '__SEED_MAKE_VERSION__', $seedMakeVersion

$diffSourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
diff_src_u="$(/usr/bin/cygpath -u "$diff_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
m9make_u="$(/usr/bin/cygpath -u "$m9Make")"
m10grep_u="$(/usr/bin/cygpath -u "$m10Grep")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin"
selected_sed="$(command -v sed)"
selected_make="$(command -v make)"
selected_grep="$(command -v grep)"
selected_sed_version="$("$selected_sed" --version | head -1)"
selected_make_version="$("$selected_make" --version | head -1)"
selected_grep_version="$("$selected_grep" --version | head -1)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M12 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M12 chained make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
if [[ "$selected_grep" != "$m10grep_u"* ]]; then
  echo "M12 chained grep assertion failed: selected grep path '$selected_grep' is not under '$m10grep_u'"
  exit 1
fi
if [[ ! "$selected_sed_version" =~ ^(.*/)?sed(\.exe)?[[:space:]]+\(GNU[[:space:]]+sed\)[[:space:]]+4\.9[[:space:]]*$ ]]; then
  echo "M12 chained sed assertion failed: expected GNU sed 4.9, got '$selected_sed_version'"
  exit 1
fi
if [[ ! "$selected_make_version" =~ GNU[[:space:]]+Make[[:space:]]+4\.4\.1 ]]; then
  echo "M12 chained make assertion failed: expected GNU Make 4.4.1, got '$selected_make_version'"
  exit 1
fi
if [[ ! "$selected_grep_version" =~ ^(.*/)?grep(\.exe)?[[:space:]]+\(GNU[[:space:]]+grep\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M12 chained grep assertion failed: expected GNU grep 3.12, got '$selected_grep_version'"
  exit 1
fi
selected_awk="$(command -v awk || true)"
selected_awk_version=
if [ -n "$selected_awk" ]; then
  selected_awk_version="$("$selected_awk" --version 2>/dev/null | head -1 || true)"
fi
tar -xJf "$diff_src_u" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M12 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/lib/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  echo "M12 localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
  sed -i "s/defined WINDOWS_NATIVE || defined __CYGWIN__/defined WINDOWS_NATIVE/g" "$top/src/lib/localename-unsafe.c"
  if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
    echo "M12 localename patch failed: __CYGWIN__ guard still present"
    exit 1
  fi
fi
cd "$top/build"
which gcc || true
gcc --version || true
"$selected_make" --version || true
"$selected_grep" --version || true
export ac_cv_header_windows_h=no
export gl_cv_header_windows_h=no
export gl_cv_clean_version_stddef=yes
export CFLAGS="-std=gnu17 -g -O2 -DGNULIB_REGEX_SINGLE_THREAD"
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --disable-threads --without-libintl-prefix --without-libiconv-prefix"
if ! SED="$selected_sed" MAKE="$selected_make" GREP="$selected_grep" "$top/src/configure" $configure_flags; then
  echo 'M12 diffutils configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
if "$selected_make" V=1 -j"$build_jobs" -C lib all && "$selected_make" V=1 -C src paths.h version.h && "$selected_make" V=1 -j"$build_jobs" -C src diff.exe cmp.exe; then
  echo "M12 built diff.exe/cmp.exe via preferred staged targets"
elif "$selected_make" V=1 -j"$build_jobs" -C src all; then
  echo "M12 preferred build path failed; built src/all fallback"
else
  "$selected_make" V=1 -j"$build_jobs"
fi
if [ ! -f src/diff.exe ]; then
  echo "M12 diffutils build failed: src/diff.exe missing after build"
  exit 1
fi
if [ ! -f src/cmp.exe ]; then
  echo "M12 diffutils build failed: src/cmp.exe missing after build"
  exit 1
fi
cp src/diff.exe "$out_u/usr/bin/diff.exe"
cp src/cmp.exe "$out_u/usr/bin/cmp.exe"
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
"$out_u/usr/bin/diff.exe" --version > "$out_u/diffutils-source-version.txt"
"$out_u/usr/bin/cmp.exe" --version > "$out_u/cmp-source-version.txt"
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m9make_store_path="$(printf '%s\n' "$m9make_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m10grep_store_path="$(printf '%s\n' "$m10grep_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo diffutils-src-sha256=__DIFF_SRC_SHA__
  echo m8sed-store-path="$m8sed_store_path"
  echo m9make-store-path="$m9make_store_path"
  echo m10grep-store-path="$m10grep_store_path"
  echo selected-sed-path="$selected_sed"
  echo selected-sed-version="$selected_sed_version"
  echo selected-make-path="$selected_make"
  echo selected-make-version="$selected_make_version"
  echo selected-grep-path="$selected_grep"
  echo selected-grep-version="$selected_grep_version"
  echo selected-awk-path="$selected_awk"
  echo selected-awk-version="$selected_awk_version"
  echo diffutils-configure-flags="$configure_flags"
  echo diffutils-cflags="$CFLAGS"
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-packaged-diffutils-version="__SEED_DIFFUTILS_VERSION__"
  echo seed-packaged-gawk-version="__SEED_GAWK_VERSION__"
  echo seed-runtime-msys-dll=/usr/bin/msys-2.0.dll
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$diffSourceScript = $diffSourceScript -replace '__DIFF_SRC_SHA__', $diffSrcSha
$diffSourceScript = $diffSourceScript -replace '__SEED_DIFFUTILS_VERSION__', $seedDiffutilsVersion
$diffSourceScript = $diffSourceScript -replace '__SEED_GAWK_VERSION__', $seedGawkVersion

$gawkSourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
gawk_src_u="$(/usr/bin/cygpath -u "$gawk_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
m9make_u="$(/usr/bin/cygpath -u "$m9Make")"
m10grep_u="$(/usr/bin/cygpath -u "$m10Grep")"
m12diff_u="$(/usr/bin/cygpath -u "$m12Diffutils")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin"
selected_sed="$(command -v sed)"
selected_make="$(command -v make)"
selected_grep="$(command -v grep)"
selected_diff="$(command -v diff)"
selected_cmp="$(command -v cmp)"
selected_awk="$(command -v awk)"
selected_sed_version="$("$selected_sed" --version | head -1)"
selected_make_version="$("$selected_make" --version | head -1)"
selected_grep_version="$("$selected_grep" --version | head -1)"
selected_diff_version="$("$selected_diff" --version | head -1)"
selected_cmp_version="$("$selected_cmp" --version | head -1)"
selected_awk_version="$("$selected_awk" --version 2>/dev/null | head -1 || true)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M13 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M13 chained make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
if [[ "$selected_grep" != "$m10grep_u"* ]]; then
  echo "M13 chained grep assertion failed: selected grep path '$selected_grep' is not under '$m10grep_u'"
  exit 1
fi
if [[ "$selected_diff" != "$m12diff_u"* ]]; then
  echo "M13 chained diff assertion failed: selected diff path '$selected_diff' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_cmp" != "$m12diff_u"* ]]; then
  echo "M13 chained cmp assertion failed: selected cmp path '$selected_cmp' is not under '$m12diff_u'"
  exit 1
fi
if [[ ! "$selected_sed_version" =~ ^(.*/)?sed(\.exe)?[[:space:]]+\(GNU[[:space:]]+sed\)[[:space:]]+4\.9[[:space:]]*$ ]]; then
  echo "M13 chained sed assertion failed: expected GNU sed 4.9, got '$selected_sed_version'"
  exit 1
fi
if [[ ! "$selected_make_version" =~ GNU[[:space:]]+Make[[:space:]]+4\.4\.1 ]]; then
  echo "M13 chained make assertion failed: expected GNU Make 4.4.1, got '$selected_make_version'"
  exit 1
fi
if [[ ! "$selected_grep_version" =~ ^(.*/)?grep(\.exe)?[[:space:]]+\(GNU[[:space:]]+grep\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M13 chained grep assertion failed: expected GNU grep 3.12, got '$selected_grep_version'"
  exit 1
fi
if [[ ! "$selected_diff_version" =~ ^(.*/)?diff(\.exe)?[[:space:]]+\(GNU[[:space:]]+diffutils\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M13 chained diff assertion failed: expected GNU diffutils 3.12, got '$selected_diff_version'"
  exit 1
fi
if [[ ! "$selected_cmp_version" =~ ^(.*/)?cmp(\.exe)?[[:space:]]+\(GNU[[:space:]]+diffutils\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M13 chained cmp assertion failed: expected GNU diffutils 3.12, got '$selected_cmp_version'"
  exit 1
fi
tar -xJf "$gawk_src_u" -C "$top/src" --strip-components=1
if grep -q '#include <windows.h>' "$top/src/posix/gawkmisc.c"; then
  sed -i 's|#include <windows.h>|/* M13 headerless PoC: avoid windows.h dependency in MSYS branch */|g' "$top/src/posix/gawkmisc.c"
fi
if grep -q '#include <windows.h>' "$top/src/posix/gawkmisc.c"; then
  echo "M13 gawkmisc patch failed: windows.h include still present"
  exit 1
fi
cd "$top/build"
which gcc || true
gcc --version || true
"$selected_make" --version || true
"$selected_grep" --version || true
"$selected_diff" --version || true
"$selected_cmp" --version || true
if [ -n "$selected_awk_version" ]; then
  "$selected_awk" --version || true
fi
export ac_cv_header_windows_h=no
export gl_cv_header_windows_h=no
export CFLAGS="-std=gnu17 -g -O2"
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --disable-mpfr --disable-pma --disable-extensions --without-libintl-prefix --without-libiconv-prefix --with-readline=no --disable-dependency-tracking"
if ! SED="$selected_sed" MAKE="$selected_make" AWK="$selected_awk" "$top/src/configure" $configure_flags; then
  echo 'M13 gawk configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
if "$selected_make" V=1 -j"$build_jobs" -C support all && "$selected_make" V=1 -j"$build_jobs" gawk.exe; then
  echo "M13 built gawk.exe via staged support/all then gawk.exe targets"
elif "$selected_make" V=1 -j"$build_jobs" gawk.exe; then
  echo "M13 support/all path failed; built gawk.exe directly"
else
  "$selected_make" V=1 -j"$build_jobs"
fi
if [ ! -f gawk.exe ]; then
  echo "M13 gawk build failed: gawk.exe missing after build"
  exit 1
fi
cp gawk.exe "$out_u/usr/bin/gawk.exe"
cp gawk.exe "$out_u/usr/bin/awk.exe"
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
"$out_u/usr/bin/gawk.exe" --version > "$out_u/gawk-source-version.txt"
"$out_u/usr/bin/awk.exe" --version > "$out_u/awk-source-version.txt"
path_check_awk="$(PATH="$out_u/usr/bin:$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin" command -v awk)"
path_check_gawk="$(PATH="$out_u/usr/bin:$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin" command -v gawk)"
if [[ "$path_check_awk" != "$out_u/usr/bin/awk" && "$path_check_awk" != "$out_u/usr/bin/awk.exe" ]]; then
  echo "M13 PATH-selection check failed: command -v awk resolved to '$path_check_awk'"
  exit 1
fi
if [[ "$path_check_gawk" != "$out_u/usr/bin/gawk" && "$path_check_gawk" != "$out_u/usr/bin/gawk.exe" ]]; then
  echo "M13 PATH-selection check failed: command -v gawk resolved to '$path_check_gawk'"
  exit 1
fi
if [[ "$(PATH="$out_u/usr/bin:$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin" awk 'BEGIN { print 7 }')" != "7" ]]; then
  echo "M13 PATH-selection awk execution failed"
  exit 1
fi
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m9make_store_path="$(printf '%s\n' "$m9make_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m10grep_store_path="$(printf '%s\n' "$m10grep_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m12diff_store_path="$(printf '%s\n' "$m12diff_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo gawk-src-url="__GAWK_SRC_URL__"
  echo gawk-src-sha256=__GAWK_SRC_SHA__
  echo gawk-source-version="__GAWK_SOURCE_VERSION__"
  echo m8sed-store-path="$m8sed_store_path"
  echo m9make-store-path="$m9make_store_path"
  echo m10grep-store-path="$m10grep_store_path"
  echo m12diffutils-store-path="$m12diff_store_path"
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
  echo build-time-awk-path="$selected_awk"
  echo build-time-awk-version="$selected_awk_version"
  echo seed-packaged-gawk-version="__SEED_GAWK_VERSION__"
  echo gawk-configure-flags="$configure_flags"
  echo gawk-cflags="$CFLAGS"
  echo path-check-awk="$path_check_awk"
  echo path-check-gawk="$path_check_gawk"
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-runtime-msys-dll=/usr/bin/msys-2.0.dll
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$gawkSourceScript = $gawkSourceScript -replace '__GAWK_SRC_URL__', $gawkSrcUrl
$gawkSourceScript = $gawkSourceScript -replace '__GAWK_SRC_SHA__', $gawkSrcSha
$gawkSourceScript = $gawkSourceScript -replace '__GAWK_SOURCE_VERSION__', $gawkSourceVersion
$gawkSourceScript = $gawkSourceScript -replace '__SEED_GAWK_VERSION__', $seedGawkVersion

$findutilsSourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
findutils_src_u="$(/usr/bin/cygpath -u "$findutils_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
m9make_u="$(/usr/bin/cygpath -u "$m9Make")"
m10grep_u="$(/usr/bin/cygpath -u "$m10Grep")"
m12diff_u="$(/usr/bin/cygpath -u "$m12Diffutils")"
m13gawk_u="$(/usr/bin/cygpath -u "$m13Gawk")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m13gawk_u/usr/bin:$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin"
selected_sed="$(command -v sed)"
selected_make="$(command -v make)"
selected_grep="$(command -v grep)"
selected_diff="$(command -v diff)"
selected_cmp="$(command -v cmp)"
selected_awk="$(command -v awk)"
selected_gawk="$(command -v gawk)"
selected_sort="$(command -v sort)"
selected_sed_version="$("$selected_sed" --version | head -1)"
selected_make_version="$("$selected_make" --version | head -1)"
selected_grep_version="$("$selected_grep" --version | head -1)"
selected_diff_version="$("$selected_diff" --version | head -1)"
selected_cmp_version="$("$selected_cmp" --version | head -1)"
selected_awk_version="$("$selected_awk" --version 2>/dev/null | head -1 || true)"
selected_gawk_version="$("$selected_gawk" --version 2>/dev/null | head -1 || true)"
selected_sort_version="$("$selected_sort" --version 2>/dev/null | head -1 || true)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M14 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M14 chained make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
if [[ "$selected_grep" != "$m10grep_u"* ]]; then
  echo "M14 chained grep assertion failed: selected grep path '$selected_grep' is not under '$m10grep_u'"
  exit 1
fi
if [[ "$selected_diff" != "$m12diff_u"* ]]; then
  echo "M14 chained diff assertion failed: selected diff path '$selected_diff' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_cmp" != "$m12diff_u"* ]]; then
  echo "M14 chained cmp assertion failed: selected cmp path '$selected_cmp' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_awk" != "$m13gawk_u"* ]]; then
  echo "M14 chained awk assertion failed: selected awk path '$selected_awk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_gawk" != "$m13gawk_u"* ]]; then
  echo "M14 chained gawk assertion failed: selected gawk path '$selected_gawk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ ! "$selected_sed_version" =~ ^(.*/)?sed(\.exe)?[[:space:]]+\(GNU[[:space:]]+sed\)[[:space:]]+4\.9[[:space:]]*$ ]]; then
  echo "M14 chained sed assertion failed: expected GNU sed 4.9, got '$selected_sed_version'"
  exit 1
fi
if [[ ! "$selected_make_version" =~ GNU[[:space:]]+Make[[:space:]]+4\.4\.1 ]]; then
  echo "M14 chained make assertion failed: expected GNU Make 4.4.1, got '$selected_make_version'"
  exit 1
fi
if [[ ! "$selected_grep_version" =~ ^(.*/)?grep(\.exe)?[[:space:]]+\(GNU[[:space:]]+grep\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M14 chained grep assertion failed: expected GNU grep 3.12, got '$selected_grep_version'"
  exit 1
fi
if [[ ! "$selected_diff_version" =~ ^(.*/)?diff(\.exe)?[[:space:]]+\(GNU[[:space:]]+diffutils\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M14 chained diff assertion failed: expected GNU diffutils 3.12, got '$selected_diff_version'"
  exit 1
fi
if [[ ! "$selected_cmp_version" =~ ^(.*/)?cmp(\.exe)?[[:space:]]+\(GNU[[:space:]]+diffutils\)[[:space:]]+3\.12([[:space:]].*)?$ ]]; then
  echo "M14 chained cmp assertion failed: expected GNU diffutils 3.12, got '$selected_cmp_version'"
  exit 1
fi
tar -xJf "$findutils_src_u" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gl/lib/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M14 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/gl/lib/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gl/lib/localcharset.c"; then
  echo "M14 localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M14 headerless PoC: disable Cygwin Win32 locale fallback" "$top/src/gl/lib/localcharset.c"; then
  echo "M14 localcharset patch failed: marker missing"
  exit 1
fi
if [ -f "$top/src/gnulib-tests/localcharset.c" ]; then
  if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gnulib-tests/localcharset.c"; then
    sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M14 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/gnulib-tests/localcharset.c"
  fi
  if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gnulib-tests/localcharset.c"; then
    echo "M14 gnulib-tests localcharset patch failed: __CYGWIN__ guard still present"
    exit 1
  fi
  if ! grep -q "M14 headerless PoC: disable Cygwin Win32 locale fallback" "$top/src/gnulib-tests/localcharset.c"; then
    echo "M14 gnulib-tests localcharset patch failed: marker missing"
    exit 1
  fi
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/gl/lib/localename-unsafe.c"; then
  sed -i "s/defined WINDOWS_NATIVE || defined __CYGWIN__/defined WINDOWS_NATIVE \\/\\* M14 headerless PoC: strip Cygwin WinNLS branch *\\//g" "$top/src/gl/lib/localename-unsafe.c"
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/gl/lib/localename-unsafe.c"; then
  echo "M14 localename patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M14 headerless PoC: strip Cygwin WinNLS branch" "$top/src/gl/lib/localename-unsafe.c"; then
  echo "M14 localename patch failed: marker missing"
  exit 1
fi
if [ -f "$top/src/gnulib-tests/localename-unsafe.c" ]; then
  if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/gnulib-tests/localename-unsafe.c"; then
    sed -i "s/defined WINDOWS_NATIVE || defined __CYGWIN__/defined WINDOWS_NATIVE \\/\\* M14 headerless PoC: strip Cygwin WinNLS branch *\\//g" "$top/src/gnulib-tests/localename-unsafe.c"
  fi
  if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/gnulib-tests/localename-unsafe.c"; then
    echo "M14 gnulib-tests localename patch failed: __CYGWIN__ guard still present"
    exit 1
  fi
  if ! grep -q "M14 headerless PoC: strip Cygwin WinNLS branch" "$top/src/gnulib-tests/localename-unsafe.c"; then
    echo "M14 gnulib-tests localename patch failed: marker missing"
    exit 1
  fi
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gl/lib/mountlist.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M14 headerless PoC: disable Cygwin mountlist Win32 branch *\\//g" "$top/src/gl/lib/mountlist.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gl/lib/mountlist.c"; then
  echo "M14 mountlist patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M14 headerless PoC: disable Cygwin mountlist Win32 branch" "$top/src/gl/lib/mountlist.c"; then
  echo "M14 mountlist patch failed: marker missing"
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
"$selected_sort" --version || true
export gl_cv_clean_version_stddef=yes
export CFLAGS="-std=gnu17 -g -O2"
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --without-selinux --without-libintl-prefix --without-libiconv-prefix --disable-dependency-tracking --localstatedir=/var/cache SORT=/usr/bin/sort DEFAULT_ARG_SIZE=32768"
if ! SED="$selected_sed" MAKE="$selected_make" AWK="$selected_awk" "$top/src/configure" $configure_flags; then
  echo 'M14 findutils configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
"$selected_make" V=1 -j"$build_jobs"
if [ ! -f find/find.exe ]; then
  echo "M14 findutils build failed: find/find.exe missing after build"
  exit 1
fi
if [ ! -f xargs/xargs.exe ]; then
  echo "M14 findutils build failed: xargs/xargs.exe missing after build"
  exit 1
fi
cp find/find.exe "$out_u/usr/bin/find.exe"
cp xargs/xargs.exe "$out_u/usr/bin/xargs.exe"
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
"$out_u/usr/bin/find.exe" --version > "$out_u/findutils-source-version.txt"
"$out_u/usr/bin/xargs.exe" --version > "$out_u/xargs-source-version.txt"
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m9make_store_path="$(printf '%s\n' "$m9make_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m10grep_store_path="$(printf '%s\n' "$m10grep_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m12diff_store_path="$(printf '%s\n' "$m12diff_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m13gawk_store_path="$(printf '%s\n' "$m13gawk_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo findutils-src-url="__FINDUTILS_SRC_URL__"
  echo findutils-src-sha256=__FINDUTILS_SRC_SHA__
  echo findutils-source-version="__FINDUTILS_SOURCE_VERSION__"
  echo m8sed-store-path="$m8sed_store_path"
  echo m9make-store-path="$m9make_store_path"
  echo m10grep-store-path="$m10grep_store_path"
  echo m12diffutils-store-path="$m12diff_store_path"
  echo m13gawk-store-path="$m13gawk_store_path"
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
  echo findutils-configure-flags="$configure_flags"
  echo findutils-cflags="$CFLAGS"
  echo sort-path="$selected_sort"
  echo sort-version="$selected_sort_version"
  echo sort-provider=seed-coreutils
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-packaged-findutils-version="__SEED_FINDUTILS_VERSION__"
  echo runtime-dll=msys-2.0.dll
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$findutilsSourceScript = $findutilsSourceScript -replace '__FINDUTILS_SRC_URL__', $findutilsSrcUrl
$findutilsSourceScript = $findutilsSourceScript -replace '__FINDUTILS_SRC_SHA__', $findutilsSrcSha
$findutilsSourceScript = $findutilsSourceScript -replace '__FINDUTILS_SOURCE_VERSION__', $findutilsSourceVersion
$findutilsSourceScript = $findutilsSourceScript -replace '__SEED_FINDUTILS_VERSION__', $seedFindutilsVersion

$bootstrapSeedScriptEscaped = $bootstrapSeedScript.Replace("''", "'''")
$seedScriptEscaped = $seedScript.Replace("''", "'''")
$sedSourceScriptEscaped = $sedSourceScript.Replace("''", "'''")
$makeSourceScriptEscaped = $makeSourceScript.Replace("''", "'''")
$grepSourceScriptEscaped = $grepSourceScript.Replace("''", "'''")
$diffSourceScriptEscaped = $diffSourceScript.Replace("''", "'''")
$gawkSourceScriptEscaped = $gawkSourceScript.Replace("''", "'''")
$findutilsSourceScriptEscaped = $findutilsSourceScript.Replace("''", "'''")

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

__PKG_BINDINGS__

  bootstrapSeed = common.mkWindowsCmdDerivation {
    name = "m14-msys2-bootstrap-seed";
    attrs = {
__BOOTSTRAP_SEED_ATTRS__
      bootstrapSeedScript = ''
__BOOTSTRAP_SEED_SCRIPT__
'';
    };
    passAsFile = [ "bootstrapSeedScript" ];
    command = "copy /Y %bootstrapSeedScriptPath% %TEMP%\\m14-bootstrap-seed-script.cmd >NUL && call %TEMP%\\m14-bootstrap-seed-script.cmd && del /q %TEMP%\\m14-bootstrap-seed-script.cmd";
  };

  seed = common.mkWindowsCmdDerivation {
    name = "m14-msys2-build-seed";
    attrs = {
__SEED_ATTRS__
      bootstrapSeed = bootstrapSeed;
      seedScript = ''
__SEED_SCRIPT__
'';
    };
    passAsFile = [ "seedScript" ];
    command = "copy /Y %seedScriptPath% %TEMP%\\m14-seed-script.cmd >NUL && call %TEMP%\\m14-seed-script.cmd && del /q %TEMP%\\m14-seed-script.cmd";
  };

  m8Sed = common.mkWindowsCmdDerivation {
    name = "m8-gnused-source-smoke";
    attrs = {
      seed = seed;
      sed_src = sedSrc;
      sedSourceScript = ''
__M8_SED_SOURCE_SCRIPT__
'';
    };
    passAsFile = [ "sedSourceScript" ];
    command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %sedSourceScriptPath%";
  };

  m9Make = common.mkWindowsCmdDerivation {
    name = "m9-gnumake-chained-source-smoke";
    attrs = {
      seed = seed;
      m8Sed = m8Sed;
      make_src = makeSrc;
      makeSourceScript = ''
__M9_MAKE_SOURCE_SCRIPT__
'';
    };
    passAsFile = [ "makeSourceScript" ];
    command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %makeSourceScriptPath%";
  };

  m10Grep = common.mkWindowsCmdDerivation {
    name = "m10-gnugrep-chained-source-smoke";
    attrs = {
      seed = seed;
      m8Sed = m8Sed;
      m9Make = m9Make;
      grep_src = grepSrc;
      grepSourceScript = ''
__M10_GREP_SOURCE_SCRIPT__
'';
    };
    passAsFile = [ "grepSourceScript" ];
    command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m9Make%\\usr\\bin;%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %grepSourceScriptPath%";
  };
  m12Diffutils = common.mkWindowsCmdDerivation {
    name = "m12-diffutils-chained-source-smoke";
    attrs = {
      seed = seed;
      m8Sed = m8Sed;
      m9Make = m9Make;
      m10Grep = m10Grep;
      diff_src = diffSrc;
      diffSourceScript = ''
__M12_DIFF_SOURCE_SCRIPT__
'';
    };
    passAsFile = [ "diffSourceScript" ];
    command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m10Grep%\\usr\\bin;%m9Make%\\usr\\bin;%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %diffSourceScriptPath%";
  };

  m13Gawk = common.mkWindowsCmdDerivation {
  name = "m13-gawk-chained-source-smoke";
  attrs = {
    seed = seed;
    m8Sed = m8Sed;
    m9Make = m9Make;
    m10Grep = m10Grep;
    m12Diffutils = m12Diffutils;
    gawk_src = gawkSrc;
    gawkSourceScript = ''
__M13_GAWK_SOURCE_SCRIPT__
'';
  };
  passAsFile = [ "gawkSourceScript" ];
  command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m12Diffutils%\\usr\\bin;%m10Grep%\\usr\\bin;%m9Make%\\usr\\bin;%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %gawkSourceScriptPath%";
  };
in
common.mkWindowsCmdDerivation {
  name = "m14-findutils-chained-source-smoke";
  attrs = {
    seed = seed;
    m8Sed = m8Sed;
    m9Make = m9Make;
    m10Grep = m10Grep;
    m12Diffutils = m12Diffutils;
    m13Gawk = m13Gawk;
    findutils_src = findutilsSrc;
    findutilsSourceScript = ''
__M14_FINDUTILS_SOURCE_SCRIPT__
'';
  };
  passAsFile = [ "findutilsSourceScript" ];
  command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m13Gawk%\\usr\\bin;%m12Diffutils%\\usr\\bin;%m10Grep%\\usr\\bin;%m9Make%\\usr\\bin;%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %findutilsSourceScriptPath%";
}
'@

$expr = $exprTemplate -replace '__SED_SRC_SHA__', $sedSrcSha
$expr = $expr -replace '__MAKE_SRC_SHA__', $makeSrcSha
$expr = $expr -replace '__GREP_SRC_SHA__', $grepSrcSha
$expr = $expr -replace '__DIFF_SRC_SHA__', $diffSrcSha
$expr = $expr -replace '__GAWK_SRC_URL__', $gawkSrcUrl
$expr = $expr -replace '__GAWK_SRC_SHA__', $gawkSrcSha
$expr = $expr -replace '__GAWK_SOURCE_VERSION__', $gawkSourceVersion
$expr = $expr -replace '__FINDUTILS_SRC_URL__', $findutilsSrcUrl
$expr = $expr -replace '__FINDUTILS_SRC_SHA__', $findutilsSrcSha
$expr = $expr -replace '__FINDUTILS_SOURCE_VERSION__', $findutilsSourceVersion
$expr = $expr -replace '__PKG_BINDINGS__', $pkgBindingText
$expr = $expr -replace '__BOOTSTRAP_SEED_ATTRS__', $bootstrapSeedAttrText
$expr = $expr -replace '__BOOTSTRAP_SEED_SCRIPT__', $bootstrapSeedScriptEscaped
$expr = $expr -replace '__SEED_ATTRS__', $seedAttrText
$expr = $expr -replace '__SEED_SCRIPT__', $seedScriptEscaped
$expr = $expr -replace '__M8_SED_SOURCE_SCRIPT__', $sedSourceScriptEscaped
$expr = $expr -replace '__M9_MAKE_SOURCE_SCRIPT__', $makeSourceScriptEscaped
$expr = $expr -replace '__M10_GREP_SOURCE_SCRIPT__', $grepSourceScriptEscaped
$expr = $expr -replace '__M12_DIFF_SOURCE_SCRIPT__', $diffSourceScriptEscaped
$expr = $expr -replace '__M13_GAWK_SOURCE_SCRIPT__', $gawkSourceScriptEscaped
$expr = $expr -replace '__M14_FINDUTILS_SOURCE_SCRIPT__', $findutilsSourceScriptEscaped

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

    $buildOutput = Invoke-CapturedCommand -Label '3) Build chained source sed -> make -> grep -> diffutils -> gawk -> findutils smoke through daemon' -FilePath $nixBuildExe -ArgumentList @(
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

    $findExe = Join-Path $hostPath 'usr\bin\find.exe'
    $xargsExe = Join-Path $hostPath 'usr\bin\xargs.exe'
    $msysDll = Join-Path $hostPath 'usr\bin\msys-2.0.dll'
    $findVersionPath = Join-Path $hostPath 'findutils-source-version.txt'
    $xargsVersionPath = Join-Path $hostPath 'xargs-source-version.txt'
    $provenancePath = Join-Path $hostPath 'build-provenance.txt'

    if (-not (Test-Path -LiteralPath $findExe -PathType Leaf)) {
      throw "Expected file missing: $findExe"
    }
    if (-not (Test-Path -LiteralPath $xargsExe -PathType Leaf)) {
      throw "Expected file missing: $xargsExe"
    }
    if (-not (Test-Path -LiteralPath $msysDll -PathType Leaf)) {
      throw "Expected file missing: $msysDll"
    }
    if (-not (Test-Path -LiteralPath $findVersionPath -PathType Leaf)) {
      throw "Expected file missing: $findVersionPath"
    }
    if (-not (Test-Path -LiteralPath $xargsVersionPath -PathType Leaf)) {
      throw "Expected file missing: $xargsVersionPath"
    }
    if (-not (Test-Path -LiteralPath $provenancePath -PathType Leaf)) {
      throw "Expected file missing: $provenancePath"
    }

    $findVersionOutput = Invoke-CapturedCommand -Label '3b) find --version smoke' -FilePath $findExe -ArgumentList @('--version')
    $xargsVersionOutput = Invoke-CapturedCommand -Label '3c) xargs --version smoke' -FilePath $xargsExe -ArgumentList @('--version')
    if ($findVersionOutput -notmatch '(?im)\bGNU\s+findutils\b' -or $findVersionOutput -notmatch '(?im)\b4\.10\.0\b') {
      throw "Expected GNU findutils 4.10.0 marker in find --version output, got: $findVersionOutput"
    }
    if ($xargsVersionOutput -notmatch '(?im)\bGNU\s+findutils\b' -or $xargsVersionOutput -notmatch '(?im)\b4\.10\.0\b') {
      throw "Expected GNU findutils 4.10.0 marker in xargs --version output, got: $xargsVersionOutput"
    }
    $findVersionFileText = Get-Content -LiteralPath $findVersionPath -Raw
    $xargsVersionFileText = Get-Content -LiteralPath $xargsVersionPath -Raw
    if ($findVersionFileText -notmatch '(?im)\bGNU\s+findutils\b' -or $findVersionFileText -notmatch '(?im)\b4\.10\.0\b') {
      throw "Expected GNU findutils 4.10.0 marker in findutils-source-version.txt, got: $findVersionFileText"
    }
    if ($xargsVersionFileText -notmatch '(?im)\bGNU\s+findutils\b' -or $xargsVersionFileText -notmatch '(?im)\b4\.10\.0\b') {
      throw "Expected GNU findutils 4.10.0 marker in xargs-source-version.txt, got: $xargsVersionFileText"
    }

    $provenanceText = Get-Content -LiteralPath $provenancePath -Raw
    $scratchDir = Join-Path $env:TEMP ("m14-findutils-smoke-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null
    $treeRoot = Join-Path $scratchDir 'scratch'
    $nestedDir = Join-Path $treeRoot 'nested'
    $spaceDir = Join-Path $treeRoot 'with space'
    New-Item -ItemType Directory -Path $nestedDir -Force | Out-Null
    New-Item -ItemType Directory -Path $spaceDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $treeRoot 'root.txt') -Value @('root') -Encoding Ascii
    Set-Content -LiteralPath (Join-Path $nestedDir 'child.txt') -Value @('nested') -Encoding Ascii
    Set-Content -LiteralPath (Join-Path $nestedDir 'child.tmp') -Value @('tmp-one') -Encoding Ascii
    Set-Content -LiteralPath (Join-Path $spaceDir 'name with space.txt') -Value @('spaced') -Encoding Ascii
    Set-Content -LiteralPath (Join-Path $spaceDir 'remove.tmp') -Value @('tmp-two') -Encoding Ascii
    $captureArgCmd = Join-Path $scratchDir 'capture-arg.cmd'
    $captureBatchCmd = Join-Path $scratchDir 'capture-batch.cmd'
    Set-Content -LiteralPath $captureArgCmd -Value @(
      '@echo off',
      'setlocal EnableExtensions',
      'echo ARG:%*'
    ) -Encoding Ascii
    Set-Content -LiteralPath $captureBatchCmd -Value @(
      '@echo off',
      'setlocal EnableExtensions',
      'echo BATCH:%*'
    ) -Encoding Ascii
    try {
      $findTxtOutput = Invoke-CapturedCommand -Label '3d) find txt traversal smoke' -FilePath $findExe -ArgumentList @($treeRoot, '-type', 'f', '-name', '*.txt', '-print')
      $findTxtLines = ($findTxtOutput -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 -and -not $_.StartsWith('CMD:') -and -not $_.StartsWith('===') -and -not $_.StartsWith('EXIT=') })
      $normalizedFindTxt = @()
      foreach ($line in $findTxtLines) {
        $item = $line.Trim().Replace('\', '/')
        $rootNorm = $treeRoot.Replace('\', '/')
        if ($item.ToLower().StartsWith($rootNorm.ToLower())) {
          $item = $item.Substring($rootNorm.Length).TrimStart('/')
        }
        if ($item.Length -gt 0) {
          $normalizedFindTxt += $item
        }
      }
      if ($normalizedFindTxt.Count -ne 3 -or $normalizedFindTxt -notcontains 'root.txt' -or $normalizedFindTxt -notcontains 'nested/child.txt' -or $normalizedFindTxt -notcontains 'with space/name with space.txt') {
        throw "Expected find txt traversal to return root.txt, nested/child.txt, and with space/name with space.txt; got: $($normalizedFindTxt -join ', ')"
      }

      $xargsCmdLine = ('"{0}" "{1}" -type f -name "*.txt" -print0 | "{2}" -0 -n1 "{3}"' -f $findExe, $treeRoot, $xargsExe, $captureArgCmd)
      $xargsOutput = Invoke-CapturedCommand -Label '3e) find -print0 | xargs -0 -n1 smoke' -FilePath 'C:\Windows\System32\cmd.exe' -ArgumentList @('/d', '/c', $xargsCmdLine)
      if ($xargsOutput -notmatch 'name with space\.txt') {
        throw "Expected xargs output to include filename with space, got: $xargsOutput"
      }

      $execBatchOutput = Invoke-CapturedCommand -Label '3f) find -exec ... {} + smoke' -FilePath $findExe -ArgumentList @($treeRoot, '-type', 'f', '-name', '*.txt', '-exec', $captureBatchCmd, '{}', '+')
      if ($execBatchOutput -notmatch 'BATCH:.*root\.txt' -or $execBatchOutput -notmatch 'BATCH:.*name with space\.txt') {
        throw "Expected find -exec {} + batched output to include txt paths, got: $execBatchOutput"
      }

      Invoke-CapturedCommand -Label '3g) find delete tmp smoke' -FilePath $findExe -ArgumentList @($treeRoot, '-name', '*.tmp', '-delete') | Out-Null
      $tmpAfterOutput = Invoke-CapturedCommand -Label '3h) verify tmp deletion smoke' -FilePath $findExe -ArgumentList @($treeRoot, '-name', '*.tmp', '-print')
      $tmpAfterLines = @($tmpAfterOutput -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 -and -not $_.StartsWith('CMD:') -and -not $_.StartsWith('===') -and -not $_.StartsWith('EXIT=') })
      if ($tmpAfterLines.Count -ne 0) {
        throw "Expected find -delete to remove all *.tmp files, got: $tmpAfterOutput"
      }
    }
    finally {
      Remove-Item -LiteralPath $scratchDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    if ($provenanceText -notmatch [Regex]::Escape("findutils-src-url=$findutilsSrcUrl")) {
      throw "Expected findutils source URL marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("findutils-src-sha256=$findutilsSrcSha")) {
      throw "Expected findutils source SHA marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("findutils-source-version=$findutilsSourceVersion")) {
      throw "Expected findutils source version marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m8sed-store-path=/nix/store/') {
      throw "Expected m8sed-store-path marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m9make-store-path=/nix/store/') {
      throw "Expected m9make-store-path marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m10grep-store-path=/nix/store/') {
      throw "Expected m10grep-store-path marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m12diffutils-store-path=/nix/store/') {
      throw "Expected m12diffutils-store-path marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m13gawk-store-path=/nix/store/') {
      throw "Expected m13gawk-store-path marker in provenance output, got: $provenanceText"
    }
    $m8SedPathMatch = [Regex]::Match($provenanceText, '(?im)^m8sed-store-path=(.+)$')
    $m9MakePathMatch = [Regex]::Match($provenanceText, '(?im)^m9make-store-path=(.+)$')
    $m10GrepPathMatch = [Regex]::Match($provenanceText, '(?im)^m10grep-store-path=(.+)$')
    $m12DiffPathMatch = [Regex]::Match($provenanceText, '(?im)^m12diffutils-store-path=(.+)$')
    $m13GawkPathMatch = [Regex]::Match($provenanceText, '(?im)^m13gawk-store-path=(.+)$')
    $selectedSedPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-sed-path=(.+)$')
    $selectedMakePathMatch = [Regex]::Match($provenanceText, '(?im)^selected-make-path=(.+)$')
    $selectedGrepPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-grep-path=(.+)$')
    $selectedDiffPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-diff-path=(.+)$')
    $selectedCmpPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-cmp-path=(.+)$')
    $selectedAwkPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-awk-path=(.+)$')
    $selectedGawkPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-gawk-path=(.+)$')
    $sortPathMatch = [Regex]::Match($provenanceText, '(?im)^sort-path=(.+)$')
    if (-not $m8SedPathMatch.Success -or -not $m9MakePathMatch.Success -or -not $m10GrepPathMatch.Success -or -not $m12DiffPathMatch.Success -or -not $m13GawkPathMatch.Success -or -not $selectedSedPathMatch.Success -or -not $selectedMakePathMatch.Success -or -not $selectedGrepPathMatch.Success -or -not $selectedDiffPathMatch.Success -or -not $selectedCmpPathMatch.Success -or -not $selectedAwkPathMatch.Success -or -not $selectedGawkPathMatch.Success -or -not $sortPathMatch.Success) {
      throw "Expected m8/m9/m10/m12/m13 and selected tool path lines in provenance output, got: $provenanceText"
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
    $selectedSedPathNorm = & $NormalizeStorePath $selectedSedPathMatch.Groups[1].Value.Trim()
    $selectedMakePathNorm = & $NormalizeStorePath $selectedMakePathMatch.Groups[1].Value.Trim()
    $selectedGrepPathNorm = & $NormalizeStorePath $selectedGrepPathMatch.Groups[1].Value.Trim()
    $selectedDiffPathNorm = & $NormalizeStorePath $selectedDiffPathMatch.Groups[1].Value.Trim()
    $selectedCmpPathNorm = & $NormalizeStorePath $selectedCmpPathMatch.Groups[1].Value.Trim()
    $selectedAwkPathNorm = & $NormalizeStorePath $selectedAwkPathMatch.Groups[1].Value.Trim()
    $selectedGawkPathNorm = & $NormalizeStorePath $selectedGawkPathMatch.Groups[1].Value.Trim()
    $sortPathNorm = & $NormalizeStorePath $sortPathMatch.Groups[1].Value.Trim()
    $expectedSedPath = $m8SedPathNorm + '/usr/bin/sed'
    $expectedMakePath = $m9MakePathNorm + '/usr/bin/make'
    $expectedGrepPath = $m10GrepPathNorm + '/usr/bin/grep'
    $expectedDiffPath = $m12DiffPathNorm + '/usr/bin/diff'
    $expectedCmpPath = $m12DiffPathNorm + '/usr/bin/cmp'
    $expectedAwkPath = $m13GawkPathNorm + '/usr/bin/awk'
    $expectedGawkPath = $m13GawkPathNorm + '/usr/bin/gawk'
    if ($selectedSedPathNorm -ne $expectedSedPath -and $selectedSedPathNorm -ne ($expectedSedPath + '.exe')) {
      throw "Expected selected-sed-path under recorded m8sed-store-path. m8sed-store-path=$m8SedPathNorm selected-sed-path=$selectedSedPathNorm"
    }
    if ($selectedMakePathNorm -ne $expectedMakePath -and $selectedMakePathNorm -ne ($expectedMakePath + '.exe')) {
      throw "Expected selected-make-path under recorded m9make-store-path. m9make-store-path=$m9MakePathNorm selected-make-path=$selectedMakePathNorm"
    }
    if ($selectedGrepPathNorm -ne $expectedGrepPath -and $selectedGrepPathNorm -ne ($expectedGrepPath + '.exe')) {
      throw "Expected selected-grep-path under recorded m10grep-store-path. m10grep-store-path=$m10GrepPathNorm selected-grep-path=$selectedGrepPathNorm"
    }
    if ($selectedDiffPathNorm -ne $expectedDiffPath -and $selectedDiffPathNorm -ne ($expectedDiffPath + '.exe')) {
      throw "Expected selected-diff-path under recorded m12diffutils-store-path. m12diffutils-store-path=$m12DiffPathNorm selected-diff-path=$selectedDiffPathNorm"
    }
    if ($selectedCmpPathNorm -ne $expectedCmpPath -and $selectedCmpPathNorm -ne ($expectedCmpPath + '.exe')) {
      throw "Expected selected-cmp-path under recorded m12diffutils-store-path. m12diffutils-store-path=$m12DiffPathNorm selected-cmp-path=$selectedCmpPathNorm"
    }
    if (($selectedAwkPathNorm -ne $expectedAwkPath -and $selectedAwkPathNorm -ne ($expectedAwkPath + '.exe')) -or ($selectedGawkPathNorm -ne $expectedGawkPath -and $selectedGawkPathNorm -ne ($expectedGawkPath + '.exe'))) {
      throw "Expected selected awk/gawk under recorded m13gawk-store-path. m13gawk-store-path=$m13GawkPathNorm selected-awk-path=$selectedAwkPathNorm selected-gawk-path=$selectedGawkPathNorm"
    }
    if ($sortPathNorm -like "$m8SedPathNorm*" -or $sortPathNorm -like "$m9MakePathNorm*" -or $sortPathNorm -like "$m10GrepPathNorm*" -or $sortPathNorm -like "$m12DiffPathNorm*" -or $sortPathNorm -like "$m13GawkPathNorm*" -or $sortPathNorm -like "$logicalPath*") {
      throw "Expected sort-path to remain seed/coreutils-provided and outside chained source outputs, got: $sortPathNorm"
    }
    if ($provenanceText -notmatch '(?im)^selected-sed-version=.*GNU sed.*4\.9') {
      throw "Expected selected-sed-version marker for GNU sed 4.9 in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-make-version=.*GNU Make.*4\.4\.1') {
      throw "Expected selected-make-version marker for GNU Make 4.4.1 in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-grep-version=.*GNU grep.*3\.12') {
      throw "Expected selected-grep-version marker for GNU grep 3.12 in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-diff-version=.*GNU diffutils.*3\.12') {
      throw "Expected selected-diff-version marker for GNU diffutils 3.12 in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-cmp-version=.*GNU diffutils.*3\.12') {
      throw "Expected selected-cmp-version marker for GNU diffutils 3.12 in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-awk-version=.*GNU Awk.*5\.4\.0' -or $provenanceText -notmatch '(?im)^selected-gawk-version=.*GNU Awk.*5\.4\.0') {
      throw "Expected selected-awk-version and selected-gawk-version markers for GNU Awk 5.4.0 in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^findutils-configure-flags=.*--disable-nls' -or $provenanceText -notmatch '(?im)^findutils-configure-flags=.*--without-selinux' -or $provenanceText -notmatch '(?im)^findutils-configure-flags=.*--disable-dependency-tracking' -or $provenanceText -notmatch '(?im)^findutils-configure-flags=.*--localstatedir=/var/cache') {
      throw "Expected required findutils configure flags markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^findutils-cflags=-std=gnu17 -g -O2$') {
      throw "Expected findutils CFLAGS marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^sort-provider=seed-coreutils$') {
      throw "Expected sort-provider=seed-coreutils marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^sort-version=') {
      throw "Expected sort-version line in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^seed-gcc-version=') {
      throw "Expected seed-gcc-version line in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("seed-packaged-findutils-version=$seedFindutilsVersion")) {
      throw "Expected seed-packaged-findutils-version marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^runtime-dll=msys-2\.0\.dll$') {
      throw "Expected runtime-dll=msys-2.0.dll marker in provenance output, got: $provenanceText"
    }

    Write-Host 'ASSERT: source-built find.exe/xargs.exe exist with expected version, behavior, chained sed/make/grep/diffutils/gawk provenance markers, and seed/coreutils sort caveat'
    Write-Host ("M14 output path: {0}" -f $logicalPath)
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  Invoke-CapturedCommand -Label '4) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  $serviceInstalled = $false
  Assert-ServiceTeardown
  $serviceRemoved = $true

  Write-Host 'M14 GNU findutils chained source smoke passed.'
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
