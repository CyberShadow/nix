#include <gtest/gtest.h>

#include "nix/store/local-store.hh"
#include "nix/store/derivations.hh"
#include "nix/util/experimental-features.hh"

// Needed for template specialisations. This is not good! When we
// overhaul how store configs work, this should be fixed.
#include "nix/util/args.hh"
#include "nix/util/config-impl.hh"
#include "nix/util/abstract-setting-to-json.hh"
#ifdef _WIN32
#  include "nix/util/windows-known-folders.hh"
#endif

namespace nix {

TEST(LocalStore, storeDir_absolutePath)
{
    std::string storeDir =
#ifdef _WIN32
        "/my/store";
#else
        (std::filesystem::path{"/"} / "nix" / "store").string();
#endif
    LocalStoreConfig config{"", {{"store", storeDir}}};
    EXPECT_EQ(config.storeDir, storeDir);
}

TEST(LocalStore, storeDir_relativePath_rejected)
{
    EXPECT_THROW(LocalStoreConfig("", {{"store", (std::filesystem::path{"nix"} / "store").string()}}), UsageError);
}

TEST(LocalStore, storeDir_empty_rejected)
{
    EXPECT_THROW(LocalStoreConfig("", {{"store", ""}}), UsageError);
}

TEST(LocalStore, constructConfig_rootQueryParam)
{
#ifdef _WIN32
    constexpr std::string_view root = "C:\\foo\\bar";
#else
    constexpr std::string_view root = "/foo/bar";
#endif
    LocalStoreConfig config{
        "",
        {
            {
                "root",
                std::string{root},
            },
        },
    };

    EXPECT_EQ(config.rootDir.get(), std::optional<AbsolutePath>{std::string{root}});
}

TEST(LocalStore, constructConfig_rootPath)
{
#ifdef _WIN32
    constexpr std::string_view root = "C:\\foo\\bar";
#else
    constexpr std::string_view root = "/foo/bar";
#endif
    LocalStoreConfig config{std::string{root}, {}};

    EXPECT_EQ(config.rootDir.get(), std::optional<AbsolutePath>{std::string{root}});
}

TEST(LocalStore, constructConfig_to_string)
{
    LocalStoreConfig config{"", {}};
    EXPECT_EQ(config.getReference().to_string(), "local");
}

#ifdef _WIN32
TEST(LocalStore, defaultStoreDirIsLogicalPath)
{
    LocalStoreConfig config{"", {}};
    EXPECT_EQ(config.storeDir, "/nix/store");
}

TEST(LocalStore, derivationSerializationUsesLogicalStoreDirWithNativeRealStoreDir)
{
    auto realStoreDir = windows::known_folders::getProgramData() / "nix" / "store";
    LocalStoreConfig config{"", {{"real", realStoreDir.string()}}};

    Derivation drv;
    drv.name = "windows-logical-store";
    drv.outputs = {
        {"out",
         DerivationOutput{DerivationOutput::InputAddressed{.path = StorePath("c015dhfh5l0lp6wxyvdn7bmwhbbr6hr9-out")}}},
    };
    drv.inputSrcs = {
        StorePath{"c015dhfh5l0lp6wxyvdn7bmwhbbr6hr9-input"},
    };
    drv.platform = "x86_64-windows";
    drv.builder = "cmd.exe";
    drv.args = {"/D", "/Q", "/C", "echo hi>%out%"};

    auto encoded = drv.unparse(config, false);
    EXPECT_NE(encoded.find("/nix/store/"), std::string::npos);
    EXPECT_EQ(encoded.find("C:"), std::string::npos);

    ExperimentalFeatureSettings xpSettings;
    auto parsed = parseDerivation(config, std::move(encoded), "windows-logical-store.drv", xpSettings);
    auto * output = std::get_if<DerivationOutput::InputAddressed>(&parsed.outputs.at("out").raw);
    ASSERT_NE(output, nullptr);
    EXPECT_EQ(output->path, StorePath{"c015dhfh5l0lp6wxyvdn7bmwhbbr6hr9-out"});
}
#endif

} // namespace nix
