#pragma once
///@file

#include "nix/store/build/derivation-builder.hh"

#ifndef _WIN32
#  include <sys/types.h>
#endif

namespace nix {

struct BuildOutputContext
{
    LocalStore & store;
    const StorePath & drvPath;
    const BasicDerivation & drv;
    const DerivationOptions<StorePath> & drvOptions;
    const StorePathSet & inputPaths;
    const std::map<std::string, InitialOutput> & initialOutputs;
    BuildMode buildMode;
    const OutputPathMap & scratchOutputs;
    const std::map<StorePath, StorePath> & redirectedOutputs;
    const StringMap & inputRewrites;
    StringMap & outputRewrites;
    BuildResult & buildResult;
    fun<std::filesystem::path(const std::filesystem::path &)> realPathInHost;
    fun<std::pair<std::filesystem::path, AutoCloseFD>()> createTempDirInStore;
    bool needsHashRewrite = true;
    StorePathSet addedPaths = {};
#ifndef _WIN32
    std::optional<uid_t> buildUserUid = std::nullopt;
    std::optional<std::pair<uid_t, uid_t>> buildUserUidRange = std::nullopt;
#endif
    fun<void(const std::filesystem::path & finalDestPath, const std::filesystem::path & checkPath)> handleDiffHook;
};

SingleDrvOutputs registerBuildOutputs(BuildOutputContext ctx);

} // namespace nix
