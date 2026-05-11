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
#include "nix/util/os-string.hh"
#include "nix/util/windows-sandbox/setup.hh"

#include <sddl.h>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

namespace nix {

namespace {

constexpr auto kWindowsDaemonPipe = LR"(\\.\pipe\nix-daemon)";
constexpr auto kWindowsDaemonServiceName = L"nix-daemon";
constexpr auto kWindowsDaemonServiceDescription = L"Nix daemon service";
constexpr DWORD kServiceWaitTimeoutMs = 120000;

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

struct ScHandle
{
    SC_HANDLE handle = nullptr;

    ScHandle() = default;

    explicit ScHandle(SC_HANDLE h)
        : handle(h)
    {
    }

    ~ScHandle()
    {
        if (handle)
            CloseServiceHandle(handle);
    }

    ScHandle(const ScHandle &) = delete;
    ScHandle & operator=(const ScHandle &) = delete;

    ScHandle(ScHandle && other) noexcept
        : handle(other.release())
    {
    }

    ScHandle & operator=(ScHandle && other) noexcept
    {
        if (this == &other)
            return *this;
        reset(other.release());
        return *this;
    }

    void reset(SC_HANDLE h = nullptr)
    {
        if (handle)
            CloseServiceHandle(handle);
        handle = h;
    }

    [[nodiscard]] bool valid() const
    {
        return handle != nullptr;
    }

    SC_HANDLE release()
    {
        SC_HANDLE released = handle;
        handle = nullptr;
        return released;
    }

    SC_HANDLE get() const
    {
        return handle;
    }
};

std::wstring windowsEscapeArg(std::wstring_view arg)
{
    if (!arg.empty() && arg.find_first_of(L" \t\n\v\"") == std::wstring_view::npos)
        return std::wstring(arg);

    std::wstring out;
    out.push_back(L'"');
    for (auto it = arg.begin();;) {
        size_t backslashes = 0;
        while (it != arg.end() && *it == L'\\') {
            ++it;
            ++backslashes;
        }
        if (it == arg.end()) {
            out.append(backslashes * 2, L'\\');
            break;
        }
        if (*it == L'"') {
            out.append(backslashes * 2 + 1, L'\\');
            out.push_back(L'"');
        } else {
            out.append(backslashes, L'\\');
            out.push_back(*it);
        }
        ++it;
    }
    out.push_back(L'"');
    return out;
}

std::wstring getCurrentExecutablePath()
{
    std::vector<wchar_t> buffer(512);
    while (true) {
        const DWORD copied = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
        if (copied == 0)
            throw windows::WinError("GetModuleFileNameW");
        if (copied < buffer.size() - 1)
            return std::wstring(buffer.data(), copied);
        buffer.resize(buffer.size() * 2);
    }
}

std::wstring makeServiceCommandLine(std::wstring_view executablePath, bool devMode)
{
    std::vector<std::wstring> args{
        std::wstring(executablePath),
        L"--service-main",
        L"--extra-experimental-features",
        L"windows-builder",
        L"--option",
        L"sandbox",
        devMode ? L"relaxed" : L"true",
    };

    std::wstring commandLine;
    bool first = true;
    for (const auto & arg : args) {
        if (!first)
            commandLine.push_back(L' ');
        first = false;
        commandLine += windowsEscapeArg(arg);
    }
    return commandLine;
}

bool isElevatedAdministrator()
{
    HANDLE tokenRaw = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tokenRaw))
        throw windows::WinError("OpenProcessToken");
    AutoCloseFD token(tokenRaw);

    TOKEN_ELEVATION elevation{};
    DWORD returned = 0;
    if (!GetTokenInformation(token.get(), TokenElevation, &elevation, sizeof(elevation), &returned))
        throw windows::WinError("GetTokenInformation(TokenElevation)");
    return elevation.TokenIsElevated != 0;
}

void requireElevatedAdministrator(std::string_view mode)
{
    if (!isElevatedAdministrator())
        throw Error("'%1%' requires an elevated Administrator token; run this command from elevated PowerShell", mode);
}

ScHandle openServiceControlManager(DWORD desiredAccess)
{
    ScHandle scm(OpenSCManagerW(nullptr, nullptr, desiredAccess));
    if (!scm.valid())
        throw windows::WinError("OpenSCManagerW");
    return scm;
}

std::optional<ScHandle> tryOpenService(SC_HANDLE scm, DWORD desiredAccess)
{
    ScHandle service(OpenServiceW(scm, kWindowsDaemonServiceName, desiredAccess));
    if (service.valid())
        return std::move(service);

    const DWORD error = GetLastError();
    if (error != ERROR_SERVICE_DOES_NOT_EXIST)
        throw windows::WinError(error, "OpenServiceW(%1%)", "nix-daemon");
    return std::nullopt;
}

SERVICE_STATUS_PROCESS queryServiceStatusProcess(SC_HANDLE service)
{
    SERVICE_STATUS_PROCESS status{};
    DWORD bytesNeeded = 0;
    if (!QueryServiceStatusEx(
            service,
            SC_STATUS_PROCESS_INFO,
            reinterpret_cast<LPBYTE>(&status),
            static_cast<DWORD>(sizeof(status)),
            &bytesNeeded))
        throw windows::WinError("QueryServiceStatusEx");
    return status;
}

void waitForServiceState(SC_HANDLE service, DWORD expectedState)
{
    auto start = std::chrono::steady_clock::now();
    while (true) {
        auto status = queryServiceStatusProcess(service);
        if (status.dwCurrentState == expectedState)
            return;

        if (std::chrono::steady_clock::now() - start > std::chrono::milliseconds(kServiceWaitTimeoutMs))
            throw Error(
                "timed out waiting for service '%1%' to reach state %2% (current state %3%)",
                "nix-daemon",
                expectedState,
                status.dwCurrentState);

        DWORD waitMs = status.dwWaitHint / 10;
        if (waitMs < 100)
            waitMs = 100;
        if (waitMs > 5000)
            waitMs = 5000;
        Sleep(waitMs);
    }
}

void stopServiceIfRunning(SC_HANDLE service)
{
    auto status = queryServiceStatusProcess(service);
    if (status.dwCurrentState == SERVICE_STOPPED)
        return;

    if (status.dwCurrentState != SERVICE_STOP_PENDING) {
        SERVICE_STATUS ignored{};
        if (!ControlService(service, SERVICE_CONTROL_STOP, &ignored)) {
            const DWORD error = GetLastError();
            if (error != ERROR_SERVICE_NOT_ACTIVE)
                throw windows::WinError(error, "ControlService(SERVICE_CONTROL_STOP)");
        }
    }

    waitForServiceState(service, SERVICE_STOPPED);
}

void startServiceIfNeeded(SC_HANDLE service)
{
    auto status = queryServiceStatusProcess(service);
    if (status.dwCurrentState == SERVICE_RUNNING)
        return;

    if (status.dwCurrentState != SERVICE_START_PENDING) {
        if (!StartServiceW(service, 0, nullptr)) {
            const DWORD error = GetLastError();
            if (error != ERROR_SERVICE_ALREADY_RUNNING)
                throw windows::WinError(error, "StartServiceW");
        }
    }

    waitForServiceState(service, SERVICE_RUNNING);
}

void setServiceDescription(SC_HANDLE service)
{
    SERVICE_DESCRIPTIONW description{
        .lpDescription = const_cast<LPWSTR>(kWindowsDaemonServiceDescription),
    };
    if (!ChangeServiceConfig2W(service, SERVICE_CONFIG_DESCRIPTION, &description))
        throw windows::WinError("ChangeServiceConfig2W(SERVICE_CONFIG_DESCRIPTION)");
}

std::wstring queryServiceBinaryPath(SC_HANDLE service)
{
    DWORD bytesNeeded = 0;
    (void) QueryServiceConfigW(service, nullptr, 0, &bytesNeeded);
    const DWORD preflightError = GetLastError();
    if (preflightError != ERROR_INSUFFICIENT_BUFFER)
        throw windows::WinError(preflightError, "QueryServiceConfigW preflight");

    std::vector<std::byte> buffer(bytesNeeded);
    auto * config = reinterpret_cast<QUERY_SERVICE_CONFIGW *>(buffer.data());
    if (!QueryServiceConfigW(service, config, bytesNeeded, &bytesNeeded))
        throw windows::WinError("QueryServiceConfigW");
    if (!config->lpBinaryPathName)
        return L"";
    return config->lpBinaryPathName;
}

struct InstallResult
{
    bool created = false;
    std::wstring configuredBinaryPath;
};

InstallResult createOrUpdateService(std::wstring_view commandLine)
{
    auto scm = openServiceControlManager(SC_MANAGER_CONNECT | SC_MANAGER_CREATE_SERVICE);

    constexpr DWORD kInstallAccess =
        SERVICE_QUERY_STATUS | SERVICE_START | SERVICE_STOP | SERVICE_CHANGE_CONFIG | SERVICE_QUERY_CONFIG | DELETE;
    ScHandle service(CreateServiceW(
        scm.get(),
        kWindowsDaemonServiceName,
        kWindowsDaemonServiceName,
        kInstallAccess,
        SERVICE_WIN32_OWN_PROCESS,
        SERVICE_AUTO_START,
        SERVICE_ERROR_NORMAL,
        commandLine.data(),
        nullptr,
        nullptr,
        nullptr,
        L"LocalSystem",
        nullptr));

    bool created = false;
    if (!service.valid()) {
        const DWORD error = GetLastError();
        if (error != ERROR_SERVICE_EXISTS && error != ERROR_DUPLICATE_SERVICE_NAME)
            throw windows::WinError(error, "CreateServiceW(%1%)", "nix-daemon");

        auto existing = tryOpenService(scm.get(), kInstallAccess);
        if (!existing)
            throw Error("service '%1%' unexpectedly disappeared", "nix-daemon");
        service = std::move(*existing);

        if (!ChangeServiceConfigW(
                service.get(),
                SERVICE_NO_CHANGE,
                SERVICE_AUTO_START,
                SERVICE_ERROR_NORMAL,
                commandLine.data(),
                nullptr,
                nullptr,
                nullptr,
                L"LocalSystem",
                nullptr,
                kWindowsDaemonServiceName))
            throw windows::WinError("ChangeServiceConfigW");
    } else {
        created = true;
    }

    setServiceDescription(service.get());
    stopServiceIfRunning(service.get());
    startServiceIfNeeded(service.get());

    return InstallResult{
        .created = created,
        .configuredBinaryPath = queryServiceBinaryPath(service.get()),
    };
}

void installService(bool devMode)
{
    const auto setupState = windows::sandbox::setup::ensureSandboxSetup();
    const auto executablePath = getCurrentExecutablePath();
    const auto commandLine = makeServiceCommandLine(executablePath, devMode);
    const auto installResult = createOrUpdateService(commandLine);

    printInfo(
        "service %s (%s): %s",
        "nix-daemon",
        devMode ? "dev-mode" : "default",
        installResult.created ? "created" : "updated");
    printInfo("service binary path: %s", os_string_to_string(installResult.configuredBinaryPath));
    printInfo("service executable: %s", os_string_to_string(executablePath));
    printInfo("setup account: %s", os_string_to_string(setupState.identity.accountName));
    printInfo("setup account SID: %s", os_string_to_string(setupState.identity.sidString));
    printInfo("firewall rule: per-build only");
}

void uninstallService()
{
    auto scm = openServiceControlManager(SC_MANAGER_CONNECT);
    constexpr DWORD kUninstallAccess = SERVICE_QUERY_STATUS | SERVICE_STOP | DELETE;
    auto service = tryOpenService(scm.get(), kUninstallAccess);

    if (service) {
        stopServiceIfRunning(service->get());
        if (!DeleteService(service->get())) {
            const DWORD error = GetLastError();
            if (error != ERROR_SERVICE_MARKED_FOR_DELETE)
                throw windows::WinError(error, "DeleteService");
        }
        printInfo("service %s removed", "nix-daemon");
    } else {
        printInfo("service %s already absent", "nix-daemon");
    }

    windows::sandbox::setup::cleanupSandboxSetup();
    printInfo("sandbox setup state cleaned (builder user + firewall rule)");
    printInfo("no persistent deny ACL teardown is required; deny ACLs are per-build and cleaned with build state");
}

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

void runStdioConnection(TrustedFlag trusted)
{
    auto storeConfig = getServiceStoreConfig();
    auto store = storeConfig->openStore();
    store->init();
    daemon::processConnection(
        store, FdSource(getStandardInput()), FdSink(getStandardOutput()), trusted, daemon::NotRecursive);
}

int main_nix_daemon_windows(int argc, char ** argv)
{
    auto installServiceRequested = false;
    auto uninstallServiceRequested = false;
    auto resetRequested = false;
    auto serviceMainRequested = false;
    auto stdioRequested = false;
    auto foreground = false;
    auto devMode = false;
    std::optional<TrustedFlag> forcedTrust = std::nullopt;
    auto sawForceTrusted = false;
    auto sawForceUntrusted = false;

    parseCmdLine(argc, argv, [&](Strings::iterator & arg, const Strings::iterator & end) {
        if (*arg == "--daemon")
            ; // ignored for backwards compatibility
        else if (*arg == "--help")
            throw UsageError(
                "supported options: --service-main [--foreground], --stdio [--force-trusted|--force-untrusted], "
                "--install-service [--dev-mode], --uninstall-service, --reset [--dev-mode], --help, --version");
        else if (*arg == "--version")
            printVersion("nix-daemon-windows");
        else if (*arg == "--install-service")
            installServiceRequested = true;
        else if (*arg == "--uninstall-service")
            uninstallServiceRequested = true;
        else if (*arg == "--reset")
            resetRequested = true;
        else if (*arg == "--dev-mode")
            devMode = true;
        else if (*arg == "--service-main")
            serviceMainRequested = true;
        else if (*arg == "--stdio")
            stdioRequested = true;
        else if (*arg == "--force-trusted") {
            experimentalFeatureSettings.require(Xp::DaemonTrustOverride);
            forcedTrust = Trusted;
            sawForceTrusted = true;
        } else if (*arg == "--force-untrusted") {
            experimentalFeatureSettings.require(Xp::DaemonTrustOverride);
            forcedTrust = NotTrusted;
            sawForceUntrusted = true;
        } else if (*arg == "--foreground")
            foreground = true;
        else
            return false;
        return true;
    });

    const int selectedModes = static_cast<int>(installServiceRequested) + static_cast<int>(uninstallServiceRequested)
                              + static_cast<int>(resetRequested) + static_cast<int>(serviceMainRequested)
                              + static_cast<int>(stdioRequested);
    if (selectedModes == 0)
        throw UsageError(
            "missing operation: choose one of --service-main, --stdio, --install-service, --uninstall-service, or "
            "--reset");
    if (selectedModes > 1)
        throw UsageError(
            "options --service-main, --stdio, --install-service, --uninstall-service, and --reset are mutually "
            "exclusive");
    if (devMode && !(installServiceRequested || resetRequested))
        throw UsageError("--dev-mode is only valid with --install-service or --reset");
    if (foreground && !serviceMainRequested)
        throw UsageError("--foreground is only valid with --service-main");
    if (sawForceTrusted && sawForceUntrusted)
        throw UsageError("--force-trusted and --force-untrusted are mutually exclusive");
    if (forcedTrust && !stdioRequested)
        throw UsageError("--force-trusted and --force-untrusted are only valid with --stdio");

    if (installServiceRequested) {
        requireElevatedAdministrator("--install-service");
        installService(devMode);
    } else if (uninstallServiceRequested) {
        requireElevatedAdministrator("--uninstall-service");
        uninstallService();
    } else if (resetRequested) {
        requireElevatedAdministrator("--reset");
        uninstallService();
        installService(devMode);
    } else if (foreground) {
        runServiceMainForeground();
    } else if (stdioRequested) {
        runStdioConnection(forcedTrust.value_or(NotTrusted));
    } else {
        runServiceMain();
    }

    return 0;
}

} // namespace

static RegisterLegacyCommand r_nix_daemon_windows("nix-daemon-windows", main_nix_daemon_windows);
static RegisterLegacyCommand r_nix_daemon("nix-daemon", main_nix_daemon_windows);

} // namespace nix
