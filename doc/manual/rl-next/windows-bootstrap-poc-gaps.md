---
synopsis: Windows bootstrap PoC gaps are documented
prs: []
---

The native Windows bootstrap smoke tests are intentionally still a proof of concept.
The current milestone path proves that the Windows daemon can build fixed-output seeds and a chained source-built GNU tool path (`sed -> make -> grep -> diffutils -> gawk -> findutils -> m4 -> tar -> gzip -> coreutils subset`), with M19 validating a source-built GNU coreutils 9.11 subset on top of source-built GNU gzip 1.14, GNU tar 1.35, and the earlier chained predecessors.

Known PoC gaps:

- The smoke tests are manual native-Windows scripts, not normal CI-integrated jobs.
- The VM validation assumes an elevated Windows environment with `nix-daemon-windows.exe` service installation rights.
- Repeated manifest/extraction/derivation helper generation is now factored through the M14 predecessor chain (`sed -> make -> grep -> diffutils -> gawk -> findutils`) for smoke-script generation, but there is still no reusable nixpkgs-style Windows bootstrap package set.
- The seed is not meaningfully minimal yet. Some exclusions are tactical workarounds for current Windows store/build behavior rather than principled dependency boundaries (including pruning payloads that Windows tar has not reliably materialized, such as `usr/lib/tar/*` backup helpers from the MSYS `tar` package). Chained source smokes also use raw byte copy when staging `msys-2.0.dll` into outputs to avoid descriptor/attribute issues seen with direct `cp` materialization in this PoC environment.
- M16 adds a local seed assembly workaround that prunes `%out%\\usr\\include\\utime.h` after extraction to avoid a Windows store registration `Bad file descriptor` failure seen in VM smoke for `m16-msys2-build-seed`. M17 carries that workaround forward and also prunes `%out%\\usr\\include\\threads.h` after hitting the same failure class in the larger tar seed. M18 continues that PoC header-pruning class and currently also prunes `%out%\\usr\\include\\sysexits.h` while this seed extraction/registration issue remains unresolved. M19 carries that class forward and adds a seed-time `%out%\\usr\\include\\sys\\utime.h` shim to preserve downstream tar builds while retaining the header-pruning workaround class. These are PoC-only and should be replaced by a principled packaging boundary once the underlying behavior is understood.
- The first source-built tools still depend on MSYS2-provided GCC, binutils, runtime, shell, archive tools, and libraries.
- The seed still carries packaged `gawk` and `findutils` bootstrap packages even though M13/M14 validate source-built `gawk.exe`/`awk.exe` and `find.exe`/`xargs.exe`; seed package removal is deferred.
- M16 does not add seed `m4` or seed `bzip2`; GNU m4 is source-built from `.tar.xz` and the seed-shrink follow-up remains deferred.
- M17 proves source-built GNU tar 1.35 after source-built GNU m4, but still uses seed `/usr/bin/tar` for bootstrap source unpack before source-built tar exists; this is deliberate and tracked in provenance.
- M17 does not run upstream GNU tar test suites as acceptance criteria. The milestone is scoped to targeted `gnu`/`lib`/`src tar.exe` build targets and plain tar behavior smoke checks.
- M17 keeps tar compatibility workarounds inline (including text/binary mode handling, localcharset headerless adjustment, cache variables, and LDADD fixups), with each marker recorded in build provenance.
- M18 proves source-built GNU gzip 1.14 after source-built GNU tar, but does not remove seed `gzip`/`xz` from the bootstrap seed.
- M18 unpacks `gzip-1.14.tar.xz` via source-built tar with `-J`; decompression is still provided by seed `xz`, so compressed-source unpack is not self-hosted yet.
- M18 does not run upstream GNU gzip test suites as acceptance criteria; milestone acceptance remains targeted build plus focused smoke behavior.
- M19 proves a source-built GNU coreutils 9.11 subset (`cat`, `echo`, `env`, `mkdir`, `printf`, `pwd`, `rm`, `sort`, `test`, `touch`, `tr`, `uname`) after source-built GNU gzip, but still does not attempt full coreutils package coverage.
- M19 carries a local predecessor tar workaround that declares `utime` and `futimesat` after `config.h` using the seed-created `sys/utime.h` shim after `utime.h` is pruned from the seed. This is part of the same PoC-only seed header workaround class and should be removed once the seed boundary is made principled.
- M19 also carries the same local `utime` declaration workaround for the gzip predecessor rebuild, because the M19 seed keeps `utime.h` pruned while providing only the `sys/utime.h` shim. This is PoC-only and should disappear with the seed header boundary fix.
- M19 disables the coreutils Cygwin Win32 mount fallback in `lib/mountlist.c` because the PoC seed has no `windows.h`; this is another headerless PoC gap to revisit once Windows SDK/toolchain boundaries are defined.
- M19 carries the same local `utime` declaration workaround for coreutils `lib/utimens.c`, because the M19 seed keeps `utime.h` pruned while providing only the `sys/utime.h` shim.
- M19 unpacks `coreutils-9.11.tar.xz` through source-built tar `-xJ`; decompression remains seed `xz`-backed in this PoC chain and is recorded as a deliberate gap.
- M19 records source URL/SHA provenance for coreutils but does not verify the upstream signature (`coreutils-9.11.tar.xz.sig`) inside the smoke flow yet; signature verification remains a deliberate PoC gap.
- M19 does not run upstream GNU coreutils test suites as acceptance criteria; acceptance remains targeted subset build plus focused behavior smoke. The smoke intentionally prepares Automake generated headers with recursion disabled, then builds the selected `src/*.exe` targets rather than upstream `all`, because `all` currently enters `gnulib-tests` and hits test-only `windows.h` surface outside the M19 subset.
- M14 findutils still uses seed-provided `sort` and broader coreutils for configure/smoke-time behavior.
- `locate`/`updatedb` remain intentionally deferred in M14 because findutils defaults embed `localstatedir` state paths that are out of scope for this PoC milestone.
- The toolchain is MSYS/Cygwin-style POSIX on Windows, not MSVC-native and not MinGW-native.
- Source compatibility patches are applied inline after unpacking upstream tarballs (including headerless PoC edits such as removing `windows.h` include dependency in gawk's MSYS-specific `gawkmisc.c` path and the M14 findutils gnulib locale/mountlist Windows/Cygwin branch edits). M16 now also applies inline `lib/localcharset.c` (`M16 headerless PoC: disable Cygwin Win32 locale fallback`) and `lib/localename-unsafe.c` (`M16 headerless PoC: strip Cygwin WinNLS branch`) patches to avoid `windows.h` inclusion in this headerless MSYS PoC path; these remain PoC-only and are tracked in smoke provenance. These need to become explicit package patches or be replaced with upstream/MSYS2-maintained patchsets where that is the better long-term boundary.
- M16 additionally carries an inline MSYS linker workaround in `lib/execute.c` and `lib/spawn-pipe.c` that narrows `extended_environ` use away from `__MSYS__` (`M16 PoC: avoid extended_environ link gap on MSYS`) because m4 1.4.21's gnulib conditionals can reference `extended_environ` under `__CYGWIN__` while the `windows-path` object is not enabled for `host_os=msys`. This is PoC-only and tracked in smoke provenance.
- GNU coreutils coverage is intentionally narrow. The current source smoke builds only the selected subset needed to prove progress, not the full package.
- Upstream package test suites are not run as acceptance criteria. Each milestone uses a small behavior smoke instead. M16 builds targeted `lib` + `src/m4.exe` and M17 builds targeted `gnu` + `lib` + `src/tar.exe` rather than the full upstream test-program build surface.
- Generated gnulib/Automake built-source ordering is handled explicitly in the coreutils smoke rather than through a general build framework.
- Broad Windows API header exposure is avoided because current attempts have hit Windows store/build registration failures.
- The bootstrap path does not yet provide a nixpkgs-style `stdenv`, setup hooks, dependency propagation, or package composition model.
- VC Build Tools and MSVC/native-toolchain bootstrapping progress remain out of scope for these milestones.
- There is no source-built compiler yet. Self-hosting currently means replacing early userland build tools one at a time, not replacing the compiler seed.
- A source-built compression/archive stack replacement is not complete yet; M18 adds source-built gzip after tar and M19 consumes it for coreutils source unpack, but seed compression helpers are still in the bootstrap path.
- Store paths and provenance are validated by the smoke scripts, but there is not yet a higher-level binary cache, trust, or promotion story for these PoC outputs.

Current milestone intent:

- Keep the PoC isolated until the source-built tool chain is useful enough to justify landing.
- Keep M19 focused on proving a useful source-built coreutils subset after source-built gzip, not replacing the full coreutils package or full archive/compression/bootstrap toolchain, while deferring seed shrinking and broad CI integration.
- Keep compatibility decisions visible in the smoke scripts, then factor and normalize once the path is demonstrably working.
- Defer VC/MSVC work until the POSIX bootstrap path has a clear boundary and a concrete reason to cross into native toolchains.
