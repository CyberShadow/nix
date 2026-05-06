#pragma once
///@file

#include <cstddef>
#include <string>
#include <vector>

namespace nix::windows::sandbox::users {

struct BuilderIdentity
{
    std::wstring accountName;
    std::wstring sidString;
    std::vector<std::byte> sid;
};

BuilderIdentity ensureBuilderUser();
BuilderIdentity resolveBuilderUser();
void removeBuilderUser();
std::wstring recoverBuilderPassword();

} // namespace nix::windows::sandbox::users
