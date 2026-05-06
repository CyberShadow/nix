#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/firewall.hh"

namespace nix::windows::sandbox {

TEST(WindowsSandboxFirewall, InstallVerifyRemoveScaffold)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows firewall COM APIs";

    try {
        firewall::installNixBuilderFirewallRule(L"S-1-5-18");
        EXPECT_TRUE(firewall::verifyNixBuilderFirewallRule(L"S-1-5-18"));
        firewall::removeNixBuilderFirewallRule();
    } catch (const nix::UnimplementedError & e) {
        GTEST_SKIP() << "sandbox firewall module is scaffold-only in M2 unit 1: " << e.what();
    }
#endif
}

} // namespace nix::windows::sandbox
