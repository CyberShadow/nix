#include "nix/store/build/windows-derivation-builder.hh"

#include "nix/store/build/build-output-registration.hh"
#include "nix/store/build/derivation-building-misc.hh"
#include "nix/store/globals.hh"
#include "nix/util/environment-variables.hh"
#include "nix/util/error.hh"
#include "nix/util/file-system.hh"
#include "nix/util/os-string.hh"
#include "nix/util/strings.hh"
#include "nix/util/util.hh"
#include "nix/util/windows-async-pipe.hh"
#include "nix/util/windows-sandbox/acl.hh"
#include "nix/util/windows-sandbox/desktop.hh"
#include "nix/util/windows-sandbox/firewall.hh"
#include "nix/util/windows-sandbox/users.hh"

#include <filesystem>
#include <set>

namespace nix::windows {

namespace {

AutoCloseFD openNul()
{
    AutoCloseFD nul = CreateFileW(
        L"NUL",
        GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        0,
        nullptr);
    if (!nul)
        throw WinError("WindowsDerivationBuilder: opening NUL");
    return nul;
}

std::string getSystemDrive()
{
    wchar_t path[MAX_PATH];
    const UINT length = GetSystemWindowsDirectoryW(path, MAX_PATH);
    if (length == 0)
        throw WinError("getting the system Windows directory");
    if (length >= MAX_PATH)
        throw Error("the system Windows directory exceeds MAX_PATH");
    return std::filesystem::path{std::wstring_view{path, length}}.root_name().string();
}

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

std::string trimWindowsMessage(std::string message)
{
    while (!message.empty() && (message.back() == '\r' || message.back() == '\n'))
        message.pop_back();
    return message;
}

bool isFlatFileOutput(const DerivationOutput & output)
{
    return std::visit(
        overloaded{
            [](const DerivationOutput::CAFixed & dof) {
                return dof.ca.method.getFileIngestionMethod() == FileIngestionMethod::Flat;
            },
            [](const DerivationOutput::CAFloating & dof) {
                return dof.method.getFileIngestionMethod() == FileIngestionMethod::Flat;
            },
            [](const DerivationOutput::Impure & doi) {
                return doi.method.getFileIngestionMethod() == FileIngestionMethod::Flat;
            },
            [](const auto &) { return false; },
        },
        output.raw);
}

} // namespace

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
    if (drv.isBuiltin())
        throw UnimplementedError("builtin derivation builders are not supported on Windows in M3");
}

WindowsDerivationBuilder::~WindowsDerivationBuilder() {}

void WindowsDerivationBuilder::cleanupOnDestruction() noexcept
{
    try {
        killChild();
    } catch (...) {
        ignoreExceptionInDestructor();
    }
    try {
        closeLogResources();
    } catch (...) {
        ignoreExceptionInDestructor();
    }
    try {
        uninstallFirewallRule();
    } catch (...) {
        ignoreExceptionInDestructor();
    }
    try {
        revertTmpAcl();
    } catch (...) {
        ignoreExceptionInDestructor();
    }
    try {
        cleanupTmpDir(!finishedSuccessfully);
    } catch (...) {
        ignoreExceptionInDestructor();
    }
}

std::optional<MuxablePipePollState::CommChannel> WindowsDerivationBuilder::startBuild()
{
    resolveBuilderUser();
    createTmpDir();
    prepareScratchOutputs();
    prepareFlatScratchOutputs();
    initEnv();

    // Current M3/M4 behavior keeps spawnAsBuilder() even when sandboxing is disabled.
    grantBuilderAccessToTmp();
    denySystemDirsToBuilder();
    grantWinstaDesktopAccess();
    if (useSandbox && !drvOptions.noChroot)
        installFirewallRule();

    if (ioport == INVALID_HANDLE_VALUE)
        throw Error("WindowsDerivationBuilder requires a valid Worker IOCP handle");

    miscMethods->openLogFile();
    logFileOpen = true;

    stdioPipe = std::make_unique<windows::AsyncPipe>();
    stdioPipe->createAsyncPipe(ioport);
    stdinHandle = openNul();

    spawnBuilder();

    buildResult.startTime = time(nullptr);
    return stdioPipe.get();
}

Descriptor WindowsDerivationBuilder::logDescriptor() const
{
    return stdioPipe ? stdioPipe->readSide.get() : INVALID_DESCRIPTOR;
}

SingleDrvOutputs WindowsDerivationBuilder::unprepareBuild()
{
    const DWORD exitCode = waitForBuilderExit();

    buildResult.timesBuilt++;
    buildResult.stopTime = time(nullptr);

    if (!childTerminatedNotified) {
        miscMethods->childTerminated();
        childTerminatedNotified = true;
    }

    closeLogResources();
    uninstallFirewallRule();
    revertTmpAcl();

    if (exitCode != 0) {
        cleanupTmpDir(true);
        throw BuilderFailureError{
            BuildResult::Failure::PermanentFailure,
            static_cast<int>(exitCode),
            formatWindowsExitMessage(exitCode),
        };
    }

    auto builtOutputs = registerBuildOutputs(
        BuildOutputContext{
            .store = store,
            .drvPath = drvPath,
            .drv = drv,
            .drvOptions = drvOptions,
            .inputPaths = inputPaths,
            .initialOutputs = initialOutputs,
            .buildMode = buildMode,
            .scratchOutputs = scratchOutputs,
            .redirectedOutputs = redirectedOutputs,
            .inputRewrites = inputRewrites,
            .outputRewrites = outputRewrites,
            .buildResult = buildResult,
            .realPathInHost =
                [this](const std::filesystem::path & path) {
                    return store.toRealPath(store.parseStorePath(path.string()));
                },
            .createTempDirInStore = [this]() { return store.createTempDirInStore(); },
            .needsHashRewrite = true,
            .addedPaths = {},
            .handleDiffHook =
                [](const std::filesystem::path &, const std::filesystem::path &) {
                    throw UnimplementedError("Windows diff hooks are not supported in M3");
                },
        });

    finishedSuccessfully = true;
    cleanupTmpDir(false);
    return builtOutputs;
}

bool WindowsDerivationBuilder::killChild()
{
    if (!child)
        return false;

    sandbox::process::terminateJob(*child, 1);
    try {
        (void) sandbox::process::waitForProcess(*child);
    } catch (...) {
        ignoreExceptionExceptInterrupt();
    }
    child.reset();

    if (!childTerminatedNotified) {
        miscMethods->childTerminated();
        childTerminatedNotified = true;
    }

    if (stdioPipe)
        stdioPipe->close();
    return true;
}

void WindowsDerivationBuilder::resolveBuilderUser()
{
    auto identity = sandbox::users::ensureBuilderUser();
    builderUser.accountName = std::move(identity.accountName);
    builderUser.sidString = std::move(identity.sidString);
}

void WindowsDerivationBuilder::createTmpDir()
{
    auto buildDir = store.config->getBuildDir();
    createDirs(buildDir);
    topTmpDir = createTempDir(buildDir, "nix", 0700);
    tmpDir = topTmpDir;
}

void WindowsDerivationBuilder::prepareScratchOutputs()
{
    for (auto & [outputName, status] : initialOutputs) {
        auto scratchPath = !status.known                                       ? makeFallbackPath(outputName)
                           : !status.known->isPresent()                        ? status.known->path
                           : buildMode != bmRepair && !status.known->isValid() ? status.known->path
                                                                               : makeFallbackPath(status.known->path);
        scratchOutputs.insert_or_assign(outputName, scratchPath);
        inputRewrites[hashPlaceholder(outputName)] = store.printStorePath(scratchPath);

        if (!status.known)
            continue;

        auto fixedFinalPath = status.known->path;
        if (fixedFinalPath == scratchPath)
            continue;

        deletePath(store.printStorePath(scratchPath));
        inputRewrites[std::string{fixedFinalPath.hashPart()}] = std::string{scratchPath.hashPart()};
        redirectedOutputs.insert_or_assign(std::move(fixedFinalPath), std::move(scratchPath));
    }
}

void WindowsDerivationBuilder::prepareFlatScratchOutputs()
{
    for (const auto & [outputName, output] : drv.outputs) {
        if (!isFlatFileOutput(output))
            continue;
        auto scratchPath = get(scratchOutputs, outputName);
        assert(scratchPath);
        auto realPath = store.toRealPath(*scratchPath);
        deletePath(realPath);
        writeFile(realPath, "", 0666, FsSync::No, FinalSymlink::DontFollow);
    }
}

void WindowsDerivationBuilder::initEnv()
{
    env.clear();

    env["PATH"] = "/path-not-set";
    // Windows expands the default ProgramData location via %SystemDrive%.
    env["SystemDrive"] = getSystemDrive();
    env["HOME"] = (tmpDir / "homeless-shelter").string();
    env["NIX_STORE"] = store.config->realStoreDir.get().string();
    env["NIX_BUILD_CORES"] = fmt(
        "%d",
        settings.getLocalSettings().buildCores ? settings.getLocalSettings().buildCores : settings.getDefaultCores());

    for (const auto & [name, info] : desugaredEnv.variables)
        env[name] = info.prependBuildDirectory ? (tmpDir / info.value).string() : info.value;

    for (const auto & [name, scratchPath] : scratchOutputs)
        env[name] = store.toRealPath(scratchPath).string();

    for (const auto & [fileName, value] : desugaredEnv.extraFiles)
        writeBuilderFile(fileName, toBuilderPathIfStorePath(rewriteStrings(value, inputRewrites)));

    env["NIX_BUILD_TOP"] = tmpDir.string();
    env["TMPDIR"] = env["TEMPDIR"] = env["TMP"] = env["TEMP"] = tmpDir.string();
    env["PWD"] = tmpDir.string();

    if (drv.type().isFixed())
        env["NIX_OUTPUT_CHECKED"] = "1";

    if (!drv.type().isSandboxed()) {
        auto & impureEnv = localSettings.impureEnv.get();
        if (!impureEnv.empty())
            experimentalFeatureSettings.require(Xp::ConfigurableImpureEnv);

        for (auto & i : drvOptions.impureEnvVars) {
            auto envVar = impureEnv.find(i);
            env[i] = envVar != impureEnv.end() ? envVar->second : getEnv(i).value_or("");
        }
    }

    env["NIX_LOG_FD"] = "2";
    env["TERM"] = "xterm-256color";
}

void WindowsDerivationBuilder::grantBuilderAccessToTmp()
{
    const auto tmpMask = FILE_GENERIC_READ | FILE_GENERIC_WRITE | FILE_GENERIC_EXECUTE;
    savedAcls.push_back(sandbox::acl::grantSidPathAccess(builderUser.sidString, tmpDir, tmpMask, true));

    const auto scratchParentMask = FILE_GENERIC_READ | FILE_GENERIC_WRITE;
    const auto scratchFileMask = FILE_GENERIC_READ | FILE_GENERIC_WRITE | DELETE;
    std::set<std::filesystem::path> grantedScratchParents;
    for (const auto & [outputName, scratchPath] : scratchOutputs) {
        auto scratchParent = store.toRealPath(scratchPath).parent_path();
        if (grantedScratchParents.insert(scratchParent).second)
            savedAcls.push_back(
                sandbox::acl::grantSidPathAccess(builderUser.sidString, scratchParent, scratchParentMask, false));

        auto output = get(drv.outputs, outputName);
        assert(output);
        if (isFlatFileOutput(*output)) {
            auto scratchFile = store.toRealPath(scratchPath);
            savedAcls.push_back(
                sandbox::acl::grantSidPathAccess(builderUser.sidString, scratchFile, scratchFileMask, false));
        }
    }
}

void WindowsDerivationBuilder::denySystemDirsToBuilder()
{
    if (!useSandbox)
        return;
    savedAcls.push_back(sandbox::acl::denySidPathWrite(builderUser.sidString, "C:\\Windows\\Temp"));
}

void WindowsDerivationBuilder::grantWinstaDesktopAccess()
{
    if (!useSandbox)
        return;
    sandbox::desktop::grantDefaultDesktopAccess(builderUser.sidString);
}

void WindowsDerivationBuilder::installFirewallRule()
{
    sandbox::firewall::installNixBuilderFirewallRule(builderUser.sidString);
    firewallRuleInstalled = true;
}

void WindowsDerivationBuilder::closeLogResources()
{
    if (stdioPipe) {
        stdioPipe->close();
        stdioPipe.reset();
    }
    stdinHandle.close();

    if (logFileOpen) {
        miscMethods->closeLogFile();
        logFileOpen = false;
    }
}

void WindowsDerivationBuilder::spawnBuilder()
{
    if (!stdioPipe || !stdioPipe->writeSide || !stdinHandle)
        throw Error("WindowsDerivationBuilder stdio was not initialized before spawn");

    OsStringMap environment;
    for (auto & [name, value] : env) {
        auto rewrittenValue = rewriteStrings(value, inputRewrites);
        auto hostValue = toBuilderPathIfStorePath(rewrittenValue);
        environment.insert_or_assign(string_to_os_string(name), string_to_os_string(hostValue));
    }

    child = sandbox::process::spawnAsBuilder(
        makeBuilderCommandLine(),
        tmpDir,
        sandbox::process::StdioHandles{
            .stdinHandle = stdinHandle.get(),
            .stdoutHandle = stdioPipe->writeSide.get(),
            .stderrHandle = stdioPipe->writeSide.get(),
        },
        environment);

    stdioPipe->writeSide.close();
    stdinHandle.close();
}

DWORD WindowsDerivationBuilder::waitForBuilderExit()
{
    if (!child)
        throw Error("WindowsDerivationBuilder has no active child process to wait for");
    const auto exitCode = sandbox::process::waitForProcess(*child);
    child.reset();
    return exitCode;
}

void WindowsDerivationBuilder::cleanupTmpDir(bool keepOnFailure)
{
    if (topTmpDir.empty())
        return;

    if (keepOnFailure && settings.keepFailed && !drv.isBuiltin())
        printError("note: keeping build directory %s", PathFmt(tmpDir));
    else {
        if (!keepOnFailure) {
            for (auto & [_, scratchPath] : redirectedOutputs)
                deletePath(store.toRealPath(scratchPath));
        }
        deletePath(topTmpDir);
    }

    topTmpDir.clear();
    tmpDir.clear();
}

void WindowsDerivationBuilder::uninstallFirewallRule()
{
    if (!firewallRuleInstalled)
        return;
    sandbox::firewall::removeNixBuilderFirewallRule();
    firewallRuleInstalled = false;
}

void WindowsDerivationBuilder::revertTmpAcl()
{
    for (auto it = savedAcls.rbegin(); it != savedAcls.rend(); ++it) {
        try {
            sandbox::acl::revertAcl(*it);
        } catch (...) {
            ignoreExceptionExceptInterrupt();
        }
    }
    savedAcls.clear();
}

void WindowsDerivationBuilder::writeBuilderFile(const std::string & name, std::string_view contents)
{
    auto relPath = CanonPath::fromFilename(name);
    auto path = tmpDir / relPath.rel();
    writeFile(path, contents, 0666, FsSync::No, FinalSymlink::DontFollow);
}

std::wstring WindowsDerivationBuilder::makeBuilderCommandLine()
{
    auto builderPath = toBuilderPathIfStorePath(drv.builder);
    std::wstring command = windowsEscapeArg(string_to_os_string(builderPath));
    for (auto & arg : drv.args) {
        command.push_back(L' ');
        auto rewrittenArg = rewriteStrings(arg, inputRewrites);
        command += windowsEscapeArg(string_to_os_string(toBuilderPathIfStorePath(rewrittenArg)));
    }
    return command;
}

StorePath WindowsDerivationBuilder::makeFallbackPath(OutputNameView outputName)
{
    auto pathType = "rewrite:" + std::string(drvPath.to_string()) + ":name:" + std::string(outputName);
    return store.makeStorePath(pathType, Hash(HashAlgorithm::SHA256), outputPathName(drv.name, outputName));
}

StorePath WindowsDerivationBuilder::makeFallbackPath(const StorePath & path)
{
    auto pathType = "rewrite:" + std::string(drvPath.to_string()) + ":" + std::string(path.to_string());
    return store.makeStorePath(pathType, Hash(HashAlgorithm::SHA256), path.name());
}

std::string WindowsDerivationBuilder::toBuilderPathIfStorePath(const std::string & value) const
{
    if (auto storePath = store.maybeParseStorePath(value))
        return store.toRealPath(*storePath).string();

    const auto & logicalStoreDir = store.storeDir;
    if (logicalStoreDir.empty())
        return value;
    const auto realStoreDir = store.config->realStoreDir.get();
    const auto realStoreDirString = realStoreDir.string();

    auto isDelimiter = [](char c) {
        return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '"' || c == '\'' || c == ';' || c == ':'
               || c == ',' || c == '(' || c == ')' || c == '[' || c == ']' || c == '{' || c == '}';
    };

    auto maybeRewriteToken = [&](std::string_view token) -> std::optional<std::string> {
        if (token == logicalStoreDir)
            return realStoreDirString;
        for (const auto & prefix : {logicalStoreDir + "/", logicalStoreDir + "\\"}) {
            if (!hasPrefix(token, prefix))
                continue;
            std::string tail(token.substr(prefix.size()));
            std::replace(tail.begin(), tail.end(), '\\', '/');
            return (realStoreDir / std::filesystem::path(tail)).string();
        }
        return std::nullopt;
    };

    std::string rewritten;
    rewritten.reserve(value.size());
    size_t cursor = 0;
    while (cursor < value.size()) {
        size_t tokenStart = cursor;
        while (tokenStart < value.size() && isDelimiter(value[tokenStart]))
            tokenStart++;
        rewritten.append(value, cursor, tokenStart - cursor);
        if (tokenStart == value.size())
            break;

        size_t tokenEnd = tokenStart;
        while (tokenEnd < value.size() && !isDelimiter(value[tokenEnd]))
            tokenEnd++;

        std::string_view token(value.data() + tokenStart, tokenEnd - tokenStart);
        if (auto converted = maybeRewriteToken(token))
            rewritten += *converted;
        else
            rewritten.append(token.data(), token.size());
        cursor = tokenEnd;
    }

    return rewritten;
}

std::string WindowsDerivationBuilder::formatWindowsExitMessage(DWORD exitCode)
{
    std::string message = fmt("\nWindows builder exit code %u", static_cast<unsigned int>(exitCode));
    if (exitCode & 0x80000000U)
        message += fmt(" (0x%08X)", static_cast<unsigned int>(exitCode));

    LPWSTR formatted = nullptr;
    const auto flags = FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS;
    const auto length = FormatMessageW(
        flags,
        nullptr,
        exitCode,
        MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
        reinterpret_cast<LPWSTR>(&formatted),
        0,
        nullptr);
    if (length != 0 && formatted) {
        std::wstring_view text(formatted, length);
        auto rendered = trimWindowsMessage(os_string_to_string(text));
        if (!rendered.empty())
            message += fmt(": %s", rendered);
    }
    if (formatted)
        LocalFree(formatted);

    return message;
}

} // namespace nix::windows
