const std = @import("std");
const types = @import("types.zig");
const util = @import("util.zig");
const git_store = @import("git_store.zig");
const git_scan = @import("git_scan.zig");
const git_detect = @import("git_detect.zig");

pub const GitData = struct {
    gpa: std.mem.Allocator,
    abs_root: []u8,
    repo_name: []u8,
    is_git: bool,
    repo: ?git_store.GitRepoResult,
    pending: git_store.DiffCounts,
    scan: git_scan.ScanResult,
    features: git_detect.FeaturesResult,
    module_time_ms: [types.GitModule.count]f64,

    pub fn deinit(self: *GitData) void {
        self.gpa.free(self.abs_root);
        self.gpa.free(self.repo_name);
        if (self.repo) |*r| r.deinit(self.gpa);
        self.scan.deinit(self.gpa);
        self.features.deinit(self.gpa);
        self.gpa.destroy(self);
    }

    pub fn repoName(self: *const GitData) []const u8 {
        return self.repo_name;
    }

    pub fn branchName(self: *const GitData) []const u8 {
        if (self.repo) |*r| return r.branch;
        return "";
    }

    pub fn primaryLangKey(self: *const GitData) []const u8 {
        return self.scan.primary_lang_key;
    }
};

fn modEnabled(settings: *const types.Settings, m: types.GitModule) bool {
    return settings.git.module_enabled[@intCast(@backingInt(m))];
}

fn setModTime(data: *GitData, m: types.GitModule, ms: f64) void {
    data.module_time_ms[@intCast(@backingInt(m))] = ms;
}

pub fn collectGitData(gpa: std.mem.Allocator, settings: *const types.Settings) !*GitData {
    const raw_path = types.cstrSlice(&settings.git.path);
    const target_path = if (raw_path.len > 0) raw_path else ".";

    const abs_target = git_store.resolveAbsPath(gpa, target_path) orelse
        try gpa.dupe(u8, target_path);
    errdefer gpa.free(abs_target);

    const t_disc0 = util.nowMs();
    var paths_opt = git_store.discoverRepo(gpa, abs_target);
    defer if (paths_opt) |*p| p.deinit(gpa);
    const t_refs_ms = util.nowMs() - t_disc0;

    const abs_root = if (paths_opt) |*p|
        try gpa.dupe(u8, p.work_tree)
    else
        try gpa.dupe(u8, abs_target);
    gpa.free(abs_target);
    errdefer gpa.free(abs_root);

    const base = util.basename(std.mem.trimEnd(u8, abs_root, "/\\"));
    const repo_name = try gpa.dupe(u8, if (base.len > 0) base else "repo");
    errdefer gpa.free(repo_name);

    const need_commits = modEnabled(settings, .commits) or
        modEnabled(settings, .created) or
        modEnabled(settings, .updated) or
        modEnabled(settings, .authors) or
        modEnabled(settings, .contributors) or
        modEnabled(settings, .activity);
    const need_pending = modEnabled(settings, .pending);
    const need_features = modEnabled(settings, .deps) or
        modEnabled(settings, .build) or
        modEnabled(settings, .ci) or
        modEnabled(settings, .docker) or
        modEnabled(settings, .python) or
        modEnabled(settings, .license);

    var store_opt: ?git_store.ObjectStore = null;
    defer if (store_opt) |*s| s.deinit();

    var repo_res: ?git_store.GitRepoResult = null;
    errdefer if (repo_res) |*r| r.deinit(gpa);

    var t_commits_ms: f64 = 0;
    if (paths_opt) |*paths| {
        const t_c0 = util.nowMs();
        store_opt = try git_store.ObjectStore.init(gpa, paths.common_dir);
        repo_res = try git_store.collectRepoMetadata(
            gpa,
            paths,
            &store_opt.?,
            settings.git.max_commits,
            settings.git.max_authors,
            need_commits or need_pending,
        );
        t_commits_ms = util.nowMs() - t_c0;
    }

    var parsed_idx: ?git_store.ParsedIndex = null;
    defer if (parsed_idx) |*idx| idx.deinit(gpa);
    var use_fast_index = false;
    if (need_pending and paths_opt != null and repo_res != null) {
        parsed_idx = git_store.loadParsedIndex(gpa, paths_opt.?.git_dir);
        if (parsed_idx) |*idx| {
            use_fast_index = git_store.indexMatchesHeadTree(idx, repo_res.?.head_tree_oid);
        }
    }

    const t_scan0 = util.nowMs();
    const common_dir_slice: ?[]const u8 = if (paths_opt) |*p| p.common_dir else null;
    const fast_idx_ptr: ?*const git_store.ParsedIndex = if (use_fast_index) &parsed_idx.? else null;
    const need_rels = need_pending and paths_opt != null and !use_fast_index;
    var scan_res = try git_scan.scanRepoEx(gpa, abs_root, common_dir_slice, fast_idx_ptr, need_rels);
    errdefer scan_res.deinit(gpa);
    const t_scan_ms = util.nowMs() - t_scan0;

    var pending_res = git_store.DiffCounts{};
    var t_pending_ms: f64 = 0;
    if (need_pending and paths_opt != null and store_opt != null and repo_res != null) {
        const t_p0 = util.nowMs();
        if (use_fast_index) {
            const dirty = try gpa.alloc([]const u8, scan_res.dirty_paths.len);
            defer gpa.free(dirty);
            for (scan_res.dirty_paths, 0..) |dp, i| dirty[i] = dp;
            pending_res = git_store.computePendingFromScan(
                gpa,
                &paths_opt.?,
                &store_opt.?,
                &parsed_idx.?,
                scan_res.seen_slots,
                dirty,
                scan_res.untracked_added,
            );
        } else {
            const rels = try gpa.alloc([]const u8, scan_res.rel_paths.len);
            defer gpa.free(rels);
            for (scan_res.rel_paths, 0..) |rp, i| rels[i] = rp;
            pending_res = git_store.computePendingDiff(gpa, &paths_opt.?, &store_opt.?, repo_res.?.head_tree_oid, rels);
        }
        t_pending_ms = util.nowMs() - t_p0;
    }

    var feat_res: git_detect.FeaturesResult = .{
        .deps = &.{},
        .build_tools = &.{},
        .ci_cd = &.{},
        .containerized = false,
        .python_env = null,
        .license = null,
    };
    var t_feat_ms: f64 = 0;
    if (need_features) {
        const t_f0 = util.nowMs();
        feat_res = try git_detect.detectFeatures(gpa, abs_root, settings.git.max_deps);
        t_feat_ms = util.nowMs() - t_f0;
    }

    const out = try gpa.create(GitData);
    out.* = .{
        .gpa = gpa,
        .abs_root = abs_root,
        .repo_name = repo_name,
        .is_git = paths_opt != null,
        .repo = repo_res,
        .pending = pending_res,
        .scan = scan_res,
        .features = feat_res,
        .module_time_ms = @splat(0.0),
    };

    setModTime(out, .project, t_refs_ms);
    setModTime(out, .version, t_refs_ms);
    setModTime(out, .repo, t_refs_ms);
    setModTime(out, .commits, t_commits_ms);
    setModTime(out, .created, t_commits_ms);
    setModTime(out, .updated, t_commits_ms);
    setModTime(out, .authors, t_commits_ms);
    setModTime(out, .contributors, t_commits_ms);
    setModTime(out, .languages, t_scan_ms);
    setModTime(out, .loc, t_scan_ms);
    setModTime(out, .size, t_scan_ms);
    setModTime(out, .pending, t_pending_ms);
    setModTime(out, .deps, t_feat_ms);
    setModTime(out, .build, t_feat_ms);
    setModTime(out, .ci, t_feat_ms);
    setModTime(out, .docker, t_feat_ms);
    setModTime(out, .python, t_feat_ms);
    setModTime(out, .license, t_feat_ms);

    return out;
}

test "collectGitData runs cleanly on current repository" {
    var settings: types.Settings = undefined;
    types.initSettings(&settings, ".");
    settings.git.enabled = true;
    const gd = try collectGitData(std.testing.allocator, &settings);
    defer gd.deinit();

    try std.testing.expect(gd.is_git);
    try std.testing.expect(gd.scan.total_code > 0);
    try std.testing.expect(gd.repo.?.commits_count > 0);
}
