#include "setup.hh"

#include "nix/util/windows-sandbox/firewall.hh"
#include "nix/util/windows-sandbox/users.hh"

#include "nix/util/error.hh"

namespace nix::windows::sandbox::setup {

SetupState ensureSandboxSetup()
{
    const auto identity = users::ensureBuilderUser();
    firewall::installNixBuilderFirewallRule(identity.sidString);
    const bool firewallVerified = firewall::verifyNixBuilderFirewallRule(identity.sidString);

    return SetupState{
        .identity = identity,
        .firewallVerified = firewallVerified,
    };
}

void cleanupSandboxSetup()
{
    firewall::removeNixBuilderFirewallRule();
    users::removeBuilderUser();
}

} // namespace nix::windows::sandbox::setup
