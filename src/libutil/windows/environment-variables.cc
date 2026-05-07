#include "nix/util/environment-variables.hh"

#include "nix/util/error.hh"

#include <processenv.h>

namespace nix {

std::optional<OsString> getEnvOs(const OsString & key)
{
    // Determine the required buffer size for the environment variable value
    DWORD bufferSize = GetEnvironmentVariableW(key.c_str(), nullptr, 0);
    if (bufferSize == 0) {
        return std::nullopt;
    }

    /* Allocate a buffer to hold the environment variable value.
       WARNING: Do not even think about using uniform initialization here,
       we DONT want to call the initializer list ctor accidentally. */
    std::wstring value(bufferSize, L'\0');

    // Retrieve the environment variable value
    DWORD resultSize = GetEnvironmentVariableW(key.c_str(), &value[0], bufferSize);
    if (resultSize == 0) {
        return std::nullopt;
    }

    // Resize the string to remove the extra null characters
    value.resize(resultSize);

    return value;
}

OsStringMap getEnvOs()
{
    OsStringMap env;

    auto freeStrings = [](wchar_t * strings) { FreeEnvironmentStringsW(strings); };
    auto envStrings = std::unique_ptr<wchar_t, decltype(freeStrings)>(GetEnvironmentStringsW(), freeStrings);
    auto s = envStrings.get();

    while (true) {
        auto eq = wcschr(s, L'=');
        // Object ends with an empty string, which naturally won't have an =
        if (eq == nullptr)
            break;

        auto value_len = wcslen(eq + 1);

        env[OsString(s, eq - s)] = OsString(eq + 1, value_len);

        // 1 to skip L'=', then value, then 1 to skip L'\0'
        s = eq + 1 + value_len + 1;
    }

    return env;
}

StringMap getEnv()
{
    StringMap env;
    for (auto & [name, value] : getEnvOs()) {
        env.emplace(os_string_to_string(name), os_string_to_string(value));
    }
    return env;
}

int unsetenv(const char * name)
{
    return -SetEnvironmentVariableA(name, nullptr);
}

int unsetEnvOs(const OsChar * name)
{
    return -SetEnvironmentVariableW(name, nullptr);
}

int setEnv(const char * name, const char * value)
{
    return -SetEnvironmentVariableA(name, value);
}

int setEnvOs(const OsString & name, const OsString & value)
{
    return -SetEnvironmentVariableW(name.c_str(), value.c_str());
}

OsString createWindowsEnvironmentBlock(const OsStringMap & env)
{
    OsString block;

    for (const auto & [name, value] : env) {
        if (name.find(L'\0') != OsString::npos)
            throw Error("windows environment block: variable name contains embedded NUL");
        if (value.find(L'\0') != OsString::npos)
            throw Error("windows environment block: variable value contains embedded NUL");
        if (!name.starts_with(L'=') && name.find(L'=') != OsString::npos)
            throw Error("windows environment block: variable name contains '='");

        block += name;
        block += L'=';
        block += value;
        block.push_back(L'\0');
    }

    if (block.empty())
        block.push_back(L'\0');

    // The block must always end with a second NUL terminator.
    block.push_back(L'\0');

    return block;
}

} // namespace nix
