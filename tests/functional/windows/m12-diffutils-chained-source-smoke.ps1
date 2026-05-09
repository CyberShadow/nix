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
    if ($trim -match '^"?([A-Za-z]:\\[^"\s]+)"?$') {
      return $matches[1]
    }
    if ($trim -match '(\/nix\/store\/[A-Za-z0-9._+-]+)') {
      return $matches[1]
    }
    if ($trim -match '([A-Za-z]:\\[^"''\s]+)') {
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
$exprPath = Join-Path $PSScriptRoot "m12-diffutils-chained-source-$runId.nix"
$serviceInstalled = $false
$serviceRemoved = $false

$sedSrcSha = '6e226b732e1cd739464ad6862bd1a1aba42d7982922da7a53519631d24975181'
$makeSrcSha = 'dd16fb1d67bfab79a72f5e8390735c49e3e8e70b4945a15ab1f81ddb78658fb3'
$grepSrcSha = '2649b27c0e90e632eadcd757be06c6e9a4f48d941de51e7c0f83ff76408a07b9'
$diffSrcSha = '7c8b7f9fc8609141fdea9cece85249d308624391ff61dedaf528fcb337727dfd'
$seedMakeVersion = '4.4.1-2'
$seedGrepVersion = '1~3.0-7'
$seedDiffutilsVersion = '3.12-1'
$seedGawkVersion = '5.4.0-1'
$seedFinalizationSteps = @(
  'echo M12 seed clearing read-only/hidden/system attributes under %out%',
  'if exist "%out%\*" C:\Windows\System32\attrib.exe -R -H -S "%out%\*" /S /D',
  'if exist "%out%\" C:\Windows\System32\attrib.exe -R -H -S "%out%" /D',
  'set "m12SeedAttrProbe=%out%\tmp\m12-seed-attr-probe.txt"',
  'echo ok> "%m12SeedAttrProbe%"',
  'if not exist "%m12SeedAttrProbe%" (echo M12 seed failed to create writable probe under %out% & exit /b 1)',
  'del /q "%m12SeedAttrProbe%"',
  'if exist "%m12SeedAttrProbe%" (echo M12 seed failed to delete writable probe under %out% & exit /b 1)'
)
$seedFragments = New-Msys2SeedFragments -LabelPrefix 'M12' -PackageNamePrefix 'm12' -Packages (Get-Msys2BootstrapSmokePackages -IncludeGzip) -PruneGccCpp -SeedFinalizationSteps $seedFinalizationSteps
$bootstrapSeedAttrText = $seedFragments.BootstrapSeedAttrs
$seedAttrText = $seedFragments.SeedAttrs
$pkgBindingText = $seedFragments.PackageBindings
$bootstrapSeedScript = $seedFragments.BootstrapSeedScript
$seedScript = $seedFragments.SeedScript
$seedScript = $seedScript.Replace(
  'C:\Windows\System32\tar.exe -xf %pkg_w32api_runtime% -C %out% --exclude=usr/share/* --exclude=usr/lib/w32api/lib*.a || exit /b 1',
  'C:\Windows\System32\tar.exe -xf %pkg_w32api_runtime% -C %out% --exclude=usr/share/* --exclude=usr/include/w32api/* --exclude=usr/lib/w32api/lib*.a || exit /b 1'
)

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
cp /usr/bin/msys-2.0.dll "$out_u/usr/bin/msys-2.0.dll"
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
cp /usr/bin/msys-2.0.dll "$out_u/usr/bin/msys-2.0.dll"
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

$bootstrapSeedScriptEscaped = $bootstrapSeedScript.Replace("''", "'''")
$seedScriptEscaped = $seedScript.Replace("''", "'''")
$sedSourceScriptEscaped = $sedSourceScript.Replace("''", "'''")
$makeSourceScriptEscaped = $makeSourceScript.Replace("''", "'''")
$grepSourceScriptEscaped = $grepSourceScript.Replace("''", "'''")
$diffSourceScriptEscaped = $diffSourceScript.Replace("''", "'''")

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

__PKG_BINDINGS__

  bootstrapSeed = common.mkWindowsCmdDerivation {
    name = "m12-msys2-bootstrap-seed";
    attrs = {
__BOOTSTRAP_SEED_ATTRS__
      bootstrapSeedScript = ''
__BOOTSTRAP_SEED_SCRIPT__
'';
    };
    passAsFile = [ "bootstrapSeedScript" ];
    command = "copy /Y %bootstrapSeedScriptPath% %TEMP%\\m12-bootstrap-seed-script.cmd >NUL && call %TEMP%\\m12-bootstrap-seed-script.cmd && del /q %TEMP%\\m12-bootstrap-seed-script.cmd";
  };

  seed = common.mkWindowsCmdDerivation {
    name = "m12-msys2-build-seed";
    attrs = {
__SEED_ATTRS__
      bootstrapSeed = bootstrapSeed;
      seedScript = ''
__SEED_SCRIPT__
'';
    };
    passAsFile = [ "seedScript" ];
    command = "copy /Y %seedScriptPath% %TEMP%\\m12-seed-script.cmd >NUL && call %TEMP%\\m12-seed-script.cmd && del /q %TEMP%\\m12-seed-script.cmd";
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
in
common.mkWindowsCmdDerivation {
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
}
'@

$expr = $exprTemplate -replace '__SED_SRC_SHA__', $sedSrcSha
$expr = $expr -replace '__MAKE_SRC_SHA__', $makeSrcSha
$expr = $expr -replace '__GREP_SRC_SHA__', $grepSrcSha
$expr = $expr -replace '__DIFF_SRC_SHA__', $diffSrcSha
$expr = $expr -replace '__PKG_BINDINGS__', $pkgBindingText
$expr = $expr -replace '__BOOTSTRAP_SEED_ATTRS__', $bootstrapSeedAttrText
$expr = $expr -replace '__BOOTSTRAP_SEED_SCRIPT__', $bootstrapSeedScriptEscaped
$expr = $expr -replace '__SEED_ATTRS__', $seedAttrText
$expr = $expr -replace '__SEED_SCRIPT__', $seedScriptEscaped
$expr = $expr -replace '__M8_SED_SOURCE_SCRIPT__', $sedSourceScriptEscaped
$expr = $expr -replace '__M9_MAKE_SOURCE_SCRIPT__', $makeSourceScriptEscaped
$expr = $expr -replace '__M10_GREP_SOURCE_SCRIPT__', $grepSourceScriptEscaped
$expr = $expr -replace '__M12_DIFF_SOURCE_SCRIPT__', $diffSourceScriptEscaped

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

    $buildOutput = Invoke-CapturedCommand -Label '3) Build chained source sed -> make -> grep -> diffutils smoke through daemon' -FilePath $nixBuildExe -ArgumentList @(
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

    $diffExe = Join-Path $hostPath 'usr\bin\diff.exe'
    $cmpExe = Join-Path $hostPath 'usr\bin\cmp.exe'
    $versionPath = Join-Path $hostPath 'diffutils-source-version.txt'
    $provenancePath = Join-Path $hostPath 'build-provenance.txt'

    if (-not (Test-Path -LiteralPath $diffExe -PathType Leaf)) {
      throw "Expected file missing: $diffExe"
    }
    if (-not (Test-Path -LiteralPath $cmpExe -PathType Leaf)) {
      throw "Expected file missing: $cmpExe"
    }
    if (-not (Test-Path -LiteralPath $versionPath -PathType Leaf)) {
      throw "Expected file missing: $versionPath"
    }
    if (-not (Test-Path -LiteralPath $provenancePath -PathType Leaf)) {
      throw "Expected file missing: $provenancePath"
    }

    $diffVersionOutput = Invoke-CapturedCommand -Label '3b) diff --version smoke' -FilePath $diffExe -ArgumentList @('--version')
    $cmpVersionOutput = Invoke-CapturedCommand -Label '3c) cmp --version smoke' -FilePath $cmpExe -ArgumentList @('--version')
    if ($diffVersionOutput -notmatch '(?im)\bGNU\s+diffutils\b' -or $diffVersionOutput -notmatch '(?im)\b3\.12\b') {
      throw "Expected GNU diffutils 3.12 marker in diff --version output, got: $diffVersionOutput"
    }
    if ($cmpVersionOutput -notmatch '(?im)\bGNU\s+diffutils\b' -or $cmpVersionOutput -notmatch '(?im)\b3\.12\b') {
      throw "Expected GNU diffutils 3.12 marker in cmp --version output, got: $cmpVersionOutput"
    }

    $scratchDir = Join-Path $env:TEMP ("m12-diffutils-smoke-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null
    $aPath = Join-Path $scratchDir 'a.txt'
    $aCopyPath = Join-Path $scratchDir 'a-copy.txt'
    $bPath = Join-Path $scratchDir 'b.txt'
    Set-Content -LiteralPath $aPath -Value @('alpha', 'beta', 'gamma') -Encoding Ascii
    Set-Content -LiteralPath $aCopyPath -Value @('alpha', 'beta', 'gamma') -Encoding Ascii
    Set-Content -LiteralPath $bPath -Value @('alpha', 'BETA', 'gamma', 'delta') -Encoding Ascii
    try {
      $null = Invoke-CapturedCommand -Label '3d) diff identical files exits zero' -FilePath $diffExe -ArgumentList @($aPath, $aCopyPath)

      $old = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try {
        $diffChangedOutput = & $diffExe $aPath $bPath 2>&1 | Out-String
        $diffChangedExit = $LASTEXITCODE
      }
      finally {
        $ErrorActionPreference = $old
      }
      if ($diffChangedExit -eq 0) {
        throw "Expected diff on changed files to exit non-zero, got exit code 0 output: $diffChangedOutput"
      }
      if ($diffChangedOutput -notmatch 'BETA|delta') {
        throw "Expected diff changed-output markers in output, got: $diffChangedOutput"
      }

      $ErrorActionPreference = 'Continue'
      try {
        $diffUnifiedOutput = & $diffExe '-u' $aPath $bPath 2>&1 | Out-String
        $diffUnifiedExit = $LASTEXITCODE
      }
      finally {
        $ErrorActionPreference = $old
      }
      if ($diffUnifiedExit -eq 0) {
        throw "Expected diff -u on changed files to exit non-zero, got exit code 0 output: $diffUnifiedOutput"
      }
      if ($diffUnifiedOutput -notmatch '(?m)^--- ' -or $diffUnifiedOutput -notmatch '(?m)^\+\+\+ ' -or $diffUnifiedOutput -notmatch '(?m)^@@ ') {
        throw "Expected unified diff markers (---, +++, @@), got: $diffUnifiedOutput"
      }

      $null = Invoke-CapturedCommand -Label '3e) cmp identical files exits zero' -FilePath $cmpExe -ArgumentList @('-s', $aPath, $aCopyPath)

      $ErrorActionPreference = 'Continue'
      try {
        $cmpChangedOutput = & $cmpExe '-s' $aPath $bPath 2>&1 | Out-String
        $cmpChangedExit = $LASTEXITCODE
      }
      finally {
        $ErrorActionPreference = $old
      }
      if ($cmpChangedExit -eq 0) {
        throw "Expected cmp -s on changed files to exit non-zero, got exit code 0 output: $cmpChangedOutput"
      }
    }
    finally {
      Remove-Item -LiteralPath $scratchDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $provenanceText = Get-Content -LiteralPath $provenancePath -Raw
    if ($provenanceText -notmatch [Regex]::Escape("diffutils-src-sha256=$diffSrcSha")) {
      throw "Expected diffutils source SHA marker in provenance output, got: $provenanceText"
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
    $m8SedPathMatch = [Regex]::Match($provenanceText, '(?im)^m8sed-store-path=(.+)$')
    $m9MakePathMatch = [Regex]::Match($provenanceText, '(?im)^m9make-store-path=(.+)$')
    $m10GrepPathMatch = [Regex]::Match($provenanceText, '(?im)^m10grep-store-path=(.+)$')
    $selectedSedPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-sed-path=(.+)$')
    $selectedMakePathMatch = [Regex]::Match($provenanceText, '(?im)^selected-make-path=(.+)$')
    $selectedGrepPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-grep-path=(.+)$')
    if (-not $m8SedPathMatch.Success -or -not $m9MakePathMatch.Success -or -not $m10GrepPathMatch.Success -or -not $selectedSedPathMatch.Success -or -not $selectedMakePathMatch.Success -or -not $selectedGrepPathMatch.Success) {
      throw "Expected m8/m9/m10 and selected sed/make/grep path lines in provenance output, got: $provenanceText"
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
    $selectedSedPathNorm = & $NormalizeStorePath $selectedSedPathMatch.Groups[1].Value.Trim()
    $selectedMakePathNorm = & $NormalizeStorePath $selectedMakePathMatch.Groups[1].Value.Trim()
    $selectedGrepPathNorm = & $NormalizeStorePath $selectedGrepPathMatch.Groups[1].Value.Trim()
    $expectedSedPath = $m8SedPathNorm + '/usr/bin/sed'
    $expectedMakePath = $m9MakePathNorm + '/usr/bin/make'
    $expectedGrepPath = $m10GrepPathNorm + '/usr/bin/grep'
    if ($selectedSedPathNorm -ne $expectedSedPath -and $selectedSedPathNorm -ne ($expectedSedPath + '.exe')) {
      throw "Expected selected-sed-path under recorded m8sed-store-path. m8sed-store-path=$m8SedPathNorm selected-sed-path=$selectedSedPathNorm"
    }
    if ($selectedMakePathNorm -ne $expectedMakePath -and $selectedMakePathNorm -ne ($expectedMakePath + '.exe')) {
      throw "Expected selected-make-path under recorded m9make-store-path. m9make-store-path=$m9MakePathNorm selected-make-path=$selectedMakePathNorm"
    }
    if ($selectedGrepPathNorm -ne $expectedGrepPath -and $selectedGrepPathNorm -ne ($expectedGrepPath + '.exe')) {
      throw "Expected selected-grep-path under recorded m10grep-store-path. m10grep-store-path=$m10GrepPathNorm selected-grep-path=$selectedGrepPathNorm"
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
    if ($provenanceText -notmatch '(?im)^diffutils-configure-flags=.*--disable-threads') {
      throw "Expected diffutils configure flags marker with --disable-threads in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^seed-gcc-version=') {
      throw "Expected seed-gcc-version line in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("seed-packaged-diffutils-version=$seedDiffutilsVersion")) {
      throw "Expected seed-packaged-diffutils-version marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("seed-packaged-gawk-version=$seedGawkVersion")) {
      throw "Expected seed-packaged-gawk-version marker in provenance output, got: $provenanceText"
    }

    Write-Host 'ASSERT: source-built diff.exe/cmp.exe exist with expected version, behavior, and chained sed/make/grep provenance markers'
    Write-Host ("M12 output path: {0}" -f $logicalPath)
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  Invoke-CapturedCommand -Label '4) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  $serviceInstalled = $false
  Assert-ServiceTeardown
  $serviceRemoved = $true

  Write-Host 'M12 GNU diffutils chained source smoke passed.'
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
