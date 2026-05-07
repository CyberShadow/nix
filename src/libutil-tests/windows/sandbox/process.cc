#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/finally.hh"
#include "nix/util/os-string.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/process.hh"
#include "nix/util/windows-sandbox/setup.hh"

#include <algorithm>
#include <array>
#include <filesystem>
#include <iostream>
#include <string>
#include <string_view>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "test-support.hh"

namespace nix::windows::sandbox {

namespace {

std::string toLowerAscii(std::string value)
{
    std::transform(value.begin(), value.end(), value.begin(), [](unsigned char c) {
        if (c >= 'A' && c <= 'Z')
            return static_cast<char>(c - 'A' + 'a');
        return static_cast<char>(c);
    });
    return value;
}

std::string readAllFromPipe(HANDLE pipe)
{
    std::string output;
    std::array<char, 4096> buffer{};
    while (true) {
        DWORD bytesRead = 0;
        const BOOL readOk = ReadFile(pipe, buffer.data(), static_cast<DWORD>(buffer.size()), &bytesRead, nullptr);
        if (!readOk || bytesRead == 0)
            break;
        output.append(buffer.data(), buffer.data() + bytesRead);
    }
    return output;
}

AutoCloseFD openNulForRead()
{
    AutoCloseFD nul(CreateFileW(
        L"NUL",
        GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        nullptr));
    if (!nul)
        throw nix::windows::WinError("CreateFileW(NUL, read)");
    return nul;
}

AutoCloseFD openNulForWrite()
{
    AutoCloseFD nul(CreateFileW(
        L"NUL",
        GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        nullptr));
    if (!nul)
        throw nix::windows::WinError("CreateFileW(NUL, write)");
    return nul;
}

bool isExpectedPrivilegeSkip(const nix::windows::WinError & e)
{
    if (e.lastError == ERROR_PRIVILEGE_NOT_HELD)
        return true;
    if (e.lastError != ERROR_ACCESS_DENIED)
        return false;

    const std::string what = e.what();
    return what.find("CreateProcessAsUserW") != std::string::npos
           || what.find("CreateProcessWithTokenW") != std::string::npos || what.find("LogonUserW") != std::string::npos;
}

std::filesystem::path builderWorkingDirectory()
{
    return std::filesystem::path("C:\\");
}

} // namespace

TEST(WindowsSandboxProcess, SpawnWaitExit42)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows token/process sandbox APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for setup/firewall/user operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        setup::cleanupSandboxSetup();
        auto cleanup = Finally([]() { setup::cleanupSandboxSetup(); });
        setup::ensureSandboxSetup();

        auto stdinHandle = openNulForRead();
        auto outputHandle = openNulForWrite();
        const process::StdioHandles stdio{
            .stdinHandle = stdinHandle.get(),
            .stdoutHandle = outputHandle.get(),
            .stderrHandle = outputHandle.get(),
        };

        const auto spawned = process::spawnAsBuilder(L"cmd.exe /c exit 42", builderWorkingDirectory(), stdio);
        EXPECT_EQ(process::waitForProcess(spawned), 42U);
    } catch (const nix::windows::WinError & e) {
        if (isExpectedPrivilegeSkip(e))
            GTEST_SKIP() << "insufficient privileges for token/process sandbox path (error " << e.lastError << ")";
        throw;
    }
#endif
}

TEST(WindowsSandboxProcess, SpawnWhoamiCapturesBuilderIdentity)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows token/process sandbox APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for setup/firewall/user operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        setup::cleanupSandboxSetup();
        auto cleanup = Finally([]() { setup::cleanupSandboxSetup(); });
        const auto setupState = setup::ensureSandboxSetup();

        SECURITY_ATTRIBUTES pipeAttributes{};
        pipeAttributes.nLength = sizeof(pipeAttributes);
        pipeAttributes.bInheritHandle = TRUE;

        HANDLE readPipeRaw = nullptr;
        HANDLE writePipeRaw = nullptr;
        if (!CreatePipe(&readPipeRaw, &writePipeRaw, &pipeAttributes, 0))
            throw nix::windows::WinError("CreatePipe(stdout)");
        AutoCloseFD readPipe(readPipeRaw);
        AutoCloseFD writePipe(writePipeRaw);
        if (!SetHandleInformation(readPipe.get(), HANDLE_FLAG_INHERIT, 0))
            throw nix::windows::WinError("SetHandleInformation(stdout read end)");

        auto stdinHandle = openNulForRead();
        auto stderrHandle = openNulForWrite();
        const process::StdioHandles stdio{
            .stdinHandle = stdinHandle.get(),
            .stdoutHandle = writePipe.get(),
            .stderrHandle = stderrHandle.get(),
        };

        const auto spawned = process::spawnAsBuilder(L"cmd.exe /c whoami", builderWorkingDirectory(), stdio);
        writePipe.close();
        const std::string whoamiOutput = readAllFromPipe(readPipe.get());
        std::cerr << "captured whoami output: " << whoamiOutput << std::endl;
        EXPECT_EQ(process::waitForProcess(spawned), 0U);

        const auto outputLower = toLowerAscii(whoamiOutput);
        const auto builderNameLower = toLowerAscii(os_string_to_string(setupState.identity.accountName));
        const bool hasNixBuilder = outputLower.find("nix-builder") != std::string::npos;
        const bool hasResolvedIdentity = outputLower.find(builderNameLower) != std::string::npos;
        EXPECT_TRUE(hasNixBuilder || hasResolvedIdentity) << whoamiOutput;
    } catch (const nix::windows::WinError & e) {
        if (isExpectedPrivilegeSkip(e))
            GTEST_SKIP() << "insufficient privileges for token/process sandbox path (error " << e.lastError << ")";
        throw;
    }
#endif
}

TEST(WindowsSandboxProcess, SpawnWithCustomEnvironmentCapturesInjectedValue)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows token/process sandbox APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for setup/firewall/user operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        setup::cleanupSandboxSetup();
        auto cleanup = Finally([]() { setup::cleanupSandboxSetup(); });
        setup::ensureSandboxSetup();

        SECURITY_ATTRIBUTES pipeAttributes{};
        pipeAttributes.nLength = sizeof(pipeAttributes);
        pipeAttributes.bInheritHandle = TRUE;

        HANDLE readPipeRaw = nullptr;
        HANDLE writePipeRaw = nullptr;
        if (!CreatePipe(&readPipeRaw, &writePipeRaw, &pipeAttributes, 0))
            throw nix::windows::WinError("CreatePipe(stdout)");
        AutoCloseFD readPipe(readPipeRaw);
        AutoCloseFD writePipe(writePipeRaw);
        if (!SetHandleInformation(readPipe.get(), HANDLE_FLAG_INHERIT, 0))
            throw nix::windows::WinError("SetHandleInformation(stdout read end)");

        auto stdinHandle = openNulForRead();
        auto stderrHandle = openNulForWrite();
        const process::StdioHandles stdio{
            .stdinHandle = stdinHandle.get(),
            .stdoutHandle = writePipe.get(),
            .stderrHandle = stderrHandle.get(),
        };

        const std::string expectedValue = "unit4-env-injected-value";
        const OsStringMap environment{
            {L"NIX_UNIT4_TEST_ENV", string_to_os_string(expectedValue)},
        };

        const auto spawned = process::spawnAsBuilder(
            L"cmd.exe /d /q /c echo %NIX_UNIT4_TEST_ENV%", builderWorkingDirectory(), stdio, environment);
        writePipe.close();
        const std::string output = readAllFromPipe(readPipe.get());
        EXPECT_EQ(process::waitForProcess(spawned), 0U);
        EXPECT_NE(output.find(expectedValue), std::string::npos) << output;
    } catch (const nix::windows::WinError & e) {
        if (isExpectedPrivilegeSkip(e))
            GTEST_SKIP() << "insufficient privileges for token/process sandbox path (error " << e.lastError << ")";
        throw;
    }
#endif
}

TEST(WindowsSandboxProcess, ClosingJobHandleTerminatesProcess)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows token/process sandbox APIs";
    if (!test_support::isElevated())
        GTEST_SKIP() << "requires elevated administrator privileges for setup/firewall/user operations";

    test_support::ScopedUsersTestMutex usersLock;

    try {
        setup::cleanupSandboxSetup();
        auto cleanup = Finally([]() { setup::cleanupSandboxSetup(); });
        setup::ensureSandboxSetup();

        auto stdinHandle = openNulForRead();
        auto outputHandle = openNulForWrite();
        const process::StdioHandles stdio{
            .stdinHandle = stdinHandle.get(),
            .stdoutHandle = outputHandle.get(),
            .stderrHandle = outputHandle.get(),
        };

        auto spawned =
            process::spawnAsBuilder(L"cmd.exe /c ping -n 30 127.0.0.1 > NUL", builderWorkingDirectory(), stdio);
        spawned.job.close();

        const DWORD waitResult = WaitForSingleObject(spawned.process.get(), 10'000);
        EXPECT_EQ(waitResult, WAIT_OBJECT_0) << "process did not terminate after job handle close";
    } catch (const nix::windows::WinError & e) {
        if (isExpectedPrivilegeSkip(e))
            GTEST_SKIP() << "insufficient privileges for token/process sandbox path (error " << e.lastError << ")";
        throw;
    }
#endif
}

} // namespace nix::windows::sandbox
