// Test that the portable factory file (src/libstore/build/derivation-builder-factory.cc)
// compiles and links correctly. The value is in proving the factory dispatch wires up,
// not in exercising builder logic (which requires a real store).
//
// Per integration plan section 8b and M1 acceptance criteria.

#include <gtest/gtest.h>
#include <gmock/gmock.h>

#include "nix/store/build/derivation-builder.hh"
#include "nix/store/build/derivation-building-misc.hh"
#include "nix/store/store-open.hh"
#include "nix/store/store-api.hh"
#include "nix/store/local-store.hh"
#include "nix/util/configuration.hh"
#include "nix/util/file-system.hh"

#ifdef _WIN32
#  include "nix/store/build/windows-derivation-builder.hh"
#endif

namespace nix {

// Prove that DerivationBuilderDeleter is linked in from the portable factory file.
// deleter(nullptr) must be a no-op per the implementation contract.
TEST(DerivationBuilderFactory, DeleterHandlesNullptr)
{
    DerivationBuilderDeleter deleter;
    deleter(nullptr); // must not crash
}

// Prove that makeDerivationBuilder is declared (compilation) on all platforms.
// The #ifndef _WIN32 guard was removed in M1; this test fails to compile if it
// is accidentally re-introduced.
//
// We do not call the function because constructing DerivationBuilderParams
// requires valid references to a live LocalStore, StorePath, BasicDerivation,
// BuildResult, etc. That is full integration-test territory, not unit-test.
TEST(DerivationBuilderFactory, FactoryDeclarationIsVisible)
{
    // Taking the address proves the symbol is declared + linked.
    auto fn = &makeDerivationBuilder;
    // Function addresses are never null; cast suppresses "comparison is always true" warning.
    EXPECT_NE(reinterpret_cast<void *>(fn), nullptr);
}

#ifdef _WIN32

namespace {

struct ScopedExperimentalFeatures
{
    std::set<ExperimentalFeature> previous = experimentalFeatureSettings.experimentalFeatures.get();

    explicit ScopedExperimentalFeatures(std::set<ExperimentalFeature> features)
    {
        experimentalFeatureSettings.experimentalFeatures.assign(std::move(features));
    }

    ~ScopedExperimentalFeatures()
    {
        experimentalFeatureSettings.experimentalFeatures.assign(previous);
    }
};

struct NoopDerivationBuilderCallbacks : DerivationBuilderCallbacks
{
    void openLogFile() override {}

    void closeLogFile() override {}

    void childTerminated() override {}
};

BasicDerivation makeMinimalDerivation()
{
    BasicDerivation drv;
    drv.name = "windows-builder-test";
    drv.platform = "x86_64-windows";
    drv.builder = "cmd.exe";
    drv.outputs.insert_or_assign("out", DerivationOutput::Deferred{});
    return drv;
}

} // namespace

TEST(DerivationBuilderFactory, WindowsSupportHelperRequiresWindowsBuilderFeature)
{
    ScopedExperimentalFeatures features{std::set<ExperimentalFeature>{}};
    auto drv = makeMinimalDerivation();
    DerivationOptions<StorePath> drvOptions;

    try {
        windows::requireWindowsDerivationBuilderSupported(drv, drvOptions);
        FAIL() << "expected MissingExperimentalFeature";
    } catch (const MissingExperimentalFeature & e) {
        EXPECT_EQ(e.missingFeature, Xp::WindowsBuilder);
        EXPECT_THAT(std::string{e.what()}, testing::HasSubstr("--extra-experimental-features windows-builder"));
    }
}

TEST(DerivationBuilderFactory, WindowsSupportHelperAcceptsMinimalDerivationWhenFeatureEnabled)
{
    ScopedExperimentalFeatures features{{Xp::WindowsBuilder}};
    auto drv = makeMinimalDerivation();
    DerivationOptions<StorePath> drvOptions;

    EXPECT_NO_THROW(windows::requireWindowsDerivationBuilderSupported(drv, drvOptions));
}

TEST(DerivationBuilderFactory, WindowsSupportHelperRejectsRecursiveNixBeforeSpawn)
{
    ScopedExperimentalFeatures features{{Xp::WindowsBuilder}};
    auto drv = makeMinimalDerivation();
    DerivationOptions<StorePath> drvOptions;
    drvOptions.requiredSystemFeatures.insert("recursive-nix");

    try {
        windows::requireWindowsDerivationBuilderSupported(drv, drvOptions);
        FAIL() << "expected Error";
    } catch (const Error & e) {
        auto what = std::string{e.what()};
        EXPECT_THAT(what, testing::HasSubstr("recursive-nix"));
        EXPECT_THAT(what, testing::HasSubstr("Windows"));
    }
}

TEST(DerivationBuilderFactory, WindowsFactoryAcceptsLogicalStoreDirWithNativeRealStoreDir)
{
    ScopedExperimentalFeatures features{{Xp::WindowsBuilder}};

    auto tmpDir = createTempDir();
    AutoDelete delTmpDir(tmpDir, true);

    auto stateDir = tmpDir / "state";
    auto logDir = tmpDir / "log";
    auto realStoreDir = tmpDir / "real-store";

    auto storeBase = openStore(
        "local://",
        {
            {"store", "/nix/store"},
            {"state", stateDir.string()},
            {"log", logDir.string()},
            {"real", realStoreDir.string()},
        });
    auto store = storeBase.dynamic_pointer_cast<LocalStore>();
    ASSERT_NE(store, nullptr);
    ASSERT_EQ(store->storeDir, "/nix/store");
    ASSERT_NE(store->storeDir, store->config->realStoreDir.get().string());

    auto drv = makeMinimalDerivation();
    StorePath drvPath{"c015dhfh5l0lp6wxyvdn7bmwhbbr6hr9-windows-builder-test.drv"};
    BuildResult buildResult;
    DerivationOptions<StorePath> drvOptions;
    StorePathSet inputPaths;
    std::map<std::string, InitialOutput> initialOutputs;
    BuildMode buildMode = bmNormal;
    StringSet systemFeatures;
    DesugaredEnv desugaredEnv;

    DerivationBuilderParams params{
        .drvPath = drvPath,
        .buildResult = buildResult,
        .drv = drv,
        .drvOptions = drvOptions,
        .inputPaths = inputPaths,
        .initialOutputs = initialOutputs,
        .buildMode = buildMode,
        .defaultPathsInChroot = {},
        .systemFeatures = systemFeatures,
        .desugaredEnv = desugaredEnv,
    };

    auto builder = makeDerivationBuilder(*store, std::make_unique<NoopDerivationBuilderCallbacks>(), std::move(params));
    EXPECT_NE(builder, nullptr);
}

TEST(DerivationBuilderFactory, WindowsDefaultSystemFeaturesExcludeRecursiveNix)
{
    ScopedExperimentalFeatures features{{Xp::RecursiveNix}};
    auto systemFeatures = Store::Config::getDefaultSystemFeatures();

    EXPECT_FALSE(systemFeatures.contains("recursive-nix"));
}

#endif

} // namespace nix
