#include "process.hh"

#include "nix/util/error.hh"

namespace nix::windows::sandbox::process {

SpawnedProcess spawnAsBuilder(
    std::wstring_view commandLine, const std::filesystem::path & workingDirectory, const StdioHandles & stdio)
{
    (void) commandLine;
    (void) workingDirectory;
    (void) stdio;
    throw UnimplementedError("windows sandbox process: spawnAsBuilder is not implemented");
}

DWORD waitForProcess(const SpawnedProcess & process)
{
    (void) process;
    throw UnimplementedError("windows sandbox process: waitForProcess is not implemented");
}

bool terminateJob(const SpawnedProcess & process, UINT exitCode)
{
    (void) process;
    (void) exitCode;
    throw UnimplementedError("windows sandbox process: terminateJob is not implemented");
}

} // namespace nix::windows::sandbox::process
