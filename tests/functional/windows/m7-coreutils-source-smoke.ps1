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
$seedFragments = New-Msys2SeedFragments -LabelPrefix 'M7' -PackageNamePrefix 'm7' -Packages (Get-Msys2BootstrapSmokePackages)
$bootstrapSeedAttrText = $seedFragments.BootstrapSeedAttrs
$seedAttrText = $seedFragments.SeedAttrs
$pkgBindingText = $seedFragments.PackageBindings
$bootstrapSeedScript = $seedFragments.BootstrapSeedScript
$seedScript = $seedFragments.SeedScript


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
  common = import ./windows-bootstrap-smoke-common.nix;
  inherit (common) fetchFlat;

  coreutilsSrc = fetchFlat {
    name = "m7-coreutils-9.11.tar.xz";
    url = "https://ftp.gnu.org/gnu/coreutils/coreutils-9.11.tar.xz";
    sha256 = "__COREUTILS_SHA__";
  };

__PKG_BINDINGS__

  bootstrapSeed = common.mkWindowsCmdDerivation {
    name = "m7-msys2-bootstrap-seed";
    attrs = {
__BOOTSTRAP_SEED_ATTRS__
      bootstrapSeedScript = ''
__BOOTSTRAP_SEED_SCRIPT__
'';
    };
    passAsFile = [ "bootstrapSeedScript" ];
    command = "copy /Y %bootstrapSeedScriptPath% %TEMP%\\m7-bootstrap-seed-script.cmd >NUL && call %TEMP%\\m7-bootstrap-seed-script.cmd && del /q %TEMP%\\m7-bootstrap-seed-script.cmd";
  };

  seed = common.mkWindowsCmdDerivation {
    name = "m7-msys2-build-seed";
    attrs = {
__SEED_ATTRS__
      bootstrapSeed = bootstrapSeed;
      seedScript = ''
__SEED_SCRIPT__
'';
    };
    passAsFile = [ "seedScript" ];
    command = "copy /Y %seedScriptPath% %TEMP%\\m7-seed-script.cmd >NUL && call %TEMP%\\m7-seed-script.cmd && del /q %TEMP%\\m7-seed-script.cmd";
  };
in
common.mkWindowsCmdDerivation {
  name = "m7-coreutils-source-smoke";
  attrs = {
    seed = seed;
    coreutils_src = coreutilsSrc;
    sourceScript = ''
__SOURCE_SCRIPT__
'';
  };
  passAsFile = [ "sourceScript" ];
  command = "setlocal EnableExtensions && set \"MSYSTEM=MSYS\" && set \"CHERE_INVOKING=1\" && set \"PATH=%seed%\\usr\\bin;C:\\Windows\\System32;C:\\Windows\" && %seed%\\usr\\bin\\bash.exe %sourceScriptPath%";
}
'@

$expr = $exprTemplate -replace '__COREUTILS_SHA__', $coreutilsSha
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
