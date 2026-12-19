#include "acl.hh"

#include "nix/util/error.hh"
#include "nix/util/file-descriptor.hh"
#include "nix/util/os-string.hh"

#include <string>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <aclapi.h>
#include <sddl.h>

namespace nix::windows::sandbox::acl {

namespace {

struct LocalSid
{
    explicit LocalSid(std::wstring_view sidString)
    {
        std::wstring sidValue(sidString);
        if (!ConvertStringSidToSidW(sidValue.c_str(), &sid))
            throw windows::WinError(
                "windows sandbox acl: ConvertStringSidToSidW(%1%) failed", os_string_to_string(sidString));
    }

    ~LocalSid()
    {
        if (sid)
            LocalFree(sid);
    }

    PSID get() const
    {
        return sid;
    }

private:
    PSID sid = nullptr;
};

struct LocalAcl
{
    PACL acl = nullptr;

    ~LocalAcl()
    {
        if (acl)
            LocalFree(acl);
    }
};

std::wstring toWidePath(const std::filesystem::path & path)
{
    return path.wstring();
}

[[noreturn]] void throwWindowsAclError(DWORD errorCode, const std::filesystem::path & path, std::string_view operation)
{
    throw windows::WinError(errorCode, "windows sandbox acl: %1% failed for %2%", operation, path.generic_string());
}

std::vector<std::byte> capturePathDaclDescriptor(const std::filesystem::path & path)
{
    const std::wstring widePath = toWidePath(path);
    DWORD lengthNeeded = 0;
    if (!GetFileSecurityW(widePath.c_str(), DACL_SECURITY_INFORMATION, nullptr, 0, &lengthNeeded)) {
        const DWORD errorCode = GetLastError();
        if (errorCode != ERROR_INSUFFICIENT_BUFFER)
            throwWindowsAclError(errorCode, path, "GetFileSecurityW preflight");
    }
    if (lengthNeeded == 0)
        throw Error("windows sandbox acl: GetFileSecurityW returned empty descriptor for %1%", path.generic_string());

    std::vector<std::byte> securityDescriptor(lengthNeeded);
    if (!GetFileSecurityW(
            widePath.c_str(),
            DACL_SECURITY_INFORMATION,
            reinterpret_cast<PSECURITY_DESCRIPTOR>(securityDescriptor.data()),
            lengthNeeded,
            &lengthNeeded))
        throwWindowsAclError(GetLastError(), path, "GetFileSecurityW");
    securityDescriptor.resize(lengthNeeded);
    return securityDescriptor;
}

PACL getSavedDacl(const SavedAcl & saved)
{
    if (saved.securityDescriptor.empty())
        throw Error(
            "windows sandbox acl: cannot revert ACL for %1% with an empty saved descriptor",
            saved.path.generic_string());

    BOOL present = FALSE;
    BOOL defaulted = FALSE;
    PACL dacl = nullptr;
    if (!GetSecurityDescriptorDacl(
            reinterpret_cast<PSECURITY_DESCRIPTOR>(const_cast<std::byte *>(saved.securityDescriptor.data())),
            &present,
            &dacl,
            &defaulted))
        throw windows::WinError("windows sandbox acl: GetSecurityDescriptorDacl");
    if (!present)
        throw Error("windows sandbox acl: saved ACL for %1% has no DACL", saved.path.generic_string());
    return dacl;
}

void setPathDacl(const SavedAcl & saved, PACL dacl)
{
    if (saved.propagate) {
        std::wstring path = toWidePath(saved.path);
        const DWORD result = SetNamedSecurityInfoW(
            path.data(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, dacl, nullptr);
        if (result != ERROR_SUCCESS)
            throwWindowsAclError(result, saved.path, "SetNamedSecurityInfoW");
        return;
    }

    // SetSecurityInfo does not propagate ACEs when the handle is opened with
    // MAXIMUM_ALLOWED. A non-inheriting ACE alone does not prevent a tree walk.
    AutoCloseFD handle{CreateFileW(
        toWidePath(saved.path).c_str(),
        MAXIMUM_ALLOWED,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS,
        nullptr)};
    if (!handle)
        throwWindowsAclError(GetLastError(), saved.path, "CreateFileW");

    const DWORD result =
        SetSecurityInfo(handle.get(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, dacl, nullptr);
    if (result != ERROR_SUCCESS)
        throwWindowsAclError(result, saved.path, "SetSecurityInfo");
}

SavedAcl mutatePathAcl(
    std::wstring_view sidString,
    const std::filesystem::path & path,
    DWORD accessMask,
    DWORD accessMode,
    DWORD inheritance)
{
    LocalSid sid(sidString);
    SavedAcl saved{
        .path = path,
        .securityDescriptor = capturePathDaclDescriptor(path),
        .propagate = inheritance != NO_INHERITANCE,
    };

    PACL oldDacl = getSavedDacl(saved);
    EXPLICIT_ACCESS_W explicitAccess{};
    explicitAccess.grfAccessPermissions = accessMask;
    explicitAccess.grfAccessMode = static_cast<ACCESS_MODE>(accessMode);
    explicitAccess.grfInheritance = inheritance;
    explicitAccess.Trustee.TrusteeForm = TRUSTEE_IS_SID;
    explicitAccess.Trustee.TrusteeType = TRUSTEE_IS_USER;
    explicitAccess.Trustee.ptstrName = static_cast<LPWSTR>(sid.get());

    LocalAcl newDacl;
    const DWORD setEntriesResult = SetEntriesInAclW(1, &explicitAccess, oldDacl, &newDacl.acl);
    if (setEntriesResult != ERROR_SUCCESS)
        throwWindowsAclError(setEntriesResult, path, "SetEntriesInAclW");

    setPathDacl(saved, newDacl.acl);

    return saved;
}

} // namespace

SavedAcl
grantSidPathAccess(std::wstring_view sidString, const std::filesystem::path & path, DWORD accessMask, bool inherit)
{
    const DWORD inheritance = inherit ? (OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE) : 0;
    return mutatePathAcl(sidString, path, accessMask, GRANT_ACCESS, inheritance);
}

SavedAcl denySidPathWrite(std::wstring_view sidString, const std::filesystem::path & path)
{
    constexpr DWORD denyMask = FILE_GENERIC_WRITE | FILE_WRITE_DATA | FILE_APPEND_DATA | FILE_WRITE_EA
                               | FILE_WRITE_ATTRIBUTES | GENERIC_WRITE | DELETE | FILE_DELETE_CHILD;
    return mutatePathAcl(sidString, path, denyMask, DENY_ACCESS, OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE);
}

void revertAcl(const SavedAcl & saved)
{
    if (saved.path.empty())
        throw Error("windows sandbox acl: cannot revert ACL with an empty path");

    const std::wstring widePath = toWidePath(saved.path);
    const DWORD attributes = GetFileAttributesW(widePath.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) {
        const DWORD errorCode = GetLastError();
        if (errorCode == ERROR_FILE_NOT_FOUND || errorCode == ERROR_PATH_NOT_FOUND)
            throw Error(
                "windows sandbox acl: cannot revert ACL because path no longer exists: %1%",
                saved.path.generic_string());
        throwWindowsAclError(errorCode, saved.path, "GetFileAttributesW");
    }

    setPathDacl(saved, getSavedDacl(saved));
}

} // namespace nix::windows::sandbox::acl
