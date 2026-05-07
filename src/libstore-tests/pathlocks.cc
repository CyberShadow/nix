#include <gtest/gtest.h>

#include "nix/store/pathlocks.hh"
#include "nix/util/file-system.hh"

namespace nix {

TEST(PathLocks, lockReleaseNoThrow)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only test";
#else
    auto tmpDir = createTempDir();
    AutoDelete delTmpDir(tmpDir, true);

    auto lockPath = tmpDir / "pathlocks-test.lock";
    auto fd = openLockFile(lockPath, true);
    ASSERT_TRUE(fd);

    ASSERT_TRUE(lockFile(fd.get(), ltRead, false));
    EXPECT_NO_THROW(lockFile(fd.get(), ltNone, false));

    ASSERT_TRUE(lockFile(fd.get(), ltWrite, false));
    EXPECT_NO_THROW(lockFile(fd.get(), ltNone, false));

    EXPECT_NO_THROW(lockFile(fd.get(), ltNone, false));
#endif
}

} // namespace nix
