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
  param(
    [Parameter(Mandatory = $true)][string]$OutputText,
    [string]$PreferredNamePattern = ''
  )

  $lines = ($OutputText -split "`r?`n") | Where-Object { $_.Trim().Length -gt 0 }
  $reversed = @($lines)
  [array]::Reverse($reversed)
  $highConfidence = New-Object System.Collections.Generic.List[string]
  $fallback = New-Object System.Collections.Generic.List[string]

  foreach ($line in $reversed) {
    $trim = $line.Trim()
    if ($trim -match '^"([A-Za-z]:\\ProgramData\\nix\\store\\[^"]+)"(?:\s+(?:cached|downloaded)|\s+\((?:cached|downloaded)\))$') {
      $highConfidence.Add($matches[1])
      continue
    }
    if ($trim -match '^"?(\/nix\/store\/[^"\s]+)"?(?:\s+(?:cached|downloaded)|\s+\((?:cached|downloaded)\))$') {
      $highConfidence.Add($matches[1])
      continue
    }
    if ($trim -match '^([A-Za-z]:\\ProgramData\\nix\\store\\(?:[^\\\r\n]+\\)*[^\\\s"'']+)(?:\s+(?:cached|downloaded)|\s+\((?:cached|downloaded)\))$') {
      $highConfidence.Add($matches[1])
      continue
    }
    if ($trim -match "^'?(\/nix\/store\/[^'\s]+)'?$") {
      $fallback.Add($matches[1])
      continue
    }
    if ($trim -match '^([A-Za-z]:\\ProgramData\\nix\\store\\(?:[^\\\r\n]+\\)*[^\\\s"'']+)$') {
      $fallback.Add($matches[1])
      continue
    }
  }
  if ($PreferredNamePattern.Length -gt 0) {
    $preferredEscaped = [Regex]::Escape($PreferredNamePattern)
    $preferredStoreRegex = "(?i)(^|[/\\])[0-9a-z]{32}-$preferredEscaped$"
    foreach ($candidate in @($highConfidence + $fallback)) {
      if ($candidate -match $preferredStoreRegex) {
        return $candidate
      }
    }
    throw "Could not find preferred output path '$PreferredNamePattern' in nix-build output"
  }
  if ($highConfidence.Count -gt 0) {
    return $highConfidence[0]
  }
  if ($fallback.Count -gt 0) {
    return $fallback[0]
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

function ConvertTo-MsysPath {
  param([Parameter(Mandatory = $true)][string]$Path)

  if ($Path -match '^([A-Za-z]):\\(.*)$') {
    $drive = $matches[1].ToLowerInvariant()
    $tail = $matches[2] -replace '\\', '/'
    return "/cygdrive/$drive/$tail"
  }
  return ($Path -replace '\\', '/')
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
$exprPath = Join-Path $PSScriptRoot "m18-gnugzip-chained-source-$runId.nix"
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
$tarSrcSha = '4d62ff37342ec7aed748535323930c7cf94acf71c3591882b26a7ea50f3edc16'
$tarSrcUrl = 'https://ftp.gnu.org/gnu/tar/tar-1.35.tar.xz'
$tarSourceVersion = '1.35'
$gzipSrcSha = '01a7b881bd220bfdf615f97b8718f80bdfd3f6add385b993dcf6efd14e8c0ac6'
$gzipSrcUrl = 'https://ftp.gnu.org/gnu/gzip/gzip-1.14.tar.xz'
$gzipSourceVersion = '1.14'
$seedFinalizationSteps = @(
  'echo M18 seed clearing read-only/hidden/system attributes under %out%',
  'if exist "%out%\*" C:\Windows\System32\attrib.exe -R -H -S "%out%\*" /S /D',
  'if exist "%out%\" C:\Windows\System32\attrib.exe -R -H -S "%out%" /D',
  'if exist "%out%\usr\include\utime.h" del /q /f "%out%\usr\include\utime.h"',
  'if exist "%out%\usr\include\utime.h" (echo M18 seed failed to prune problematic header utime.h & exit /b 1)',
  'if exist "%out%\usr\include\threads.h" del /q /f "%out%\usr\include\threads.h"',
  'if exist "%out%\usr\include\threads.h" (echo M18 seed failed to prune problematic header threads.h & exit /b 1)',
  'if exist "%out%\usr\include\sysexits.h" del /q /f "%out%\usr\include\sysexits.h"',
  'if exist "%out%\usr\include\sysexits.h" (echo M18 seed failed to prune problematic header sysexits.h & exit /b 1)',
  'set "m18SeedAttrProbe=%out%\tmp\m18-seed-attr-probe.txt"',
  'echo ok> "%m18SeedAttrProbe%"',
  'if not exist "%m18SeedAttrProbe%" (echo M18 seed failed to create writable probe under %out% & exit /b 1)',
  'del /q "%m18SeedAttrProbe%"',
  'if exist "%m18SeedAttrProbe%" (echo M18 seed failed to delete writable probe under %out% & exit /b 1)'
)
$seedFragments = New-Msys2SeedFragments -LabelPrefix 'M18' -PackageNamePrefix 'm18' -Packages (Get-Msys2BootstrapSmokePackages -IncludeGzip) -PruneGccCpp -SeedFinalizationSteps $seedFinalizationSteps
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
  echo "M18 m16 predecessor sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M18 m16 predecessor make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
if [[ "$selected_grep" != "$m10grep_u"* ]]; then
  echo "M18 m16 predecessor grep assertion failed: selected grep path '$selected_grep' is not under '$m10grep_u'"
  exit 1
fi
if [[ "$selected_diff" != "$m12diff_u"* ]]; then
  echo "M18 m16 predecessor diff assertion failed: selected diff path '$selected_diff' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_cmp" != "$m12diff_u"* ]]; then
  echo "M18 m16 predecessor cmp assertion failed: selected cmp path '$selected_cmp' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_awk" != "$m13gawk_u"* ]]; then
  echo "M18 m16 predecessor awk assertion failed: selected awk path '$selected_awk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_gawk" != "$m13gawk_u"* ]]; then
  echo "M18 m16 predecessor gawk assertion failed: selected gawk path '$selected_gawk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_find" != "$m14findutils_u"* ]]; then
  echo "M18 m16 predecessor find assertion failed: selected find path '$selected_find' is not under '$m14findutils_u'"
  exit 1
fi
if [[ "$selected_xargs" != "$m14findutils_u"* ]]; then
  echo "M18 m16 predecessor xargs assertion failed: selected xargs path '$selected_xargs' is not under '$m14findutils_u'"
  exit 1
fi
tar -xJf "$m4_src_u" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M18 m16 predecessor headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/lib/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/lib/localcharset.c"; then
  echo "M18 m16 predecessor localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
  sed -i "s/defined WINDOWS_NATIVE || defined __CYGWIN__/defined WINDOWS_NATIVE \\/\\* M18 m16 predecessor headerless PoC: strip Cygwin WinNLS branch *\\//g" "$top/src/lib/localename-unsafe.c"
fi
if grep -q "defined WINDOWS_NATIVE || defined __CYGWIN__" "$top/src/lib/localename-unsafe.c"; then
  echo "M18 m16 predecessor localename patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/execute.c"; then
  sed -i "s@^# if defined _WIN32 || defined __CYGWIN__\$@# if defined _WIN32 || (defined __CYGWIN__ \&\& !defined __MSYS__) /* M18 m16 predecessor PoC: avoid extended_environ link gap on MSYS */@g" "$top/src/lib/execute.c"
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/execute.c"; then
  echo "M18 m16 predecessor execute patch failed: extended_environ guard still unchanged"
  exit 1
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/spawn-pipe.c"; then
  sed -i "s@^# if defined _WIN32 || defined __CYGWIN__\$@# if defined _WIN32 || (defined __CYGWIN__ \&\& !defined __MSYS__) /* M18 m16 predecessor PoC: avoid extended_environ link gap on MSYS */@g" "$top/src/lib/spawn-pipe.c"
fi
if grep -q '^# if defined _WIN32 || defined __CYGWIN__$' "$top/src/lib/spawn-pipe.c"; then
  echo "M18 m16 predecessor spawn-pipe patch failed: extended_environ guard still unchanged"
  exit 1
fi
cd "$top/build"
export CONFIG_SHELL=/usr/bin/sh
export SHELL=/usr/bin/sh
export CC=gcc
export CFLAGS='-std=gnu17 -g -O2'
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --without-libsigsegv --without-libintl-prefix --without-libiconv-prefix --disable-dependency-tracking --with-syscmd-shell=/usr/bin/sh --enable-cross-guesses=conservative"
if ! "$top/src/configure" $configure_flags; then
  echo 'M18 m16 predecessor m4 configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
if "$selected_make" V=1 -j"$build_jobs" -C lib all && "$selected_make" V=1 -j"$build_jobs" -C src m4.exe; then
  echo "M18 m16 predecessor built m4.exe via targeted lib/all and src/m4.exe"
elif "$selected_make" V=1 -j"$build_jobs" -C src m4.exe; then
  echo "M18 m16 predecessor built m4.exe via src/m4.exe fallback target"
else
  echo "M18 m16 predecessor m4 targeted build failed"
  exit 1
fi
if [ -f src/m4.exe ]; then
  cp src/m4.exe "$out_u/usr/bin/m4.exe"
elif [ -f m4.exe ]; then
  cp m4.exe "$out_u/usr/bin/m4.exe"
else
  echo "M18 m16 predecessor m4 build failed: m4.exe missing"
  exit 1
fi
cp /usr/bin/sh.exe "$out_u/usr/bin/sh.exe"
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
"$out_u/usr/bin/m4.exe" --version > "$out_u/m4-source-version.txt"
chmod -R u+w "$top" || true
'@
$m4SourceScript = $m4SourceScript.Replace('__M4_SRC_URL__', $m4SrcUrl)
$m4SourceScript = $m4SourceScript.Replace('__M4_SRC_SHA__', $m4SrcSha)
$m4SourceScript = $m4SourceScript.Replace('__M4_SOURCE_VERSION__', $m4SourceVersion)

$tarSourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
tar_src_u="$(/usr/bin/cygpath -u "$tar_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
m9make_u="$(/usr/bin/cygpath -u "$m9Make")"
m10grep_u="$(/usr/bin/cygpath -u "$m10Grep")"
m12diff_u="$(/usr/bin/cygpath -u "$m12Diffutils")"
m13gawk_u="$(/usr/bin/cygpath -u "$m13Gawk")"
m14findutils_u="$(/usr/bin/cygpath -u "$m14Findutils")"
m16m4_u="$(/usr/bin/cygpath -u "$m16M4")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m16m4_u/usr/bin:$m14findutils_u/usr/bin:$m13gawk_u/usr/bin:$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin"
selected_sed="$(command -v sed)"
selected_make="$(command -v make)"
selected_grep="$(command -v grep)"
selected_diff="$(command -v diff)"
selected_cmp="$(command -v cmp)"
selected_awk="$(command -v awk)"
selected_gawk="$(command -v gawk)"
selected_find="$(command -v find)"
selected_xargs="$(command -v xargs)"
selected_m4="$(command -v m4)"
selected_sed_version="$("$selected_sed" --version | head -1)"
selected_make_version="$("$selected_make" --version | head -1)"
selected_grep_version="$("$selected_grep" --version | head -1)"
selected_diff_version="$("$selected_diff" --version | head -1)"
selected_cmp_version="$("$selected_cmp" --version | head -1)"
selected_awk_version="$("$selected_awk" --version 2>/dev/null | head -1 || true)"
selected_gawk_version="$("$selected_gawk" --version 2>/dev/null | head -1 || true)"
selected_find_version="$("$selected_find" --version | head -1)"
selected_xargs_version="$("$selected_xargs" --version | head -1)"
selected_m4_version="$("$selected_m4" --version | head -1)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M18 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M18 chained make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
if [[ "$selected_grep" != "$m10grep_u"* ]]; then
  echo "M18 chained grep assertion failed: selected grep path '$selected_grep' is not under '$m10grep_u'"
  exit 1
fi
if [[ "$selected_diff" != "$m12diff_u"* ]]; then
  echo "M18 chained diff assertion failed: selected diff path '$selected_diff' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_cmp" != "$m12diff_u"* ]]; then
  echo "M18 chained cmp assertion failed: selected cmp path '$selected_cmp' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_awk" != "$m13gawk_u"* ]]; then
  echo "M18 chained awk assertion failed: selected awk path '$selected_awk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_gawk" != "$m13gawk_u"* ]]; then
  echo "M18 chained gawk assertion failed: selected gawk path '$selected_gawk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_find" != "$m14findutils_u"* ]]; then
  echo "M18 chained find assertion failed: selected find path '$selected_find' is not under '$m14findutils_u'"
  exit 1
fi
if [[ "$selected_xargs" != "$m14findutils_u"* ]]; then
  echo "M18 chained xargs assertion failed: selected xargs path '$selected_xargs' is not under '$m14findutils_u'"
  exit 1
fi
if [[ "$selected_m4" != "$m16m4_u"* ]]; then
  echo "M18 chained m4 assertion failed: selected m4 path '$selected_m4' is not under '$m16m4_u'"
  exit 1
fi
if [[ ! "$selected_m4_version" =~ ^(.*/)?m4(\.exe)?[[:space:]]+\(GNU[[:space:]]+M4\)[[:space:]]+1\.4\.21([[:space:]].*)?$ ]]; then
  echo "M18 chained m4 assertion failed: expected GNU M4 1.4.21, got '$selected_m4_version'"
  exit 1
fi
seed_unpack_tar_version="$(/usr/bin/tar --version | head -1)"
/usr/bin/tar -xJf "$tar_src_u" -C "$top/src" --strip-components=1
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gnu/localcharset.c"; then
  sed -i -E "s/^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__/#if 0 \\/\\* M18 headerless PoC: disable Cygwin Win32 locale fallback *\\//g" "$top/src/gnu/localcharset.c"
fi
if grep -Eq "^[[:space:]]*#[[:space:]]*ifdef[[:space:]]+__CYGWIN__" "$top/src/gnu/localcharset.c"; then
  echo "M18 tar localcharset patch failed: __CYGWIN__ guard still present"
  exit 1
fi
if ! grep -q "M18 headerless PoC: disable Cygwin Win32 locale fallback" "$top/src/gnu/localcharset.c"; then
  echo "M18 tar localcharset patch failed: marker missing"
  exit 1
fi
sed -i "s@: creat (dev_name, mode))@: open (dev_name, O_WRONLY | O_CREAT | O_TRUNC | O_BINARY, mode))@g" "$top/src/lib/rmt.h"
sed -i "s@open (device, flag, MODE_RW);@open (device, flag | O_BINARY, MODE_RW);@g" "$top/src/rmt/rmt.c"
sed -i "s@FILE \\*file = fopen (volno_file_option, \"w\");@FILE *file = fopen (volno_file_option, \"wb\");@g" "$top/src/src/buffer.c"
sed -i "s@int flags = O_RDWR | O_CREAT;@int flags = O_RDWR | O_CREAT | O_BINARY;@g" "$top/src/src/incremen.c"
sed -i "s@listed_incremental_stream = fdopen (fd, \"r+\");@listed_incremental_stream = fdopen (fd, \"rb+\");@g" "$top/src/src/incremen.c"
sed -i "s@archive = creat (archive_name_array\\[0\\], MODE_RW);@archive = open (archive_name_array[0], O_WRONLY | O_CREAT | O_TRUNC | O_BINARY, MODE_RW);@g" "$top/src/src/system.c"
if ! grep -q "O_BINARY" "$top/src/src/system.c"; then
  echo "M18 tar text/binary patch failed: expected O_BINARY markers in system.c"
  exit 1
fi
if ! grep -q '$(LIBINTL) $(LIBICONV)' "$top/src/src/Makefile.in"; then
  sed -i 's/$(LIB_SELINUX) $(LIB_SETLOCALE_NULL)$/$(LIB_SELINUX) $(LIB_SETLOCALE_NULL) \\/' "$top/src/src/Makefile.in"
  sed -i '/$(LIB_SELINUX) $(LIB_SETLOCALE_NULL) \\/a\\ $(LIBINTL) $(LIBICONV)' "$top/src/src/Makefile.in"
fi
if ! grep -q '$(LIBINTL) $(LIBICONV)' "$top/src/src/Makefile.in"; then
  echo "M18 tar LDADD patch failed: expected LIBINTL/LIBICONV in src/Makefile.in"
  exit 1
fi
cd "$top/build"
gcc -dM -E - < /dev/null > "$top/build/tar-predefined-macros.txt"
has_win32=no
has_msys=no
has_cygwin=no
if grep -Eq '^#define[[:space:]]+_WIN32[[:space:]]+1$' "$top/build/tar-predefined-macros.txt"; then
  has_win32=yes
fi
if grep -Eq '^#define[[:space:]]+__MSYS__[[:space:]]+1$' "$top/build/tar-predefined-macros.txt"; then
  has_msys=yes
fi
if grep -Eq '^#define[[:space:]]+__CYGWIN__[[:space:]]+1$' "$top/build/tar-predefined-macros.txt"; then
  has_cygwin=yes
fi
if [ "$has_win32" = yes ] && [ "$has_msys" = no ] && [ "$has_cygwin" = no ]; then
  echo "M18 compile environment appears native-Windows-only (_WIN32 without __MSYS__/__CYGWIN__)"
  exit 1
fi
export CONFIG_SHELL=/usr/bin/sh
export SHELL=/usr/bin/sh
export CC=gcc
export CFLAGS='-std=gnu17 -g -O2'
export gl_cv_have_weak=no
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --sbindir=/usr/bin --libexecdir=/usr/lib/tar --enable-backup-scripts --disable-nls --disable-acl --without-posix-acls --without-selinux --without-libintl-prefix --without-libiconv-prefix --disable-dependency-tracking --enable-cross-guesses=conservative"
if ! "$top/src/configure" $configure_flags; then
  echo 'M18 GNU tar configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
"$selected_make" V=1 -j"$build_jobs" -C gnu all
"$selected_make" V=1 -j"$build_jobs" -C lib all
"$selected_make" V=1 -j"$build_jobs" -C src tar.exe
if [ -f src/tar.exe ]; then
  cp src/tar.exe "$out_u/usr/bin/tar.exe"
elif [ -f tar.exe ]; then
  cp tar.exe "$out_u/usr/bin/tar.exe"
else
  echo "M18 GNU tar build failed: tar.exe missing after build"
  exit 1
fi
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
copied_iconv_dll=no
copied_intl_dll=no
if [ -f /usr/bin/msys-iconv-2.dll ]; then
  cat /usr/bin/msys-iconv-2.dll > "$out_u/usr/bin/msys-iconv-2.dll"
  copied_iconv_dll=yes
fi
if [ -f /usr/bin/msys-intl-8.dll ]; then
  cat /usr/bin/msys-intl-8.dll > "$out_u/usr/bin/msys-intl-8.dll"
  copied_intl_dll=yes
fi
"$out_u/usr/bin/tar.exe" --version > "$out_u/tar-source-version.txt"
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m9make_store_path="$(printf '%s\n' "$m9make_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m10grep_store_path="$(printf '%s\n' "$m10grep_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m12diff_store_path="$(printf '%s\n' "$m12diff_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m13gawk_store_path="$(printf '%s\n' "$m13gawk_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m14findutils_store_path="$(printf '%s\n' "$m14findutils_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m16m4_store_path="$(printf '%s\n' "$m16m4_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo tar-src-url="__TAR_SRC_URL__"
  echo tar-src-sha256=__TAR_SRC_SHA__
  echo tar-source-version="__TAR_SOURCE_VERSION__"
  echo tar-configure-flags="$configure_flags"
  echo tar-cflags="$CFLAGS"
  echo tar-cache-variables=gl_cv_have_weak=no
  echo tar-build-scope=targeted-gnu-lib-src-tar-only
  echo tar-localcharset-patch="M18 headerless PoC: disable Cygwin Win32 locale fallback"
  echo tar-textmount-patch=msys2-tar-1.33-textmount.inline-partial-seed-safe
  echo tar-paxnames-patch=not-applied
  echo tar-ldadd-fix=src-makefile-in-libintl-libiconv
  echo bootstrap-unpack-tar=/usr/bin/tar
  echo bootstrap-unpack-tar-version="$seed_unpack_tar_version"
  echo m8sed-store-path="$m8sed_store_path"
  echo m9make-store-path="$m9make_store_path"
  echo m10grep-store-path="$m10grep_store_path"
  echo m12diffutils-store-path="$m12diff_store_path"
  echo m13gawk-store-path="$m13gawk_store_path"
  echo m14findutils-store-path="$m14findutils_store_path"
  echo m16m4-store-path="$m16m4_store_path"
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
  echo selected-m4-path="$selected_m4"
  echo selected-m4-version="$selected_m4_version"
  echo tar-predefs-has-win32="$has_win32"
  echo tar-predefs-has-msys="$has_msys"
  echo tar-predefs-has-cygwin="$has_cygwin"
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-binutils-version="$(ld --version | head -1)"
  echo runtime-dll=msys-2.0.dll
  echo runtime-dll-msys-iconv-2="$copied_iconv_dll"
  echo runtime-dll-msys-intl-8="$copied_intl_dll"
  echo seed-tar-package=used-for-bootstrap-unpack-only
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$tarSourceScript = $tarSourceScript.Replace('__TAR_SRC_URL__', $tarSrcUrl)
$tarSourceScript = $tarSourceScript.Replace('__TAR_SRC_SHA__', $tarSrcSha)
$tarSourceScript = $tarSourceScript.Replace('__TAR_SOURCE_VERSION__', $tarSourceVersion)

$gzipSourceScript = @'
set -euxo pipefail
export MSYSTEM=MSYS
export PATH=/usr/bin
top="$(/usr/bin/cygpath -u "$NIX_BUILD_TOP")"
out_u="$(/usr/bin/cygpath -u "$out")"
gzip_src_u="$(/usr/bin/cygpath -u "$gzip_src")"
m8sed_u="$(/usr/bin/cygpath -u "$m8Sed")"
m9make_u="$(/usr/bin/cygpath -u "$m9Make")"
m10grep_u="$(/usr/bin/cygpath -u "$m10Grep")"
m12diff_u="$(/usr/bin/cygpath -u "$m12Diffutils")"
m13gawk_u="$(/usr/bin/cygpath -u "$m13Gawk")"
m14findutils_u="$(/usr/bin/cygpath -u "$m14Findutils")"
m16m4_u="$(/usr/bin/cygpath -u "$m16M4")"
m17tar_u="$(/usr/bin/cygpath -u "$m17Tar")"
mkdir -p "$top/src" "$top/build" "$out_u/usr/bin"
export PATH="$m17tar_u/usr/bin:$m16m4_u/usr/bin:$m14findutils_u/usr/bin:$m13gawk_u/usr/bin:$m12diff_u/usr/bin:$m10grep_u/usr/bin:$m9make_u/usr/bin:$m8sed_u/usr/bin:/usr/bin"
selected_sed="$(command -v sed)"
selected_make="$(command -v make)"
selected_grep="$(command -v grep)"
selected_diff="$(command -v diff)"
selected_cmp="$(command -v cmp)"
selected_awk="$(command -v awk)"
selected_gawk="$(command -v gawk)"
selected_find="$(command -v find)"
selected_xargs="$(command -v xargs)"
selected_m4="$(command -v m4)"
selected_tar="$(command -v tar)"
selected_sed_version="$("$selected_sed" --version | head -1)"
selected_make_version="$("$selected_make" --version | head -1)"
selected_grep_version="$("$selected_grep" --version | head -1)"
selected_diff_version="$("$selected_diff" --version | head -1)"
selected_cmp_version="$("$selected_cmp" --version | head -1)"
selected_awk_version="$("$selected_awk" --version 2>/dev/null | head -1 || true)"
selected_gawk_version="$("$selected_gawk" --version 2>/dev/null | head -1 || true)"
selected_find_version="$("$selected_find" --version | head -1)"
selected_xargs_version="$("$selected_xargs" --version | head -1)"
selected_m4_version="$("$selected_m4" --version | head -1)"
selected_tar_version="$("$selected_tar" --version | head -1)"
if [[ "$selected_sed" != "$m8sed_u"* ]]; then
  echo "M18 chained sed assertion failed: selected sed path '$selected_sed' is not under '$m8sed_u'"
  exit 1
fi
if [[ "$selected_make" != "$m9make_u"* ]]; then
  echo "M18 chained make assertion failed: selected make path '$selected_make' is not under '$m9make_u'"
  exit 1
fi
if [[ "$selected_grep" != "$m10grep_u"* ]]; then
  echo "M18 chained grep assertion failed: selected grep path '$selected_grep' is not under '$m10grep_u'"
  exit 1
fi
if [[ "$selected_diff" != "$m12diff_u"* ]]; then
  echo "M18 chained diff assertion failed: selected diff path '$selected_diff' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_cmp" != "$m12diff_u"* ]]; then
  echo "M18 chained cmp assertion failed: selected cmp path '$selected_cmp' is not under '$m12diff_u'"
  exit 1
fi
if [[ "$selected_awk" != "$m13gawk_u"* ]]; then
  echo "M18 chained awk assertion failed: selected awk path '$selected_awk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_gawk" != "$m13gawk_u"* ]]; then
  echo "M18 chained gawk assertion failed: selected gawk path '$selected_gawk' is not under '$m13gawk_u'"
  exit 1
fi
if [[ "$selected_find" != "$m14findutils_u"* ]]; then
  echo "M18 chained find assertion failed: selected find path '$selected_find' is not under '$m14findutils_u'"
  exit 1
fi
if [[ "$selected_xargs" != "$m14findutils_u"* ]]; then
  echo "M18 chained xargs assertion failed: selected xargs path '$selected_xargs' is not under '$m14findutils_u'"
  exit 1
fi
if [[ "$selected_m4" != "$m16m4_u"* ]]; then
  echo "M18 chained m4 assertion failed: selected m4 path '$selected_m4' is not under '$m16m4_u'"
  exit 1
fi
if [[ "$selected_tar" != "$m17tar_u"* ]]; then
  echo "M18 chained tar assertion failed: selected tar path '$selected_tar' is not under '$m17tar_u'"
  exit 1
fi
if [[ ! "$selected_m4_version" =~ ^(.*/)?m4(\.exe)?[[:space:]]+\(GNU[[:space:]]+M4\)[[:space:]]+1\.4\.21([[:space:]].*)?$ ]]; then
  echo "M18 chained m4 assertion failed: expected GNU M4 1.4.21, got '$selected_m4_version'"
  exit 1
fi
if [[ ! "$selected_tar_version" =~ ^(.*/)?tar(\.exe)?[[:space:]]+\(GNU[[:space:]]+tar\)[[:space:]]+1\.35([[:space:]].*)?$ ]]; then
  echo "M18 chained tar assertion failed: expected GNU tar 1.35, got '$selected_tar_version'"
  exit 1
fi
seed_unpack_tar_version="$(/usr/bin/tar --version | head -1)"
selected_unpack_tar_version="$selected_tar_version"
"$selected_tar" -xJf "$gzip_src_u" -C "$top/src" --strip-components=1
cd "$top/build"
export CONFIG_SHELL=/usr/bin/sh
export SHELL=/usr/bin/sh
export CC=gcc
export CFLAGS='-std=gnu17 -g -O2'
export gl_cv_clean_version_stddef=yes
configure_flags="--build=x86_64-pc-msys --host=x86_64-pc-msys --prefix=/usr --disable-nls --without-libintl-prefix --without-libiconv-prefix --disable-dependency-tracking --enable-cross-guesses=conservative"
if ! "$top/src/configure" $configure_flags; then
  echo 'M18 GNU gzip configure failed; config.log follows'
  test -f config.log && cat config.log
  exit 1
fi
build_jobs="$(test -n "$NIX_BUILD_CORES" && echo "$NIX_BUILD_CORES" || echo 2)"
gzip_build_scope=
if "$selected_make" V=1 -j"$build_jobs" -C lib all && "$selected_make" V=1 -j"$build_jobs" -C gzip gzip.exe; then
  gzip_build_scope=targeted-lib-and-gzip-exe
elif "$selected_make" V=1 -j"$build_jobs" -C gzip gzip.exe; then
  gzip_build_scope=targeted-gzip-exe-only
elif "$selected_make" V=1 -j"$build_jobs" gzip.exe; then
  gzip_build_scope=root-gzip-exe
elif "$selected_make" V=1 -j"$build_jobs"; then
  gzip_build_scope=full-default
else
  echo "M18 GNU gzip build failed"
  exit 1
fi
if [ -f gzip/gzip.exe ]; then
  cp gzip/gzip.exe "$out_u/usr/bin/gzip.exe"
elif [ -f gzip.exe ]; then
  cp gzip.exe "$out_u/usr/bin/gzip.exe"
else
  echo "M18 GNU gzip build failed: gzip.exe missing after build"
  exit 1
fi
cp "$selected_tar" "$out_u/usr/bin/tar.exe"
cat /usr/bin/msys-2.0.dll > "$out_u/usr/bin/msys-2.0.dll"
copied_iconv_dll=no
copied_intl_dll=no
if [ -f /usr/bin/msys-iconv-2.dll ]; then
  cat /usr/bin/msys-iconv-2.dll > "$out_u/usr/bin/msys-iconv-2.dll"
  copied_iconv_dll=yes
fi
if [ -f /usr/bin/msys-intl-8.dll ]; then
  cat /usr/bin/msys-intl-8.dll > "$out_u/usr/bin/msys-intl-8.dll"
  copied_intl_dll=yes
fi
"$out_u/usr/bin/gzip.exe" --version > "$out_u/gzip-source-version.txt"
"$out_u/usr/bin/tar.exe" --version > "$out_u/tar-source-version.txt"
m8sed_store_path="$(printf '%s\n' "$m8sed_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m9make_store_path="$(printf '%s\n' "$m9make_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m10grep_store_path="$(printf '%s\n' "$m10grep_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m12diff_store_path="$(printf '%s\n' "$m12diff_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m13gawk_store_path="$(printf '%s\n' "$m13gawk_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m14findutils_store_path="$(printf '%s\n' "$m14findutils_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m16m4_store_path="$(printf '%s\n' "$m16m4_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
m17tar_store_path="$(printf '%s\n' "$m17tar_u" | sed -E -e 's#^/(cygdrive/)?[cC]/ProgramData/nix/store#/nix/store#' -e 's#^[cC]:/ProgramData/nix/store#/nix/store#')"
{
  echo gzip-src-url="__GZIP_SRC_URL__"
  echo gzip-src-sha256=__GZIP_SRC_SHA__
  echo gzip-source-version="__GZIP_SOURCE_VERSION__"
  echo gzip-configure-flags="$configure_flags"
  echo gzip-cflags="$CFLAGS"
  echo gzip-cache-variables=gl_cv_clean_version_stddef=yes
  echo gzip-build-scope="$gzip_build_scope"
  echo bootstrap-unpack-tar=/usr/bin/tar
  echo bootstrap-unpack-tar-version="$seed_unpack_tar_version"
  echo source-unpack-tar="$selected_tar"
  echo source-unpack-tar-version="$selected_unpack_tar_version"
  echo bootstrap-unpack-decompressor=seed-xz-via-tar-J
  echo predecessor-m16-localcharset-patch="M18 m16 predecessor headerless PoC: disable Cygwin Win32 locale fallback"
  echo predecessor-m16-localename-patch="M18 m16 predecessor headerless PoC: strip Cygwin WinNLS branch"
  echo predecessor-m16-execute-patch="M18 m16 predecessor PoC: avoid extended_environ link gap on MSYS"
  echo predecessor-m16-spawn-pipe-patch="M18 m16 predecessor PoC: avoid extended_environ link gap on MSYS"
  echo predecessor-m17-localcharset-patch="M18 headerless PoC: disable Cygwin Win32 locale fallback"
  echo predecessor-m17-textbinary-patch=msys2-tar-1.33-textmount.inline-partial-seed-safe
  echo predecessor-m17-ldadd-fix=src-makefile-in-libintl-libiconv
  echo m8sed-store-path="$m8sed_store_path"
  echo m9make-store-path="$m9make_store_path"
  echo m10grep-store-path="$m10grep_store_path"
  echo m12diffutils-store-path="$m12diff_store_path"
  echo m13gawk-store-path="$m13gawk_store_path"
  echo m14findutils-store-path="$m14findutils_store_path"
  echo m16m4-store-path="$m16m4_store_path"
  echo m17tar-store-path="$m17tar_store_path"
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
  echo selected-m4-path="$selected_m4"
  echo selected-m4-version="$selected_m4_version"
  echo selected-tar-path="$selected_tar"
  echo selected-tar-version="$selected_tar_version"
  echo seed-gcc-version="$(gcc --version | head -1)"
  echo seed-binutils-version="$(ld --version | head -1)"
  echo runtime-dll=msys-2.0.dll
  echo runtime-dll-msys-iconv-2="$copied_iconv_dll"
  echo runtime-dll-msys-intl-8="$copied_intl_dll"
  echo seed-gzip-package=present
  echo seed-xz-package=used-for-tar-j-unpack
  echo seed-pruned-headers=utime.h,threads.h,sysexits.h
} > "$out_u/build-provenance.txt"
chmod -R u+w "$top" || true
'@
$gzipSourceScript = $gzipSourceScript.Replace('__GZIP_SRC_URL__', $gzipSrcUrl)
$gzipSourceScript = $gzipSourceScript.Replace('__GZIP_SRC_SHA__', $gzipSrcSha)
$gzipSourceScript = $gzipSourceScript.Replace('__GZIP_SOURCE_VERSION__', $gzipSourceVersion)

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
$tarSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $tarSourceScript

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

  tarSrc = fetchFlat {
    name = "tar-__TAR_SOURCE_VERSION__.tar.xz";
    url = "__TAR_SRC_URL__";
    sha256 = "__TAR_SRC_SHA__";
  };

  gzipSrc = fetchFlat {
    name = "gzip-__GZIP_SOURCE_VERSION__.tar.xz";
    url = "__GZIP_SRC_URL__";
    sha256 = "__GZIP_SRC_SHA__";
  };

__PKG_BINDINGS__

  bootstrapSeed = common.mkWindowsCmdDerivation {
    name = "m18-msys2-bootstrap-seed";
    attrs = {
__BOOTSTRAP_SEED_ATTRS__
      bootstrapSeedScript = ''
__BOOTSTRAP_SEED_SCRIPT__
'';
    };
    passAsFile = [ "bootstrapSeedScript" ];
    command = "copy /Y %bootstrapSeedScriptPath% %TEMP%\\m18-bootstrap-seed-script.cmd >NUL && call %TEMP%\\m18-bootstrap-seed-script.cmd && del /q %TEMP%\\m18-bootstrap-seed-script.cmd";
  };

  seed = common.mkWindowsCmdDerivation {
    name = "m18-msys2-build-seed";
    attrs = {
__SEED_ATTRS__
      bootstrapSeed = bootstrapSeed;
      seedScript = ''
__SEED_SCRIPT__
'';
    };
    passAsFile = [ "seedScript" ];
    command = "copy /Y %seedScriptPath% %TEMP%\\m18-seed-script.cmd >NUL && call %TEMP%\\m18-seed-script.cmd && del /q %TEMP%\\m18-seed-script.cmd";
  };

__PREDECESSOR_DERIVATIONS__

  m16M4 = common.mkWindowsCmdDerivation {
    name = "m18-predecessor-m16-gnum4-source";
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
  };

  m17Tar = common.mkWindowsCmdDerivation {
  name = "m18-predecessor-m17-gnutar-source";
  attrs = {
    seed = seed;
    m8Sed = m8Sed;
    m9Make = m9Make;
    m10Grep = m10Grep;
    m12Diffutils = m12Diffutils;
    m13Gawk = m13Gawk;
    m14Findutils = m14Findutils;
    m16M4 = m16M4;
    tar_src = tarSrc;
    tarSourceScript = ''
__M18_TAR_SOURCE_SCRIPT__
'';
  };
  passAsFile = [ "tarSourceScript" ];
  command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m16M4%\\usr\\bin;%m14Findutils%\\usr\\bin;%m13Gawk%\\usr\\bin;%m12Diffutils%\\usr\\bin;%m10Grep%\\usr\\bin;%m9Make%\\usr\\bin;%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %tarSourceScriptPath%";
  };

  m18Gzip = common.mkWindowsCmdDerivation {
  name = "m18-gnugzip-chained-source-smoke";
  attrs = {
    seed = seed;
    m8Sed = m8Sed;
    m9Make = m9Make;
    m10Grep = m10Grep;
    m12Diffutils = m12Diffutils;
    m13Gawk = m13Gawk;
    m14Findutils = m14Findutils;
    m16M4 = m16M4;
    m17Tar = m17Tar;
    gzip_src = gzipSrc;
    gzipSourceScript = ''
__M18_GZIP_SOURCE_SCRIPT__
'';
  };
  passAsFile = [ "gzipSourceScript" ];
  command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%m17Tar%\\usr\\bin;%m16M4%\\usr\\bin;%m14Findutils%\\usr\\bin;%m13Gawk%\\usr\\bin;%m12Diffutils%\\usr\\bin;%m10Grep%\\usr\\bin;%m9Make%\\usr\\bin;%m8Sed%\\usr\\bin;%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %gzipSourceScriptPath%";
  };
in
m18Gzip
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
$expr = $expr.Replace('__TAR_SRC_URL__', $tarSrcUrl)
$expr = $expr.Replace('__TAR_SRC_SHA__', $tarSrcSha)
$expr = $expr.Replace('__TAR_SOURCE_VERSION__', $tarSourceVersion)
$expr = $expr.Replace('__GZIP_SRC_URL__', $gzipSrcUrl)
$expr = $expr.Replace('__GZIP_SRC_SHA__', $gzipSrcSha)
$expr = $expr.Replace('__GZIP_SOURCE_VERSION__', $gzipSourceVersion)
$expr = $expr.Replace('__PKG_BINDINGS__', $pkgBindingText)
$expr = $expr.Replace('__BOOTSTRAP_SEED_ATTRS__', $bootstrapSeedAttrText)
$expr = $expr.Replace('__BOOTSTRAP_SEED_SCRIPT__', $bootstrapSeedScriptEscaped)
$expr = $expr.Replace('__SEED_ATTRS__', $seedAttrText)
$expr = $expr.Replace('__SEED_SCRIPT__', $seedScriptEscaped)
$expr = $expr.Replace('__PREDECESSOR_DERIVATIONS__', $predecessorDerivationsText)
$expr = $expr.Replace('__M16_M4_SOURCE_SCRIPT__', $m4SourceScriptEscaped)
$expr = $expr.Replace('__M18_TAR_SOURCE_SCRIPT__', $tarSourceScriptEscaped)
$gzipSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $gzipSourceScript
$expr = $expr.Replace('__M18_GZIP_SOURCE_SCRIPT__', $gzipSourceScriptEscaped)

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

    $buildOutput = Invoke-CapturedCommand -Label '3) Build chained source sed -> make -> grep -> diffutils -> gawk -> findutils -> m4 -> tar -> gzip smoke through daemon' -FilePath $nixBuildExe -ArgumentList @(
      '--extra-experimental-features', 'windows-builder',
      '--max-jobs', '1',
      '--no-out-link',
      $exprPath
    )

    $logicalPath = Get-BuildOutputPath -OutputText $buildOutput -PreferredNamePattern 'm18-gnugzip-chained-source-smoke'
    if ($logicalPath -notlike '/nix/store/*') {
      throw "Expected logical /nix/store path for smoke output, got: $logicalPath"
    }
    $hostPath = Resolve-StorePathForHostAccess -StorePath $logicalPath
    if (-not (Test-Path -LiteralPath $hostPath -PathType Container)) {
      throw "Smoke output directory not found: $logicalPath => $hostPath"
    }

    $gzipExe = Join-Path $hostPath 'usr\bin\gzip.exe'
    $tarExe = Join-Path $hostPath 'usr\bin\tar.exe'
    $msysDll = Join-Path $hostPath 'usr\bin\msys-2.0.dll'
    $gzipVersionPath = Join-Path $hostPath 'gzip-source-version.txt'
    $tarVersionPath = Join-Path $hostPath 'tar-source-version.txt'
    $provenancePath = Join-Path $hostPath 'build-provenance.txt'
    if (-not (Test-Path -LiteralPath $gzipExe -PathType Leaf)) {
      throw "Expected file missing: $gzipExe"
    }
    if (-not (Test-Path -LiteralPath $tarExe -PathType Leaf)) {
      throw "Expected file missing: $tarExe"
    }
    if (-not (Test-Path -LiteralPath $msysDll -PathType Leaf)) {
      throw "Expected file missing: $msysDll"
    }
    if (-not (Test-Path -LiteralPath $provenancePath -PathType Leaf)) {
      throw "Expected file missing: $provenancePath"
    }
    if (-not (Test-Path -LiteralPath $gzipVersionPath -PathType Leaf)) {
      throw "Expected file missing: $gzipVersionPath"
    }
    if (-not (Test-Path -LiteralPath $tarVersionPath -PathType Leaf)) {
      throw "Expected file missing: $tarVersionPath"
    }

    $gzipVersionOutput = Invoke-CapturedCommand -Label '3b) gzip --version smoke' -FilePath $gzipExe -ArgumentList @('--version')
    if ($gzipVersionOutput -notmatch '(?im)\bgzip\s+\(gzip\)\s+1\.14\b') {
      throw "Expected GNU gzip 1.14 marker in gzip --version output, got: $gzipVersionOutput"
    }
    $gzipVersionFileText = Get-Content -LiteralPath $gzipVersionPath -Raw
    if ($gzipVersionFileText -notmatch '(?im)\bgzip\s+\(gzip\)\s+1\.14\b') {
      throw "Expected GNU gzip 1.14 marker in gzip-source-version.txt, got: $gzipVersionFileText"
    }
    $tarVersionOutput = Invoke-CapturedCommand -Label '3c) tar --version smoke' -FilePath $tarExe -ArgumentList @('--version')
    if ($tarVersionOutput -notmatch '(?im)\btar\s+\(GNU tar\)\s+1\.35\b') {
      throw "Expected GNU tar 1.35 marker in tar --version output, got: $tarVersionOutput"
    }
    $tarVersionFileText = Get-Content -LiteralPath $tarVersionPath -Raw
    if ($tarVersionFileText -notmatch '(?im)\btar\s+\(GNU tar\)\s+1\.35\b') {
      throw "Expected GNU tar 1.35 marker in tar-source-version.txt, got: $tarVersionFileText"
    }

    $scratchDir = Join-Path $env:TEMP ("m18-gnugzip-smoke-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null
    try {
      $fixtureRoot = Join-Path $scratchDir 'fixture-root'
      $fixtureData = Join-Path $fixtureRoot 'data'
      $fixtureNested = Join-Path $fixtureData 'nested'
      $fixtureSpaceDir = Join-Path $fixtureData 'space dir'
      $gzipRoundtripRoot = Join-Path $scratchDir 'gzip-roundtrip'
      $extractRoot = Join-Path $scratchDir 'extract-root'
      $archivePath = Join-Path $scratchDir 'plain.tar'
      $archiveGzPath = Join-Path $scratchDir 'plain.tar.gz'
      $archiveRoundtripPath = Join-Path $scratchDir 'plain-roundtrip.tar'
      $textFixturePath = Join-Path $fixtureData 'text-fixture.txt'
      $textFixtureGzPath = Join-Path $scratchDir 'text-fixture.txt.gz'
      $textFixtureRoundtripPath = Join-Path $gzipRoundtripRoot 'text-fixture.txt'
      $binaryFixturePath = Join-Path $fixtureData 'binary-fixture.bin'
      $binaryFixtureGzPath = Join-Path $scratchDir 'binary-fixture.bin.gz'
      $binaryFixtureRoundtripPath = Join-Path $gzipRoundtripRoot 'binary-fixture.bin'
      $fixtureRootMsysPath = ConvertTo-MsysPath -Path $fixtureRoot
      $textFixtureMsysPath = ConvertTo-MsysPath -Path $textFixturePath
      $textFixtureGzMsysPath = ConvertTo-MsysPath -Path $textFixtureGzPath
      $binaryFixtureMsysPath = ConvertTo-MsysPath -Path $binaryFixturePath
      $binaryFixtureGzMsysPath = ConvertTo-MsysPath -Path $binaryFixtureGzPath
      $extractRootMsysPath = ConvertTo-MsysPath -Path $extractRoot
      $archiveMsysPath = ConvertTo-MsysPath -Path $archivePath
      $archiveGzMsysPath = ConvertTo-MsysPath -Path $archiveGzPath
      $archiveRoundtripMsysPath = ConvertTo-MsysPath -Path $archiveRoundtripPath
      New-Item -ItemType Directory -Path $fixtureNested -Force | Out-Null
      New-Item -ItemType Directory -Path $fixtureSpaceDir -Force | Out-Null
      New-Item -ItemType Directory -Path $gzipRoundtripRoot -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $fixtureNested 'notes.txt') -Value @'
m18 gzip+tar text payload
'@ -Encoding Ascii
      Set-Content -LiteralPath (Join-Path $fixtureSpaceDir 'file with spaces.txt') -Value @'
m18 gzip+tar path with spaces payload
'@ -Encoding Ascii
      Set-Content -LiteralPath $textFixturePath -Value @'
m18 gzip text payload
line 2 with spaces
'@ -Encoding Ascii
      [byte[]]$binaryPayload = @(0x00, 0x7f, 0x80, 0xff, 0x10, 0x20, 0x30, 0x40, 0x55, 0xaa)
      [System.IO.File]::WriteAllBytes((Join-Path $fixtureData 'payload.bin'), $binaryPayload)
      [System.IO.File]::WriteAllBytes($binaryFixturePath, $binaryPayload)

      Invoke-CapturedCommand -Label '3d) gzip text compress smoke' -FilePath 'C:\Windows\System32\cmd.exe' -ArgumentList @('/D', '/Q', '/C', "`"$gzipExe`" -c -- `"$textFixtureMsysPath`" > `"$textFixtureGzPath`"")
      Invoke-CapturedCommand -Label '3e) gzip text decompress smoke' -FilePath 'C:\Windows\System32\cmd.exe' -ArgumentList @('/D', '/Q', '/C', "`"$gzipExe`" -dc -- `"$textFixtureGzMsysPath`" > `"$textFixtureRoundtripPath`"")
      $textRoundtrip = Get-Content -LiteralPath $textFixtureRoundtripPath -Raw
      $textRoundtripNormalized = $textRoundtrip -replace "`r`n", "`n"
      if ($textRoundtripNormalized.Trim() -ne 'm18 gzip text payload
line 2 with spaces') {
        throw "Gzip text roundtrip mismatch. Got: $textRoundtrip"
      }

      Invoke-CapturedCommand -Label '3f) gzip binary compress smoke' -FilePath 'C:\Windows\System32\cmd.exe' -ArgumentList @('/D', '/Q', '/C', "`"$gzipExe`" -c -- `"$binaryFixtureMsysPath`" > `"$binaryFixtureGzPath`"")
      Invoke-CapturedCommand -Label '3g) gzip binary decompress smoke' -FilePath 'C:\Windows\System32\cmd.exe' -ArgumentList @('/D', '/Q', '/C', "`"$gzipExe`" -dc -- `"$binaryFixtureGzMsysPath`" > `"$binaryFixtureRoundtripPath`"")
      [byte[]]$binaryRoundtrip = [System.IO.File]::ReadAllBytes($binaryFixtureRoundtripPath)
      if ($binaryRoundtrip.Length -ne $binaryPayload.Length) {
        throw "Gzip binary roundtrip length mismatch. Expected $($binaryPayload.Length), got $($binaryRoundtrip.Length)"
      }
      for ($i = 0; $i -lt $binaryPayload.Length; $i++) {
        if ($binaryRoundtrip[$i] -ne $binaryPayload[$i]) {
          throw "Gzip binary roundtrip byte mismatch at index $i. Expected $($binaryPayload[$i]), got $($binaryRoundtrip[$i])"
        }
      }

      Invoke-CapturedCommand -Label '3h) tar create plain archive smoke' -FilePath $tarExe -ArgumentList @('--force-local', '-cf', $archiveMsysPath, '-C', $fixtureRootMsysPath, '.')
      Invoke-CapturedCommand -Label '3i) gzip compress tar archive smoke' -FilePath 'C:\Windows\System32\cmd.exe' -ArgumentList @('/D', '/Q', '/C', "`"$gzipExe`" -c -- `"$archiveMsysPath`" > `"$archiveGzPath`"")
      Invoke-CapturedCommand -Label '3j) gzip decompress tar archive smoke' -FilePath 'C:\Windows\System32\cmd.exe' -ArgumentList @('/D', '/Q', '/C', "`"$gzipExe`" -dc -- `"$archiveGzMsysPath`" > `"$archiveRoundtripPath`"")
      $tarListOutput = Invoke-CapturedCommand -Label '3k) tar list decompressed archive smoke' -FilePath $tarExe -ArgumentList @('--force-local', '-tf', $archiveRoundtripMsysPath)
      $tarMembers = @(($tarListOutput -split "`r?`n") | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 0 })
      $expectedTarMembers = @('./data/nested/notes.txt', './data/space dir/file with spaces.txt', './data/payload.bin')
      $missingTarMembers = @($expectedTarMembers | Where-Object { $tarMembers -notcontains $_ })
      if ($missingTarMembers.Count -gt 0) {
        throw "Expected archive members missing in tar -tf output: $($missingTarMembers -join ', '); got: $tarListOutput"
      }
      New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null
      Invoke-CapturedCommand -Label '3l) tar extract decompressed archive smoke' -FilePath $tarExe -ArgumentList @('--force-local', '-xf', $archiveRoundtripMsysPath, '-C', $extractRootMsysPath)
      $extractedText = Get-Content -LiteralPath (Join-Path $extractRoot 'data\nested\notes.txt') -Raw
      if ($extractedText.Trim() -ne 'm18 gzip+tar text payload') {
        throw "Extracted text payload mismatch. Got: $extractedText"
      }
      $extractedSpaceText = Get-Content -LiteralPath (Join-Path $extractRoot 'data\space dir\file with spaces.txt') -Raw
      if ($extractedSpaceText.Trim() -ne 'm18 gzip+tar path with spaces payload') {
        throw "Extracted path-with-spaces payload mismatch. Got: $extractedSpaceText"
      }
      [byte[]]$extractedBinary = [System.IO.File]::ReadAllBytes((Join-Path $extractRoot 'data\payload.bin'))
      if ($extractedBinary.Length -ne $binaryPayload.Length) {
        throw "Extracted binary payload length mismatch. Expected $($binaryPayload.Length), got $($extractedBinary.Length)"
      }
      for ($i = 0; $i -lt $binaryPayload.Length; $i++) {
        if ($extractedBinary[$i] -ne $binaryPayload[$i]) {
          throw "Extracted binary payload byte mismatch at index $i. Expected $($binaryPayload[$i]), got $($extractedBinary[$i])"
        }
      }

    }
    finally {
      Remove-Item -LiteralPath $scratchDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $provenanceText = Get-Content -LiteralPath $provenancePath -Raw
    if ($provenanceText -notmatch [Regex]::Escape("gzip-src-url=$gzipSrcUrl")) {
      throw "Expected gzip source URL marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("gzip-src-sha256=$gzipSrcSha")) {
      throw "Expected gzip source SHA marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch [Regex]::Escape("gzip-source-version=$gzipSourceVersion")) {
      throw "Expected gzip source version marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^gzip-configure-flags=.*--build=x86_64-pc-msys' -or $provenanceText -notmatch '(?im)^gzip-configure-flags=.*--host=x86_64-pc-msys' -or $provenanceText -notmatch '(?im)^gzip-configure-flags=.*--disable-nls' -or $provenanceText -notmatch '(?im)^gzip-configure-flags=.*--without-libintl-prefix' -or $provenanceText -notmatch '(?im)^gzip-configure-flags=.*--without-libiconv-prefix' -or $provenanceText -notmatch '(?im)^gzip-configure-flags=.*--disable-dependency-tracking' -or $provenanceText -notmatch '(?im)^gzip-configure-flags=.*--enable-cross-guesses=conservative') {
      throw "Expected gzip configure flag markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^gzip-cflags=-std=gnu17 -g -O2$') {
      throw "Expected gzip CFLAGS marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^gzip-cache-variables=gl_cv_clean_version_stddef=yes$') {
      throw "Expected gzip cache-variable marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^gzip-build-scope=') {
      throw "Expected gzip build scope marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^bootstrap-unpack-tar=/usr/bin/tar$' -or $provenanceText -notmatch '(?im)^bootstrap-unpack-tar-version=' -or $provenanceText -notmatch '(?im)^source-unpack-tar=' -or $provenanceText -notmatch '(?im)^source-unpack-tar-version=' -or $provenanceText -notmatch '(?im)^bootstrap-unpack-decompressor=seed-xz-via-tar-J$') {
      throw "Expected seed bootstrap tar unpack markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^runtime-dll=msys-2\.0\.dll$' -or $provenanceText -notmatch '(?im)^runtime-dll-msys-iconv-2=' -or $provenanceText -notmatch '(?im)^runtime-dll-msys-intl-8=') {
      throw "Expected runtime DLL markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^seed-gzip-package=present$' -or $provenanceText -notmatch '(?im)^seed-xz-package=used-for-tar-j-unpack$') {
      throw "Expected seed gzip/xz status markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^seed-pruned-headers=utime\.h,threads\.h,sysexits\.h$') {
      throw "Expected seed pruned-header marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^predecessor-m16-localcharset-patch=M18 m16 predecessor headerless PoC: disable Cygwin Win32 locale fallback$' -or $provenanceText -notmatch '(?im)^predecessor-m16-localename-patch=M18 m16 predecessor headerless PoC: strip Cygwin WinNLS branch$' -or $provenanceText -notmatch '(?im)^predecessor-m16-execute-patch=M18 m16 predecessor PoC: avoid extended_environ link gap on MSYS$' -or $provenanceText -notmatch '(?im)^predecessor-m16-spawn-pipe-patch=M18 m16 predecessor PoC: avoid extended_environ link gap on MSYS$' -or $provenanceText -notmatch '(?im)^predecessor-m17-localcharset-patch=M18 headerless PoC: disable Cygwin Win32 locale fallback$' -or $provenanceText -notmatch '(?im)^predecessor-m17-textbinary-patch=msys2-tar-1\.33-textmount\.inline-partial-seed-safe$' -or $provenanceText -notmatch '(?im)^predecessor-m17-ldadd-fix=src-makefile-in-libintl-libiconv$') {
      throw "Expected inline patch marker provenance in output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^m8sed-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m9make-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m10grep-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m12diffutils-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m13gawk-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m14findutils-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m16m4-store-path=/nix/store/' -or $provenanceText -notmatch '(?im)^m17tar-store-path=/nix/store/') {
      throw "Expected predecessor store-path markers through m17 tar in provenance output, got: $provenanceText"
    }

    $NormalizeStorePath = {
      param([Parameter(Mandatory = $true)][string]$PathText)

      $normalized = $PathText.Trim().Replace('\', '/')
      $normalized = $normalized -ireplace '^/cygdrive/c/programdata/nix/store', '/nix/store'
      $normalized = $normalized -ireplace '^/c/programdata/nix/store', '/nix/store'
      $normalized = $normalized -ireplace '^c:/programdata/nix/store', '/nix/store'
      return $normalized
    }
    $m16M4PathMatch = [Regex]::Match($provenanceText, '(?im)^m16m4-store-path=(.+)$')
    $m17TarPathMatch = [Regex]::Match($provenanceText, '(?im)^m17tar-store-path=(.+)$')
    $selectedM4PathMatch = [Regex]::Match($provenanceText, '(?im)^selected-m4-path=(.+)$')
    $selectedTarPathMatch = [Regex]::Match($provenanceText, '(?im)^selected-tar-path=(.+)$')
    if (-not $m16M4PathMatch.Success -or -not $m17TarPathMatch.Success -or -not $selectedM4PathMatch.Success -or -not $selectedTarPathMatch.Success) {
      throw "Expected selected m4/tar and m16/m17 store-path markers in provenance output, got: $provenanceText"
    }
    $m16M4PathNorm = & $NormalizeStorePath $m16M4PathMatch.Groups[1].Value.Trim()
    $m17TarPathNorm = & $NormalizeStorePath $m17TarPathMatch.Groups[1].Value.Trim()
    $selectedM4PathNorm = & $NormalizeStorePath $selectedM4PathMatch.Groups[1].Value.Trim()
    $selectedTarPathNorm = & $NormalizeStorePath $selectedTarPathMatch.Groups[1].Value.Trim()
    if ($selectedM4PathNorm -notlike "$m16M4PathNorm/usr/bin/m4*") {
      throw "Expected selected m4 path to resolve under m16M4 output path, got: $provenanceText"
    }
    if ($selectedTarPathNorm -notlike "$m17TarPathNorm/usr/bin/tar*") {
      throw "Expected selected tar path to resolve under m17Tar output path, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-m4-version=.*GNU M4.*1\.4\.21') {
      throw "Expected selected m4 version marker in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^selected-tar-version=.*GNU tar.*1\.35' -or $provenanceText -notmatch '(?im)^selected-sed-version=.*GNU sed.*4\.9' -or $provenanceText -notmatch '(?im)^selected-make-version=.*GNU Make.*4\.4\.1' -or $provenanceText -notmatch '(?im)^selected-grep-version=.*GNU grep.*3\.12' -or $provenanceText -notmatch '(?im)^selected-diff-version=.*GNU diffutils.*3\.12' -or $provenanceText -notmatch '(?im)^selected-cmp-version=.*GNU diffutils.*3\.12' -or $provenanceText -notmatch '(?im)^selected-awk-version=.*GNU Awk.*5\.4\.0' -or $provenanceText -notmatch '(?im)^selected-gawk-version=.*GNU Awk.*5\.4\.0' -or $provenanceText -notmatch '(?im)^selected-find-version=.*GNU findutils.*4\.10\.0' -or $provenanceText -notmatch '(?im)^selected-xargs-version=.*GNU findutils.*4\.10\.0') {
      throw "Expected selected predecessor tool version markers in provenance output, got: $provenanceText"
    }
    if ($provenanceText -notmatch '(?im)^seed-gcc-version=' -or $provenanceText -notmatch '(?im)^seed-binutils-version=') {
      throw "Expected compiler/binutils markers in provenance output, got: $provenanceText"
    }

    Write-Host 'ASSERT: source-built gzip.exe and predecessor tar.exe exist with expected versions, gzip text/binary roundtrip behavior, tar.gz interop behavior, predecessor selection through m17 tar, and provenance markers'
    Write-Host ("M18 output path: {0}" -f $logicalPath)
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  Invoke-CapturedCommand -Label '4) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  $serviceInstalled = $false
  Assert-ServiceTeardown
  $serviceRemoved = $true

  Write-Host 'M18 GNU gzip chained source smoke passed.'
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
