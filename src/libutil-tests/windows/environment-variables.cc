#include <gtest/gtest.h>

#include "nix/util/environment-variables.hh"
#include "nix/util/error.hh"

#include <set>
#include <vector>

namespace nix {

namespace {

void expectDoubleNulTerminated(const OsString & block)
{
    ASSERT_GE(block.size(), 2U);
    EXPECT_EQ(block[block.size() - 1], L'\0');
    EXPECT_EQ(block[block.size() - 2], L'\0');
}

std::vector<OsString> parseWindowsEnvironmentBlockEntries(const OsString & block)
{
    std::vector<OsString> entries;
    size_t start = 0;

    while (start < block.size()) {
        const auto end = block.find(L'\0', start);
        if (end == OsString::npos || end == start)
            break;

        entries.push_back(block.substr(start, end - start));
        start = end + 1;
    }

    return entries;
}

} // namespace

TEST(WindowsEnvironmentBlock, EmptyEnvironmentUsesDoubleNulTerminator)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only environment block test";
#else
    const OsString block = createWindowsEnvironmentBlock({});

    expectDoubleNulTerminated(block);
    EXPECT_EQ(block.size(), 2U);
#endif
}

TEST(WindowsEnvironmentBlock, NormalEntriesFormattedAndDoubleNulTerminated)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only environment block test";
#else
    const OsStringMap environment{
        {L"NAME", L"value"},
        {L"OTHER", L"123"},
    };

    const OsString block = createWindowsEnvironmentBlock(environment);
    expectDoubleNulTerminated(block);

    const auto entries = parseWindowsEnvironmentBlockEntries(block);
    const std::set<OsString> actual(entries.begin(), entries.end());
    const std::set<OsString> expected{
        L"NAME=value",
        L"OTHER=123",
    };
    EXPECT_EQ(actual, expected);
#endif
}

TEST(WindowsEnvironmentBlock, EmbeddedNulInNameOrValueRejected)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only environment block test";
#else
    OsString nameWithNul = L"BAD";
    nameWithNul.push_back(L'\0');
    nameWithNul += L"NAME";
    EXPECT_THROW(createWindowsEnvironmentBlock({{nameWithNul, L"value"}}), Error);

    OsString valueWithNul = L"val";
    valueWithNul.push_back(L'\0');
    valueWithNul += L"ue";
    EXPECT_THROW(createWindowsEnvironmentBlock({{L"NAME", valueWithNul}}), Error);
#endif
}

TEST(WindowsEnvironmentBlock, NormalNameContainingEqualsRejected)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only environment block test";
#else
    EXPECT_THROW(createWindowsEnvironmentBlock({{L"BAD=NAME", L"value"}}), Error);
#endif
}

TEST(WindowsEnvironmentBlock, SpecialDriveCurrentDirectoryNamesPreserved)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only environment block test";
#else
    const OsString block = createWindowsEnvironmentBlock({
        {L"=C:", L"C:\\builder"},
    });
    expectDoubleNulTerminated(block);

    const auto entries = parseWindowsEnvironmentBlockEntries(block);
    ASSERT_EQ(entries.size(), 1U);
    EXPECT_EQ(entries[0], L"=C:=C:\\builder");
#endif
}

} // namespace nix
