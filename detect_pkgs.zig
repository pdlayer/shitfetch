const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_rpm = @import("detect_rpm.zig");

const c = if (builtin.os.tag == .windows) struct {
    const INVALID_HANDLE_VALUE: *anyopaque = @ptrFromInt(std.math.maxInt(usize));
    const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
    const WIN32_FIND_DATAA = extern struct {
        dwFileAttributes: u32,
        ftCreationTime: [2]u32,
        ftLastAccessTime: [2]u32,
        ftLastWriteTime: [2]u32,
        nFileSizeHigh: u32,
        nFileSizeLow: u32,
        dwReserved0: u32,
        dwReserved1: u32,
        cFileName: [260]u8,
        cAlternateFileName: [14]u8,
    };
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "kernel32" fn FindFirstFileA(lpFileName: [*:0]const u8, lpFindFileData: *WIN32_FIND_DATAA) callconv(.winapi) *anyopaque;
    extern "kernel32" fn FindNextFileA(hFindFile: *anyopaque, lpFindFileData: *WIN32_FIND_DATAA) callconv(.winapi) c_int;
    extern "kernel32" fn FindClose(hFindFile: *anyopaque) callconv(.winapi) c_int;
} else struct {
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn mkdir(path: [*:0]const u8, mode: u32) c_int;
    extern "c" fn mmap(addr: ?*anyopaque, length: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) ?*anyopaque;
    extern "c" fn munmap(addr: *anyopaque, length: usize) c_int;
    const PROT_READ: c_int = 1;
    const MAP_PRIVATE: c_int = 2;
    const DT_DIR: u8 = 4;
    const DT_UNKNOWN: u8 = 0;
};

fn getenvSlice(name: [*:0]const u8) ?[]const u8 {
    const p = c.getenv(name) orelse return null;
    const s = std.mem.span(p);
    return if (s.len > 0) s else null;
}

fn appendPkgSegment(dst: []u8, segment: []const u8) bool {
    const have = types.cstrSlice(dst).len;
    if (have == 0) {
        types.copyZ(dst, segment);
        return segment.len > 0;
    }
    if (have + 2 + segment.len >= dst.len) return false;
    dst[have] = ',';
    dst[have + 1] = ' ';
    @memcpy(dst[have + 2 .. have + 2 + segment.len], segment);
    dst[have + 2 + segment.len] = 0;
    return true;
}

fn appendPkgCount(packages: []u8, label: []const u8, count: i32) bool {
    if (count <= 0) return false;
    var seg: [64]u8 = undefined;
    const s = types.bufPrintZ(&seg, "{d} ({s})", .{ count, label });
    _ = appendPkgSegment(packages, s);
    return true;
}

// --- Windows implementation ---

fn countDirsWin(path: []const u8) i32 {
    if (builtin.os.tag != .windows or path.len == 0) return -1;
    var pat_buf: [types.max_path]u8 = undefined;
    const pat = types.bufPrintZ(&pat_buf, "{s}\\*", .{path});
    var fd: c.WIN32_FIND_DATAA = undefined;
    const h = c.FindFirstFileA(pat_buf[0..pat.len :0], &fd);
    if (h == c.INVALID_HANDLE_VALUE) return -1;
    defer _ = c.FindClose(h);
    var count: i32 = 0;
    while (true) {
        if (fd.cFileName[0] != '.' and (fd.dwFileAttributes & c.FILE_ATTRIBUTE_DIRECTORY) != 0) {
            count += 1;
        }
        if (c.FindNextFileA(h, &fd) == 0) break;
    }
    return count;
}

fn countCygwinDb(path: [*:0]const u8) i32 {
    const fp = c.fopen(path, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [256]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const line = types.cstrSlice(&line_buf);
        if (line.len == 0 or line[0] == '\r' or line[0] == '\n') continue;
        if (std.mem.startsWith(u8, line, "INSTALLED.DB")) continue;
        count += 1;
    }
    return count;
}

// --- POSIX / Linux implementation ---

const FileMeta = struct {
    dev: u64,
    ino: u64,
    size: u64,
    mtime_sec: i64,
    mtime_nsec: i64,
    is_reg: bool,
    is_dir: bool,
};

fn statMeta(path: []const u8) ?FileMeta {
    if (builtin.os.tag == .windows) return null;
    if (path.len == 0 or path.len >= types.max_path) return null;
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;

    if (builtin.os.tag == .linux) {
        var stx: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zbuf[0..path.len :0], 0, .{
            .TYPE = true,
            .INO = true,
            .SIZE = true,
            .MTIME = true,
        }, &stx)) != .SUCCESS) return null;
        const ftype = stx.mode & 0o170000;
        // Compose dev from major/minor identically to linux makedev
        const dev: u64 = (@as(u64, stx.dev_major) << 32) | @as(u64, stx.dev_minor);
        return .{
            .dev = dev,
            .ino = stx.ino,
            .size = stx.size,
            .mtime_sec = stx.mtime.sec,
            .mtime_nsec = stx.mtime.nsec,
            .is_reg = ftype == 0o100000,
            .is_dir = ftype == 0o040000,
        };
    }

    if (comptime builtin.os.tag == .macos) {
        var st: std.c.Stat = undefined;
        if (util.posix.stat(zbuf[0..path.len :0], &st) != 0) return null;
        if (st.size < 0) return null;
        const ftype = @as(u32, @intCast(st.mode)) & 0o170000;
        return .{
            .dev = @bitCast(@as(i64, st.dev)),
            .ino = @intCast(st.ino),
            .size = @intCast(st.size),
            .mtime_sec = @intCast(st.mtimespec.sec),
            .mtime_nsec = @intCast(st.mtimespec.nsec),
            .is_reg = ftype == 0o100000,
            .is_dir = ftype == 0o040000,
        };
    }
    return null;
}

const pkg_cache_magic: u32 = 0x434B5053;
const pkg_cache_ver: u32 = 2;
const pkg_cache_slots: usize = 16;

const PkgCacheEntry = extern struct {
    path_hash: u64,
    dev: u64,
    ino: u64,
    size: u64,
    mtime_sec: i64,
    mtime_nsec: i64,
    count: i32,
    pad: u32,
};

const PkgCacheFile = extern struct {
    magic: u32,
    version: u32,
    count: u32,
    pad: u32,
    entries: [pkg_cache_slots]PkgCacheEntry,
};

var g_pkg_cache: PkgCacheFile = std.mem.zeroes(PkgCacheFile);
var g_pkg_cache_loaded: bool = false;
var g_pkg_cache_dirty: bool = false;

fn pkgHashPath(s: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    for (s) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

fn pkgCachePaths(dir_buf: []u8, file_buf: []u8) ?struct { dir: []const u8, file: []const u8 } {
    const dir = if (getenvSlice("XDG_CACHE_HOME")) |xdg|
        types.bufPrintZ(dir_buf, "{s}/shitfetch", .{xdg})
    else if (getenvSlice("HOME")) |home|
        types.bufPrintZ(dir_buf, "{s}/.cache/shitfetch", .{home})
    else
        return null;
    if (dir.len == 0) return null;
    const file = types.bufPrintZ(file_buf, "{s}/pkgs.cache", .{dir});
    if (file.len == 0) return null;
    return .{ .dir = dir, .file = file };
}

fn pkgCacheLoad() void {
    g_pkg_cache_loaded = true;
    g_pkg_cache_dirty = false;
    g_pkg_cache = std.mem.zeroes(PkgCacheFile);
    g_pkg_cache.magic = pkg_cache_magic;
    g_pkg_cache.version = pkg_cache_ver;

    if (builtin.os.tag == .windows) return;
    var dir_buf: [types.max_path]u8 = undefined;
    var file_buf: [types.max_path]u8 = undefined;
    const paths = pkgCachePaths(&dir_buf, &file_buf) orelse return;
    const fd = c.open(file_buf[0..paths.file.len :0], util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) return;
    defer _ = c.close(fd);

    const bytes = std.mem.asBytes(&g_pkg_cache);
    const n = c.read(fd, bytes.ptr, bytes.len);
    if (n != @as(isize, @intCast(bytes.len)) or
        g_pkg_cache.magic != pkg_cache_magic or
        g_pkg_cache.version != pkg_cache_ver or
        g_pkg_cache.count > pkg_cache_slots)
    {
        g_pkg_cache = std.mem.zeroes(PkgCacheFile);
        g_pkg_cache.magic = pkg_cache_magic;
        g_pkg_cache.version = pkg_cache_ver;
    }
}

fn pkgCacheSave() void {
    if (builtin.os.tag == .windows or !g_pkg_cache_dirty) return;
    var dir_buf: [types.max_path]u8 = undefined;
    var file_buf: [types.max_path]u8 = undefined;
    const paths = pkgCachePaths(&dir_buf, &file_buf) orelse return;
    if (std.mem.lastIndexOfScalar(u8, paths.dir, '/')) |slash| {
        if (slash > 0) {
            dir_buf[slash] = 0;
            _ = c.mkdir(dir_buf[0..slash :0], 0o755);
            dir_buf[slash] = '/';
        }
    }
    _ = c.mkdir(dir_buf[0..paths.dir.len :0], 0o755);
    const fd = c.open(file_buf[0..paths.file.len :0], util.O_WRONLY | util.O_CREAT | util.O_TRUNC | util.O_CLOEXEC, @as(u32, 0o644));
    if (fd < 0) return;
    defer _ = c.close(fd);
    const bytes = std.mem.asBytes(&g_pkg_cache);
    _ = c.write(fd, bytes.ptr, bytes.len);
    g_pkg_cache_dirty = false;
}

fn pkgCacheLookup(path: []const u8, meta: FileMeta) ?i32 {
    if (!g_pkg_cache_loaded) return null;
    const h = pkgHashPath(path);
    for (0..g_pkg_cache.count) |i| {
        const e = &g_pkg_cache.entries[i];
        if (e.path_hash == h and e.dev == meta.dev and e.ino == meta.ino and
            e.size == meta.size and e.mtime_sec == meta.mtime_sec and e.mtime_nsec == meta.mtime_nsec)
        {
            return e.count;
        }
    }
    return null;
}

fn pkgCacheStore(path: []const u8, meta: FileMeta, count: i32) void {
    if (!g_pkg_cache_loaded) return;
    const h = pkgHashPath(path);
    var slot: ?*PkgCacheEntry = null;
    for (0..g_pkg_cache.count) |i| {
        if (g_pkg_cache.entries[i].path_hash == h) {
            slot = &g_pkg_cache.entries[i];
            break;
        }
    }
    if (slot == null) {
        if (g_pkg_cache.count < pkg_cache_slots) {
            slot = &g_pkg_cache.entries[g_pkg_cache.count];
            g_pkg_cache.count += 1;
        } else {
            slot = &g_pkg_cache.entries[0];
        }
    }
    slot.?.* = .{
        .path_hash = h,
        .dev = meta.dev,
        .ino = meta.ino,
        .size = meta.size,
        .mtime_sec = meta.mtime_sec,
        .mtime_nsec = meta.mtime_nsec,
        .count = count,
        .pad = 0,
    };
    g_pkg_cache_dirty = true;
}

fn toZ(path: []const u8, buf: []u8) ?[*:0]const u8 {
    if (path.len == 0 or path.len >= buf.len) return null;
    @memcpy(buf[0..path.len], path);
    buf[path.len] = 0;
    return buf[0..path.len :0];
}

fn countNonhiddenDirEntries(path: []const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    if (!util.fileExists(path)) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const dir = util.posix.opendir(zpath) orelse return -1;
    defer _ = util.posix.closedir(dir);
    var count: i32 = 0;
    while (util.posix.readdir(dir)) |ent| {
        if (ent.name[0] == '.') continue;
        count += 1;
    }
    return count;
}

fn dirContainsFile(dir_path: []const u8, file_name: []const u8) bool {
    var path_buf: [types.max_path]u8 = undefined;
    const p = types.bufPrintZ(&path_buf, "{s}/{s}", .{ dir_path, file_name });
    const m = statMeta(p) orelse return false;
    return m.is_reg;
}

pub fn dpkgStatusLineInstalled(line_in: []const u8) bool {
    const prefix = "Status: ";
    const suffix = " ok installed";
    const line = std.mem.trimEnd(u8, line_in, "\r\n ");
    if (line.len < prefix.len + suffix.len) return false;
    return std.mem.startsWith(u8, line, prefix) and std.mem.endsWith(u8, line, suffix);
}

fn countDpkgStatusFile(path: []const u8) i32 {
    if (builtin.os.tag == .windows or path.len == 0) return -1;
    const meta = statMeta(path) orelse return -1;
    if (meta.is_reg) {
        if (pkgCacheLookup(path, meta)) |cached| return cached;
    }

    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fd = c.open(zpath, util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) return -1;
    defer _ = c.close(fd);

    var count: i32 = 0;
    if (meta.is_reg and meta.size > 0) {
        const sz: usize = @intCast(meta.size);
        const raw = c.mmap(null, sz, c.PROT_READ, c.MAP_PRIVATE, fd, 0);
        const map_failed: *anyopaque = @ptrFromInt(std.math.maxInt(usize));
        if (raw != null and raw.? != map_failed) {
            const data: [*]const u8 = @ptrCast(raw.?);
            defer _ = c.munmap(raw.?, sz);
            var it = std.mem.splitScalar(u8, data[0..sz], '\n');
            while (it.next()) |line| {
                if (line.len >= 21 and line[0] == 'S' and dpkgStatusLineInstalled(line)) count += 1;
            }
            pkgCacheStore(path, meta, count);
            return count;
        }
    }

    // Fallback buffered read
    var fp_buf: [256]u8 = undefined;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    while (c.fgets(&fp_buf, fp_buf.len, fp) != null) {
        const line = types.cstrSlice(&fp_buf);
        if (line.len > 0 and line[0] == 'S' and dpkgStatusLineInstalled(line)) count += 1;
    }
    if (meta.is_reg) pkgCacheStore(path, meta, count);
    return count;
}

fn countDpkgStatus() i32 {
    const primary = countDpkgStatusFile("/var/lib/dpkg/status");
    if (primary > 0 or !util.fileExists("/bedrock/etc/bedrock-release")) return primary;
    if (builtin.os.tag == .windows) return primary;
    const dir = util.posix.opendir("/bedrock/strata") orelse return primary;
    defer _ = util.posix.closedir(dir);
    var total: i32 = 0;
    var any = false;
    while (util.posix.readdir(dir)) |ent| {
        const name = types.cstrSlice(&ent.name);
        if (name.len == 0 or name[0] == '.') continue;
        var pbuf: [types.max_path]u8 = undefined;
        const p = types.bufPrintZ(&pbuf, "/bedrock/strata/{s}/var/lib/dpkg/status", .{name});
        const n = countDpkgStatusFile(p);
        if (n > 0) {
            total += n;
            any = true;
        }
    }
    return if (any) total else primary;
}

pub fn countApkBuffer(data: []const u8) i32 {
    var count: i32 = 0;
    if (data.len >= 2 and data[0] == 'P' and data[1] == ':') count += 1;
    var i: usize = 0;
    const Vec = @Vector(16, u8);
    const c_nl: Vec = @splat('\n');
    const c_P: Vec = @splat('P');
    const c_colon: Vec = @splat(':');
    while (i + 18 <= data.len) : (i += 16) {
        const v0: Vec = data[i..][0..16].*;
        const v1: Vec = data[i + 1 ..][0..16].*;
        const v2: Vec = data[i + 2 ..][0..16].*;
        const m: @Vector(16, bool) = (v0 == c_nl) & (v1 == c_P) & (v2 == c_colon);
        const bits: u16 = @bitCast(m);
        if (bits != 0) count += @popCount(bits);
    }
    while (i + 2 < data.len) : (i += 1) {
        if (data[i] == '\n' and data[i + 1] == 'P' and data[i + 2] == ':') count += 1;
    }
    return count;
}

fn countApkInstalledPath(path: []const u8) i32 {
    if (builtin.os.tag == .windows or path.len == 0) return -1;
    const meta = statMeta(path) orelse return -1;
    if (meta.is_reg) {
        if (pkgCacheLookup(path, meta)) |cached| return cached;
    }

    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fd = c.open(zpath, util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) return -1;
    defer _ = c.close(fd);

    if (meta.is_reg and meta.size > 0) {
        const sz: usize = @intCast(meta.size);
        const raw = c.mmap(null, sz, c.PROT_READ, c.MAP_PRIVATE, fd, 0);
        const map_failed: *anyopaque = @ptrFromInt(std.math.maxInt(usize));
        if (raw != null and raw.? != map_failed) {
            const data: [*]const u8 = @ptrCast(raw.?);
            defer _ = c.munmap(raw.?, sz);
            const count = countApkBuffer(data[0..sz]);
            pkgCacheStore(path, meta, count);
            return count;
        }
    }

    var buf: [65536]u8 = undefined;
    var count: i32 = 0;
    var state: u8 = 0;
    while (true) {
        const n = c.read(fd, &buf, buf.len);
        if (n <= 0) break;
        const slice = buf[0..@intCast(n)];
        var idx: usize = 0;
        while (idx < slice.len) {
            if (state == 0) {
                if (slice[idx] == 'P') {
                    state = 1;
                } else {
                    state = if (slice[idx] == '\n') 0 else 2;
                }
                idx += 1;
            } else if (state == 1) {
                if (slice[idx] == ':') count += 1;
                state = if (slice[idx] == '\n') 0 else 2;
                idx += 1;
            } else {
                if (std.mem.indexOfScalarPos(u8, slice, idx, '\n')) |nl| {
                    idx = nl + 1;
                    state = 0;
                } else break;
            }
        }
    }
    if (meta.is_reg) pkgCacheStore(path, meta, count);
    return count;
}

fn countXbpsDbPath(path: []const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const dir = util.posix.opendir(zpath) orelse return -1;
    defer _ = util.posix.closedir(dir);
    var count: i32 = 0;
    while (util.posix.readdir(dir)) |ent| {
        if (std.mem.endsWith(u8, types.cstrSlice(&ent.name), ".plist")) count += 1;
    }
    return count;
}

fn countTwoLevelDirs(path: []const u8, require_dir: bool, require_file: ?[]const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const cats = util.posix.opendir(zpath) orelse return -1;
    defer _ = util.posix.closedir(cats);
    var count: i32 = 0;
    while (util.posix.readdir(cats)) |cat| {
        const cname = types.cstrSlice(&cat.name);
        if (cname.len == 0 or cname[0] == '.') continue;
        var cat_buf: [types.max_path]u8 = undefined;
        const cp = types.bufPrintZ(&cat_buf, "{s}/{s}", .{ path, cname });
        const pkgs = util.posix.opendir(cat_buf[0..cp.len :0]) orelse continue;
        defer _ = util.posix.closedir(pkgs);
        while (util.posix.readdir(pkgs)) |pkg| {
            const pname = types.cstrSlice(&pkg.name);
            if (pname.len == 0 or pname[0] == '.') continue;
            if (require_dir or require_file != null) {
                var pkg_buf: [types.max_path]u8 = undefined;
                const pp = types.bufPrintZ(&pkg_buf, "{s}/{s}", .{ cp, pname });
                if (require_dir) {
                    const m = statMeta(pp) orelse continue;
                    if (!m.is_dir) continue;
                }
                if (require_file) |rf| {
                    if (!dirContainsFile(pp, rf)) continue;
                }
            }
            count += 1;
        }
    }
    return count;
}

fn countPaludisPath(path: []const u8) i32 {
    return countTwoLevelDirs(path, true, null);
}

fn countPortagePath(path: []const u8) i32 {
    return countTwoLevelDirs(path, false, "CONTENTS");
}

fn countLuetPath(path: []const u8) i32 {
    if (!util.fileExists(path)) return -1;
    return countTwoLevelDirs(path, false, null);
}

fn countHomebrewCellarPath(path: []const u8) i32 {
    if (!util.fileExists(path)) return -1;
    return countTwoLevelDirs(path, false, null);
}

fn countWhitespaceTupleFile(path: []const u8) i32 {
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const trimmed = std.mem.trimStart(u8, types.cstrSlice(&line_buf), " \t");
        if (trimmed.len == 0 or trimmed[0] == '\n' or trimmed[0] == '#') continue;
        var it = std.mem.tokenizeAny(u8, trimmed, " \t\r\n");
        if (it.next() != null and it.next() != null) count += 1;
    }
    return count;
}

fn countPisiPath(path: []const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const dir = util.posix.opendir(zpath) orelse return -1;
    defer _ = util.posix.closedir(dir);
    var count: i32 = 0;
    while (util.posix.readdir(dir)) |ent| {
        const name = types.cstrSlice(&ent.name);
        if (name.len == 0 or name[0] == '.') continue;
        var pbuf: [types.max_path]u8 = undefined;
        const pp = types.bufPrintZ(&pbuf, "{s}/{s}", .{ path, name });
        if (dirContainsFile(pp, "metadata.xml") or dirContainsFile(pp, "files.xml")) count += 1;
    }
    return count;
}

fn countPkgsrcPath(path: []const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const dir = util.posix.opendir(zpath) orelse return -1;
    defer _ = util.posix.closedir(dir);
    var count: i32 = 0;
    while (util.posix.readdir(dir)) |ent| {
        const name = types.cstrSlice(&ent.name);
        if (name.len == 0 or name[0] == '.') continue;
        var pbuf: [types.max_path]u8 = undefined;
        const pp = types.bufPrintZ(&pbuf, "{s}/{s}", .{ path, name });
        if (dirContainsFile(pp, "+CONTENTS")) count += 1;
    }
    return count;
}

fn countPkgutilsDbFile(path: []const u8) i32 {
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const trimmed = std.mem.trimStart(u8, types.cstrSlice(&line_buf), " \t");
        if (trimmed.len == 0 or trimmed[0] == '\n' or trimmed[0] == '#') continue;
        if (std.mem.indexOfScalar(u8, trimmed, '#') != null and std.mem.indexOf(u8, trimmed, ".pkg.tar") != null)
            count += 1;
    }
    return count;
}

fn countGoboProgramsPath(path: []const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const dir = util.posix.opendir(zpath) orelse return -1;
    defer _ = util.posix.closedir(dir);
    var count: i32 = 0;
    while (util.posix.readdir(dir)) |ent| {
        const name = types.cstrSlice(&ent.name);
        if (name.len == 0 or name[0] == '.') continue;
        var pbuf: [types.max_path]u8 = undefined;
        const cp = types.bufPrintZ(&pbuf, "{s}/{s}/Current", .{ path, name });
        if (statMeta(cp)) |m| {
            if (m.is_dir) count += 1;
        }
    }
    return count;
}

fn countOpkgStatusFile(path: []const u8) i32 {
    if (!util.fileExists(path)) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [256]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const line = types.cstrSlice(&line_buf);
        if (std.mem.startsWith(u8, line, "Status:") and std.mem.indexOf(u8, line, " installed") != null)
            count += 1;
    }
    return count;
}

fn countLunarPath(path: []const u8) i32 {
    if (!util.fileExists(path)) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        if (std.mem.indexOf(u8, types.cstrSlice(&line_buf), ":installed:") != null) count += 1;
    }
    return count;
}

fn countNonemptyLinesFile(path: []const u8) i32 {
    if (!util.fileExists(path)) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const t = std.mem.trimStart(u8, types.cstrSlice(&line_buf), " \t");
        if (t.len > 0 and t[0] != '\r' and t[0] != '\n' and t[0] != '#') count += 1;
    }
    return count;
}

fn countPetgetPath(dir: []const u8) i32 {
    if (!util.fileExists(dir)) return -1;
    var pbuf: [types.max_path]u8 = undefined;
    const u = countNonemptyLinesFile(types.bufPrintZ(&pbuf, "{s}/user-installed-packages", .{dir}));
    const w = countNonemptyLinesFile(types.bufPrintZ(&pbuf, "{s}/woof-installed-packages", .{dir}));
    if (u < 0 and w < 0) return -1;
    return (if (u > 0) u else 0) + (if (w > 0) w else 0);
}

fn countSwupdPath(path: []const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const dir = util.posix.opendir(zpath) orelse return -1;
    defer _ = util.posix.closedir(dir);
    var count: i32 = 0;
    while (util.posix.readdir(dir)) |ent| {
        const name = types.cstrSlice(&ent.name);
        if (name.len == 0 or name[0] == '.') continue;
        if (std.mem.endsWith(u8, name, ".version")) continue;
        count += 1;
    }
    return count;
}

fn countManifestNixFile(path: []const u8) i32 {
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const t = std.mem.trimStart(u8, types.cstrSlice(&line_buf), " \t");
        if (std.mem.startsWith(u8, t, "{ meta") or std.mem.startsWith(u8, t, "{ name")) count += 1;
    }
    return count;
}

fn countManifestJsonFile(path: []const u8) i32 {
    if (builtin.os.tag == .windows) return -1;
    const needle = "\"storePath\"";
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "rb") orelse return -1;
    defer _ = c.fclose(fp);
    var buf: [4096]u8 = undefined;
    var carry: usize = 0;
    var count: i32 = 0;
    while (true) {
        const got = c.fread(buf[carry..].ptr, 1, buf.len - carry, fp);
        const total = carry + got;
        if (total == 0) break;
        const slice = buf[0..total];
        var pos: usize = 0;
        while (std.mem.indexOfPos(u8, slice, pos, needle)) |idx| {
            count += 1;
            pos = idx + needle.len;
        }
        if (got == 0) break;
        if (total >= needle.len - 1) {
            carry = needle.len - 1;
            std.mem.copyForwards(u8, buf[0..carry], buf[total - carry .. total]);
        } else {
            carry = total;
        }
    }
    return count;
}

fn countNixProfilePath(path: []const u8) i32 {
    var pbuf: [types.max_path]u8 = undefined;
    const n = countManifestJsonFile(types.bufPrintZ(&pbuf, "{s}/manifest.json", .{path}));
    if (n > 0) return n;
    return countManifestNixFile(types.bufPrintZ(&pbuf, "{s}/manifest.nix", .{path}));
}

fn addNixProfileCount(path: []const u8, total: *i32, seen: *[8]FileMeta, seen_count: *usize) void {
    var pbuf: [types.max_path]u8 = undefined;
    const json_p = types.bufPrintZ(&pbuf, "{s}/manifest.json", .{path});
    if (statMeta(json_p)) |m| {
        for (0..seen_count.*) |i| {
            if (seen[i].dev == m.dev and seen[i].ino == m.ino) return;
        }
        const n = countManifestJsonFile(json_p);
        if (n > 0) {
            if (seen_count.* < seen.len) {
                seen[seen_count.*] = m;
                seen_count.* += 1;
            }
            total.* += n;
        }
        return;
    }
    const nix_p = types.bufPrintZ(&pbuf, "{s}/manifest.nix", .{path});
    if (statMeta(nix_p)) |m| {
        for (0..seen_count.*) |i| {
            if (seen[i].dev == m.dev and seen[i].ino == m.ino) return;
        }
        const n = countManifestNixFile(nix_p);
        if (n > 0) {
            if (seen_count.* < seen.len) {
                seen[seen_count.*] = m;
                seen_count.* += 1;
            }
            total.* += n;
        }
    }
}

fn countNix() i32 {
    var seen: [8]FileMeta = undefined;
    var seen_count: usize = 0;
    var total: i32 = 0;
    var pbuf: [types.max_path]u8 = undefined;

    if (getenvSlice("XDG_STATE_HOME")) |xdg| {
        addNixProfileCount(types.bufPrintZ(&pbuf, "{s}/nix/profiles/profile", .{xdg}), &total, &seen, &seen_count);
    } else if (getenvSlice("HOME")) |home| {
        addNixProfileCount(types.bufPrintZ(&pbuf, "{s}/.local/state/nix/profiles/profile", .{home}), &total, &seen, &seen_count);
    }
    if (getenvSlice("HOME")) |home| {
        addNixProfileCount(types.bufPrintZ(&pbuf, "{s}/.nix-profile", .{home}), &total, &seen, &seen_count);
    }
    if (util.fileExists("/nix")) {
        if (getenvSlice("USER")) |user| {
            addNixProfileCount(types.bufPrintZ(&pbuf, "/nix/var/nix/profiles/per-user/{s}/profile", .{user}), &total, &seen, &seen_count);
        }
        addNixProfileCount("/nix/var/nix/profiles/per-user/root/profile", &total, &seen, &seen_count);
        addNixProfileCount("/nix/var/nix/profiles/system", &total, &seen, &seen_count);
    }
    return if (total > 0) total else -1;
}

fn countGuixManifestFile(path: []const u8) i32 {
    if (!util.fileExists(path)) return -1;
    var zbuf: [types.max_path]u8 = undefined;
    const zpath = toZ(path, &zbuf) orelse return -1;
    const fp = c.fopen(zpath, "r") orelse return -1;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    var count: i32 = 0;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const t = std.mem.trimStart(u8, types.cstrSlice(&line_buf), " \t");
        if (std.mem.startsWith(u8, t, "(name ") or std.mem.startsWith(u8, t, "(\"")) count += 1;
    }
    return count;
}

fn countGuix() i32 {
    var pbuf: [types.max_path]u8 = undefined;
    if (getenvSlice("GUIX_PROFILE")) |prof| {
        const n = countGuixManifestFile(types.bufPrintZ(&pbuf, "{s}/manifest", .{prof}));
        if (n > 0) return n;
    }
    if (getenvSlice("HOME")) |home| {
        const n = countGuixManifestFile(types.bufPrintZ(&pbuf, "{s}/.guix-profile/manifest", .{home}));
        if (n > 0) return n;
    }
    if (util.fileExists("/var/guix")) {
        if (getenvSlice("USER")) |user| {
            const n = countGuixManifestFile(types.bufPrintZ(&pbuf, "/var/guix/profiles/per-user/{s}/guix-profile/manifest", .{user}));
            if (n > 0) return n;
        }
        const rn = countGuixManifestFile("/var/guix/profiles/per-user/root/guix-profile/manifest");
        if (rn > 0) return rn;
    }
    return countNonhiddenDirEntries("/gnu/store");
}

fn countFlatpakSystem() i32 {
    const apps = countNonhiddenDirEntries("/var/lib/flatpak/app");
    const runtimes = countNonhiddenDirEntries("/var/lib/flatpak/runtime");
    return (if (apps > 0) apps else 0) + (if (runtimes > 0) runtimes else 0);
}

fn countFlatpakUser() i32 {
    const home = getenvSlice("HOME") orelse return -1;
    var pbuf: [types.max_path]u8 = undefined;
    const apps = countNonhiddenDirEntries(types.bufPrintZ(&pbuf, "{s}/.local/share/flatpak/app", .{home}));
    const runtimes = countNonhiddenDirEntries(types.bufPrintZ(&pbuf, "{s}/.local/share/flatpak/runtime", .{home}));
    if (apps < 0 and runtimes < 0) return -1;
    return (if (apps > 0) apps else 0) + (if (runtimes > 0) runtimes else 0);
}

fn countSnap() i32 {
    if (builtin.os.tag == .windows) return -1;
    var varlib: i32 = -1;
    if (util.posix.opendir("/var/lib/snapd/snaps")) |dir| {
        defer _ = util.posix.closedir(dir);
        varlib = 0;
        while (util.posix.readdir(dir)) |ent| {
            if (std.mem.endsWith(u8, types.cstrSlice(&ent.name), ".snap")) varlib += 1;
        }
    }
    if (varlib > 0) return varlib;

    if (util.posix.opendir("/snap")) |dir| {
        defer _ = util.posix.closedir(dir);
        var cores: i32 = 0;
        while (util.posix.readdir(dir)) |ent| {
            const name = types.cstrSlice(&ent.name);
            if (name.len == 0 or name[0] == '.' or std.mem.eql(u8, name, "bin")) continue;
            var is_dir = ent.type == c.DT_DIR;
            if (!is_dir and ent.type == c.DT_UNKNOWN) {
                var pbuf: [types.max_path]u8 = undefined;
                if (statMeta(types.bufPrintZ(&pbuf, "/snap/{s}", .{name}))) |m| is_dir = m.is_dir;
            }
            if (is_dir) cores += 1;
        }
        if (cores > 0) return cores;
    }
    return -1;
}

fn countHomebrew(home: []const u8) i32 {
    var b1: [types.max_path]u8 = undefined;
    var b2: [types.max_path]u8 = undefined;
    const opt_paths = [_][]const u8{
        types.bufPrintZ(&b1, "{s}/.linuxbrew/opt", .{home}),
        "/home/linuxbrew/.linuxbrew/opt",
        types.bufPrintZ(&b2, "{s}/homebrew/opt", .{home}),
        "/usr/local/opt",
        "/opt/homebrew/opt",
    };
    var total: i32 = 0;
    for (opt_paths) |p| {
        const n = countNonhiddenDirEntries(p);
        if (n > 0) {
            total = n;
            break;
        }
    }
    const cellar_paths = [_][]const u8{
        types.bufPrintZ(&b1, "{s}/.linuxbrew/Cellar", .{home}),
        "/home/linuxbrew/.linuxbrew/Cellar",
        types.bufPrintZ(&b2, "{s}/homebrew/Cellar", .{home}),
        "/usr/local/Cellar",
        "/opt/homebrew/Cellar",
    };
    if (total == 0) {
        for (cellar_paths) |p| {
            const n = countHomebrewCellarPath(p);
            if (n > 0) {
                total = n;
                break;
            }
        }
    }
    const cask_paths = [_][]const u8{
        "/opt/homebrew/Caskroom",
        "/usr/local/Caskroom",
        types.bufPrintZ(&b1, "{s}/homebrew/Caskroom", .{home}),
    };
    for (cask_paths) |p| {
        const n = countHomebrewCellarPath(p);
        if (n > 0) {
            total += n;
            break;
        }
    }
    return if (total > 0) total else -1;
}

fn detectHomebrew(home: []const u8) bool {
    var pbuf: [types.max_path]u8 = undefined;
    if (util.fileExists(types.bufPrintZ(&pbuf, "{s}/.linuxbrew/opt", .{home})) or
        util.fileExists("/home/linuxbrew/.linuxbrew/opt")) return true;
    if (util.fileExists(types.bufPrintZ(&pbuf, "{s}/homebrew/opt", .{home})) or
        util.fileExists("/usr/local/opt") or
        util.fileExists("/opt/homebrew/opt") or
        util.fileExists("/opt/homebrew/Cellar") or
        util.fileExists("/usr/local/Cellar") or
        util.fileExists("/opt/homebrew/Caskroom") or
        util.fileExists("/usr/local/Caskroom")) return true;
    return false;
}

fn countRpmCached(db_path: []const u8) i32 {
    const meta = statMeta(db_path) orelse return detect_rpm.countRpmDbFile(std.heap.c_allocator, db_path) orelse -1;
    if (pkgCacheLookup(db_path, meta)) |cached| return cached;
    const n = detect_rpm.countRpmDbFile(std.heap.c_allocator, db_path) orelse return -1;
    if (meta.is_reg) pkgCacheStore(db_path, meta, n);
    return n;
}

fn countRpmDefault() i32 {
    var db_buf: [types.max_path]u8 = undefined;
    const db_path = detect_rpm.locateDefaultRpmDb(&db_buf) orelse return -1;
    return countRpmCached(db_path);
}

fn countRpmDirPath(path: []const u8) i32 {
    var db_buf: [types.max_path]u8 = undefined;
    const db_path = detect_rpm.locateRpmDb(path, &db_buf) orelse return -1;
    return countRpmCached(db_path);
}
fn countPacman() i32 {
    return countNonhiddenDirEntries("/var/lib/pacman/local");
}
fn countApk() i32 {
    return countApkInstalledPath("/lib/apk/db/installed");
}
fn countXbps() i32 {
    return countXbpsDbPath("/var/db/xbps");
}
fn countPkgtools() i32 {
    return countNonhiddenDirEntries("/var/log/packages");
}
fn countScratchpkg() i32 {
    return countNonhiddenDirEntries("/var/db/scratchpkg/index");
}
fn countPaludis() i32 {
    return countPaludisPath("/var/db/paludis/repositories/installed");
}
fn countPortage() i32 {
    return countPortagePath("/var/db/pkg");
}
fn countSorcery() i32 {
    return countNonhiddenDirEntries("/var/log/sorcery/install");
}
fn countKiss() i32 {
    return countNonhiddenDirEntries("/var/db/kiss/installed");
}
fn countCpt() i32 {
    return countNonhiddenDirEntries("/var/db/cpt/installed");
}
fn countButch() i32 {
    return countWhitespaceTupleFile("/var/lib/butch.db");
}
fn countTazpkg() i32 {
    return countNonhiddenDirEntries("/var/lib/tazpkg/installed");
}
fn countPisi() i32 {
    return countPisiPath("/var/lib/pisi/package");
}
fn countPkgsrc() i32 {
    const n1 = countPkgsrcPath("/var/db/pkg");
    if (n1 > 0) return n1;
    return countPkgsrcPath("/usr/pkg/pkgdb");
}
fn countCards() i32 {
    if (!util.fileExists("/etc/cards.conf")) return -1;
    return countPkgutilsDbFile("/var/lib/pkg/db");
}
fn countPkgutils() i32 {
    if (util.fileExists("/etc/cards.conf")) return -1;
    return countPkgutilsDbFile("/var/lib/pkg/db");
}
fn countGobo() i32 {
    if (!util.fileExists("/System/Index")) return -1;
    return countGoboProgramsPath("/Programs");
}
fn countOpkg() i32 {
    return countOpkgStatusFile("/usr/lib/opkg/status");
}
fn countIpkg() i32 {
    return countOpkgStatusFile("/usr/lib/ipkg/status");
}
fn countEopkg() i32 {
    return countNonhiddenDirEntries("/var/lib/eopkg/package");
}
fn countSwupd() i32 {
    return countSwupdPath("/usr/share/clear/bundles");
}
fn countPacstall() i32 {
    return countNonhiddenDirEntries("/var/lib/pacstall/metadata");
}
fn countTce() i32 {
    return countNonhiddenDirEntries("/usr/local/tce.installed");
}
fn countLunar() i32 {
    return countLunarPath("/var/state/lunar/packages");
}
fn countPetget() i32 {
    return countPetgetPath("/root/.packages");
}
fn countQi() i32 {
    if (!util.fileExists("/etc/qirc")) return -1;
    return countNonhiddenDirEntries("/usr/pkg");
}
fn countLuet() i32 {
    return countLuetPath("/var/luet/db/packages");
}
fn countKpkg() i32 {
    return countNonhiddenDirEntries("/var/cache/kpkg/installed");
}
fn countMacports() i32 {
    const db_path = "/opt/local/var/macports/registry/registry.db";
    if (statMeta(db_path)) |meta| {
        if (meta.is_reg) {
            if (pkgCacheLookup(db_path, meta)) |cached| return cached;
            if (detect_rpm.countSqliteTable(std.heap.c_allocator, db_path, "ports")) |n| {
                if (n > 0) {
                    pkgCacheStore(db_path, meta, n);
                    return n;
                }
            }
        }
    }
    return countHomebrewCellarPath("/opt/local/var/macports/software");
}

const PackageSpec = struct {
    label: []const u8,
    count: *const fn () i32,
    count_path: *const fn ([]const u8) i32,
    bedrock_relpath: []const u8,
};

const package_specs = [_]PackageSpec{
    .{ .label = "pacman", .count = countPacman, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/lib/pacman/local" },
    .{ .label = "dpkg", .count = countDpkgStatus, .count_path = countDpkgStatusFile, .bedrock_relpath = "var/lib/dpkg/status" },
    .{ .label = "rpm", .count = countRpmDefault, .count_path = countRpmDirPath, .bedrock_relpath = "var/lib/rpm" },
    .{ .label = "apk", .count = countApk, .count_path = countApkInstalledPath, .bedrock_relpath = "lib/apk/db/installed" },
    .{ .label = "xbps", .count = countXbps, .count_path = countXbpsDbPath, .bedrock_relpath = "var/db/xbps" },
    .{ .label = "pkgtools", .count = countPkgtools, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/log/packages" },
    .{ .label = "scratchpkg", .count = countScratchpkg, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/db/scratchpkg/index" },
    .{ .label = "paludis", .count = countPaludis, .count_path = countPaludisPath, .bedrock_relpath = "var/db/paludis/repositories/installed" },
    .{ .label = "portage", .count = countPortage, .count_path = countPortagePath, .bedrock_relpath = "var/db/pkg" },
    .{ .label = "sorcery", .count = countSorcery, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/log/sorcery/install" },
    .{ .label = "kiss", .count = countKiss, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/db/kiss/installed" },
    .{ .label = "cpt", .count = countCpt, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/db/cpt/installed" },
    .{ .label = "butch", .count = countButch, .count_path = countWhitespaceTupleFile, .bedrock_relpath = "var/lib/butch.db" },
    .{ .label = "tazpkg", .count = countTazpkg, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/lib/tazpkg/installed" },
    .{ .label = "pisi", .count = countPisi, .count_path = countPisiPath, .bedrock_relpath = "var/lib/pisi/package" },
    .{ .label = "pkgsrc", .count = countPkgsrc, .count_path = countPkgsrcPath, .bedrock_relpath = "var/db/pkg" },
    .{ .label = "cards", .count = countCards, .count_path = countPkgutilsDbFile, .bedrock_relpath = "var/lib/pkg/db" },
    .{ .label = "pkgutils", .count = countPkgutils, .count_path = countPkgutilsDbFile, .bedrock_relpath = "var/lib/pkg/db" },
    .{ .label = "gobo", .count = countGobo, .count_path = countGoboProgramsPath, .bedrock_relpath = "Programs" },
    .{ .label = "opkg", .count = countOpkg, .count_path = countOpkgStatusFile, .bedrock_relpath = "usr/lib/opkg/status" },
    .{ .label = "ipkg", .count = countIpkg, .count_path = countOpkgStatusFile, .bedrock_relpath = "usr/lib/ipkg/status" },
    .{ .label = "eopkg", .count = countEopkg, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/lib/eopkg/package" },
    .{ .label = "swupd", .count = countSwupd, .count_path = countSwupdPath, .bedrock_relpath = "usr/share/clear/bundles" },
    .{ .label = "pacstall", .count = countPacstall, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/lib/pacstall/metadata" },
    .{ .label = "tce", .count = countTce, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "usr/local/tce.installed" },
    .{ .label = "lunar", .count = countLunar, .count_path = countLunarPath, .bedrock_relpath = "var/state/lunar/packages" },
    .{ .label = "petget", .count = countPetget, .count_path = countPetgetPath, .bedrock_relpath = "root/.packages" },
    .{ .label = "qi", .count = countQi, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "usr/pkg" },
    .{ .label = "luet", .count = countLuet, .count_path = countLuetPath, .bedrock_relpath = "var/luet/db/packages" },
    .{ .label = "kpkg", .count = countKpkg, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "var/cache/kpkg/installed" },
    .{ .label = "nix", .count = countNix, .count_path = countNixProfilePath, .bedrock_relpath = "nix/var/nix/profiles/system" },
    .{ .label = "guix", .count = countGuix, .count_path = countNonhiddenDirEntries, .bedrock_relpath = "gnu/store" },
    .{ .label = "macports", .count = countMacports, .count_path = countHomebrewCellarPath, .bedrock_relpath = "opt/local/var/macports/software" },
};

const bedrock_specs = [_]PackageSpec{
    package_specs[0],  package_specs[1],  package_specs[2],  package_specs[3],
    package_specs[4],  package_specs[5],  package_specs[7],  package_specs[8],
    package_specs[10], package_specs[17], package_specs[19], package_specs[21],
    package_specs[22],
};

fn collectBedrockPackages(packages: []u8) bool {
    if (builtin.os.tag == .windows) return false;
    const dir = util.posix.opendir("/bedrock/strata") orelse return false;
    defer _ = util.posix.closedir(dir);
    var totals: [bedrock_specs.len]i32 = @splat(0);
    var any = false;
    while (util.posix.readdir(dir)) |ent| {
        const stratum = types.cstrSlice(&ent.name);
        if (stratum.len == 0 or stratum[0] == '.') continue;
        if (std.mem.eql(u8, stratum, "bedrock") or std.mem.eql(u8, stratum, "init") or
            std.mem.eql(u8, stratum, "local") or std.mem.eql(u8, stratum, "hijacked")) continue;
        for (bedrock_specs, 0..) |spec, i| {
            var pbuf: [types.max_path]u8 = undefined;
            const p = types.bufPrintZ(&pbuf, "/bedrock/strata/{s}/{s}", .{ stratum, spec.bedrock_relpath });
            const n = spec.count_path(p);
            if (n > 0) {
                totals[i] += n;
                any = true;
            }
        }
    }
    packages[0] = 0;
    for (bedrock_specs, 0..) |spec, i| {
        _ = appendPkgCount(packages, spec.label, totals[i]);
    }
    return any;
}

pub fn detectPackages(os_id: []const u8, packages: []u8) void {
    if (packages.len == 0) return;
    packages[0] = 0;

    if (builtin.os.tag == .windows) {
        var has_any = false;
        var has_msys = false;
        var pbuf: [types.max_path]u8 = undefined;
        if (getenvSlice("SCOOP")) |scoop| {
            if (appendPkgCount(packages, "scoop", countDirsWin(types.bufPrintZ(&pbuf, "{s}\\apps", .{scoop})))) has_any = true;
        }
        if (!has_any) {
            if (getenvSlice("USERPROFILE")) |up| {
                if (appendPkgCount(packages, "scoop", countDirsWin(types.bufPrintZ(&pbuf, "{s}\\scoop\\apps", .{up})))) has_any = true;
            }
        }
        if (getenvSlice("ProgramData")) |pd| {
            if (appendPkgCount(packages, "choco", countDirsWin(types.bufPrintZ(&pbuf, "{s}\\chocolatey\\lib", .{pd})))) has_any = true;
        }
        if (getenvSlice("MSYS2_ROOT")) |mr| {
            has_msys = appendPkgCount(packages, "pacman", countDirsWin(types.bufPrintZ(&pbuf, "{s}\\var\\lib\\pacman\\local", .{mr})));
        }
        if (!has_msys) has_msys = appendPkgCount(packages, "pacman", countDirsWin("C:\\msys64\\var\\lib\\pacman\\local"));
        if (!has_msys) has_msys = appendPkgCount(packages, "pacman", countDirsWin("C:\\msys32\\var\\lib\\pacman\\local"));
        if (has_msys) has_any = true;
        if (appendPkgCount(packages, "cygwin", countCygwinDb("C:\\cygwin64\\etc\\setup\\installed.db")) or
            appendPkgCount(packages, "cygwin", countCygwinDb("C:\\cygwin\\etc\\setup\\installed.db")))
        {
            has_any = true;
        }
        if (!has_any) types.copyZ(packages, "unknown");
        return;
    }

    var has_any = false;
    const is_bedrock = std.mem.eql(u8, os_id, "bedrock");
    const have_flatpak_system = util.fileExists("/var/lib/flatpak/app") or util.fileExists("/var/lib/flatpak/runtime");
    const have_snap = util.fileExists("/var/lib/snapd/snaps") or util.fileExists("/snap");
    const home = getenvSlice("HOME") orelse "/root";

    pkgCacheLoad();
    defer pkgCacheSave();

    if (comptime util.is_bsd) {
        switch (builtin.os.tag) {
            .freebsd, .dragonfly => {
                const db_path = "/var/db/pkg/local.sqlite";
                var cnt: i32 = -1;
                if (statMeta(db_path)) |meta| {
                    if (meta.is_reg) {
                        if (pkgCacheLookup(db_path, meta)) |cached| {
                            cnt = cached;
                        } else if (detect_rpm.countSqliteTable(std.heap.c_allocator, db_path, "packages")) |n| {
                            pkgCacheStore(db_path, meta, n);
                            cnt = n;
                        }
                    }
                }
                if (appendPkgCount(packages, "pkg", cnt)) has_any = true;
            },
            .openbsd => {
                if (appendPkgCount(packages, "pkg", countNonhiddenDirEntries("/var/db/pkg"))) has_any = true;
            },
            .netbsd => {
                var n = countPkgsrcPath("/usr/pkg/pkgdb");
                if (n <= 0) n = countPkgsrcPath("/var/db/pkg");
                if (appendPkgCount(packages, "pkgsrc", n)) has_any = true;
            },
            else => {},
        }
        if (!has_any) types.copyZ(packages, "unknown");
        return;
    }

    if (getenvSlice("PREFIX")) |prefix| {
        if (std.mem.indexOf(u8, prefix, "com.termux") != null) {
            var pbuf: [types.max_path]u8 = undefined;
            const n = countDpkgStatusFile(types.bufPrintZ(&pbuf, "{s}/var/lib/dpkg/status", .{prefix}));
            if (appendPkgCount(packages, "dpkg", n)) return;
        }
    }

    if (is_bedrock and collectBedrockPackages(packages)) return;

    var pbuf: [types.max_path]u8 = undefined;
    const have_flatpak_user = util.fileExists(types.bufPrintZ(&pbuf, "{s}/.local/share/flatpak/app", .{home})) or
        util.fileExists(types.bufPrintZ(&pbuf, "{s}/.local/share/flatpak/runtime", .{home}));

    const have_var_db = util.fileExists("/var/db");
    for (package_specs) |spec| {
        if (!have_var_db and std.mem.startsWith(u8, spec.bedrock_relpath, "var/db/") and
            !std.mem.eql(u8, spec.label, "pkgsrc")) continue;
        if (appendPkgCount(packages, spec.label, spec.count())) has_any = true;
    }

    if (have_flatpak_system or have_flatpak_user) {
        const fp_sys = if (have_flatpak_system) countFlatpakSystem() else 0;
        const fp_usr = if (have_flatpak_user) countFlatpakUser() else 0;
        const total = (if (fp_sys > 0) fp_sys else 0) + (if (fp_usr > 0) fp_usr else 0);
        if (appendPkgCount(packages, "flatpak", total)) has_any = true;
    }
    if (have_snap) {
        if (appendPkgCount(packages, "snap", countSnap())) has_any = true;
    }
    if (detectHomebrew(home)) {
        if (appendPkgCount(packages, "homebrew", countHomebrew(home))) has_any = true;
    }

    if (!has_any) {
        if (is_bedrock and util.executableExists("brl")) {
            types.copyZ(packages, "strata-managed");
            return;
        }
        types.copyZ(packages, "unknown");
    }
}

test "countApkBuffer SIMD matches scalar across chunk boundaries" {
    const sample = "P:musl\nV:1.2\n\nP:busybox\nV:1.36\nxxxxxxxxxxxxxxxxxxxxxxxxx\nP:zig\nV:0.17.1\n";
    try std.testing.expectEqual(@as(i32, 3), countApkBuffer(sample));
    try std.testing.expect(dpkgStatusLineInstalled("Status: install ok installed\n"));
    try std.testing.expect(!dpkgStatusLineInstalled("Status: deinstall ok config-files\n"));
}
