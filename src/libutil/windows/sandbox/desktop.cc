#include "desktop.hh"

#include "nix/util/error.hh"
#include "nix/util/finally.hh"
#include "nix/util/os-string.hh"

#include <string>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <aclapi.h>
#include <accctrl.h>
#include <sddl.h>

namespace nix::windows::sandbox::desktop
{

namespace {

constexpr DWORD kWindowStationGrantMask =
    WINSTA_ACCESSCLIPBOARD | WINSTA_ACCESSGLOBALATOMS | WINSTA_CREATEDESKTOP | WINSTA_EXITWINDOWS
    | WINSTA_READATTRIBUTES | WINSTA_READSCREEN | WINSTA_WRITEATTRIBUTES | DELETE | READ_CONTROL | WRITE_DAC
    | WRITE_OWNER;
constexpr DWORD kDesktopGrantMask =
    DESKTOP_CREATEMENU | DESKTOP_CREATEWINDOW | DESKTOP_ENUMERATE | DESKTOP_HOOKCONTROL | DESKTOP_JOURNALPLAYBACK
    | DESKTOP_JOURNALRECORD | DESKTOP_READOBJECTS | DESKTOP_SWITCHDESKTOP | DESKTOP_WRITEOBJECTS | DELETE
    | READ_CONTROL | WRITE_DAC | WRITE_OWNER;
constexpr DWORD kDesktopOpenMask = READ_CONTROL | WRITE_DAC | DESKTOP_READOBJECTS;

struct LocalSid
{
    explicit LocalSid(std::wstring_view sidString)
    {
        std::wstring sidValue(sidString);
        if (!ConvertStringSidToSidW(sidValue.c_str(), &sid))
            throw windows::WinError(
                "windows sandbox desktop: ConvertStringSidToSidW(%1%) failed", os_string_to_string(sidString));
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

[[noreturn]] void throwDesktopError(DWORD errorCode, std::string_view operation)
{
    throw windows::WinError(errorCode, "windows sandbox desktop: %1% failed", operation);
}

void grantWindowObjectAccess(HANDLE object, PSID sid, DWORD accessMask, std::string_view operationLabel)
{
    PACL oldDacl = nullptr;
    PSECURITY_DESCRIPTOR descriptor = nullptr;
    const DWORD getResult = GetSecurityInfo(
        object,
        SE_WINDOW_OBJECT,
        DACL_SECURITY_INFORMATION,
        nullptr,
        nullptr,
        &oldDacl,
        nullptr,
        &descriptor);
    if (getResult != ERROR_SUCCESS)
        throwDesktopError(getResult, operationLabel);

    auto freeDescriptor = Finally([&]() {
        if (descriptor)
            LocalFree(descriptor);
    });

    EXPLICIT_ACCESS_W explicitAccess{};
    explicitAccess.grfAccessPermissions = accessMask;
    explicitAccess.grfAccessMode = GRANT_ACCESS;
    explicitAccess.grfInheritance = NO_INHERITANCE;
    explicitAccess.Trustee.TrusteeForm = TRUSTEE_IS_SID;
    explicitAccess.Trustee.TrusteeType = TRUSTEE_IS_USER;
    explicitAccess.Trustee.ptstrName = static_cast<LPWSTR>(sid);

    LocalAcl newDacl;
    const DWORD setEntriesResult = SetEntriesInAclW(1, &explicitAccess, oldDacl, &newDacl.acl);
    if (setEntriesResult != ERROR_SUCCESS)
        throwDesktopError(setEntriesResult, "SetEntriesInAclW");

    const DWORD setSecurityResult = SetSecurityInfo(
        object, SE_WINDOW_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, newDacl.acl, nullptr);
    if (setSecurityResult != ERROR_SUCCESS)
        throwDesktopError(setSecurityResult, "SetSecurityInfo");
}

}

void grantDefaultDesktopAccess(std::wstring_view sidString)
{
    LocalSid sid(sidString);

    HWINSTA windowStation = GetProcessWindowStation();
    if (!windowStation)
        throw windows::WinError("windows sandbox desktop: GetProcessWindowStation");
    grantWindowObjectAccess(windowStation, sid.get(), kWindowStationGrantMask, "GetSecurityInfo(window-station)");

    HDESK desktopHandle = OpenDesktopW(L"default", 0, FALSE, kDesktopOpenMask);
    if (!desktopHandle)
        throw windows::WinError("windows sandbox desktop: OpenDesktopW(default)");
    auto closeDesktop = Finally([&]() {
        CloseDesktop(desktopHandle);
    });

    grantWindowObjectAccess(desktopHandle, sid.get(), kDesktopGrantMask, "GetSecurityInfo(default desktop)");
}

} // namespace nix::windows::sandbox::desktop
