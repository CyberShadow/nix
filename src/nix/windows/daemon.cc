///@file

#include "nix/main/shared.hh"
#include "nix/cmd/legacy.hh"
#include "nix/store/daemon.hh"
#include "nix/store/globals.hh"
#include "nix/store/store-open.hh"
#include "nix/store/uds-remote-store.hh"
#include "nix/util/error.hh"
#include "nix/util/file-descriptor.hh"
#include "nix/util/finally.hh"
#include "nix/util/logging.hh"

#include <sddl.h>
#include <atomic>
#include <mutex>
#include <thread>
#include <vector>

namespace nix {

namespace {

constexpr auto kWindowsDaemonPipe = LR"(\\.\pipe\nix-daemon)";
constexpr auto kWindowsDaemonServiceName = L"nix-daemon";

static std::atomic<HANDLE> foregroundStopEvent = nullptr;
static std::atomic<HANDLE> serviceStopEvent = nullptr;
static SERVICE_STATUS_HANDLE serviceStatusHandle = nullptr;
static SERVICE_STATUS serviceStatus = {
    .dwServiceType = SERVICE_WIN32_OWN_PROCESS,
};
static DWORD serviceCheckpoint = 1;

struct ActiveWorkers
{
    std::mutex mutex;
    std::vector<HANDLE> handles;

    void add(Descriptor handle)
    {
        std::lock_guard lock(mutex);
        handles.push_back(handle);
    }

    void cancelBlockingIo()
    {
        std::vector<HANDLE> snapshot;
        {
            std::lock_guard lock(mutex);
            snapshot = handles;
        }
        for (auto handle : snapshot)
            CancelSynchronousIo(handle);
    }
};

ref<const StoreConfig> getServiceStoreConfig()
{
    auto storeConfig = resolveStoreConfig(StoreReference{settings.storeUri.get()});
    if (auto * daemonConfig = dynamic_cast<const UDSRemoteStoreConfig *>(storeConfig.get());
        daemonConfig && daemonConfig->path == getDaemonSocketPath(*storeConfig))
        throw UsageError(
            "the daemon store URI resolves to its own daemon endpoint; set the daemon's store URI to a local store");
    return storeConfig;
}

SECURITY_ATTRIBUTES makePipeSecurityAttributes(PSECURITY_DESCRIPTOR & descriptor)
{
    descriptor = nullptr;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
            L"D:(A;;GRGW;;;SY)(A;;GRGW;;;BA)(A;;GRGW;;;BU)", SDDL_REVISION_1, &descriptor, nullptr))
        throw windows::WinError("ConvertStringSecurityDescriptorToSecurityDescriptorW");

    return SECURITY_ATTRIBUTES{
        .nLength = sizeof(SECURITY_ATTRIBUTES),
        .lpSecurityDescriptor = descriptor,
        .bInheritHandle = FALSE,
    };
}

AutoCloseFD createNamedPipeListener()
{
    PSECURITY_DESCRIPTOR descriptor = nullptr;
    auto attributes = makePipeSecurityAttributes(descriptor);
    Finally freeDescriptor([&]() {
        if (descriptor)
            LocalFree(descriptor);
    });

    auto pipe = AutoCloseFD(CreateNamedPipeW(
        kWindowsDaemonPipe,
        PIPE_ACCESS_DUPLEX,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
        PIPE_UNLIMITED_INSTANCES,
        1 << 16,
        1 << 16,
        0,
        &attributes));
    if (!pipe)
        throw windows::WinError("CreateNamedPipeW(\\\\.\\pipe\\nix-daemon)");
    return pipe;
}

void pokeDaemonPipeListener() noexcept
{
    auto pokeClient = AutoCloseFD(CreateFileW(
        kWindowsDaemonPipe, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
    if (!pokeClient) {
        auto error = GetLastError();
        if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PIPE_BUSY || error == ERROR_PIPE_NOT_CONNECTED)
            return;
    }
}

bool waitForPipeConnection(Descriptor listener, Descriptor stopEvent)
{
    if (WaitForSingleObject(stopEvent, 0) == WAIT_OBJECT_0)
        return false;

    if (!ConnectNamedPipe(listener, nullptr)) {
        auto error = GetLastError();
        if (error == ERROR_PIPE_CONNECTED)
            return true;
        if (error == ERROR_NO_DATA && WaitForSingleObject(stopEvent, 0) == WAIT_OBJECT_0)
            return false;
        if (error != ERROR_OPERATION_ABORTED)
            throw windows::WinError(error, "ConnectNamedPipe(\\\\.\\pipe\\nix-daemon)");
        return false;
    }

    return true;
}

void processClientConnection(AutoCloseFD && pipe, ref<const StoreConfig> storeConfig)
{
    try {
        auto store = storeConfig->openStore();
        store->init();
        daemon::processConnection(store, FdSource(pipe.get()), FdSink(pipe.get()), NotTrusted, daemon::NotRecursive);
    } catch (Error & e) {
        logError(e.info());
    } catch (std::exception & e) {
        printError("daemon connection failed: %s", e.what());
    }

    FlushFileBuffers(pipe.get());
    DisconnectNamedPipe(pipe.get());
}

void runPipeDaemonLoop(ref<const StoreConfig> storeConfig, Descriptor stopEvent)
{
    ActiveWorkers activeWorkers;
    std::vector<std::jthread> workers;

    while (WaitForSingleObject(stopEvent, 0) == WAIT_TIMEOUT) {
        auto listener = createNamedPipeListener();
        if (!waitForPipeConnection(listener.get(), stopEvent))
            break;
        if (WaitForSingleObject(stopEvent, 0) == WAIT_OBJECT_0) {
            DisconnectNamedPipe(listener.get());
            break;
        }
        workers.emplace_back([pipe = std::move(listener), storeConfig]() mutable {
            processClientConnection(std::move(pipe), storeConfig);
        });
        activeWorkers.add(workers.back().native_handle());
    }

    activeWorkers.cancelBlockingIo();
    workers.clear();
}

BOOL WINAPI foregroundControlHandler(DWORD control)
{
    switch (control) {
    case CTRL_C_EVENT:
    case CTRL_BREAK_EVENT:
    case CTRL_CLOSE_EVENT:
    case CTRL_SHUTDOWN_EVENT:
        if (auto stop = foregroundStopEvent.load()) {
            SetEvent(stop);
            pokeDaemonPipeListener();
        }
        return TRUE;
    default:
        return FALSE;
    }
}

void updateServiceStatus(DWORD state, DWORD exitCode = NO_ERROR, DWORD waitHintMs = 0)
{
    serviceStatus.dwCurrentState = state;
    serviceStatus.dwWin32ExitCode = exitCode;
    serviceStatus.dwWaitHint = waitHintMs;
    serviceStatus.dwControlsAccepted = (state == SERVICE_RUNNING) ? SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN : 0;
    serviceStatus.dwCheckPoint =
        (state == SERVICE_START_PENDING || state == SERVICE_STOP_PENDING) ? serviceCheckpoint++ : 0;

    if (!SetServiceStatus(serviceStatusHandle, &serviceStatus))
        throw windows::WinError("SetServiceStatus");
}

void WINAPI serviceControlHandler(DWORD control)
{
    if (control != SERVICE_CONTROL_STOP && control != SERVICE_CONTROL_SHUTDOWN)
        return;

    if (auto stop = serviceStopEvent.load()) {
        try {
            updateServiceStatus(SERVICE_STOP_PENDING, NO_ERROR, 30000);
        } catch (...) {
            // We can still continue stopping.
        }
        SetEvent(stop);
        pokeDaemonPipeListener();
    }
}

void WINAPI serviceMain(DWORD, LPWSTR *)
{
    serviceStatusHandle = RegisterServiceCtrlHandlerW(kWindowsDaemonServiceName, serviceControlHandler);
    if (!serviceStatusHandle)
        return;

    try {
        updateServiceStatus(SERVICE_START_PENDING, NO_ERROR, 10000);
        AutoCloseFD stopEvent(CreateEventW(nullptr, TRUE, FALSE, nullptr));
        if (!stopEvent)
            throw windows::WinError("CreateEventW");
        serviceStopEvent.store(stopEvent.get());

        auto storeConfig = getServiceStoreConfig();
        updateServiceStatus(SERVICE_RUNNING);
        runPipeDaemonLoop(storeConfig, stopEvent.get());
        serviceStopEvent.store(nullptr);
        updateServiceStatus(SERVICE_STOPPED);
    } catch (Error & e) {
        logError(e.info());
        auto status = static_cast<DWORD>(e.info().status);
        try {
            updateServiceStatus(SERVICE_STOPPED, status == 0 ? ERROR_SERVICE_SPECIFIC_ERROR : status);
        } catch (...) {
        }
    } catch (...) {
        try {
            updateServiceStatus(SERVICE_STOPPED, ERROR_GEN_FAILURE);
        } catch (...) {
        }
    }
}

void runServiceMain()
{
    SERVICE_TABLE_ENTRYW dispatchTable[] = {
        {const_cast<LPWSTR>(kWindowsDaemonServiceName), serviceMain},
        {nullptr, nullptr},
    };
    if (!StartServiceCtrlDispatcherW(dispatchTable))
        throw windows::WinError("StartServiceCtrlDispatcherW");
}

void runServiceMainForeground()
{
    AutoCloseFD stopEvent(CreateEventW(nullptr, TRUE, FALSE, nullptr));
    if (!stopEvent)
        throw windows::WinError("CreateEventW");

    foregroundStopEvent.store(stopEvent.get());
    if (!SetConsoleCtrlHandler(foregroundControlHandler, TRUE))
        throw windows::WinError("SetConsoleCtrlHandler");
    Finally resetControlHandler([&]() {
        SetConsoleCtrlHandler(foregroundControlHandler, FALSE);
        foregroundStopEvent.store(nullptr);
    });

    auto storeConfig = getServiceStoreConfig();
    runPipeDaemonLoop(storeConfig, stopEvent.get());
}

int main_nix_daemon_windows(int argc, char ** argv)
{
    auto serviceMainRequested = false;
    auto foreground = false;

    parseCmdLine(argc, argv, [&](Strings::iterator & arg, const Strings::iterator & end) {
        if (*arg == "--daemon")
            ; // ignored for backwards compatibility
        else if (*arg == "--help")
            throw UsageError("supported options: --service-main [--foreground], --help, --version");
        else if (*arg == "--version")
            printVersion("nix-daemon-windows");
        else if (*arg == "--service-main")
            serviceMainRequested = true;
        else if (*arg == "--foreground")
            foreground = true;
        else
            return false;
        return true;
    });

    if (!serviceMainRequested)
        throw UsageError("missing required option '--service-main'");
    if (foreground)
        runServiceMainForeground();
    else
        runServiceMain();

    return 0;
}

} // namespace

static RegisterLegacyCommand r_nix_daemon_windows("nix-daemon-windows", main_nix_daemon_windows);
static RegisterLegacyCommand r_nix_daemon("nix-daemon", main_nix_daemon_windows);

} // namespace nix
