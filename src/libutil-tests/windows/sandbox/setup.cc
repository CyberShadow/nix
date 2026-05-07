#include <gtest/gtest.h>

#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/firewall.hh"
#include "nix/util/windows-sandbox/setup.hh"

#include "test-support.hh"

namespace nix::windows::sandbox {

namespace {

bool isFirewallServiceUnavailableForSetupTest(unsigned long errorCode)
{
#ifdef _WIN32
    constexpr unsigned long kNoMoreEndpoints = 1753;
    return errorCode == ERROR_SERVICE_DISABLED || errorCode == ERROR_SERVICE_DOES_NOT_EXIST
           || errorCode == ERROR_SERVICE_NOT_ACTIVE || errorCode == kNoMoreEndpoints;
#else
    (void) errorCode;
    return false;
#endif
}

} // namespace

TEST(WindowsSandboxSetup, EnsureCleanupIdempotent)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows setup/firewall/user APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for setup/firewall/user operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        setup::cleanupSandboxSetup();

        const auto first = setup::ensureSandboxSetup();
        const auto second = setup::ensureSandboxSetup();

        EXPECT_EQ(first.identity.accountName, L"nix-builder");
        EXPECT_EQ(second.identity.accountName, L"nix-builder");
        EXPECT_EQ(first.identity.sidString, second.identity.sidString);
        EXPECT_EQ(first.identity.sid, second.identity.sid);

        EXPECT_FALSE(firewall::verifyNixBuilderFirewallRule(first.identity.sidString));
        firewall::installNixBuilderFirewallRule(first.identity.sidString);
        EXPECT_TRUE(firewall::verifyNixBuilderFirewallRule(first.identity.sidString));

        setup::cleanupSandboxSetup();
        setup::cleanupSandboxSetup();
        EXPECT_FALSE(firewall::verifyNixBuilderFirewallRule(first.identity.sidString));
    } catch (const nix::windows::WinError & e) {
        if (e.lastError == ERROR_ACCESS_DENIED)
            GTEST_SKIP() << "requires elevated administrator privileges for setup/firewall/user operations";
        if (isFirewallServiceUnavailableForSetupTest(e.lastError))
            GTEST_SKIP() << "firewall COM service unavailable in this environment (error " << e.lastError << ")";
        throw;
    }
#endif
}

} // namespace nix::windows::sandbox
