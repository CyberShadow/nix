#include "acl.hh"

#include "nix/util/error.hh"

namespace nix::windows::sandbox::acl {

SavedAcl
grantSidPathAccess(std::wstring_view sidString, const std::filesystem::path & path, DWORD accessMask, bool inherit)
{
    (void) sidString;
    (void) path;
    (void) accessMask;
    (void) inherit;
    throw UnimplementedError("windows sandbox acl: grantSidPathAccess is not implemented");
}

SavedAcl denySidPathWrite(std::wstring_view sidString, const std::filesystem::path & path)
{
    (void) sidString;
    (void) path;
    throw UnimplementedError("windows sandbox acl: denySidPathWrite is not implemented");
}

void revertAcl(const SavedAcl & saved)
{
    (void) saved;
    throw UnimplementedError("windows sandbox acl: revertAcl is not implemented");
}

} // namespace nix::windows::sandbox::acl
