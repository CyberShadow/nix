#include <gtest/gtest.h>

#include "nix/util/finally.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/firewall.hh"
#include "nix/util/windows-sandbox/users.hh"

#include "test-support.hh"

namespace nix::windows::sandbox {

namespace {

bool isFirewallServiceUnavailableForFirewallTest(unsigned long errorCode)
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

TEST(WindowsSandboxFirewall, InstallVerifyRemoveRule)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows firewall COM APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for firewall COM operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        const auto identity = users::ensureBuilderUser();
        auto removeBuilder = Finally([&]() { users::removeBuilderUser(); });

        firewall::removeNixBuilderFirewallRule();
        EXPECT_FALSE(firewall::verifyNixBuilderFirewallRule(identity.sidString));

        firewall::installNixBuilderFirewallRule(identity.sidString);
        EXPECT_TRUE(firewall::verifyNixBuilderFirewallRule(identity.sidString));

        firewall::removeNixBuilderFirewallRule();
        EXPECT_FALSE(firewall::verifyNixBuilderFirewallRule(identity.sidString));
    } catch (const nix::windows::WinError & e) {
        if (e.lastError == ERROR_ACCESS_DENIED)
            GTEST_SKIP() << "requires elevated administrator privileges for firewall COM operations";
        if (isFirewallServiceUnavailableForFirewallTest(e.lastError))
            GTEST_SKIP() << "firewall COM service unavailable in this environment (error " << e.lastError << ")";
        throw;
    }
#endif
}

} // namespace nix::windows::sandbox
