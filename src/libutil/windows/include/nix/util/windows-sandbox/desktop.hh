#pragma once
///@file

#include <string_view>

namespace nix::windows::sandbox::desktop {

void grantDefaultDesktopAccess(std::wstring_view sidString);

} // namespace nix::windows::sandbox::desktop
