#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/setup.hh"

namespace nix::windows::sandbox {

TEST(WindowsSandboxSetup, EnsureCleanupScaffold)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows setup/firewall/user APIs";

    try {
        const auto first = setup::ensureSandboxSetup();
        const auto second = setup::ensureSandboxSetup();

        EXPECT_EQ(first.identity.accountName, second.identity.accountName);
        EXPECT_EQ(first.identity.sidString, second.identity.sidString);
        EXPECT_EQ(first.firewallVerified, second.firewallVerified);

        setup::cleanupSandboxSetup();
        setup::cleanupSandboxSetup();
    } catch (const nix::UnimplementedError & e) {
        GTEST_SKIP() << "sandbox setup module is scaffold-only in M2 unit 1: " << e.what();
    }
#endif
}

} // namespace nix::windows::sandbox
