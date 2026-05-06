#include "setup.hh"

#include "nix/util/error.hh"

namespace nix::windows::sandbox::setup {

SetupState ensureSandboxSetup()
{
    throw UnimplementedError("windows sandbox setup: ensureSandboxSetup is not implemented");
}

void cleanupSandboxSetup()
{
    throw UnimplementedError("windows sandbox setup: cleanupSandboxSetup is not implemented");
}

} // namespace nix::windows::sandbox::setup
