#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/users.hh"

namespace nix::windows::sandbox {

TEST(WindowsSandboxUsers, EnsureBuilderUserScaffold)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows account/LSA APIs";

    try {
        const auto identity = users::ensureBuilderUser();
        EXPECT_FALSE(identity.accountName.empty());
        EXPECT_FALSE(identity.sidString.empty());
        EXPECT_FALSE(identity.sid.empty());
    } catch (const nix::UnimplementedError & e) {
        GTEST_SKIP() << "sandbox users module is scaffold-only in M2 unit 1: " << e.what();
    }
#endif
}

} // namespace nix::windows::sandbox
