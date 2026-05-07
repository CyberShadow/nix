#pragma once
///@file

#include "nix/util/windows-sandbox/users.hh"

namespace nix::windows::sandbox::setup {

struct SetupState
{
    users::BuilderIdentity identity;
};

SetupState ensureSandboxSetup();
void cleanupSandboxSetup();

} // namespace nix::windows::sandbox::setup
