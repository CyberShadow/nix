// Portable factory file for DerivationBuilder. Per integration plan section 5.
//
// This file owns:
//   - DerivationBuilderDeleter::operator() (unconditional, uses virtual dispatch)
//   - makeDerivationBuilder for _WIN32 (Windows branch)
//
// The Unix makeDerivationBuilder is defined in unix/build/derivation-builder.cc
// because it must construct concrete builder types (LinuxDerivationBuilder, etc.)
// that are only available in that translation unit via the #include "*.cc" pattern.

#include "nix/store/build/derivation-builder.hh"

#ifdef _WIN32
#  include "nix/store/build/windows-derivation-builder.hh"
#  include "nix/store/local-store.hh"
#  include "nix/store/globals.hh"
#endif

namespace nix {

void DerivationBuilderDeleter::operator()(DerivationBuilder * builder) noexcept
{
    if (!builder)
        return;
    // cleanupOnDestruction() is virtual so this dispatches to the correct
    // platform implementation without needing to know the concrete type.
    builder->cleanupOnDestruction();
    delete builder;
}

#ifdef _WIN32

DerivationBuilderUnique makeDerivationBuilder(
    LocalStore & store,
    std::unique_ptr<DerivationBuilderCallbacks> miscMethods,
    DerivationBuilderParams params)
{
    bool useSandbox = false;
    const LocalSettings & localSettings = store.config->getLocalSettings();

    if (localSettings.sandboxMode == smEnabled) {
        if (params.drvOptions.noChroot)
            throw Error(
                "derivation '%s' has '__noChroot' set, "
                "but that's not allowed when 'sandbox' is 'true'",
                store.printStorePath(params.drvPath));
        useSandbox = true;
    } else if (localSettings.sandboxMode == smDisabled)
        useSandbox = false;
    else if (localSettings.sandboxMode == smRelaxed)
        // On Windows, __noChroot does not disable the sandbox; it only
        // skips the per-build firewall rule. ACL deny on system dirs and
        // the dedicated nix-builder user remain in effect. Per parent plan Q4.
        useSandbox = params.drv.type().isSandboxed();

    if (store.storeDir != store.config->realStoreDir.get())
        throw Error("building using a diverted store is not supported on this platform");

    if (!useSandbox && params.drvOptions.useUidRange(params.drv))
        throw Error("feature 'uid-range' is only supported in sandboxed builds");

    return DerivationBuilderUnique(
        new windows::WindowsDerivationBuilder(
            store, std::move(miscMethods), std::move(params), useSandbox));
}

#endif // _WIN32

} // namespace nix
