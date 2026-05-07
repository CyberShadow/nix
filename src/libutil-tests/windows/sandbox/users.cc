#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/users.hh"

#ifdef _WIN32
#  define WIN32_LEAN_AND_MEAN
#  include <windows.h>
#endif

namespace nix::windows::sandbox {

namespace {

#ifdef _WIN32
class ScopedUsersTestMutex
{
public:
    ScopedUsersTestMutex()
    {
        mutex = CreateMutexW(nullptr, FALSE, L"Local\\NixWindowsSandboxUsersTestMutex");
        if (!mutex)
            throw nix::windows::WinError("CreateMutexW(Local\\NixWindowsSandboxUsersTestMutex)");

        const auto waitResult = WaitForSingleObject(mutex, INFINITE);
        if (waitResult != WAIT_OBJECT_0 && waitResult != WAIT_ABANDONED) {
            const auto closeResult = CloseHandle(mutex);
            mutex = nullptr;
            if (waitResult == WAIT_FAILED)
                throw nix::windows::WinError("WaitForSingleObject(Local\\NixWindowsSandboxUsersTestMutex)");
            if (!closeResult)
                throw nix::windows::WinError("CloseHandle(test mutex)");
            throw nix::Error("unexpected WaitForSingleObject result while locking users test mutex: %1%", waitResult);
        }
    }

    ~ScopedUsersTestMutex()
    {
        if (!mutex)
            return;
        ReleaseMutex(mutex);
        CloseHandle(mutex);
    }

private:
    HANDLE mutex = nullptr;
};

bool isElevated()
{
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token))
        throw nix::windows::WinError("OpenProcessToken");

    TOKEN_ELEVATION elevation{};
    DWORD returned = 0;
    const bool ok = GetTokenInformation(token, TokenElevation, &elevation, sizeof(elevation), &returned) != 0;
    const auto closeResult = CloseHandle(token);

    if (!ok)
        throw nix::windows::WinError("GetTokenInformation(TokenElevation)");
    if (!closeResult)
        throw nix::windows::WinError("CloseHandle(token)");

    return elevation.TokenIsElevated != 0;
}

[[noreturn]] void skipIfAccessDenied(const nix::windows::WinError & e)
{
    if (e.lastError == ERROR_ACCESS_DENIED)
        GTEST_SKIP() << "requires elevated administrator privileges for account/LSA/registry operations";
    throw;
}
#endif

} // namespace

TEST(WindowsSandboxUsers, EnsureResolveRecoverRemoveBuilderUser)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows account/LSA APIs";
    if (!isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for account/LSA/registry operations";

    ScopedUsersTestMutex usersLock;

    try {
        const auto identity1 = users::ensureBuilderUser();
        const auto identity2 = users::ensureBuilderUser();

        EXPECT_EQ(identity1.accountName, L"nix-builder");
        EXPECT_EQ(identity2.accountName, L"nix-builder");
        EXPECT_FALSE(identity1.sidString.empty());
        EXPECT_FALSE(identity2.sidString.empty());
        EXPECT_FALSE(identity1.sid.empty());
        EXPECT_FALSE(identity2.sid.empty());
        EXPECT_EQ(identity1.sidString, identity2.sidString);
        EXPECT_EQ(identity1.sid, identity2.sid);

        const auto resolved = users::resolveBuilderUser();
        EXPECT_EQ(resolved.accountName, L"nix-builder");
        EXPECT_EQ(resolved.sidString, identity1.sidString);
        EXPECT_EQ(resolved.sid, identity1.sid);

        const auto password1 = users::recoverBuilderPassword();
        const auto password2 = users::recoverBuilderPassword();
        EXPECT_FALSE(password1.empty());
        EXPECT_EQ(password1, password2);

        users::removeBuilderUser();
        users::removeBuilderUser();
    } catch (const nix::windows::WinError & e) {
        skipIfAccessDenied(e);
    }
#endif
}

} // namespace nix::windows::sandbox
