#pragma once
///@file

#include "nix/util/file-descriptor.hh"
#include "nix/util/os-string.hh"

#include <filesystem>
#include <string_view>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

namespace nix::windows::sandbox::process {

struct StdioHandles
{
    HANDLE stdinHandle;
    HANDLE stdoutHandle;
    HANDLE stderrHandle;
};

struct SpawnedProcess
{
    AutoCloseFD process;
    AutoCloseFD thread;
    AutoCloseFD job;
    DWORD processId;
};

SpawnedProcess spawnAsBuilder(
    std::wstring_view commandLine, const std::filesystem::path & workingDirectory, const StdioHandles & stdio);
SpawnedProcess spawnAsBuilder(
    std::wstring_view commandLine,
    const std::filesystem::path & workingDirectory,
    const StdioHandles & stdio,
    const OsStringMap & environment);
DWORD waitForProcess(const SpawnedProcess & process);
bool terminateJob(const SpawnedProcess & process, UINT exitCode);

} // namespace nix::windows::sandbox::process
