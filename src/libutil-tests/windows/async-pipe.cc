#include <gtest/gtest.h>

#include "nix/util/error.hh"
#include "nix/util/file-descriptor.hh"
#include "nix/util/muxable-pipe.hh"
#include "nix/util/windows-async-pipe.hh"
#include "nix/util/windows-environment.hh"

#include <set>
#include <string>

namespace nix {

TEST(WindowsAsyncPipe, DeliversBytesViaMuxablePipePollState)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only AsyncPipe test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "AsyncPipe named-pipe setup can block under Wine; run on real Windows";

    AutoCloseFD ioport(CreateIoCompletionPort(INVALID_HANDLE_VALUE, nullptr, 0, 0));
    if (!ioport)
        throw windows::WinError("CreateIoCompletionPort(INVALID_HANDLE_VALUE, nullptr, 0, 0)");

    windows::AsyncPipe pipe;
    pipe.createAsyncPipe(ioport.get());

    std::set<MuxablePipePollState::CommChannel> channels{&pipe};
    const std::string expected = "hello from async pipe";
    std::string observed;
    bool eofBeforeExpected = false;

    constexpr unsigned int timeoutMs = 25;
    constexpr size_t maxPrimeAttempts = 20;
    constexpr size_t maxPollAttempts = 60;

    bool primed = false;
    for (size_t attempt = 0; attempt < maxPrimeAttempts && !eofBeforeExpected; ++attempt) {
        MuxablePipePollState state;
        state.poll(ioport.get(), timeoutMs);
        if (state.removed == 0)
            continue;

        state.iterate(
            channels,
            [&](Descriptor, std::string_view data) { observed.append(data); },
            [&](Descriptor) {
                if (observed != expected)
                    eofBeforeExpected = true;
            });
        primed = true;
    }

    ASSERT_TRUE(primed) << "timed out waiting for initial AsyncPipe completion";

    writeFull(pipe.writeSide.get(), expected, false);
    pipe.writeSide.close();

    for (size_t attempt = 0; attempt < maxPollAttempts && !eofBeforeExpected; ++attempt) {
        MuxablePipePollState state;
        state.poll(ioport.get(), timeoutMs);
        state.iterate(
            channels,
            [&](Descriptor, std::string_view data) { observed.append(data); },
            [&](Descriptor) {
                if (observed != expected)
                    eofBeforeExpected = true;
            });

        if (observed == expected)
            break;
    }

    pipe.close();

    EXPECT_FALSE(eofBeforeExpected) << "EOF observed before expected payload was fully received";
    EXPECT_EQ(observed, expected);
#endif
}

TEST(WindowsAsyncPipe, ReportsEofViaMuxablePipePollStateWhenWriteSideCloses)
{
#ifndef _WIN32
    GTEST_SKIP() << "Windows-only AsyncPipe test";
#else
    if (nix::windows::isWine())
        GTEST_SKIP() << "AsyncPipe named-pipe setup can block under Wine; run on real Windows";

    AutoCloseFD ioport(CreateIoCompletionPort(INVALID_HANDLE_VALUE, nullptr, 0, 0));
    if (!ioport)
        throw windows::WinError("CreateIoCompletionPort(INVALID_HANDLE_VALUE, nullptr, 0, 0)");

    windows::AsyncPipe pipe;
    pipe.createAsyncPipe(ioport.get());

    std::set<MuxablePipePollState::CommChannel> channels{&pipe};
    constexpr unsigned int timeoutMs = 25;
    constexpr size_t maxPrimeAttempts = 20;
    constexpr size_t maxPollAttempts = 60;

    bool primed = false;
    for (size_t attempt = 0; attempt < maxPrimeAttempts; ++attempt) {
        MuxablePipePollState state;
        state.poll(ioport.get(), timeoutMs);
        if (state.removed == 0)
            continue;

        state.iterate(channels, [&](Descriptor, std::string_view) {}, [&](Descriptor) {});
        primed = true;
        break;
    }

    ASSERT_TRUE(primed) << "timed out waiting for initial AsyncPipe completion";

    pipe.writeSide.close();

    bool sawEOF = false;
    std::string unexpectedBytes;
    for (size_t attempt = 0; attempt < maxPollAttempts && !sawEOF; ++attempt) {
        MuxablePipePollState state;
        state.poll(ioport.get(), timeoutMs);
        state.iterate(
            channels,
            [&](Descriptor, std::string_view data) { unexpectedBytes.append(data); },
            [&](Descriptor) { sawEOF = true; });
    }

    pipe.close();

    EXPECT_TRUE(sawEOF) << "expected EOF callback after closing AsyncPipe write side";
    EXPECT_TRUE(unexpectedBytes.empty()) << "received unexpected bytes before EOF";
#endif
}

} // namespace nix
