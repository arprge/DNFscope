//! DNF/RPM domain layer for DNFscope.

pub const package = @import("package.zig");
pub const filters = @import("filters.zig");
pub const cache = @import("cache.zig");
pub const fingerprint_mod = @import("fingerprint.zig");
pub const history = @import("history.zig");
pub const reasons = @import("reasons.zig");
pub const repos = @import("repos.zig");
pub const deps = @import("deps.zig");
pub const rpm = @import("rpm.zig");

pub const Package = package.Package;
pub const ScanResult = package.ScanResult;
pub const freePackages = package.freePackages;

pub const Filters = filters.Filters;
pub const SortMode = filters.SortMode;
pub const KindFilter = filters.KindFilter;
pub const kind_count = filters.kind_count;
pub const kindOf = filters.kindOf;
pub const matches = filters.matches;
pub const comparePackages = filters.comparePackages;
pub const filterAndSort = filters.filterAndSort;

pub const cache_schema = cache.cache_schema;
pub const CacheFile = cache.CacheFile;
pub const readCache = cache.readCache;
pub const saveCache = cache.saveCache;

pub const fingerprint = fingerprint_mod.fingerprint;

pub const RepoMap = repos.RepoMap;
pub const loadInstalledRepos = repos.loadInstalledRepos;

pub const DependencyMode = deps.DependencyMode;
pub const DependencyResult = deps.DependencyResult;
pub const loadDependencies = deps.loadDependencies;

pub const buildPackages = rpm.buildPackages;

test {
    const t = @import("std").testing;
    t.refAllDecls(@This());
    t.refAllDecls(package);
    t.refAllDecls(filters);
    t.refAllDecls(cache);
    t.refAllDecls(fingerprint_mod);
    t.refAllDecls(history);
    t.refAllDecls(reasons);
    t.refAllDecls(repos);
    t.refAllDecls(deps);
    t.refAllDecls(rpm);
}
