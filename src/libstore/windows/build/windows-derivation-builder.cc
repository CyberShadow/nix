// M1 stub implementation of WindowsDerivationBuilder.
// Every method body throws UnimplementedError. Real builder logic is M3+.
// Per integration plan sections 2 and 10 (M1 brief).

#include "nix/store/build/windows-derivation-builder.hh"
#include "nix/util/error.hh"
#include "nix/util/windows-async-pipe.hh"

namespace nix::windows {

void requireWindowsDerivationBuilderSupported(
    const BasicDerivation & drv, const DerivationOptions<StorePath> & drvOptions)
{
    experimentalFeatureSettings.require(
        Xp::WindowsBuilder,
        "building derivations on Windows is experimental; enable it with --extra-experimental-features windows-builder");

    if (drvOptions.getRequiredSystemFeatures(drv).count("recursive-nix"))
        throw UnimplementedError("feature 'recursive-nix' is not supported by the Windows derivation builder");

    if (drvOptions.useUidRange(drv))
        throw UnimplementedError("feature 'uid-range' is not supported on Windows");

    if (!drvOptions.additionalSandboxProfile.empty())
        throw UnimplementedError("feature '__sandboxProfile' is not supported on Windows");
}

WindowsDerivationBuilder::WindowsDerivationBuilder(
    LocalStore & store_,
    std::unique_ptr<DerivationBuilderCallbacks> miscMethods_,
    DerivationBuilderParams params,
    bool useSandbox_)
    : DerivationBuilderParams{std::move(params)}
    , store{store_}
    , miscMethods{std::move(miscMethods_)}
    , useSandbox{useSandbox_}
{
    requireWindowsDerivationBuilderSupported(drv, drvOptions);
    // __noChroot is honored on Windows: it skips the per-build firewall rule
    // (i.e., the build can reach the network) but keeps tmpdir RW and system-dir
    // deny ACEs intact. See startBuild() / installFirewallRule() guard (M3+).
}

WindowsDerivationBuilder::~WindowsDerivationBuilder() {}

void WindowsDerivationBuilder::cleanupOnDestruction() noexcept
{
    // M1 stub: no resources to clean up yet.
}

std::optional<MuxablePipePollState::CommChannel> WindowsDerivationBuilder::startBuild()
{
    throw UnimplementedError("M1 stub: WindowsDerivationBuilder::startBuild");
}

Descriptor WindowsDerivationBuilder::logDescriptor() const
{
    return stdioPipe ? stdioPipe->readSide.get() : INVALID_DESCRIPTOR;
}

SingleDrvOutputs WindowsDerivationBuilder::unprepareBuild()
{
    throw UnimplementedError("M1 stub: WindowsDerivationBuilder::unprepareBuild");
}

bool WindowsDerivationBuilder::killChild()
{
    throw UnimplementedError("M1 stub: WindowsDerivationBuilder::killChild");
}

} // namespace nix::windows
