function Get-Msys2BootstrapPackageIds {
  @(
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
}

function Get-Msys2BootstrapSmokePackages {
  param([switch]$IncludeGzip)

  $packages = @(
    @{ id = 'msys2_runtime'; binding = 'msys2Runtime'; file = 'msys2-runtime-3.6.9-1-x86_64.pkg.tar.zst'; sha256 = 'b7cf3a7a423b78c2fb6752859075381b7fa52ffad2d8d66778f49c04dcf50312' }
    @{ id = 'bash'; binding = 'bashPkg'; file = 'bash-5.3.009-1-x86_64.pkg.tar.zst'; sha256 = 'e193b6e35c4b5397d3603960e4fa4600f2e0bce75ec8c090319e3b59f05d594a' }
    @{ id = 'coreutils'; binding = 'coreutilsPkg'; file = 'coreutils-8.32-5-x86_64.pkg.tar.zst'; sha256 = '62dfee1c39fd15f99c39802b35e82643bc14fffc16d6c76d4001caa385ec77e3' }
    @{ id = 'make'; binding = 'makePkg'; file = 'make-4.4.1-2-x86_64.pkg.tar.zst'; sha256 = '2408af61717dae87b00c855b132769a125c708907fc94a46bb16dae076113e5c' }
    @{ id = 'gcc'; binding = 'gccPkg'; file = 'gcc-15.2.0-1-x86_64.pkg.tar.zst'; sha256 = '1470497cced1a6b0ab23db0322474e668db470763b6353a545a749d5c5cff391' }
    @{ id = 'binutils'; binding = 'binutilsPkg'; file = 'binutils-2.46-2-x86_64.pkg.tar.zst'; sha256 = '009eb704fa22ec07a63cfc174ee3c5537a4f622039a649d0da35c8bb8f518f4a' }
    @{ id = 'tar'; binding = 'tarPkg'; file = 'tar-1.35-3-x86_64.pkg.tar.zst'; sha256 = '71983bed200c4026cdec157837d989728d3de65e8cf644e03876df41a0f1b7c4' }
    @{ id = 'xz'; binding = 'xzPkg'; file = 'xz-5.8.3-1-x86_64.pkg.tar.zst'; sha256 = '05a0cba55b1d302861e8152c7aa08fb35819af625d79c75bd8502b5e105cd657' }
  )

  if ($IncludeGzip) {
    $packages += @{ id = 'gzip'; binding = 'gzipPkg'; file = 'gzip-1.14-1-x86_64.pkg.tar.zst'; sha256 = '0816b19ef2dae3988d5e9150058dfdf83ed994b80ca6075a88b5618bbd9c0c25' }
  }

  $packages += @(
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

  $packages
}

function Get-Msys2ExtractCommand {
  param(
    [Parameter(Mandatory = $true)][hashtable]$Package,
    [switch]$ForFullSeed,
    [switch]$PruneGccCpp
  )

  $pkgRef = "%pkg_$($Package.id)%"
  if ($Package.id -eq 'ncurses') {
    return "C:\\Windows\\System32\\tar.exe -xf $pkgRef -C %out% --exclude=usr/lib/terminfo/* --exclude=usr/share/terminfo/* --exclude=usr/share/*"
  }
  if ($Package.id -eq 'gcc') {
    $command = "C:\\Windows\\System32\\tar.exe -xf $pkgRef -C %out% --exclude=usr/share/* --exclude=usr/lib/gcc/*/*/include/c++/* --exclude=usr/lib/gcc/*/*/include/objc/* --exclude=usr/lib/gcc/*/*/include/objc --exclude=usr/lib/gcc/*/*/plugin/* --exclude=usr/lib/gcc/*/*/finclude/* --exclude=usr/bin/*++*.exe --exclude=usr/bin/g++.exe --exclude=usr/bin/c++.exe"
    if ($PruneGccCpp) {
      $command += " --exclude=usr/lib/cpp.exe"
    }
    return $command
  }
  if ($Package.id -eq 'tar') {
    return "C:\\Windows\\System32\\tar.exe -xf $pkgRef -C %out% --exclude=usr/share/* --exclude=usr/lib/tar/*"
  }
  if ($ForFullSeed -and $Package.id -eq 'w32api_runtime') {
    return @(
      "C:\\Windows\\System32\\tar.exe -xf $pkgRef -C %out% --exclude=usr/share/* --exclude=usr/lib/w32api/lib*.a"
      "C:\\Windows\\System32\\tar.exe -xf $pkgRef -C %out% usr/lib/w32api/libadvapi32.a usr/lib/w32api/libshell32.a usr/lib/w32api/libuser32.a usr/lib/w32api/libkernel32.a usr/lib/w32api/libuuid.a usr/lib/w32api/libntdll.a usr/lib/w32api/libws2_32.a usr/lib/w32api/libpsapi.a usr/lib/w32api/libbcrypt.a usr/lib/w32api/libcrypt32.a"
    )
  }
  return "C:\\Windows\\System32\\tar.exe -xf $pkgRef -C %out% --exclude=usr/share/*"
}

function New-Msys2SeedFragments {
  param(
    [Parameter(Mandatory = $true)][string]$LabelPrefix,
    [Parameter(Mandatory = $true)][string]$PackageNamePrefix,
    [Parameter(Mandatory = $true)][object[]]$Packages,
    [string[]]$BootstrapPackageIds = (Get-Msys2BootstrapPackageIds),
    [switch]$PruneGccCpp,
    [string[]]$SeedFinalizationSteps = @()
  )

  $pkgBindings = @()
  $bootstrapSeedAttrs = @()
  $seedAttrs = @()
  $bootstrapExtractSteps = @()
  $seedExtractSteps = @()

  foreach ($pkg in $Packages) {
    $pkgBindings += @"
  $($pkg.binding) = fetchFlat {
    name = "$($PackageNamePrefix.ToLowerInvariant())-$(($pkg.id) -replace '_', '-').pkg.tar.zst";
    url = "https://mirror.msys2.org/msys/x86_64/$($pkg.file)";
    sha256 = "$($pkg.sha256)";
  };
"@
    if ($BootstrapPackageIds -contains $pkg.id) {
      $bootstrapSeedAttrs += "  pkg_$($pkg.id) = $($pkg.binding);"
      $bootstrapExtractSteps += "echo $LabelPrefix bootstrap seed extracting $($pkg.id): $($pkg.file)"
      $bootstrapExtractSteps += Get-Msys2ExtractCommand -Package $pkg -PruneGccCpp:$PruneGccCpp
    }

    $seedAttrs += "  pkg_$($pkg.id) = $($pkg.binding);"
    $seedExtractSteps += "echo $LabelPrefix seed extracting $($pkg.id): $($pkg.file)"
    $seedExtractSteps += Get-Msys2ExtractCommand -Package $pkg -ForFullSeed -PruneGccCpp:$PruneGccCpp
  }

  $bootstrapSeedSteps = @(
    'setlocal EnableExtensions',
    "echo $LabelPrefix bootstrap seed script started",
    'mkdir %out%\usr',
    'mkdir %out%\tmp'
  ) + $bootstrapExtractSteps + @(
    '%out%\usr\bin\bash.exe --version > %out%\bootstrap-seed-version.txt'
  )

  $seedSteps = @(
    'setlocal EnableExtensions',
    "echo $LabelPrefix seed script started",
    'mkdir %out%\usr',
    'mkdir %out%\tmp',
    "echo $LabelPrefix seed extracting with Windows tar",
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
    "echo $LabelPrefix seed pruned gcc intrinsic headers",
    'if exist "%out%\usr\lib\w32api\lib*.a" dir /b "%out%\usr\lib\w32api\lib*.a"',
    "if exist `"%out%\usr\lib\w32api\libwkssvc.a`" (echo $LabelPrefix seed unexpected w32api libwkssvc.a present & exit /b 1)",
    '%bootstrapSeed%\usr\bin\bash.exe --version > %out%\seed-version.txt'
  ) + $SeedFinalizationSteps

  [pscustomobject]@{
    PackageBindings = $pkgBindings -join "`n"
    BootstrapSeedAttrs = $bootstrapSeedAttrs -join "`n"
    SeedAttrs = $seedAttrs -join "`n"
    BootstrapSeedScript = ($bootstrapSeedSteps | ForEach-Object { "$_ || exit /b 1" }) -join "`r`n"
    SeedScript = ($seedSteps | ForEach-Object { "$_ || exit /b 1" }) -join "`r`n"
  }
}

function ConvertTo-WindowsBootstrapNixIndentedString {
  param([AllowEmptyString()][string]$Text)

  $Text.Replace("''", "'''")
}

function New-WindowsBootstrapPredecessorSourceScripts {
  param(
    [AllowEmptyString()][string]$SedSrcSha = '',
    [AllowEmptyString()][string]$MakeSrcSha = '',
    [AllowEmptyString()][string]$GrepSrcSha = '',
    [AllowEmptyString()][string]$DiffSrcSha = '',
    [AllowEmptyString()][string]$GawkSrcUrl = '',
    [AllowEmptyString()][string]$GawkSrcSha = '',
    [AllowEmptyString()][string]$GawkSourceVersion = '',
    [AllowEmptyString()][string]$FindutilsSrcUrl = '',
    [AllowEmptyString()][string]$FindutilsSrcSha = '',
    [AllowEmptyString()][string]$FindutilsSourceVersion = '',
    [AllowEmptyString()][string]$SeedMakeVersion = '',
    [AllowEmptyString()][string]$SeedGrepVersion = '',
    [AllowEmptyString()][string]$SeedDiffutilsVersion = '',
    [AllowEmptyString()][string]$SeedGawkVersion = '',
    [AllowEmptyString()][string]$SeedFindutilsVersion = ''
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
$sedSourceScript = $sedSourceScript.Replace('__SED_SRC_SHA__', $sedSrcSha)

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
$makeSourceScript = $makeSourceScript.Replace('__MAKE_SRC_SHA__', $makeSrcSha)
$makeSourceScript = $makeSourceScript.Replace('__SEED_MAKE_VERSION__', $seedMakeVersion)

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
$grepSourceScript = $grepSourceScript.Replace('__GREP_SRC_SHA__', $grepSrcSha)
$grepSourceScript = $grepSourceScript.Replace('__SEED_GREP_VERSION__', $seedGrepVersion)
$grepSourceScript = $grepSourceScript.Replace('__SEED_MAKE_VERSION__', $seedMakeVersion)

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
$diffSourceScript = $diffSourceScript.Replace('__DIFF_SRC_SHA__', $diffSrcSha)
$diffSourceScript = $diffSourceScript.Replace('__SEED_DIFFUTILS_VERSION__', $seedDiffutilsVersion)
$diffSourceScript = $diffSourceScript.Replace('__SEED_GAWK_VERSION__', $seedGawkVersion)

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
$gawkSourceScript = $gawkSourceScript.Replace('__GAWK_SRC_URL__', $gawkSrcUrl)
$gawkSourceScript = $gawkSourceScript.Replace('__GAWK_SRC_SHA__', $gawkSrcSha)
$gawkSourceScript = $gawkSourceScript.Replace('__GAWK_SOURCE_VERSION__', $gawkSourceVersion)
$gawkSourceScript = $gawkSourceScript.Replace('__SEED_GAWK_VERSION__', $seedGawkVersion)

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
$findutilsSourceScript = $findutilsSourceScript.Replace('__FINDUTILS_SRC_URL__', $FindutilsSrcUrl)
$findutilsSourceScript = $findutilsSourceScript.Replace('__FINDUTILS_SRC_SHA__', $FindutilsSrcSha)
$findutilsSourceScript = $findutilsSourceScript.Replace('__FINDUTILS_SOURCE_VERSION__', $FindutilsSourceVersion)
$findutilsSourceScript = $findutilsSourceScript.Replace('__SEED_FINDUTILS_VERSION__', $SeedFindutilsVersion)

  [pscustomobject]@{
    SedSourceScript = $sedSourceScript
    MakeSourceScript = $makeSourceScript
    GrepSourceScript = $grepSourceScript
    DiffSourceScript = $diffSourceScript
    GawkSourceScript = $gawkSourceScript
    FindutilsSourceScript = $findutilsSourceScript
  }
}

function Get-WindowsBootstrapM8SedSourceScript {
  param([Parameter(Mandatory = $true)][string]$SedSrcSha)

  (
    New-WindowsBootstrapPredecessorSourceScripts `
      -SedSrcSha $SedSrcSha `
      -MakeSrcSha '' `
      -GrepSrcSha '' `
      -DiffSrcSha '' `
      -GawkSrcUrl '' `
      -GawkSrcSha '' `
      -GawkSourceVersion '' `
      -SeedMakeVersion '' `
      -SeedGrepVersion '' `
      -SeedDiffutilsVersion '' `
      -SeedGawkVersion ''
  ).SedSourceScript
}

function Get-WindowsBootstrapM9MakeSourceScript {
  param(
    [Parameter(Mandatory = $true)][string]$MakeSrcSha,
    [Parameter(Mandatory = $true)][string]$SeedMakeVersion
  )

  (
    New-WindowsBootstrapPredecessorSourceScripts `
      -SedSrcSha '' `
      -MakeSrcSha $MakeSrcSha `
      -GrepSrcSha '' `
      -DiffSrcSha '' `
      -GawkSrcUrl '' `
      -GawkSrcSha '' `
      -GawkSourceVersion '' `
      -SeedMakeVersion $SeedMakeVersion `
      -SeedGrepVersion '' `
      -SeedDiffutilsVersion '' `
      -SeedGawkVersion ''
  ).MakeSourceScript
}

function Get-WindowsBootstrapM10GrepSourceScript {
  param(
    [Parameter(Mandatory = $true)][string]$GrepSrcSha,
    [Parameter(Mandatory = $true)][string]$SeedGrepVersion,
    [Parameter(Mandatory = $true)][string]$SeedMakeVersion
  )

  (
    New-WindowsBootstrapPredecessorSourceScripts `
      -SedSrcSha '' `
      -MakeSrcSha '' `
      -GrepSrcSha $GrepSrcSha `
      -DiffSrcSha '' `
      -GawkSrcUrl '' `
      -GawkSrcSha '' `
      -GawkSourceVersion '' `
      -SeedMakeVersion $SeedMakeVersion `
      -SeedGrepVersion $SeedGrepVersion `
      -SeedDiffutilsVersion '' `
      -SeedGawkVersion ''
  ).GrepSourceScript
}

function Get-WindowsBootstrapM12DiffutilsSourceScript {
  param(
    [Parameter(Mandatory = $true)][string]$DiffutilsSrcSha,
    [Parameter(Mandatory = $true)][string]$SeedDiffutilsVersion,
    [Parameter(Mandatory = $true)][string]$SeedGawkVersion
  )

  (
    New-WindowsBootstrapPredecessorSourceScripts `
      -SedSrcSha '' `
      -MakeSrcSha '' `
      -GrepSrcSha '' `
      -DiffSrcSha $DiffutilsSrcSha `
      -GawkSrcUrl '' `
      -GawkSrcSha '' `
      -GawkSourceVersion '' `
      -SeedMakeVersion '' `
      -SeedGrepVersion '' `
      -SeedDiffutilsVersion $SeedDiffutilsVersion `
      -SeedGawkVersion $SeedGawkVersion
  ).DiffSourceScript
}

function Get-WindowsBootstrapM13GawkSourceScript {
  param(
    [Parameter(Mandatory = $true)][string]$GawkSrcUrl,
    [Parameter(Mandatory = $true)][string]$GawkSrcSha,
    [Parameter(Mandatory = $true)][string]$GawkSourceVersion,
    [Parameter(Mandatory = $true)][string]$SeedGawkVersion
  )

  (
    New-WindowsBootstrapPredecessorSourceScripts `
      -SedSrcSha '' `
      -MakeSrcSha '' `
      -GrepSrcSha '' `
      -DiffSrcSha '' `
      -GawkSrcUrl $GawkSrcUrl `
      -GawkSrcSha $GawkSrcSha `
      -GawkSourceVersion $GawkSourceVersion `
      -SeedMakeVersion '' `
      -SeedGrepVersion '' `
      -SeedDiffutilsVersion '' `
      -SeedGawkVersion $SeedGawkVersion
  ).GawkSourceScript
}

function Get-WindowsBootstrapM14FindutilsSourceScript {
  param(
    [Parameter(Mandatory = $true)][string]$FindutilsSrcUrl,
    [Parameter(Mandatory = $true)][string]$FindutilsSrcSha,
    [Parameter(Mandatory = $true)][string]$FindutilsSourceVersion,
    [Parameter(Mandatory = $true)][string]$SeedFindutilsVersion
  )

  (
    New-WindowsBootstrapPredecessorSourceScripts `
      -SedSrcSha '' `
      -MakeSrcSha '' `
      -GrepSrcSha '' `
      -DiffSrcSha '' `
      -GawkSrcUrl '' `
      -GawkSrcSha '' `
      -GawkSourceVersion '' `
      -FindutilsSrcUrl $FindutilsSrcUrl `
      -FindutilsSrcSha $FindutilsSrcSha `
      -FindutilsSourceVersion $FindutilsSourceVersion `
      -SeedMakeVersion '' `
      -SeedGrepVersion '' `
      -SeedDiffutilsVersion '' `
      -SeedGawkVersion '' `
      -SeedFindutilsVersion $SeedFindutilsVersion
  ).FindutilsSourceScript
}

function New-WindowsBootstrapM8SedDerivationNix {
  param([Parameter(Mandatory = $true)][string]$SedSourceScript)

  $sedSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $SedSourceScript
  $template = @'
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
'@
  $template.Replace('__M8_SED_SOURCE_SCRIPT__', $sedSourceScriptEscaped)
}

function New-WindowsBootstrapM9MakeDerivationNix {
  param([Parameter(Mandatory = $true)][string]$MakeSourceScript)

  $makeSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $MakeSourceScript
  $template = @'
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
'@
  $template.Replace('__M9_MAKE_SOURCE_SCRIPT__', $makeSourceScriptEscaped)
}

function New-WindowsBootstrapM10GrepDerivationNix {
  param([Parameter(Mandatory = $true)][string]$GrepSourceScript)

  $grepSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $GrepSourceScript
  $template = @'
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
'@
  $template.Replace('__M10_GREP_SOURCE_SCRIPT__', $grepSourceScriptEscaped)
}

function New-WindowsBootstrapM12DiffutilsDerivationNix {
  param([Parameter(Mandatory = $true)][string]$DiffSourceScript)

  $diffSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $DiffSourceScript
  $template = @'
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
'@
  $template.Replace('__M12_DIFF_SOURCE_SCRIPT__', $diffSourceScriptEscaped)
}

function New-WindowsBootstrapM13GawkDerivationNix {
  param([Parameter(Mandatory = $true)][string]$GawkSourceScript)

  $gawkSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $GawkSourceScript
  $template = @'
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
'@
  $template.Replace('__M13_GAWK_SOURCE_SCRIPT__', $gawkSourceScriptEscaped)
}

function New-WindowsBootstrapM14FindutilsDerivationNix {
  param([Parameter(Mandatory = $true)][string]$FindutilsSourceScript)

  $findutilsSourceScriptEscaped = ConvertTo-WindowsBootstrapNixIndentedString $FindutilsSourceScript
  $template = @'
  m14Findutils = common.mkWindowsCmdDerivation {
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
  };
'@
  $template.Replace('__M14_FINDUTILS_SOURCE_SCRIPT__', $findutilsSourceScriptEscaped)
}

function New-WindowsBootstrapPredecessorDerivationsNix {
  param(
    [Parameter(Mandatory = $true)][ValidateSet('Grep', 'Diffutils', 'Gawk', 'Findutils')][string]$Through,
    [AllowEmptyString()][string]$SedSourceScript = '',
    [AllowEmptyString()][string]$MakeSourceScript = '',
    [AllowEmptyString()][string]$GrepSourceScript = '',
    [AllowEmptyString()][string]$DiffSourceScript = '',
    [AllowEmptyString()][string]$GawkSourceScript = '',
    [AllowEmptyString()][string]$FindutilsSourceScript = ''
  )

  $m8 = (New-WindowsBootstrapM8SedDerivationNix -SedSourceScript $SedSourceScript).TrimEnd("`r", "`n")
  $m9 = (New-WindowsBootstrapM9MakeDerivationNix -MakeSourceScript $MakeSourceScript).TrimEnd("`r", "`n")
  $m10 = (New-WindowsBootstrapM10GrepDerivationNix -GrepSourceScript $GrepSourceScript).TrimEnd("`r", "`n")
  $prefix = $m8 + "`n`n" + $m9 + "`n`n" + $m10

  if ($Through -eq 'Grep') {
    return $prefix
  }

  $m12 = (New-WindowsBootstrapM12DiffutilsDerivationNix -DiffSourceScript $DiffSourceScript).TrimEnd("`r", "`n")
  $withDiffutils = $prefix + "`n" + $m12
  if ($Through -eq 'Diffutils') {
    return $withDiffutils
  }

  $m13 = (New-WindowsBootstrapM13GawkDerivationNix -GawkSourceScript $GawkSourceScript).TrimEnd("`r", "`n")
  $withGawk = $withDiffutils + "`n`n" + $m13
  if ($Through -eq 'Gawk') {
    return $withGawk
  }

  $m14 = (New-WindowsBootstrapM14FindutilsDerivationNix -FindutilsSourceScript $FindutilsSourceScript).TrimEnd("`r", "`n")
  $withGawk + "`n`n" + $m14
}
