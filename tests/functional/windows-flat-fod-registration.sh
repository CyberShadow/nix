#!/usr/bin/env bash

set -eu -o pipefail

case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) ;;
    *)
        echo "native Windows test, skipping on $(uname -s)" >&2
        exit 77
        ;;
esac

unset NIX_STORE_DIR
unset NIX_LOCALSTATE_DIR
unset NIX_LOG_DIR
unset NIX_STATE_DIR
unset NIX_CONF_DIR
unset NIX_DAEMON_SOCKET_PATH
unset NIX_USER_CONF_FILES
unset NIX_REMOTE

export NIX_WINDOWS_FLAT_FOD_SUFFIX="$$"

nix-build \
    --extra-experimental-features windows-builder \
    --no-out-link \
    windows-flat-fod-registration.nix
