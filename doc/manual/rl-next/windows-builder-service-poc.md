---
synopsis: Native Windows builder PoC is available behind `windows-builder`
prs: []
---

Nix now includes a native Windows builder proof-of-concept behind the experimental feature `windows-builder`.

On Windows, deployment uses a service-only model through `nix-daemon-windows.exe`.
Service administration is exposed through elevated commands such as `--install-service`, `--uninstall-service`, and `--reset`, and the same service entry point can be run in the foreground with `--service-main --foreground` for development and debugging workflows.
