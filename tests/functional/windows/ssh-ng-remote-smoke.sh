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

echo "==> Query remote store info"
nix store info --store "${store}"

echo "==> Build local path and copy to remote store"
local_path="$(nix build --no-link --print-out-paths --expr 'builtins.toFile "windows-ssh-ng-smoke" "hello from linux\n"')"
nix copy --to "${store}" "${local_path}"

echo "==> Build a trivial Windows derivation on the remote store"
expr="$(mktemp -t windows-ssh-ng-builder-smoke.XXXXXX.nix)"
trap 'rm -f "${expr}"' EXIT
cat >"${expr}" <<EOF
derivation {
  name = "windows-builder-ssh-ng-smoke";
  system = "${win_system}";
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "echo ssh-ng-smoke>%out%" ];
}
EOF

nix build --eval-store auto --store "${store}" \
  --extra-experimental-features windows-builder \
  --file "${expr}" \
  --no-link \
  --print-out-paths

if [[ -n "${WIN_UNTRUSTED_USER:-}" ]]; then
  untrusted_store="ssh-ng://${WIN_UNTRUSTED_USER}@${host}:${port}?remote-program=${remote_program}"
  if [[ -n "${WIN_SSH_KEY:-}" ]]; then
    untrusted_store="${untrusted_store}&ssh-key=${WIN_SSH_KEY}"
  fi
  echo "==> Verify trusted-only operation fails for untrusted endpoint"
  set +e
  verify_output="$(nix store verify --store "${untrusted_store}" --all --repair 2>&1)"
  verify_status=$?
  set -e
  printf "%s\n" "${verify_output}"
  if [[ ${verify_status} -eq 0 ]]; then
    echo "expected repair verification to fail for untrusted endpoint" >&2
    exit 1
  fi
  if ! grep -Eqi "not privileged to repair paths|trusted-users" <<<"${verify_output}"; then
    echo "untrusted check failed for an unexpected reason" >&2
    exit 1
  fi
fi

echo "ssh-ng remote smoke completed."
