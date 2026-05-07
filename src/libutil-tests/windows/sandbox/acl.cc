#include <gtest/gtest.h>

#include "nix/util/finally.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/acl.hh"
#include "nix/util/windows-sandbox/users.hh"

#include "test-support.hh"

#include <filesystem>
#include <string>
#include <vector>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

namespace nix::windows::sandbox {

namespace {

std::vector<std::byte> captureDaclBytes(const std::filesystem::path & path)
{
    const std::wstring widePath = path.wstring();
    DWORD requiredLength = 0;
    if (!GetFileSecurityW(widePath.c_str(), DACL_SECURITY_INFORMATION, nullptr, 0, &requiredLength)) {
        const DWORD errorCode = GetLastError();
        if (errorCode != ERROR_INSUFFICIENT_BUFFER)
            throw nix::windows::WinError(errorCode, "GetFileSecurityW preflight failed");
    }
    std::vector<std::byte> descriptor(requiredLength);
    if (!GetFileSecurityW(
            widePath.c_str(),
            DACL_SECURITY_INFORMATION,
            reinterpret_cast<PSECURITY_DESCRIPTOR>(descriptor.data()),
            requiredLength,
            &requiredLength))
        throw nix::windows::WinError("GetFileSecurityW failed");
    descriptor.resize(requiredLength);
    return descriptor;
}

} // namespace

TEST(WindowsSandboxAcl, GrantAndRevert)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows ACL APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for account/ACL operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        const auto identity = users::ensureBuilderUser();
        auto removeBuilder = Finally([&]() { users::removeBuilderUser(); });

        const auto testPath = std::filesystem::temp_directory_path()
                              / (std::string("nix-sandbox-acl-") + std::to_string(GetCurrentProcessId()) + "-"
                                 + std::to_string(GetTickCount64()));
        std::filesystem::create_directory(testPath);
        auto removeTempDir = Finally([&]() { std::filesystem::remove_all(testPath); });

        const auto originalDacl = captureDaclBytes(testPath);

        const auto granted = acl::grantSidPathAccess(
            identity.sidString, testPath, FILE_GENERIC_READ | FILE_GENERIC_WRITE | FILE_GENERIC_EXECUTE, true);
        EXPECT_EQ(granted.path, testPath);
        EXPECT_FALSE(granted.securityDescriptor.empty());
        acl::revertAcl(granted);
        EXPECT_EQ(captureDaclBytes(testPath), originalDacl);

        const auto denied = acl::denySidPathWrite(identity.sidString, testPath);
        EXPECT_EQ(denied.path, testPath);
        EXPECT_FALSE(denied.securityDescriptor.empty());
        acl::revertAcl(denied);
        EXPECT_EQ(captureDaclBytes(testPath), originalDacl);
    } catch (const nix::windows::WinError & e) {
        test_support::skipIfAccessDenied(e);
    }
#endif
}

} // namespace nix::windows::sandbox
