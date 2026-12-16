const std = @import("std");
const git_store = @import("git_store.zig");

pub const FeaturesResult = struct {
    deps: [][]u8,
    build_tools: [][]u8,
    ci_cd: [][]u8,
    containerized: bool,
    python_env: ?[]u8,
    license: ?[]u8,

    pub fn deinit(self: *FeaturesResult, gpa: std.mem.Allocator) void {
        for (self.deps) |s| gpa.free(s);
        gpa.free(self.deps);
        for (self.build_tools) |s| gpa.free(s);
        gpa.free(self.build_tools);
        for (self.ci_cd) |s| gpa.free(s);
        gpa.free(self.ci_cd);
        if (self.python_env) |p| gpa.free(p);
        if (self.license) |l| gpa.free(l);
    }
};

fn hasEntry(entries: []const git_store.DirEntry, name: []const u8) bool {
    for (entries) |e| {
        if (std.mem.eql(u8, e.name, name)) return true;
    }
    return false;
}

fn hasExt(entries: []const git_store.DirEntry, ext: []const u8) bool {
    for (entries) |e| {
        if (std.mem.endsWith(u8, e.name, ext)) return true;
    }
    return false;
}

fn subExists(gpa: std.mem.Allocator, root: []const u8, rel: []const u8) bool {
    const p = git_store.joinPath(gpa, root, rel) catch return false;
    defer gpa.free(p);
    return git_store.statPath(p).exists;
}

fn appendUnique(gpa: std.mem.Allocator, list: *std.ArrayList([]u8), item: []const u8) void {
    const trimmed = std.mem.trim(u8, item, " \t\r\n\"'");
    if (trimmed.len == 0) return;
    for (list.items) |existing| {
        if (std.mem.eql(u8, existing, trimmed)) return;
    }
    const copy = gpa.dupe(u8, trimmed) catch return;
    list.append(gpa, copy) catch gpa.free(copy);
}

fn isNoiseDep(s: []const u8) bool {
    var low_buf: [128]u8 = undefined;
    const n = @min(s.len, low_buf.len);
    for (0..n) |i| {
        const ch = s[i];
        low_buf[i] = if (ch >= 'A' and ch <= 'Z') ch + 32 else ch;
    }
    const low = low_buf[0..n];
    if (low.len == 0 or std.mem.eql(u8, s, "PkgConfig")) return true;

    const noise_prefixes = [_][]const u8{
        "@types/",           "eslint",               "prettier",     "@babel/",    "vite-plugin",
        "husky",             "lint-staged",          "rimraf",       "typescript", "vitest",
        "jest",              "chai",                 "dotenv",       "jsdom",      "rewire",
        "kotlin-",           "kotlinx-",             "junit-",       "android-",   "androidx-",
        "org.junit.",        "org.jetbrains.kotlin", "com.android.", "gradle-",    "org.gradle.",
        "mockito-",          "hamcrest-",            "robolectric-", "annotation", "annotations",
        "symbol-processing", "lint-",                "test-",        "runner",     "espresso-",
        "bcpkix-",           "bcprov-",              "bctls-",       "com.",       "org.",
        "biz.",              "me.",                  "plugin",       "gradle",     "osgi",
        "native",            "jmh-",                 "easymock",     "mock-",      "parent-",
        "bom-",              "checkstyle",
    };
    for (noise_prefixes) |p| {
        if (std.mem.startsWith(u8, low, p)) return true;
    }
    const noise_substrs = [_][]const u8{
        "test", "plugin", "gradle", "mock", "jmh", "parent", "generator", "processor",
    };
    for (noise_substrs) |sub| {
        if (std.mem.indexOf(u8, low, sub) != null) return true;
    }
    return false;
}

fn extractBuildZigZon(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8)) void {
    const dep_pos = std.mem.indexOf(u8, content, ".dependencies") orelse return;
    const brace = std.mem.indexOfScalarPos(u8, content, dep_pos, '{') orelse return;
    var depth: usize = 0;
    var i = brace;
    while (i < content.len) : (i += 1) {
        const ch = content[i];
        if (ch == '{') {
            depth += 1;
        } else if (ch == '}') {
            depth -= 1;
            if (depth == 0) break;
        } else if (depth == 1 and ch == '.') {
            const start = i + 1;
            var end = start;
            while (end < content.len and (std.ascii.isAlphanumeric(content[end]) or content[end] == '_' or content[end] == '-')) : (end += 1) {}
            if (end > start) {
                appendUnique(gpa, deps, content[start..end]);
                i = end - 1;
            }
        }
    }
}

fn extractCargoToml(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8)) void {
    var in_deps = false;
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (line[0] == '[') {
            in_deps = std.mem.eql(u8, line, "[dependencies]") or
                std.mem.eql(u8, line, "[dev-dependencies]") or
                std.mem.eql(u8, line, "[build-dependencies]") or
                (std.mem.startsWith(u8, line, "[target.") and
                    (std.mem.endsWith(u8, line, ".dependencies]") or
                        std.mem.endsWith(u8, line, ".dev-dependencies]") or
                        std.mem.endsWith(u8, line, ".build-dependencies]")));
            continue;
        }
        if (in_deps) {
            if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
                const name = std.mem.trim(u8, line[0..eq], " \t\"'");
                if (name.len > 0) appendUnique(gpa, deps, name);
            }
        }
    }
}

fn extractJsonDepsObject(gpa: std.mem.Allocator, content: []const u8, section: []const u8, deps: *std.ArrayList([]u8), skip_php: bool) void {
    var pat_buf: [64]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{section}) catch return;
    var search_from: usize = 0;
    while (std.mem.indexOfPos(u8, content, search_from, pat)) |pos| {
        search_from = pos + pat.len;
        var p = search_from;
        while (p < content.len and (content[p] == ' ' or content[p] == '\t' or content[p] == '\r' or content[p] == '\n')) : (p += 1) {}
        if (p >= content.len or content[p] != ':') continue;
        p += 1;
        while (p < content.len and (content[p] == ' ' or content[p] == '\t' or content[p] == '\r' or content[p] == '\n')) : (p += 1) {}
        if (p >= content.len or content[p] != '{') continue;

        var depth: usize = 0;
        var in_str = false;
        var str_start: usize = 0;
        var expect_key = true;
        while (p < content.len) : (p += 1) {
            const ch = content[p];
            if (in_str) {
                if (ch == '\\') {
                    p += 1;
                    continue;
                }
                if (ch == '"') {
                    in_str = false;
                    if (depth == 1 and expect_key) {
                        const key = content[str_start..p];
                        if (!(skip_php and std.mem.eql(u8, key, "php"))) {
                            const final_name = if (skip_php) blk: {
                                if (std.mem.lastIndexOfScalar(u8, key, '/')) |sl| break :blk key[sl + 1 ..];
                                break :blk key;
                            } else key;
                            appendUnique(gpa, deps, final_name);
                        }
                        expect_key = false;
                    }
                }
                continue;
            }
            if (ch == '"') {
                in_str = true;
                str_start = p + 1;
            } else if (ch == '{') {
                depth += 1;
                if (depth == 1) expect_key = true;
            } else if (ch == '}') {
                depth -= 1;
                if (depth == 0) break;
            } else if (ch == ',' and depth == 1) {
                expect_key = true;
            }
        }
    }
}

fn extractGoMod(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8)) void {
    var in_req = false;
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (std.mem.startsWith(u8, line, "require (")) {
            in_req = true;
            continue;
        }
        if (in_req and std.mem.startsWith(u8, line, ")")) {
            in_req = false;
            continue;
        }
        var mod_path: ?[]const u8 = null;
        if (in_req and line.len > 0 and line[0] != '/') {
            var it = std.mem.tokenizeAny(u8, line, " \t");
            mod_path = it.next();
        } else if (std.mem.startsWith(u8, line, "require ")) {
            var it = std.mem.tokenizeAny(u8, line["require ".len..], " \t");
            mod_path = it.next();
        }
        if (mod_path) |mp| {
            var parts: [16][]const u8 = undefined;
            var n: usize = 0;
            var pit = std.mem.splitScalar(u8, mp, '/');
            while (pit.next()) |seg| {
                if (n < parts.len) {
                    parts[n] = seg;
                    n += 1;
                }
            }
            if (n > 0) {
                var name = parts[n - 1];
                if (name.len > 1 and name[0] == 'v' and std.ascii.isDigit(name[1]) and n >= 2) {
                    name = parts[n - 2];
                }
                appendUnique(gpa, deps, name);
            }
        }
    }
}

fn extractRequirementsTxt(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8)) void {
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#' or line[0] == '-') continue;
        const end = std.mem.indexOfAny(u8, line, "<>=!~;[ ") orelse line.len;
        if (end > 0) appendUnique(gpa, deps, line[0..end]);
    }
}

fn extractPyprojectToml(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8), has_poetry: bool) void {
    var in_poetry = false;
    var in_proj_deps = false;
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (line[0] == '[') {
            in_poetry = has_poetry and std.mem.eql(u8, line, "[tool.poetry.dependencies]");
            in_proj_deps = false;
            continue;
        }
        if (in_poetry) {
            if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
                const name = std.mem.trim(u8, line[0..eq], " \t\"'");
                if (name.len > 0 and !std.mem.eql(u8, name, "python")) appendUnique(gpa, deps, name);
            }
            continue;
        }
        if (std.mem.startsWith(u8, line, "dependencies") and std.mem.indexOfScalar(u8, line, '[') != null) {
            in_proj_deps = true;
        }
        if (in_proj_deps) {
            var pos: usize = 0;
            while (std.mem.indexOfScalarPos(u8, line, pos, '"')) |q1| {
                const q2 = std.mem.indexOfScalarPos(u8, line, q1 + 1, '"') orelse break;
                const spec = line[q1 + 1 .. q2];
                const end = std.mem.indexOfAny(u8, spec, "<>=!~;[ ") orelse spec.len;
                if (end > 0) appendUnique(gpa, deps, spec[0..end]);
                pos = q2 + 1;
            }
            if (std.mem.indexOfScalar(u8, line, ']') != null) in_proj_deps = false;
        }
    }
}

fn extractFlakeNix(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8)) void {
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (std.mem.startsWith(u8, line, "inputs.")) {
            const rest = line["inputs.".len..];
            const end = std.mem.indexOfAny(u8, rest, ".= \t") orelse continue;
            const name = rest[0..end];
            if (name.len > 0 and !std.mem.eql(u8, name, "nixpkgs")) appendUnique(gpa, deps, name);
        }
    }
}

fn extractCMake(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8)) void {
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (std.ascii.startsWithIgnoreCase(line, "find_package")) {
            const p1 = std.mem.indexOfScalar(u8, line, '(') orelse continue;
            const p2 = std.mem.indexOfScalarPos(u8, line, p1 + 1, ')') orelse continue;
            var it = std.mem.tokenizeAny(u8, line[p1 + 1 .. p2], " \t");
            const name = it.next() orelse continue;
            if (name.len > 0 and name[0] != '$') appendUnique(gpa, deps, name);
        }
    }
}

fn extractGemfile(gpa: std.mem.Allocator, content: []const u8, deps: *std.ArrayList([]u8)) void {
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (std.mem.startsWith(u8, line, "gem ")) {
            var it = std.mem.tokenizeAny(u8, line[4..], " \t,");
            const tok = it.next() orelse continue;
            const name = std.mem.trim(u8, tok, "'\"");
            if (name.len > 0) appendUnique(gpa, deps, name);
        }
    }
}

pub fn detectLicenseText(content: []const u8) []const u8 {
    var buf: [4096]u8 = undefined;
    const n = @min(content.len, buf.len);
    for (0..n) |i| {
        const ch = content[i];
        buf[i] = if (ch >= 'A' and ch <= 'Z') ch + 32 else ch;
    }
    const low = buf[0..n];

    if (std.mem.indexOf(u8, low, "gnu lesser general public license") != null) {
        if (std.mem.indexOf(u8, low, "version 3") != null) return "LGPL-3.0";
        if (std.mem.indexOf(u8, low, "version 2.1") != null) return "LGPL-2.1";
        return "LGPL";
    }
    if (std.mem.indexOf(u8, low, "gnu affero general public license") != null) {
        if (std.mem.indexOf(u8, low, "version 3") != null) return "AGPL-3.0";
        return "AGPL";
    }
    if (std.mem.indexOf(u8, low, "gnu general public license") != null) {
        if (std.mem.indexOf(u8, low, "version 3") != null) return "GPL-3.0";
        if (std.mem.indexOf(u8, low, "version 2") != null) return "GPL-2.0";
        return "GPL";
    }
    if (std.mem.indexOf(u8, low, "apache license") != null and std.mem.indexOf(u8, low, "2.0") != null) {
        return "Apache-2.0";
    }
    if (std.mem.indexOf(u8, low, "mit license") != null or
        (std.mem.indexOf(u8, low, "permission is hereby granted, free of charge") != null))
    {
        return "MIT";
    }
    if (std.mem.indexOf(u8, low, "no express or implied licenses to any party's patent rights") != null) {
        return "BSD-3-Clause-Clear";
    }
    if (std.mem.indexOf(u8, low, "neither the name of") != null and
        std.mem.indexOf(u8, low, "nor the names of its contributors") != null)
    {
        return "BSD-3-Clause";
    }
    if (std.mem.indexOf(u8, low, "redistributions of source code must retain the above copyright") != null) {
        return "BSD-2-Clause";
    }
    if (std.mem.indexOf(u8, low, "mozilla public license") != null and std.mem.indexOf(u8, low, "2.0") != null) {
        return "MPL-2.0";
    }
    if (std.mem.indexOf(u8, low, "isc license") != null or
        std.mem.indexOf(u8, low, "permission to use, copy, modify, and/or distribute this software") != null)
    {
        return "ISC";
    }
    if (std.mem.indexOf(u8, low, "unlicense") != null or
        std.mem.indexOf(u8, low, "public domain") != null)
    {
        return "Unlicense";
    }
    if (std.mem.indexOf(u8, low, "creative commons") != null and std.mem.indexOf(u8, low, "cc0") != null) {
        return "CC0-1.0";
    }
    if (std.mem.indexOf(u8, low, "zlib") != null and std.mem.indexOf(u8, low, "altered source versions") != null) {
        return "Zlib";
    }
    if (std.mem.indexOf(u8, low, "boost software license") != null) {
        return "BSL-1.0";
    }
    return "Custom";
}

pub fn detectFeatures(gpa: std.mem.Allocator, root_path: []const u8, max_deps: u32) !FeaturesResult {
    const entries = git_store.listDir(gpa, root_path);
    defer git_store.freeDirEntries(gpa, entries);

    var deps: std.ArrayList([]u8) = .empty;
    errdefer {
        for (deps.items) |s| gpa.free(s);
        deps.deinit(gpa);
    }
    var build_tools: std.ArrayList([]u8) = .empty;
    errdefer {
        for (build_tools.items) |s| gpa.free(s);
        build_tools.deinit(gpa);
    }
    var ci_cd: std.ArrayList([]u8) = .empty;
    errdefer {
        for (ci_cd.items) |s| gpa.free(s);
        ci_cd.deinit(gpa);
    }

    if (subExists(gpa, root_path, ".github/workflows")) appendUnique(gpa, &ci_cd, "GitHub Actions");
    if (hasEntry(entries, ".gitlab-ci.yml")) appendUnique(gpa, &ci_cd, "GitLab CI");
    if (hasEntry(entries, "Jenkinsfile") or hasEntry(entries, "jenkins")) appendUnique(gpa, &ci_cd, "Jenkins");
    if (hasEntry(entries, ".travis.yml")) appendUnique(gpa, &ci_cd, "Travis CI");
    if (subExists(gpa, root_path, ".circleci/config.yml")) appendUnique(gpa, &ci_cd, "CircleCI");
    if (hasEntry(entries, "azure-pipelines.yml") or hasEntry(entries, "azure-pipelines.yaml")) appendUnique(gpa, &ci_cd, "Azure Pipelines");
    if (hasEntry(entries, "bitbucket-pipelines.yml")) appendUnique(gpa, &ci_cd, "Bitbucket Pipelines");
    if (subExists(gpa, root_path, ".buildkite/pipeline.yml") or subExists(gpa, root_path, ".buildkite/pipeline.yaml")) appendUnique(gpa, &ci_cd, "Buildkite");
    if (hasEntry(entries, "pipeline.json")) appendUnique(gpa, &ci_cd, "AWS CodePipeline");
    if (hasEntry(entries, ".woodpecker.yml") or hasEntry(entries, ".woodpecker")) appendUnique(gpa, &ci_cd, "Woodpecker");
    if (subExists(gpa, root_path, ".forgejo/workflows")) appendUnique(gpa, &ci_cd, "Forgejo Actions");
    if (subExists(gpa, root_path, ".gitea/workflows")) appendUnique(gpa, &ci_cd, "Gitea Actions");

    const containerized = hasEntry(entries, "Dockerfile") or
        hasEntry(entries, "Containerfile") or
        hasEntry(entries, "docker-compose.yml") or
        hasEntry(entries, "docker-compose.yaml") or
        hasEntry(entries, "compose.yml") or
        hasEntry(entries, "compose.yaml");

    if (hasEntry(entries, "build.zig") or hasEntry(entries, "build.zig.zon")) appendUnique(gpa, &build_tools, "zig");
    if (hasEntry(entries, "Cargo.toml")) appendUnique(gpa, &build_tools, "cargo");
    if (hasEntry(entries, "bun.lock") or hasEntry(entries, "bun.lockb")) {
        appendUnique(gpa, &build_tools, "bun");
    } else if (hasEntry(entries, "pnpm-lock.yaml")) {
        appendUnique(gpa, &build_tools, "pnpm");
    } else if (hasEntry(entries, "yarn.lock")) {
        appendUnique(gpa, &build_tools, "yarn");
    } else if (hasEntry(entries, "package.json")) {
        appendUnique(gpa, &build_tools, "npm");
    }
    if (hasEntry(entries, "go.mod")) appendUnique(gpa, &build_tools, "go");
    if (hasEntry(entries, "flake.nix") or hasEntry(entries, "default.nix")) appendUnique(gpa, &build_tools, "nix");
    if (hasEntry(entries, "CMakeLists.txt")) appendUnique(gpa, &build_tools, "cmake");
    if (hasEntry(entries, "Makefile") or hasEntry(entries, "GNUmakefile") or hasEntry(entries, "BSDmakefile")) appendUnique(gpa, &build_tools, "make");
    if (hasEntry(entries, "meson.build")) appendUnique(gpa, &build_tools, "meson");
    if (hasEntry(entries, "WORKSPACE") or hasEntry(entries, "MODULE.bazel")) appendUnique(gpa, &build_tools, "bazel");
    if (hasEntry(entries, "build.gradle") or hasEntry(entries, "build.gradle.kts")) appendUnique(gpa, &build_tools, "gradle");
    if (hasEntry(entries, "pom.xml")) appendUnique(gpa, &build_tools, "maven");
    if (hasEntry(entries, "uv.lock")) {
        appendUnique(gpa, &build_tools, "uv");
    } else if (hasEntry(entries, "poetry.lock")) {
        appendUnique(gpa, &build_tools, "poetry");
    } else if (hasEntry(entries, "Pipfile.lock") or hasEntry(entries, "Pipfile")) {
        appendUnique(gpa, &build_tools, "pipenv");
    } else if (hasEntry(entries, "requirements.txt") or hasEntry(entries, "setup.py") or hasEntry(entries, "pyproject.toml")) {
        appendUnique(gpa, &build_tools, "pip");
    }
    if (hasEntry(entries, "composer.json")) appendUnique(gpa, &build_tools, "composer");
    if (hasEntry(entries, "Gemfile")) appendUnique(gpa, &build_tools, "bundler");
    if (hasEntry(entries, "pubspec.yaml")) appendUnique(gpa, &build_tools, "pub");
    if (hasExt(entries, ".csproj") or hasExt(entries, ".fsproj") or hasExt(entries, ".sln")) appendUnique(gpa, &build_tools, "dotnet");

    var python_env: ?[]u8 = null;
    if (hasEntry(entries, "uv.lock")) {
        python_env = try gpa.dupe(u8, "uv");
    } else if (hasEntry(entries, "poetry.lock")) {
        python_env = try gpa.dupe(u8, "Poetry");
    } else if (hasEntry(entries, "Pipfile.lock")) {
        python_env = try gpa.dupe(u8, "Pipenv");
    } else if (hasEntry(entries, "requirements.txt") or hasEntry(entries, "setup.py") or hasEntry(entries, "pyproject.toml")) {
        python_env = try gpa.dupe(u8, "pip");
    } else if (hasEntry(entries, "venv") or hasEntry(entries, ".venv")) {
        python_env = try gpa.dupe(u8, "venv");
    } else if (hasEntry(entries, "environment.yml") or hasEntry(entries, "env") or hasEntry(entries, ".env")) {
        python_env = try gpa.dupe(u8, "conda");
    }
    errdefer if (python_env) |p| gpa.free(p);

    if (hasEntry(entries, "build.zig.zon")) {
        const p = try git_store.joinPath(gpa, root_path, "build.zig.zon");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractBuildZigZon(gpa, c, &deps);
        }
    }
    if (hasEntry(entries, "Cargo.toml")) {
        const p = try git_store.joinPath(gpa, root_path, "Cargo.toml");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractCargoToml(gpa, c, &deps);
        }
    }
    if (hasEntry(entries, "package.json")) {
        const p = try git_store.joinPath(gpa, root_path, "package.json");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractJsonDepsObject(gpa, c, "dependencies", &deps, false);
            extractJsonDepsObject(gpa, c, "devDependencies", &deps, false);
        }
        const mono = [_][]const u8{ "packages", "apps", "workspaces", "modules" };
        for (mono) |mdir| {
            if (hasEntry(entries, mdir)) {
                const sub = git_store.joinPath(gpa, root_path, mdir) catch continue;
                defer gpa.free(sub);
                const sub_ents = git_store.listDir(gpa, sub);
                defer git_store.freeDirEntries(gpa, sub_ents);
                for (sub_ents) |se| {
                    if (!se.is_dir) continue;
                    const pkg_path = std.fmt.allocPrint(gpa, "{s}/{s}/package.json", .{ sub, se.name }) catch continue;
                    defer gpa.free(pkg_path);
                    if (git_store.readFileAlloc(gpa, pkg_path, 256 * 1024)) |c| {
                        defer gpa.free(c);
                        extractJsonDepsObject(gpa, c, "dependencies", &deps, false);
                        extractJsonDepsObject(gpa, c, "devDependencies", &deps, false);
                    }
                }
            }
        }
    }
    if (hasEntry(entries, "go.mod")) {
        const p = try git_store.joinPath(gpa, root_path, "go.mod");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractGoMod(gpa, c, &deps);
        }
    }
    if (hasEntry(entries, "composer.json")) {
        const p = try git_store.joinPath(gpa, root_path, "composer.json");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractJsonDepsObject(gpa, c, "require", &deps, true);
            extractJsonDepsObject(gpa, c, "require-dev", &deps, true);
        }
    }
    if (hasEntry(entries, "requirements.txt")) {
        const p = try git_store.joinPath(gpa, root_path, "requirements.txt");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractRequirementsTxt(gpa, c, &deps);
        }
    }
    if (hasEntry(entries, "pyproject.toml")) {
        const p = try git_store.joinPath(gpa, root_path, "pyproject.toml");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractPyprojectToml(gpa, c, &deps, hasEntry(entries, "poetry.lock"));
        }
    }
    if (hasEntry(entries, "Gemfile")) {
        const p = try git_store.joinPath(gpa, root_path, "Gemfile");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractGemfile(gpa, c, &deps);
        }
    }
    if (hasEntry(entries, "CMakeLists.txt")) {
        const p = try git_store.joinPath(gpa, root_path, "CMakeLists.txt");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractCMake(gpa, c, &deps);
        }
    }
    if (hasEntry(entries, "flake.nix")) {
        const p = try git_store.joinPath(gpa, root_path, "flake.nix");
        defer gpa.free(p);
        if (git_store.readFileAlloc(gpa, p, 256 * 1024)) |c| {
            defer gpa.free(c);
            extractFlakeNix(gpa, c, &deps);
        }
    }

    var filtered: std.ArrayList([]u8) = .empty;
    errdefer {
        for (filtered.items) |s| gpa.free(s);
        filtered.deinit(gpa);
    }
    for (deps.items) |d| {
        if (isNoiseDep(d)) {
            gpa.free(d);
        } else {
            try filtered.append(gpa, d);
        }
    }
    deps.deinit(gpa);

    std.mem.sort([]u8, filtered.items, {}, struct {
        fn less(_: void, a: []u8, b: []u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.less);

    const keep = @min(filtered.items.len, max_deps);
    for (filtered.items[keep..]) |s| gpa.free(s);
    filtered.shrinkAndFree(gpa, keep);

    var license: ?[]u8 = null;
    for (entries) |e| {
        if (!e.is_file) continue;
        var lbuf: [64]u8 = undefined;
        const n = @min(e.name.len, lbuf.len);
        for (0..n) |i| {
            const ch = e.name[i];
            lbuf[i] = if (ch >= 'A' and ch <= 'Z') ch + 32 else ch;
        }
        const low = lbuf[0..n];
        if (std.mem.indexOf(u8, low, "license") != null or
            std.mem.indexOf(u8, low, "licence") != null or
            std.mem.indexOf(u8, low, "copying") != null or
            std.mem.indexOf(u8, low, "unlicense") != null)
        {
            const lp = try git_store.joinPath(gpa, root_path, e.name);
            defer gpa.free(lp);
            if (git_store.readFileAlloc(gpa, lp, 64 * 1024)) |lc| {
                defer gpa.free(lc);
                license = try gpa.dupe(u8, detectLicenseText(lc));
                break;
            }
        }
    }

    return .{
        .deps = try filtered.toOwnedSlice(gpa),
        .build_tools = try build_tools.toOwnedSlice(gpa),
        .ci_cd = try ci_cd.toOwnedSlice(gpa),
        .containerized = containerized,
        .python_env = python_env,
        .license = license,
    };
}

test "detectLicenseText identifies common licenses" {
    try std.testing.expectEqualStrings("BSD-3-Clause-Clear", detectLicenseText("NO EXPRESS OR IMPLIED LICENSES TO ANY PARTY'S PATENT RIGHTS"));
    try std.testing.expectEqualStrings("MIT", detectLicenseText("Permission is hereby granted, free of charge, to any person"));
    try std.testing.expectEqualStrings("GPL-3.0", detectLicenseText("GNU GENERAL PUBLIC LICENSE\nVersion 3, 29 June 2007"));
}

test "extractors parse Cargo.toml and build.zig.zon" {
    var deps: std.ArrayList([]u8) = .empty;
    defer {
        for (deps.items) |s| std.testing.allocator.free(s);
        deps.deinit(std.testing.allocator);
    }
    extractCargoToml(std.testing.allocator, "[dependencies]\nclap = \"4.4\"\nserde = \"1.0\"\n", &deps);
    try std.testing.expectEqual(@as(usize, 2), deps.items.len);
    try std.testing.expectEqualStrings("clap", deps.items[0]);

    extractBuildZigZon(std.testing.allocator, ".{\n .dependencies = .{\n .zstd = .{}, .httpz = .{}\n }\n}", &deps);
    try std.testing.expectEqual(@as(usize, 4), deps.items.len);
}
