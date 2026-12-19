#pragma once
///@file

#include <cstddef>
#include <filesystem>
#include <string_view>
#include <vector>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

namespace nix::windows::sandbox::acl {

struct SavedAcl
{
    std::filesystem::path path;
    std::vector<std::byte> securityDescriptor;
    bool propagate;
};

SavedAcl
grantSidPathAccess(std::wstring_view sidString, const std::filesystem::path & path, DWORD accessMask, bool inherit);
SavedAcl denySidPathWrite(std::wstring_view sidString, const std::filesystem::path & path);
void revertAcl(const SavedAcl & saved);

} // namespace nix::windows::sandbox::acl
