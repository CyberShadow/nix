#include "users.hh"

#include "nix/util/error.hh"
#include "nix/util/finally.hh"
#include "nix/util/os-string.hh"

#include <array>
#include <limits>
#include <optional>
#include <string_view>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <bcrypt.h>
#include <dpapi.h>
#include <lm.h>
#include <ntsecapi.h>
#include <sddl.h>

namespace nix::windows::sandbox::users {

namespace {

constexpr std::wstring_view kBuilderAccountName = L"nix-builder";
constexpr std::wstring_view kPasswordRegistryPath = L"SOFTWARE\\Nix";
constexpr std::wstring_view kPasswordRegistryValue = L"BuilderPassword";
constexpr std::wstring_view kBatchLogonRight = L"SeBatchLogonRight";
constexpr DWORD kDpapiFlags = CRYPTPROTECT_UI_FORBIDDEN | CRYPTPROTECT_LOCAL_MACHINE;
constexpr std::string_view kPasswordAlphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!@#$%^&*()-_=+";
constexpr std::size_t kPasswordLength = 24;

DWORD toDword(std::size_t value, std::string_view what)
{
    if (value > static_cast<std::size_t>(std::numeric_limits<DWORD>::max()))
        throw Error("windows sandbox users: %1% is too large", what);
    return static_cast<DWORD>(value);
}

void throwLsaStatus(NTSTATUS status, std::string_view operation)
{
    throw windows::WinError(LsaNtStatusToWinError(status), "windows sandbox users: %1% failed", operation);
}

std::string generatePassword()
{
    std::array<UCHAR, kPasswordLength> randomBytes{};
    NTSTATUS status = BCryptGenRandom(
        nullptr,
        randomBytes.data(),
        toDword(randomBytes.size(), "random password buffer"),
        BCRYPT_USE_SYSTEM_PREFERRED_RNG);
    if (!BCRYPT_SUCCESS(status))
        throw Error(
            "windows sandbox users: BCryptGenRandom failed with status %1%", static_cast<unsigned long>(status));

    std::string password;
    password.reserve(kPasswordLength);
    for (UCHAR byte : randomBytes)
        password.push_back(kPasswordAlphabet[byte % kPasswordAlphabet.size()]);
    return password;
}

std::vector<std::byte> dpapiProtect(std::string_view password)
{
    DATA_BLOB input{
        .cbData = toDword(password.size(), "password size"),
        .pbData = reinterpret_cast<BYTE *>(const_cast<char *>(password.data())),
    };
    DATA_BLOB output{};
    if (!CryptProtectData(&input, nullptr, nullptr, nullptr, nullptr, kDpapiFlags, &output))
        throw windows::WinError("windows sandbox users: CryptProtectData");

    Finally freeOutput([&]() {
        if (output.pbData)
            LocalFree(output.pbData);
    });

    auto begin = reinterpret_cast<std::byte *>(output.pbData);
    return {begin, begin + output.cbData};
}

std::vector<std::byte> dpapiUnprotect(const std::vector<std::byte> & blob)
{
    DATA_BLOB input{
        .cbData = toDword(blob.size(), "DPAPI blob size"),
        .pbData = reinterpret_cast<BYTE *>(const_cast<std::byte *>(blob.data())),
    };
    DATA_BLOB output{};
    if (!CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr, kDpapiFlags, &output))
        throw windows::WinError("windows sandbox users: CryptUnprotectData");

    Finally freeOutput([&]() {
        if (output.pbData)
            LocalFree(output.pbData);
    });

    auto begin = reinterpret_cast<std::byte *>(output.pbData);
    return {begin, begin + output.cbData};
}

std::optional<std::vector<std::byte>> loadProtectedPasswordBlobIfPresent()
{
    HKEY key = nullptr;
    const auto openStatus = RegOpenKeyExW(HKEY_LOCAL_MACHINE, kPasswordRegistryPath.data(), 0, KEY_QUERY_VALUE, &key);
    if (openStatus == ERROR_FILE_NOT_FOUND || openStatus == ERROR_PATH_NOT_FOUND)
        return std::nullopt;
    if (openStatus != ERROR_SUCCESS)
        throw windows::WinError(static_cast<DWORD>(openStatus), "windows sandbox users: opening password registry key");

    Finally closeKey([&]() {
        if (key)
            RegCloseKey(key);
    });

    DWORD valueType = 0;
    DWORD valueSize = 0;
    auto queryStatus = RegQueryValueExW(key, kPasswordRegistryValue.data(), nullptr, &valueType, nullptr, &valueSize);
    if (queryStatus == ERROR_FILE_NOT_FOUND || queryStatus == ERROR_PATH_NOT_FOUND)
        return std::nullopt;
    if (queryStatus != ERROR_SUCCESS)
        throw windows::WinError(
            static_cast<DWORD>(queryStatus), "windows sandbox users: querying password registry value");
    if (valueType != REG_BINARY || valueSize == 0)
        throw Error("windows sandbox users: registry value HKLM\\SOFTWARE\\Nix\\BuilderPassword is malformed");

    std::vector<std::byte> value(valueSize);
    queryStatus = RegQueryValueExW(
        key, kPasswordRegistryValue.data(), nullptr, &valueType, reinterpret_cast<BYTE *>(value.data()), &valueSize);
    if (queryStatus != ERROR_SUCCESS)
        throw windows::WinError(
            static_cast<DWORD>(queryStatus), "windows sandbox users: reading password registry value");
    if (valueType != REG_BINARY || valueSize == 0)
        throw Error("windows sandbox users: registry value HKLM\\SOFTWARE\\Nix\\BuilderPassword is malformed");

    value.resize(valueSize);
    return value;
}

void storeProtectedPasswordBlob(const std::vector<std::byte> & blob)
{
    HKEY key = nullptr;
    const auto createStatus = RegCreateKeyExW(
        HKEY_LOCAL_MACHINE,
        kPasswordRegistryPath.data(),
        0,
        nullptr,
        REG_OPTION_NON_VOLATILE,
        KEY_SET_VALUE,
        nullptr,
        &key,
        nullptr);
    if (createStatus != ERROR_SUCCESS)
        throw windows::WinError(
            static_cast<DWORD>(createStatus), "windows sandbox users: creating/opening password registry key");

    Finally closeKey([&]() {
        if (key)
            RegCloseKey(key);
    });

    const auto setStatus = RegSetValueExW(
        key,
        kPasswordRegistryValue.data(),
        0,
        REG_BINARY,
        reinterpret_cast<const BYTE *>(blob.data()),
        toDword(blob.size(), "DPAPI blob size"));
    if (setStatus != ERROR_SUCCESS)
        throw windows::WinError(
            static_cast<DWORD>(setStatus), "windows sandbox users: writing password registry value");
}

void deleteStoredPasswordSecret()
{
    HKEY key = nullptr;
    const auto openStatus =
        RegOpenKeyExW(HKEY_LOCAL_MACHINE, kPasswordRegistryPath.data(), 0, KEY_SET_VALUE | KEY_QUERY_VALUE, &key);
    if (openStatus == ERROR_FILE_NOT_FOUND || openStatus == ERROR_PATH_NOT_FOUND)
        return;
    if (openStatus != ERROR_SUCCESS)
        throw windows::WinError(
            static_cast<DWORD>(openStatus), "windows sandbox users: opening password registry key for delete");

    const auto closeAndNull = [&](HKEY & h) {
        if (h) {
            RegCloseKey(h);
            h = nullptr;
        }
    };
    Finally closeKey([&]() { closeAndNull(key); });

    const auto deleteValueStatus = RegDeleteValueW(key, kPasswordRegistryValue.data());
    if (deleteValueStatus != ERROR_SUCCESS && deleteValueStatus != ERROR_FILE_NOT_FOUND
        && deleteValueStatus != ERROR_PATH_NOT_FOUND)
        throw windows::WinError(
            static_cast<DWORD>(deleteValueStatus), "windows sandbox users: deleting password registry value");

    DWORD subKeys = 0;
    DWORD values = 0;
    const auto infoStatus = RegQueryInfoKeyW(
        key, nullptr, nullptr, nullptr, &subKeys, nullptr, nullptr, &values, nullptr, nullptr, nullptr, nullptr);
    if (infoStatus != ERROR_SUCCESS)
        throw windows::WinError(
            static_cast<DWORD>(infoStatus), "windows sandbox users: querying password registry key");

    if (subKeys == 0 && values == 0) {
        closeAndNull(key);
        const auto deleteKeyStatus = RegDeleteKeyW(HKEY_LOCAL_MACHINE, kPasswordRegistryPath.data());
        if (deleteKeyStatus != ERROR_SUCCESS && deleteKeyStatus != ERROR_FILE_NOT_FOUND
            && deleteKeyStatus != ERROR_PATH_NOT_FOUND)
            throw windows::WinError(
                static_cast<DWORD>(deleteKeyStatus), "windows sandbox users: deleting password registry key");
    }
}

std::wstring decodePassword(const std::vector<std::byte> & unprotected)
{
    if (unprotected.empty())
        throw Error("windows sandbox users: decrypted password is empty");

    const auto * raw = reinterpret_cast<const char *>(unprotected.data());
    std::string password(raw, raw + unprotected.size());
    if (password.find('\0') != std::string::npos)
        throw Error("windows sandbox users: decrypted password is malformed (embedded NUL)");
    for (unsigned char c : password) {
        if (c < 0x20 || c > 0x7E)
            throw Error("windows sandbox users: decrypted password is malformed (non-ASCII)");
    }

    return string_to_os_string(password);
}

std::wstring ensureBuilderPassword()
{
    if (const auto stored = loadProtectedPasswordBlobIfPresent())
        return decodePassword(dpapiUnprotect(*stored));

    const auto generated = generatePassword();
    storeProtectedPasswordBlob(dpapiProtect(generated));
    return string_to_os_string(generated);
}

void ensureLocalBuilderUser(const std::wstring & password)
{
    USER_INFO_1 userInfo{};
    userInfo.usri1_name = const_cast<LPWSTR>(kBuilderAccountName.data());
    userInfo.usri1_password = const_cast<LPWSTR>(password.data());
    userInfo.usri1_password_age = 0;
    userInfo.usri1_priv = USER_PRIV_USER;
    userInfo.usri1_home_dir = nullptr;
    userInfo.usri1_comment = nullptr;
    userInfo.usri1_flags = UF_SCRIPT | UF_DONT_EXPIRE_PASSWD | UF_NORMAL_ACCOUNT;
    userInfo.usri1_script_path = nullptr;

    DWORD parameterError = 0;
    NET_API_STATUS status = NetUserAdd(nullptr, 1, reinterpret_cast<LPBYTE>(&userInfo), &parameterError);
    if (status == NERR_Success)
        return;

    if (status != NERR_UserExists)
        throw windows::WinError(status, "windows sandbox users: NetUserAdd failed (parameter %1%)", parameterError);

    USER_INFO_1003 passwordInfo{};
    passwordInfo.usri1003_password = const_cast<LPWSTR>(password.data());
    status = NetUserSetInfo(
        nullptr, kBuilderAccountName.data(), 1003, reinterpret_cast<LPBYTE>(&passwordInfo), &parameterError);
    if (status != NERR_Success)
        throw windows::WinError(
            status, "windows sandbox users: NetUserSetInfo(1003) failed (parameter %1%)", parameterError);
}

std::vector<std::byte> lookupBuilderSid(std::wstring_view accountName)
{
    DWORD sidSize = 0;
    DWORD domainSize = 0;
    SID_NAME_USE use{};
    if (!LookupAccountNameW(nullptr, accountName.data(), nullptr, &sidSize, nullptr, &domainSize, &use)) {
        const auto error = GetLastError();
        if (error != ERROR_INSUFFICIENT_BUFFER)
            throw windows::WinError(error, "windows sandbox users: LookupAccountNameW preflight failed");
    }

    std::vector<std::byte> sidBytes(sidSize);
    std::vector<wchar_t> domain(domainSize);
    if (!LookupAccountNameW(nullptr, accountName.data(), sidBytes.data(), &sidSize, domain.data(), &domainSize, &use))
        throw windows::WinError("windows sandbox users: LookupAccountNameW failed");

    sidBytes.resize(sidSize);
    if (sidBytes.empty())
        throw Error("windows sandbox users: LookupAccountNameW returned empty SID");

    return sidBytes;
}

std::wstring sidToString(const std::vector<std::byte> & sid)
{
    LPWSTR sidStringRaw = nullptr;
    if (!ConvertSidToStringSidW(reinterpret_cast<PSID>(const_cast<std::byte *>(sid.data())), &sidStringRaw))
        throw windows::WinError("windows sandbox users: ConvertSidToStringSidW");

    Finally freeSidString([&]() {
        if (sidStringRaw)
            LocalFree(sidStringRaw);
    });

    return sidStringRaw;
}

void grantBatchLogonRight(const std::vector<std::byte> & sid)
{
    LSA_OBJECT_ATTRIBUTES attributes{};
    attributes.Length = sizeof(attributes);

    LSA_HANDLE policy = nullptr;
    NTSTATUS status = LsaOpenPolicy(nullptr, &attributes, POLICY_CREATE_ACCOUNT | POLICY_LOOKUP_NAMES, &policy);
    if (status != 0)
        throwLsaStatus(status, "LsaOpenPolicy");

    Finally closePolicy([&]() {
        if (policy)
            LsaClose(policy);
    });

    LSA_UNICODE_STRING right{};
    right.Buffer = const_cast<PWSTR>(kBatchLogonRight.data());
    right.Length = static_cast<USHORT>(kBatchLogonRight.size() * sizeof(wchar_t));
    right.MaximumLength = right.Length;

    status = LsaAddAccountRights(policy, reinterpret_cast<PSID>(const_cast<std::byte *>(sid.data())), &right, 1);
    if (status != 0)
        throwLsaStatus(status, "LsaAddAccountRights");
}

BuilderIdentity makeIdentity(std::wstring_view accountName, std::vector<std::byte> sid)
{
    BuilderIdentity identity;
    identity.accountName = accountName;
    identity.sidString = sidToString(sid);
    identity.sid = std::move(sid);
    return identity;
}

} // namespace

BuilderIdentity ensureBuilderUser()
{
    const auto password = ensureBuilderPassword();
    ensureLocalBuilderUser(password);
    auto sid = lookupBuilderSid(kBuilderAccountName);
    grantBatchLogonRight(sid);
    return makeIdentity(kBuilderAccountName, std::move(sid));
}

BuilderIdentity resolveBuilderUser()
{
    return makeIdentity(kBuilderAccountName, lookupBuilderSid(kBuilderAccountName));
}

void removeBuilderUser()
{
    const auto status = NetUserDel(nullptr, kBuilderAccountName.data());
    if (status != NERR_Success && status != NERR_UserNotFound)
        throw windows::WinError(status, "windows sandbox users: NetUserDel failed");

    deleteStoredPasswordSecret();
}

std::wstring recoverBuilderPassword()
{
    const auto protectedBlob = loadProtectedPasswordBlobIfPresent();
    if (!protectedBlob)
        throw Error("windows sandbox users: builder password secret HKLM\\SOFTWARE\\Nix\\BuilderPassword is missing");
    return decodePassword(dpapiUnprotect(*protectedBlob));
}

} // namespace nix::windows::sandbox::users
