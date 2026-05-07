#include "firewall.hh"

#include "nix/util/error.hh"
#include "nix/util/fmt.hh"
#include "nix/util/os-string.hh"

#include <memory>
#include <optional>
#include <string>
#include <string_view>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <combaseapi.h>
#include <netfw.h>
#include <oleauto.h>

namespace nix::windows::sandbox::firewall {

namespace {

constexpr std::wstring_view kRuleName = L"nix_builder_block_outbound";
constexpr std::wstring_view kRuleDescription = L"Nix builder sandbox outbound network block";
constexpr long kAnyIpProtocol = 256;

std::string formatHresult(HRESULT hr)
{
    return nix::fmt("0x%08X", static_cast<unsigned int>(hr));
}

[[noreturn]] void throwComError(HRESULT hr, std::string_view operation)
{
    if (HRESULT_FACILITY(hr) == FACILITY_WIN32) {
        const DWORD errorCode = static_cast<DWORD>(HRESULT_CODE(hr));
        throw windows::WinError(
            errorCode, "windows sandbox firewall: %1% failed (HRESULT %2%)", operation, formatHresult(hr));
    }
    throw Error("windows sandbox firewall: %1% failed with HRESULT %2%", operation, formatHresult(hr));
}

bool isMissingRuleError(HRESULT hr)
{
    return hr == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
}

class ScopedComInit
{
public:
    ScopedComInit()
    {
        const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        if (FAILED(hr))
            throwComError(hr, "CoInitializeEx");
        initialized = true;
    }

    ~ScopedComInit()
    {
        if (initialized)
            CoUninitialize();
    }

private:
    bool initialized = false;
};

template<typename T>
class ComPtr
{
public:
    ~ComPtr()
    {
        reset();
    }

    ComPtr(const ComPtr &) = delete;
    ComPtr & operator=(const ComPtr &) = delete;

    ComPtr() = default;

    ComPtr(ComPtr && other) noexcept
        : ptr(other.ptr)
    {
        other.ptr = nullptr;
    }

    ComPtr & operator=(ComPtr && other) noexcept
    {
        if (this == &other)
            return *this;
        reset();
        ptr = other.ptr;
        other.ptr = nullptr;
        return *this;
    }

    T ** put()
    {
        reset();
        return &ptr;
    }

    T * get() const
    {
        return ptr;
    }

    T * operator->() const
    {
        return ptr;
    }

    explicit operator bool() const
    {
        return ptr != nullptr;
    }

private:
    void reset()
    {
        if (!ptr)
            return;
        ptr->Release();
        ptr = nullptr;
    }

    T * ptr = nullptr;
};

class ScopedBstr
{
public:
    explicit ScopedBstr(std::wstring_view value)
    {
        bstr = SysAllocStringLen(value.data(), static_cast<UINT>(value.size()));
        if (!bstr && !value.empty())
            throw Error("windows sandbox firewall: SysAllocStringLen failed");
    }

    ~ScopedBstr()
    {
        if (bstr)
            SysFreeString(bstr);
    }

    BSTR get() const
    {
        return bstr;
    }

private:
    BSTR bstr = nullptr;
};

struct SysFreeStringDeleter
{
    void operator()(wchar_t * value) const
    {
        if (value)
            SysFreeString(value);
    }
};

using OwnedBstr = std::unique_ptr<wchar_t, SysFreeStringDeleter>;

ComPtr<INetFwRules> getFirewallRules()
{
    ComPtr<INetFwPolicy2> policy;
    HRESULT hr = CoCreateInstance(
        __uuidof(NetFwPolicy2),
        nullptr,
        CLSCTX_INPROC_SERVER,
        __uuidof(INetFwPolicy2),
        reinterpret_cast<void **>(policy.put()));
    if (FAILED(hr))
        throwComError(hr, "CoCreateInstance(NetFwPolicy2)");

    ComPtr<INetFwRules> rules;
    hr = policy->get_Rules(rules.put());
    if (FAILED(hr))
        throwComError(hr, "INetFwPolicy2::get_Rules");
    return rules;
}

std::wstring localUserAuthorizedListForSid(std::wstring_view sidString)
{
    std::wstring localUserList = L"O:LSD:(A;;CC;;;";
    localUserList += sidString;
    localUserList += L")";
    return localUserList;
}

ComPtr<INetFwRule3> toRule3(INetFwRule * rule)
{
    ComPtr<INetFwRule3> rule3;
    const HRESULT hr = rule->QueryInterface(__uuidof(INetFwRule3), reinterpret_cast<void **>(rule3.put()));
    if (FAILED(hr))
        throwComError(hr, "INetFwRule::QueryInterface(INetFwRule3)");
    return rule3;
}

void configureRule(INetFwRule3 * rule, std::wstring_view sidString)
{
    const std::wstring localUserList = localUserAuthorizedListForSid(sidString);

    ScopedBstr name(kRuleName);
    ScopedBstr description(kRuleDescription);
    ScopedBstr localUsers(localUserList);

    HRESULT hr = rule->put_Name(name.get());
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_Name");
    hr = rule->put_Description(description.get());
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_Description");
    hr = rule->put_Direction(NET_FW_RULE_DIR_OUT);
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_Direction");
    hr = rule->put_Action(NET_FW_ACTION_BLOCK);
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_Action");
    hr = rule->put_Enabled(VARIANT_TRUE);
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_Enabled");
    hr = rule->put_Profiles(NET_FW_PROFILE2_ALL);
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_Profiles");
    hr = rule->put_Protocol(kAnyIpProtocol);
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_Protocol");
    hr = rule->put_LocalUserAuthorizedList(localUsers.get());
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::put_LocalUserAuthorizedList");

    BSTR readbackRaw = nullptr;
    hr = rule->get_LocalUserAuthorizedList(&readbackRaw);
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::get_LocalUserAuthorizedList");
    OwnedBstr readback(readbackRaw);

    const UINT readbackLength = readback.get() ? SysStringLen(readback.get()) : 0;
    const std::wstring_view readbackValue(readback.get() ? readback.get() : L"", readbackLength);
    if (readbackValue.find(sidString) == std::wstring_view::npos) {
        throw Error(
            "windows sandbox firewall: LocalUserAuthorizedList read-back does not contain SID %1% (value %2%)",
            os_string_to_string(sidString),
            os_string_to_string(readbackValue));
    }
}

std::optional<ComPtr<INetFwRule>> findRule(INetFwRules * rules)
{
    ScopedBstr ruleName(kRuleName);
    ComPtr<INetFwRule> rule;
    const HRESULT hr = rules->Item(ruleName.get(), rule.put());
    if (SUCCEEDED(hr))
        return std::move(rule);
    if (isMissingRuleError(hr))
        return std::nullopt;
    throwComError(hr, "INetFwRules::Item");
}

} // namespace

void installNixBuilderFirewallRule(std::wstring_view sidString)
{
    ScopedComInit comInit;
    auto rules = getFirewallRules();

    ScopedBstr ruleName(kRuleName);
    HRESULT hr = rules->Remove(ruleName.get());
    if (FAILED(hr) && !isMissingRuleError(hr))
        throwComError(hr, "INetFwRules::Remove");

    ComPtr<INetFwRule> newRule;
    hr = CoCreateInstance(
        __uuidof(NetFwRule),
        nullptr,
        CLSCTX_INPROC_SERVER,
        __uuidof(INetFwRule),
        reinterpret_cast<void **>(newRule.put()));
    if (FAILED(hr))
        throwComError(hr, "CoCreateInstance(NetFwRule)");

    auto rule3 = toRule3(newRule.get());
    configureRule(rule3.get(), sidString);

    hr = rules->Add(newRule.get());
    if (FAILED(hr))
        throwComError(hr, "INetFwRules::Add");
}

bool verifyNixBuilderFirewallRule(std::wstring_view sidString)
{
    ScopedComInit comInit;
    auto rules = getFirewallRules();

    auto rule = findRule(rules.get());
    if (!rule)
        return false;

    auto rule3 = toRule3(rule->get());
    BSTR readbackRaw = nullptr;
    const HRESULT hr = rule3->get_LocalUserAuthorizedList(&readbackRaw);
    if (FAILED(hr))
        throwComError(hr, "INetFwRule3::get_LocalUserAuthorizedList");
    OwnedBstr readback(readbackRaw);
    const UINT readbackLength = readback.get() ? SysStringLen(readback.get()) : 0;
    const std::wstring_view readbackValue(readback.get() ? readback.get() : L"", readbackLength);
    return readbackValue.find(sidString) != std::wstring_view::npos;
}

void removeNixBuilderFirewallRule()
{
    ScopedComInit comInit;
    auto rules = getFirewallRules();

    ScopedBstr ruleName(kRuleName);
    const HRESULT hr = rules->Remove(ruleName.get());
    if (SUCCEEDED(hr) || isMissingRuleError(hr))
        return;
    throwComError(hr, "INetFwRules::Remove");
}

} // namespace nix::windows::sandbox::firewall
