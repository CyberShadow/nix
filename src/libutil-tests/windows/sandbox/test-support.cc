#include "test-support.hh"

#ifdef _WIN32

#include <gtest/gtest.h>

namespace nix::windows::sandbox::test_support {

ScopedUsersTestMutex::ScopedUsersTestMutex()
{
    mutex = CreateMutexW(nullptr, FALSE, L"Local\\NixWindowsSandboxUsersTestMutex");
    if (!mutex)
        throw nix::windows::WinError("CreateMutexW(Local\\NixWindowsSandboxUsersTestMutex)");

    const DWORD waitResult = WaitForSingleObject(mutex, INFINITE);
    if (waitResult != WAIT_OBJECT_0 && waitResult != WAIT_ABANDONED) {
        const bool closeOk = CloseHandle(mutex) != 0;
        mutex = nullptr;
        if (waitResult == WAIT_FAILED)
            throw nix::windows::WinError("WaitForSingleObject(Local\\NixWindowsSandboxUsersTestMutex)");
        if (!closeOk)
            throw nix::windows::WinError("CloseHandle(Local\\NixWindowsSandboxUsersTestMutex)");
        throw nix::Error(
            "unexpected WaitForSingleObject result while locking users test mutex: %1%", waitResult);
    }
}

ScopedUsersTestMutex::~ScopedUsersTestMutex()
{
    if (!mutex)
        return;
    ReleaseMutex(mutex);
    CloseHandle(mutex);
}

bool isElevated()
{
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token))
        throw nix::windows::WinError("OpenProcessToken");

    TOKEN_ELEVATION elevation{};
    DWORD returned = 0;
    const bool infoOk = GetTokenInformation(token, TokenElevation, &elevation, sizeof(elevation), &returned) != 0;
    const bool closeOk = CloseHandle(token) != 0;

    if (!infoOk)
        throw nix::windows::WinError("GetTokenInformation(TokenElevation)");
    if (!closeOk)
        throw nix::windows::WinError("CloseHandle(process token)");

    return elevation.TokenIsElevated != 0;
}

[[noreturn]] void skipIfAccessDenied(const nix::windows::WinError & e)
{
    if (e.lastError == ERROR_ACCESS_DENIED)
        GTEST_SKIP() << "requires elevated administrator privileges for account/ACL/desktop operations";
    throw;
}

} // namespace nix::windows::sandbox::test_support

#endif
