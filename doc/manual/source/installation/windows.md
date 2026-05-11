# Windows (experimental)

Native Windows derivation builds are available as a proof-of-concept (PoC) behind the experimental feature `windows-builder`.

This deployment shape keeps local daemon access service-based:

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

## Expose the daemon over `ssh-ng://` (experimental)

For remote access from Linux over the Nix worker protocol, `nix-daemon-windows.exe` supports stdio mode:

```console
PS> nix-daemon-windows.exe --stdio
```

Trust in stdio mode is explicit:

- Default stdio mode is untrusted (safe default).
- `--force-trusted` and `--force-untrusted` are available with `daemon-trust-override`.

For remote builder scenarios, use dedicated SSH accounts/keys and `ForceCommand` with explicit trust mode.
In the current PoC, the trusted builder endpoint account (for example `nixremote` with `--force-trusted`) must have local privileged rights so it can create/manage the `nix-builder` account and related sandbox state.
Keep the untrusted endpoint account (for example `nixremote-untrusted` with `--force-untrusted`) non-privileged.
Example wrapper command file (`C:\ProgramData\nix\ssh-force-command.cmd`):

```console
@"C:\ProgramData\nix\bin\nix-daemon-windows.exe" --stdio --extra-experimental-features daemon-trust-override --extra-experimental-features windows-builder --force-trusted
```

Example `sshd_config` stanza:

```console
Match User nixremote
    PasswordAuthentication no
    PubkeyAuthentication yes
    AllowTcpForwarding no
    X11Forwarding no
    PermitTTY no
    ForceCommand C:\ProgramData\nix\ssh-force-command.cmd
```

From Linux, example store URL:

```console
$ store="ssh-ng://nixremote@<windows-host>?remote-program=nix-daemon-windows.exe"
```

Smoke sequence:

```console
$ nix store info --store "$store"
$ out="$(nix build --no-link --print-out-paths --expr 'builtins.toFile "windows-ssh-ng-smoke" "hello\n"')"
$ nix copy --to "$store" "$out"
$ sys="$(nix eval --impure --raw --expr builtins.currentSystem)"
$ trusted_unsigned_name="windows-ssh-ng-trusted-unsigned-smoke-$RANDOM-$RANDOM"
$ trusted_unsigned="$(nix build --no-link --print-out-paths --expr "derivation { name = \"$trusted_unsigned_name\"; system = \"$sys\"; builder = \"/bin/sh\"; args = [ \"-c\" \"echo hello trusted unsigned > \\$out\" ]; }")"
$ nix copy --to "$store" --no-check-sigs "$trusted_unsigned"
$ cat > /tmp/windows-builder-smoke.nix <<'EOF'
derivation {
  name = "windows-builder-ssh-ng-smoke";
  system = "x86_64-windows";
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows";
  PATHEXT = ".COM;.EXE;.BAT;.CMD";
  builder = "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe";
  args = [ "-NoProfile" "-NonInteractive" "-Command" "Set-Content -LiteralPath $env:out -Value ssh-ng-smoke -Encoding ASCII" ];
}
EOF
$ nix build --eval-store auto --store "$store" \
    --extra-experimental-features windows-builder \
    --file /tmp/windows-builder-smoke.nix --no-link --print-out-paths
$ untrusted_store="ssh-ng://nixremote-untrusted@<windows-host>?remote-program=nix-daemon-windows.exe"
$ nix store info --store "$untrusted_store"
$ untrusted_unsigned_name="windows-ssh-ng-untrusted-smoke-$RANDOM-$RANDOM"
$ untrusted_unsigned="$(nix build --no-link --print-out-paths --expr "derivation { name = \"$untrusted_unsigned_name\"; system = \"$sys\"; builder = \"/bin/sh\"; args = [ \"-c\" \"echo hello untrusted unsigned > \\$out\" ]; }")"
$ ! nix copy --to "$untrusted_store" --no-check-sigs "$untrusted_unsigned"
```

In this setup, `nixremote-untrusted` should be configured with `--force-untrusted`.
The final command should fail with a trust-boundary signature error such as "lacks a signature by a trusted key".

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
