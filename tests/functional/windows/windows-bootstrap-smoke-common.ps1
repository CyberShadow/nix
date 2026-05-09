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
