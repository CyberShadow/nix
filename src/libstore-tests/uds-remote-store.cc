#include <gtest/gtest.h>

#include "nix/store/uds-remote-store.hh"

namespace nix {

TEST(UDSRemoteStore, storeDir_absolutePath)
{
    std::string storeDir =
#ifdef _WIN32
        "/my/store";
#else
        (std::filesystem::path{"/"} / "nix" / "store").string();
#endif
    UDSRemoteStoreConfig config{"", {{"store", storeDir}}};
    EXPECT_EQ(config.storeDir, storeDir);
}

TEST(UDSRemoteStore, storeDir_relativePath_rejected)
{
    EXPECT_THROW(UDSRemoteStoreConfig("", {{"store", (std::filesystem::path{"nix"} / "store").string()}}), UsageError);
}

TEST(UDSRemoteStore, constructConfig)
{
    UDSRemoteStoreConfig config{"/tmp/socket", {}};

    EXPECT_EQ(config.path, "/tmp/socket");
}

#ifdef _WIN32
TEST(UDSRemoteStore, defaultStoreDirIsLogicalPath)
{
    UDSRemoteStoreConfig config{"", {}};
    EXPECT_EQ(config.storeDir, "/nix/store");
}

TEST(UDSRemoteStore, storeDir_nativeWindowsPath_rejected)
{
    EXPECT_THROW(UDSRemoteStoreConfig("", {{"store", R"(C:\ProgramData\nix\store)"}}), UsageError);
}
#endif

TEST(UDSRemoteStore, constructConfig_to_string)
{
    UDSRemoteStoreConfig config{"", {}};
    EXPECT_EQ(config.getReference().to_string(), "daemon");
}

TEST(UDSRemoteStore, constructConfigWithParams)
{
    StoreConfig::Params params{{"max-connections", "1"}};
    UDSRemoteStoreConfig config{"/tmp/socket", params};
    auto storeReference = config.getReference();
    EXPECT_EQ(storeReference.to_string(), "unix:///tmp/socket?max-connections=1");
    EXPECT_EQ(storeReference.render(/*withParams=*/false), "unix:///tmp/socket");
    EXPECT_EQ(storeReference.params, params);
}

TEST(UDSRemoteStore, constructConfigWithParamsNoPath)
{
    StoreConfig::Params params{{"max-connections", "1"}};
    UDSRemoteStoreConfig config{"", params};
    auto storeReference = config.getReference();
    EXPECT_EQ(storeReference.to_string(), "daemon?max-connections=1");
    EXPECT_EQ(storeReference.render(/*withParams=*/false), "daemon");
    EXPECT_EQ(storeReference.params, params);
}

} // namespace nix
