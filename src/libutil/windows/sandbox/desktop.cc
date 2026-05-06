#include "desktop.hh"

#include "nix/util/error.hh"

namespace nix::windows::sandbox::desktop {

void grantDefaultDesktopAccess(std::wstring_view sidString)
{
    (void) sidString;
    throw UnimplementedError("windows sandbox desktop: grantDefaultDesktopAccess is not implemented");
}

} // namespace nix::windows::sandbox::desktop
