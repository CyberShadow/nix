#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/desktop.hh"

namespace nix::windows::sandbox {

TEST(WindowsSandboxDesktop, GrantDefaultDesktopAccessScaffold)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows window station/desktop APIs";

    try {
        desktop::grantDefaultDesktopAccess(L"S-1-5-18");
    } catch (const nix::UnimplementedError & e) {
        GTEST_SKIP() << "sandbox desktop module is scaffold-only in M2 unit 1: " << e.what();
    }
#endif
}

} // namespace nix::windows::sandbox
