#include "firewall.hh"

#include "nix/util/error.hh"

namespace nix::windows::sandbox::firewall {

void installNixBuilderFirewallRule(std::wstring_view sidString)
{
    (void) sidString;
    throw UnimplementedError("windows sandbox firewall: installNixBuilderFirewallRule is not implemented");
}

bool verifyNixBuilderFirewallRule(std::wstring_view sidString)
{
    (void) sidString;
    throw UnimplementedError("windows sandbox firewall: verifyNixBuilderFirewallRule is not implemented");
}

void removeNixBuilderFirewallRule()
{
    throw UnimplementedError("windows sandbox firewall: removeNixBuilderFirewallRule is not implemented");
}

} // namespace nix::windows::sandbox::firewall
