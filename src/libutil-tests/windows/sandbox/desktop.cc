#include <gtest/gtest.h>

#include "nix/util/finally.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/desktop.hh"
#include "nix/util/windows-sandbox/users.hh"

#include "test-support.hh"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

namespace nix::windows::sandbox {

TEST(WindowsSandboxDesktop, GrantDefaultDesktopAccess)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows window station/desktop APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for account/desktop ACL operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        const auto identity = users::ensureBuilderUser();
        auto removeBuilder = Finally([&]() { users::removeBuilderUser(); });

        DWORD beforeCount = 0;
        if (!GetProcessHandleCount(GetCurrentProcess(), &beforeCount))
            throw nix::windows::WinError("GetProcessHandleCount(before)");

        desktop::grantDefaultDesktopAccess(identity.sidString);
        DWORD afterFirstCount = 0;
        if (!GetProcessHandleCount(GetCurrentProcess(), &afterFirstCount))
            throw nix::windows::WinError("GetProcessHandleCount(after first)");

        desktop::grantDefaultDesktopAccess(identity.sidString);
        DWORD afterCount = 0;
        if (!GetProcessHandleCount(GetCurrentProcess(), &afterCount))
            throw nix::windows::WinError("GetProcessHandleCount(after)");

        EXPECT_LE(afterCount, beforeCount + 10)
            << "desktop ACL grant left persistent handle growth: before=" << beforeCount
            << ", afterSecond=" << afterCount;
        EXPECT_LE(afterCount, afterFirstCount + 2)
            << "desktop ACL grant appears to leak handles across repeated calls: before=" << beforeCount
            << ", afterFirst=" << afterFirstCount << ", afterSecond=" << afterCount;
    } catch (const nix::windows::WinError & e) {
        if (e.lastError == ERROR_ACCESS_DENIED)
            GTEST_SKIP() << "requires elevated administrator privileges for window-station/desktop ACL operations";
        throw;
    }
#endif
}

} // namespace nix::windows::sandbox
