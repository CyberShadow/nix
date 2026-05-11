#!/usr/bin/env bash
set -euo pipefail

host="${WIN_HOST:-${CYDO_WINDEV_IP:-192.168.121.208}}"
user="${WIN_USER:-nixremote}"
port="${WIN_PORT:-22}"
remote_program="${WIN_REMOTE_PROGRAM:-nix-daemon-windows.exe}"

store="ssh-ng://${user}@${host}:${port}?remote-program=${remote_program}"

echo "Using store: ${store}"

echo "==> Query remote store info"
nix store info --store "${store}"

echo "==> Build local path and copy to remote store"
local_path="$(nix build --no-link --print-out-paths --expr 'builtins.toFile "windows-ssh-ng-smoke" "hello from linux\n"')"
nix copy --to "${store}" "${local_path}"

echo "==> Build a trivial Windows derivation on the remote store"
expr="$(mktemp -t windows-ssh-ng-builder-smoke.XXXXXX.nix)"
trap 'rm -f "${expr}"' EXIT
cat >"${expr}" <<'EOF'
derivation {
  name = "windows-builder-ssh-ng-smoke";
  system = builtins.currentSystem;
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "echo ssh-ng-smoke>%out%" ];
}
EOF

nix build --eval-store auto --store "${store}" \
  --extra-experimental-features windows-builder \
  --file "${expr}" \
  --no-link \
  --print-out-paths

echo "ssh-ng remote smoke completed."
