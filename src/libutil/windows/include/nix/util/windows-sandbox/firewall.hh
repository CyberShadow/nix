#pragma once
///@file

#include <string_view>

namespace nix::windows::sandbox::firewall {

void installNixBuilderFirewallRule(std::wstring_view sidString);
bool verifyNixBuilderFirewallRule(std::wstring_view sidString);
void removeNixBuilderFirewallRule();

} // namespace nix::windows::sandbox::firewall
