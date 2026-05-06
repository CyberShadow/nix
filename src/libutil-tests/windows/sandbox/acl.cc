#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/acl.hh"

#include <filesystem>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

namespace nix::windows::sandbox {

TEST(WindowsSandboxAcl, GrantAndRevertScaffold)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows ACL APIs";

    const auto testPath = std::filesystem::temp_directory_path() / "nix-sandbox-acl-scaffold";
    std::filesystem::create_directories(testPath);

    try {
        const auto saved = acl::grantSidPathAccess(L"S-1-5-18", testPath, FILE_GENERIC_READ, true);
        EXPECT_EQ(saved.path, testPath);
        acl::revertAcl(saved);
    } catch (const nix::UnimplementedError & e) {
        GTEST_SKIP() << "sandbox acl module is scaffold-only in M2 unit 1: " << e.what();
    }
#endif
}

} // namespace nix::windows::sandbox
