#include "process.hh"

#include "nix/util/environment-variables.hh"
#include "nix/util/error.hh"
#include "nix/util/os-string.hh"
#include "nix/util/windows-sandbox/desktop.hh"
#include "nix/util/windows-sandbox/users.hh"

#include <algorithm>
#include <array>
#include <cstddef>
#include <filesystem>
#include <limits>
#include <string>
#include <vector>

namespace nix::windows::sandbox::process {

namespace {

constexpr DWORD kCreateProcessFlags = CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED;
constexpr DWORD kJobLimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
constexpr DWORD kJobUiRestrictionFlags = JOB_OBJECT_UILIMIT_HANDLES | JOB_OBJECT_UILIMIT_GLOBALATOMS
                                         | JOB_OBJECT_UILIMIT_DESKTOP | JOB_OBJECT_UILIMIT_EXITWINDOWS
                                         | JOB_OBJECT_UILIMIT_READCLIPBOARD | JOB_OBJECT_UILIMIT_WRITECLIPBOARD
                                         | JOB_OBJECT_UILIMIT_SYSTEMPARAMETERS;

struct ScopedHandle
{
    HANDLE value = nullptr;

    ScopedHandle() = default;

    explicit ScopedHandle(HANDLE handle)
        : value(handle)
    {
    }

    ~ScopedHandle()
    {
        close();
    }

    ScopedHandle(const ScopedHandle &) = delete;
    ScopedHandle & operator=(const ScopedHandle &) = delete;

    ScopedHandle(ScopedHandle && other) noexcept
        : value(other.release())
    {
    }

    ScopedHandle & operator=(ScopedHandle && other) noexcept
    {
        if (this == &other)
            return *this;
        close();
        value = other.release();
        return *this;
    }

    [[nodiscard]] bool valid() const
    {
        return value != nullptr && value != INVALID_HANDLE_VALUE;
    }

    HANDLE release()
    {
        const HANDLE released = value;
        value = nullptr;
        return released;
    }

    void close()
    {
        if (valid())
            CloseHandle(value);
        value = nullptr;
    }
};

struct ProcThreadAttributeList
{
    std::vector<std::byte> storage;
    LPPROC_THREAD_ATTRIBUTE_LIST list = nullptr;
    std::vector<HANDLE> handles;

    explicit ProcThreadAttributeList(DWORD attributeCount)
    {
        SIZE_T size = 0;
        const BOOL preflight = InitializeProcThreadAttributeList(nullptr, attributeCount, 0, &size);
        if (preflight != FALSE || GetLastError() != ERROR_INSUFFICIENT_BUFFER || size == 0)
            throw windows::WinError("windows sandbox process: InitializeProcThreadAttributeList preflight");

        storage.resize(size);
        list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
        if (!InitializeProcThreadAttributeList(list, attributeCount, 0, &size))
            throw windows::WinError("windows sandbox process: InitializeProcThreadAttributeList");
    }

    ~ProcThreadAttributeList()
    {
        if (list)
            DeleteProcThreadAttributeList(list);
    }

    ProcThreadAttributeList(const ProcThreadAttributeList &) = delete;
    ProcThreadAttributeList & operator=(const ProcThreadAttributeList &) = delete;

    void setHandleList(std::vector<HANDLE> handleList)
    {
        handles = std::move(handleList);
        if (!UpdateProcThreadAttribute(
                list,
                0,
                PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                handles.data(),
                handles.size() * sizeof(HANDLE),
                nullptr,
                nullptr))
            throw windows::WinError(
                "windows sandbox process: UpdateProcThreadAttribute(PROC_THREAD_ATTRIBUTE_HANDLE_LIST)");
    }
};

void ensureValidStdioHandle(HANDLE handle, std::string_view label)
{
    if (handle == nullptr || handle == INVALID_HANDLE_VALUE)
        throw Error("windows sandbox process: %1% is invalid", label);
}

ScopedHandle duplicateInheritable(HANDLE source, std::string_view label)
{
    ensureValidStdioHandle(source, label);

    HANDLE duplicate = nullptr;
    if (!DuplicateHandle(GetCurrentProcess(), source, GetCurrentProcess(), &duplicate, 0, TRUE, DUPLICATE_SAME_ACCESS))
        throw windows::WinError("windows sandbox process: DuplicateHandle(%1%)", label);

    return ScopedHandle(duplicate);
}

void configureJobLimits(HANDLE jobHandle)
{
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = kJobLimitFlags;
    if (!SetInformationJobObject(jobHandle, JobObjectExtendedLimitInformation, &limits, sizeof(limits)))
        throw windows::WinError("windows sandbox process: SetInformationJobObject(JobObjectExtendedLimitInformation)");

    JOBOBJECT_BASIC_UI_RESTRICTIONS uiRestrictions{};
    uiRestrictions.UIRestrictionsClass = kJobUiRestrictionFlags;
    if (!SetInformationJobObject(jobHandle, JobObjectBasicUIRestrictions, &uiRestrictions, sizeof(uiRestrictions))) {
        const DWORD error = GetLastError();
        if (error != ERROR_ACCESS_DENIED && error != ERROR_NOT_SUPPORTED)
            throw windows::WinError(
                error, "windows sandbox process: SetInformationJobObject(JobObjectBasicUIRestrictions)");
    }
}

std::wstring copyCommandLine(std::wstring_view commandLine)
{
    std::wstring copied(commandLine);
    copied.push_back(L'\0');
    return copied;
}

[[noreturn]] void throwCreateProcessError(
    DWORD errorCode,
    std::wstring_view commandLine,
    const std::filesystem::path & workingDirectory,
    std::string_view api)
{
    throw windows::WinError(
        errorCode,
        "windows sandbox process: %1% failed (cmd=%2%, cwd=%3%)",
        api,
        os_string_to_string(commandLine),
        workingDirectory.string());
}

} // namespace

static SpawnedProcess spawnAsBuilderImpl(
    std::wstring_view commandLine,
    const std::filesystem::path & workingDirectory,
    const StdioHandles & stdio,
    const OsStringMap * environment)
{
    if (commandLine.empty())
        throw Error("windows sandbox process: command line must not be empty");

    const auto identity = users::resolveBuilderUser();
    const auto password = users::recoverBuilderPassword();
    desktop::grantDefaultDesktopAccess(identity.sidString);

    ScopedHandle token;
    if (!LogonUserW(
            L"nix-builder", L".", password.c_str(), LOGON32_LOGON_BATCH, LOGON32_PROVIDER_DEFAULT, &token.value))
        throw windows::WinError("windows sandbox process: LogonUserW(nix-builder)");

    auto stdinForChild = duplicateInheritable(stdio.stdinHandle, "stdin");
    auto stdoutForChild = duplicateInheritable(stdio.stdoutHandle, "stdout");
    auto stderrForChild = duplicateInheritable(stdio.stderrHandle, "stderr");

    std::vector<HANDLE> inheritableHandles;
    inheritableHandles.reserve(3);
    for (HANDLE handle : {stdinForChild.value, stdoutForChild.value, stderrForChild.value}) {
        if (std::find(inheritableHandles.begin(), inheritableHandles.end(), handle) == inheritableHandles.end())
            inheritableHandles.push_back(handle);
    }
    if (inheritableHandles.empty())
        throw Error("windows sandbox process: empty inherited stdio handle list");

    ProcThreadAttributeList attributeList(1);
    attributeList.setHandleList(inheritableHandles);

    STARTUPINFOEXW startupInfo{};
    startupInfo.StartupInfo.cb = sizeof(startupInfo);
    startupInfo.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    startupInfo.StartupInfo.hStdInput = stdinForChild.value;
    startupInfo.StartupInfo.hStdOutput = stdoutForChild.value;
    startupInfo.StartupInfo.hStdError = stderrForChild.value;
    startupInfo.StartupInfo.lpDesktop = nullptr;
    startupInfo.lpAttributeList = attributeList.list;

    ScopedHandle job(CreateJobObjectW(nullptr, nullptr));
    if (!job.valid())
        throw windows::WinError("windows sandbox process: CreateJobObjectW");
    configureJobLimits(job.value);

    PROCESS_INFORMATION processInfo{};
    std::wstring mutableCommandLine = copyCommandLine(commandLine);
    std::wstring workingDirectoryW = workingDirectory.wstring();
    LPWSTR mutableCommandLineBuffer = mutableCommandLine.data();
    LPCWSTR workingDirectoryPointer = workingDirectoryW.empty() ? nullptr : workingDirectoryW.c_str();
    OsString environmentBlock;
    LPVOID environmentPointer = nullptr;
    if (environment != nullptr) {
        environmentBlock = createWindowsEnvironmentBlock(*environment);
        environmentPointer = environmentBlock.data();
    }

    const BOOL createdWithCreateProcessAsUser = CreateProcessAsUserW(
        token.value,
        nullptr,
        mutableCommandLineBuffer,
        nullptr,
        nullptr,
        TRUE,
        kCreateProcessFlags,
        environmentPointer,
        workingDirectoryPointer,
        &startupInfo.StartupInfo,
        &processInfo);

    if (!createdWithCreateProcessAsUser) {
        const DWORD createError = GetLastError();
        if (createError != ERROR_PRIVILEGE_NOT_HELD)
            throwCreateProcessError(createError, commandLine, workingDirectory, "CreateProcessAsUserW");

        mutableCommandLine = copyCommandLine(commandLine);
        mutableCommandLineBuffer = mutableCommandLine.data();
        if (!CreateProcessWithTokenW(
                token.value,
                0,
                nullptr,
                mutableCommandLineBuffer,
                kCreateProcessFlags,
                environmentPointer,
                workingDirectoryPointer,
                &startupInfo.StartupInfo,
                &processInfo)) {
            const DWORD fallbackError = GetLastError();
            if (fallbackError != ERROR_INVALID_PARAMETER)
                throwCreateProcessError(fallbackError, commandLine, workingDirectory, "CreateProcessWithTokenW");

            STARTUPINFOW fallbackStartupInfo = startupInfo.StartupInfo;
            fallbackStartupInfo.cb = sizeof(fallbackStartupInfo);
            mutableCommandLine = copyCommandLine(commandLine);
            mutableCommandLineBuffer = mutableCommandLine.data();
            if (!CreateProcessWithTokenW(
                    token.value,
                    0,
                    nullptr,
                    mutableCommandLineBuffer,
                    CREATE_UNICODE_ENVIRONMENT | CREATE_SUSPENDED,
                    environmentPointer,
                    workingDirectoryPointer,
                    &fallbackStartupInfo,
                    &processInfo))
                throwCreateProcessError(GetLastError(), commandLine, workingDirectory, "CreateProcessWithTokenW");
        }
    }

    ScopedHandle process(processInfo.hProcess);
    ScopedHandle thread(processInfo.hThread);

    if (!AssignProcessToJobObject(job.value, process.value)) {
        const DWORD assignError = GetLastError();
        TerminateProcess(process.value, 1);
        throw windows::WinError(assignError, "windows sandbox process: AssignProcessToJobObject");
    }

    const DWORD resumeResult = ResumeThread(thread.value);
    if (resumeResult == std::numeric_limits<DWORD>::max()) {
        const DWORD resumeError = GetLastError();
        TerminateProcess(process.value, 1);
        throw windows::WinError(resumeError, "windows sandbox process: ResumeThread");
    }

    SpawnedProcess spawned{
        .process = AutoCloseFD(process.release()),
        .thread = AutoCloseFD(thread.release()),
        .job = AutoCloseFD(job.release()),
        .processId = processInfo.dwProcessId,
    };

    return spawned;
}

SpawnedProcess spawnAsBuilder(
    std::wstring_view commandLine, const std::filesystem::path & workingDirectory, const StdioHandles & stdio)
{
    return spawnAsBuilderImpl(commandLine, workingDirectory, stdio, nullptr);
}

SpawnedProcess spawnAsBuilder(
    std::wstring_view commandLine,
    const std::filesystem::path & workingDirectory,
    const StdioHandles & stdio,
    const OsStringMap & environment)
{
    return spawnAsBuilderImpl(commandLine, workingDirectory, stdio, &environment);
}

DWORD waitForProcess(const SpawnedProcess & process)
{
    if (!process.process)
        throw Error("windows sandbox process: waitForProcess called with invalid process handle");

    const DWORD waitResult = WaitForSingleObject(process.process.get(), INFINITE);
    if (waitResult == WAIT_FAILED)
        throw windows::WinError("windows sandbox process: WaitForSingleObject(process)");
    if (waitResult != WAIT_OBJECT_0)
        throw Error("windows sandbox process: unexpected process wait status %1%", waitResult);

    DWORD exitCode = 0;
    if (!GetExitCodeProcess(process.process.get(), &exitCode))
        throw windows::WinError("windows sandbox process: GetExitCodeProcess");

    return exitCode;
}

bool terminateJob(const SpawnedProcess & process, UINT exitCode)
{
    if (!process.job)
        return false;
    return TerminateJobObject(process.job.get(), exitCode) != FALSE;
}

} // namespace nix::windows::sandbox::process
