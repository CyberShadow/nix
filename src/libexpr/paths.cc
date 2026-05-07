#include "nix/store/store-api.hh"
#include "nix/expr/eval.hh"
#include "nix/util/mounted-source-accessor.hh"
#include "nix/fetchers/fetch-to-store.hh"

#include <cctype>
#include <vector>

namespace nix {

namespace {

#ifdef _WIN32
static bool isWindowsDriveRoot(std::string_view rootName)
{
    return rootName.size() == 2 && std::isalpha(static_cast<unsigned char>(rootName[0])) && rootName[1] == ':';
}

static std::string stripWindowsExtendedPrefix(std::string_view path)
{
    if (path.size() >= 7 && (path.starts_with("\\\\?\\") || path.starts_with("//?/"))
        && std::isalpha(static_cast<unsigned char>(path[4])) && path[5] == ':' && (path[6] == '\\' || path[6] == '/'))
        return std::string(path.substr(4));
    return std::string(path);
}
#endif

static CanonPath rootPathToCanonical(std::string_view path)
{
#ifdef _WIN32
    auto nativePath = absPath(std::filesystem::path{stripWindowsExtendedPrefix(path)});
#else
    auto nativePath = absPath(std::filesystem::path{std::string(path)});
#endif

#ifdef _WIN32
    auto rootName = nativePath.root_name().string();
    if (isWindowsDriveRoot(rootName)) {
        std::vector<std::string> logicalPath;
        logicalPath.emplace_back(std::move(rootName));
        for (const auto & component : nativePath.relative_path()) {
            auto segment = component.string();
            if (!segment.empty())
                logicalPath.emplace_back(std::move(segment));
        }
        return CanonPath(logicalPath);
    }
#endif

    return CanonPath(nativePath.string());
}

} // namespace

SourcePath EvalState::rootPath(CanonPath path)
{
    return {rootFS, std::move(path)};
}

SourcePath EvalState::rootPath(std::string_view path)
{
    /* FIXME: Move this out of EvalState, since it's using native
       std::filesystem::path and current working directory. */
    return {rootFS, rootPathToCanonical(path)};
}

SourcePath EvalState::storePath(const StorePath & path)
{
    return {rootFS, CanonPath{store->printStorePath(path)}};
}

void EvalState::ensureLazyPathCopied(const StorePath & path)
{
    if (settings.isReadOnly())
        return;

    auto mount = storeFS->getMount(CanonPath(store->printStorePath(path)));
    if (!mount)
        return;

    /* TODO: We could memoise this in-memory if necessary. */
    auto storePath = fetchToStore(
        fetchSettings,
        *store,
        SourcePath{ref(mount)},
        /* Force a copy. mountInput does a dryRun to just calculate the storePath and narHash. */
        FetchMode::Copy,
        path.name());

    /* Catch hash mismatches more loudly. This is more likely caused by unsound
       caching of different accessor types that fetch the same repo with
       the same git revision, but with different kinds of accessors (think
       tarball-based fetchers vs local/remote git accessors). */
    if (storePath != path) {
        panic(fmt(
            "hashed store path computed by the evaluator ('%1%') does not match what was computed when copying to the store ('%2%'), this is a bug",
            store->printStorePath(path),
            store->printStorePath(storePath)));
    }
}

void EvalState::ensureLazyPathsCopied(const NixStringContext & context)
{
    for (const auto & c : context)
        if (auto * o = std::get_if<NixStringContextElem::Opaque>(&c.raw))
            /* TODO: This could be done in parallel. */
            ensureLazyPathCopied(o->path);
}

StorePath
EvalState::mountInput(fetchers::Input & input, const fetchers::Input & originalInput, ref<SourceAccessor> accessor)
{
    /* To mount the input, dryRun is sufficient. We still compute the narHash (to check for mismatches) and the store
       path to figure out where to mount it. TODO: This could be relaxed in the future by making outPath and narHash
       lazier. Good code that doesn't do `toString ./.` or otherwise inspects the outPath string and only uses it for
       doing relative imports does not even require computing the store path. That is a big invasive change though and
       would require having a special "LazyStorePathString" thunk. narHash also doesn't need to be computed eagerly in
       case it's not actually specified (like during local development with a dirty tree) - in that case narHash could
       also become a lazy app/thunk that shares the state with the storePath delayed computation. */
    auto [storePath, narHash] = fetchToStore2(fetchSettings, *store, accessor, FetchMode::DryRun, input.getName());

    allowPath(storePath); // FIXME: should just whitelist the entire virtual store

    storeFS->mount(CanonPath(store->printStorePath(storePath)), accessor);

    input.attrs.insert_or_assign("narHash", narHash.to_string(HashFormat::SRI, true));

    if (originalInput.getNarHash() && narHash != *originalInput.getNarHash())
        throw Error(
            (unsigned int) 102,
            "NAR hash mismatch in input '%s', expected '%s' but got '%s'",
            originalInput.to_string(),
            narHash.to_string(HashFormat::SRI, true),
            originalInput.getNarHash()->to_string(HashFormat::SRI, true));

    return storePath;
}

} // namespace nix
