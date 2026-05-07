# Windows (experimental)

Native Windows derivation builds are available as a proof-of-concept (PoC) behind the experimental feature `windows-builder`.

This deployment shape is service-only:

- `nix-daemon-windows.exe` runs as a Windows service.
- No scheduled-task shim or alternative deployment mechanism is supported.

## Prerequisites

- A Windows machine where you can run an elevated (Administrator) PowerShell session for setup commands.
- A Nix build that includes `nix-daemon-windows.exe`.
- Client shells that can run Nix commands with `--extra-experimental-features windows-builder`.

## Install the service

Run from an elevated (Administrator) PowerShell session:

```console
PS> nix-daemon-windows.exe --install-service
```

For iterative development, you can install with relaxed sandbox defaults:

```console
PS> nix-daemon-windows.exe --install-service --dev-mode
```

`--dev-mode` is only valid with `--install-service` or `--reset`.

## Reset service setup state

`--reset` uninstalls and reinstalls setup state in one step:

```console
PS> nix-daemon-windows.exe --reset
PS> nix-daemon-windows.exe --reset --dev-mode
```

## Run the service entry point in the foreground

For debugging and interactive log streaming, run the service entry point in the foreground from an elevated shell:

```console
PS> nix-daemon-windows.exe --service-main --foreground
```

This uses the same named-pipe endpoint as the service (`\\.\pipe\nix-daemon`).

## Use the daemon from client shells

From a regular client shell, direct Nix to the daemon and enable the Windows builder feature:

```console
PS> $env:NIX_REMOTE = 'daemon'
PS> nix-build.exe --extra-experimental-features windows-builder --no-out-link .\example.nix
```

You can also enable `windows-builder` in your Nix configuration instead of passing the flag each time.

## Uninstall and cleanup

Run from an elevated (Administrator) PowerShell session:

```console
PS> nix-daemon-windows.exe --uninstall-service
```

Expected cleanup after uninstall:

- The `nix-daemon` Windows service is removed.
- The local `nix-builder` user is removed.
- The `nix_builder_block_outbound` firewall rule is removed.

Per-build deny ACL entries are not a persistent install-time state; they are created and cleaned up as part of build sandboxing, not left behind as a permanent installation artifact.

## Current PoC support matrix

Supported in this PoC:

- Trivial native Windows derivations.
- Sandboxed builds using the dedicated `nix-builder` user.
- Filesystem deny rules on protected paths during sandboxed builds.
- Outbound firewall blocking for sandboxed builds.

Not yet supported in this PoC:

- Build hook support.
- `recursive-nix`.
- MSI installer packaging.
- Full nixpkgs `stdenv` coverage.
- Garbage-collection hardlink optimization parity.
- Content-addressed derivations (not yet verified in this PoC).
