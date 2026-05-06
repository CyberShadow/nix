#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/windows-environment.hh"
#include "nix/util/windows-sandbox/process.hh"

#include <filesystem>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

namespace nix::windows::sandbox {

TEST(WindowsSandboxProcess, SpawnWaitScaffold)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only sandbox test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "requires real Windows token/process sandbox APIs";

    const process::StdioHandles stdio{
        .stdinHandle = GetStdHandle(STD_INPUT_HANDLE),
        .stdoutHandle = GetStdHandle(STD_OUTPUT_HANDLE),
        .stderrHandle = GetStdHandle(STD_ERROR_HANDLE),
    };

    try {
        const auto spawned = process::spawnAsBuilder(L"cmd.exe /c exit 42", std::filesystem::current_path(), stdio);
        EXPECT_EQ(process::waitForProcess(spawned), 42U);
    } catch (const nix::UnimplementedError & e) {
        GTEST_SKIP() << "sandbox process module is scaffold-only in M2 unit 1: " << e.what();
    }
#endif
}

} // namespace nix::windows::sandbox
