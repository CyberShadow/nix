#pragma once
///@file

#ifdef _WIN32

#  include "nix/store/build/derivation-builder.hh"
#  include "nix/store/local-store.hh"
#  include "nix/util/file-descriptor.hh"

#  include <windef.h>
#  include <winbase.h>

// Forward declaration; full type in windows-async-pipe.hh (only needed in .cc)
namespace nix::windows {
class AsyncPipe;
}

namespace nix::windows {

void requireWindowsDerivationBuilderSupported(
    const BasicDerivation & drv, const DerivationOptions<StorePath> & drvOptions);

/**
 * Windows native derivation builder.
 *
 * Implements DerivationBuilder using a dedicated `nix-builder` local user,
 * a Job Object for kill-on-parent-exit semantics, an AsyncPipe attached to
 * the Worker IOCP for stdio capture, and ACL/firewall restrictions. Inherits
 * from DerivationBuilder directly (not the Unix DerivationBuilderImpl) because
 * the spawn machinery is fundamentally different (no fork, no PTY, no cgroup).
 *
 * Per integration plan section 2.
 */
struct WindowsDerivationBuilder : public DerivationBuilder, public DerivationBuilderParams
{
    WindowsDerivationBuilder(
        LocalStore & store,
        std::unique_ptr<DerivationBuilderCallbacks> miscMethods,
        DerivationBuilderParams params,
        bool useSandbox);
    ~WindowsDerivationBuilder() override;

    // ---- DerivationBuilder interface ----
    std::optional<MuxablePipePollState::CommChannel> startBuild() override;
    Descriptor logDescriptor() const override;
    SingleDrvOutputs unprepareBuild() override;
    bool killChild() override;

    // ---- RestrictionContext interface (inherited via DerivationBuilder) ----
    const StorePathSet & originalPaths() override
    {
        return inputPaths;
    }

    bool isAllowed(const StorePath & path) override
    {
        return inputPaths.count(path) > 0;
    }

    bool isAllowed(const DrvOutput &) override
    {
        return false;
    }

    void addDependencyImpl(const StorePath &) override
    {
        // recursive-nix is not supported on Windows.
    }

    void cleanupOnDestruction() noexcept override;

private:
    LocalStore & store;
    const LocalSettings & localSettings = store.config->getLocalSettings();
    std::unique_ptr<DerivationBuilderCallbacks> miscMethods;

    /** Whether to apply sandbox ACLs/firewall. */
    const bool useSandbox;

    /** Resolved info for the `nix-builder` user. */
    struct BuilderUser
    {
        std::wstring username;
        std::vector<std::byte> sid;
        std::wstring profileDir;
    } builderUser;

    std::filesystem::path topTmpDir;
    std::filesystem::path tmpDir;

    StringMap inputRewrites, outputRewrites;
    std::map<StorePath, StorePath> redirectedOutputs;
    OutputPathMap scratchOutputs;

    StringMap env;

    // Spawn artifacts: AutoCloseFD wraps HANDLE on Windows.
    AutoCloseFD processHandle;
    AutoCloseFD threadHandle;
    AutoCloseFD jobHandle;
    AutoCloseFD userToken;
    DWORD pidValue = 0;

    std::unique_ptr<windows::AsyncPipe> stdioPipe;

    bool firewallRuleInstalled = false;
    bool tmpAclInstalled = false;

    // Implementation steps called from startBuild()
    void resolveBuilderUser();
    void createTmpDir();
    void initEnv();
    void prepareScratchOutputs();
    void grantBuilderAccessToTmp();
    void denySystemDirsToBuilder();
    void grantWinstaDesktopAccess();
    void installFirewallRule();
    void spawnBuilder();

    // Cleanup helpers
    void cleanupTmpDir(bool keepOnFailure);
    void uninstallFirewallRule();
    void revertTmpAcl();

    // Helpers
    StorePath makeFallbackPath(OutputNameView outputName);
    StorePath makeFallbackPath(const StorePath & path);
};

} // namespace nix::windows

#endif // _WIN32
