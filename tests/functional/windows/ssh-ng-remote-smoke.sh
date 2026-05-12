#!/usr/bin/env bash
set -euo pipefail

host="${WIN_HOST:-${CYDO_WINDEV_IP:-192.168.121.208}}"
user="${WIN_USER:-nixremote}"
port="${WIN_PORT:-22}"
remote_program="${WIN_REMOTE_PROGRAM:-nix-daemon-windows.exe}"
win_system="${WIN_SYSTEM:-x86_64-windows}"

store="ssh-ng://${user}@${host}:${port}?remote-program=${remote_program}"
if [[ -n "${WIN_SSH_KEY:-}" ]]; then
  store="${store}&ssh-key=${WIN_SSH_KEY}"
fi

echo "Using store: ${store}"

echo "==> Query trusted remote store info"
trusted_info="$(nix store info --store "${store}" 2>&1)"
printf "%s\n" "${trusted_info}"
if ! grep -Eq 'Trusted:[[:space:]]*1' <<<"${trusted_info}"; then
  echo "trusted endpoint did not report Trusted: 1" >&2
  exit 1
fi

echo "==> Build local path and copy to remote store"
local_path="$(nix build --no-link --print-out-paths --expr 'builtins.toFile "windows-ssh-ng-smoke" "hello from linux\n"')"
nix copy --to "${store}" "${local_path}"

echo "==> Build unsigned input-addressed path for trusted signature bypass smoke"
local_system="$(nix eval --impure --raw --expr builtins.currentSystem)"
trusted_unsigned_name="windows-ssh-ng-trusted-unsigned-smoke-${RANDOM}-${RANDOM}"
trusted_unsigned_path="$(nix build --no-link --print-out-paths --expr "derivation { name = \"${trusted_unsigned_name}\"; system = \"${local_system}\"; builder = \"/bin/sh\"; args = [ \"-c\" \"echo hello from trusted unsigned check > \\\$out\" ]; }")"

echo "==> Verify trusted endpoint accepts unsigned input-addressed copy with --no-check-sigs"
nix copy --to "${store}" --no-check-sigs "${trusted_unsigned_path}"

echo "==> Build unsigned input-addressed path for untrusted signature smoke"
untrusted_unsigned_name="windows-ssh-ng-untrusted-smoke-${RANDOM}-${RANDOM}"
untrusted_local_path="$(nix build --no-link --print-out-paths --expr "derivation { name = \"${untrusted_unsigned_name}\"; system = \"${local_system}\"; builder = \"/bin/sh\"; args = [ \"-c\" \"echo hello from untrusted check > \\\$out\" ]; }")"

echo "==> Build a trivial Windows derivation on the remote store"
tmpdir="$(mktemp -d -t windows-ssh-ng-smoke.XXXXXX)"
trap 'rm -rf "${tmpdir}"' EXIT
expr="${tmpdir}/builder-smoke.nix"
cat >"${expr}" <<EOF
derivation {
  name = "windows-builder-ssh-ng-smoke";
  system = "${win_system}";
  SystemRoot = "C:\\\\Windows";
  windir = "C:\\\\Windows";
  ComSpec = "C:\\\\Windows\\\\System32\\\\cmd.exe";
  PATH = "C:\\\\Windows\\\\System32;C:\\\\Windows";
  PATHEXT = ".COM;.EXE;.BAT;.CMD";
  builder = "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe";
  args = [ "-NoProfile" "-NonInteractive" "-Command" "Set-Content -LiteralPath \$env:out -Value ssh-ng-smoke -Encoding ASCII" ];
}
EOF

nix build --eval-store auto --store "${store}" \
  --extra-experimental-features windows-builder \
  --file "${expr}" \
  --no-link \
  --print-out-paths

echo "==> Build a recursive Windows fixed-output derivation with nested directories"
recursive_expr="${tmpdir}/recursive-fod-smoke.nix"
cat >"${recursive_expr}" <<EOF
derivation {
  name = "windows-recursive-fod-nested-smoke";
  system = "${win_system}";
  SystemRoot = "C:\\\\Windows";
  windir = "C:\\\\Windows";
  ComSpec = "C:\\\\Windows\\\\System32\\\\cmd.exe";
  PATH = "C:\\\\Windows\\\\System32;C:\\\\Windows";
  PATHEXT = ".COM;.EXE;.BAT;.CMD";
  builder = "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe";
  args = [
    "-NoProfile"
    "-NonInteractive"
    "-Command"
    "\$target = Join-Path \$env:out 'import/core/sys/netbsd/stdlib.d'; New-Item -ItemType Directory -Path (Split-Path -Parent \$target) -Force | Out-Null; Set-Content -LiteralPath \$target -Value 'materialization repro payload' -Encoding ASCII"
  ];
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-IREBfn/LBA1/35H0WUJx4nWOf0xQyvmQJfpl+8QHzVU=";
}
EOF

nix build --eval-store auto --store "${store}" \
  --extra-experimental-features windows-builder \
  --file "${recursive_expr}" \
  --no-link \
  --print-out-paths

if [[ -n "${WIN_UNTRUSTED_USER:-}" ]]; then
  untrusted_store="ssh-ng://${WIN_UNTRUSTED_USER}@${host}:${port}?remote-program=${remote_program}"
  if [[ -n "${WIN_SSH_KEY:-}" ]]; then
    untrusted_store="${untrusted_store}&ssh-key=${WIN_SSH_KEY}"
  fi
  echo "==> Query untrusted remote store info"
  untrusted_info="$(nix store info --store "${untrusted_store}" 2>&1)"
  printf "%s\n" "${untrusted_info}"
  if ! grep -Eq 'Trusted:[[:space:]]*0' <<<"${untrusted_info}"; then
    echo "untrusted endpoint did not report Trusted: 0" >&2
    exit 1
  fi

  echo "==> Verify untrusted endpoint enforces signature checks"
  set +e
  copy_output="$(nix copy --to "${untrusted_store}" --no-check-sigs "${untrusted_local_path}" 2>&1)"
  copy_status=$?
  set -e
  printf "%s\n" "${copy_output}"
  if [[ ${copy_status} -eq 0 ]]; then
    echo "expected copy to fail for untrusted endpoint" >&2
    exit 1
  fi
  if ! grep -Eqi "lacks a signature by a trusted key|requires a signature by a trusted key" <<<"${copy_output}"; then
    echo "untrusted check failed for an unexpected reason" >&2
    exit 1
  fi
fi

echo "ssh-ng remote smoke completed."
