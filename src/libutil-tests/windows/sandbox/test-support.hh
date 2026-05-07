#pragma once
///@file

#ifdef _WIN32

#  include "nix/util/error.hh"

#  define WIN32_LEAN_AND_MEAN
#  include <windows.h>

namespace nix::windows::sandbox::test_support {

class ScopedUsersTestMutex
{
public:
    ScopedUsersTestMutex();
    ~ScopedUsersTestMutex();

private:
    HANDLE mutex = nullptr;
};

bool isElevated();
[[noreturn]] void skipIfAccessDenied(const nix::windows::WinError & e);

} // namespace nix::windows::sandbox::test_support

#endif
