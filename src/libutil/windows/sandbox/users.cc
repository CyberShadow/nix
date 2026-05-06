#include "users.hh"

#include "nix/util/error.hh"

namespace nix::windows::sandbox::users {

BuilderIdentity ensureBuilderUser()
{
    throw UnimplementedError("windows sandbox users: ensureBuilderUser is not implemented");
}

BuilderIdentity resolveBuilderUser()
{
    throw UnimplementedError("windows sandbox users: resolveBuilderUser is not implemented");
}

void removeBuilderUser()
{
    throw UnimplementedError("windows sandbox users: removeBuilderUser is not implemented");
}

std::wstring recoverBuilderPassword()
{
    throw UnimplementedError("windows sandbox users: recoverBuilderPassword is not implemented");
}

} // namespace nix::windows::sandbox::users
