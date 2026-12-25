const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");

const max_object_size = 64 * 1024 * 1024;
const max_delta_depth = 64;
const max_cache_entries = 512;
const max_myers_d = 4096;

const c = if (builtin.os.tag == .windows) struct {
    const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
    const INVALID_FILE_ATTRIBUTES: u32 = 0xFFFFFFFF;
    const INVALID_HANDLE_VALUE: *anyopaque = @ptrFromInt(std.math.maxInt(usize));
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;

    const FILETIME = extern struct {
        dwLowDateTime: u32,
        dwHighDateTime: u32,
    };

    const WIN32_FILE_ATTRIBUTE_DATA = extern struct {
        dwFileAttributes: u32,
        ftCreationTime: FILETIME,
        ftLastAccessTime: FILETIME,
        ftLastWriteTime: FILETIME,
        nFileSizeHigh: u32,
        nFileSizeLow: u32,
    };

    const WIN32_FIND_DATAA = extern struct {
        dwFileAttributes: u32,
        ftCreationTime: FILETIME,
        ftLastAccessTime: FILETIME,
        ftLastWriteTime: FILETIME,
        nFileSizeHigh: u32,
        nFileSizeLow: u32,
        dwReserved0: u32,
        dwReserved1: u32,
        cFileName: [260]u8,
        cAlternateFileName: [14]u8,
    };

    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    extern "c" fn _fullpath(abs_path: [*]u8, rel_path: [*:0]const u8, max_len: usize) ?[*]u8;
    extern "kernel32" fn GetFileAttributesExA([*:0]const u8, c_int, *WIN32_FILE_ATTRIBUTE_DATA) callconv(.winapi) c_int;
    extern "kernel32" fn GetSystemTimeAsFileTime(*FILETIME) callconv(.winapi) void;
    extern "kernel32" fn FindFirstFileA([*:0]const u8, *WIN32_FIND_DATAA) callconv(.winapi) *anyopaque;
    extern "kernel32" fn FindNextFileA(*anyopaque, *WIN32_FIND_DATAA) callconv(.winapi) c_int;
    extern "kernel32" fn FindClose(*anyopaque) callconv(.winapi) c_int;
} else struct {
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;
    const DT_DIR: u8 = 4;
    const DT_REG: u8 = 8;
    const DT_LNK: u8 = 10;

    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
};

pub const StatInfo = struct {
    exists: bool = false,
    is_dir: bool = false,
    is_file: bool = false,
    size: u64 = 0,
    mtime_sec: i64 = 0,
};

pub const DirEntry = struct {
    name: []u8,
    is_dir: bool,
    is_file: bool,
};

pub fn nowUnixSeconds() i64 {
    if (builtin.os.tag == .windows) {
        var ft: c.FILETIME = undefined;
        c.GetSystemTimeAsFileTime(&ft);
        const ticks = (@as(u64, ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
        const unix_ticks = ticks -| 116444736000000000;
        return @intCast(unix_ticks / 10000000);
    } else {
        var ts: std.c.timespec = undefined;
        if (util.posix.clock_gettime(util.CLOCK_REALTIME, &ts) != 0) return 0;
        return @intCast(ts.sec);
    }
}

pub fn lstatPath(path: []const u8) StatInfo {
    if (path.len == 0 or path.len >= types.max_path) return .{};
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];

    if (builtin.os.tag == .windows) {
        var data: c.WIN32_FILE_ATTRIBUTE_DATA = undefined;
        if (c.GetFileAttributesExA(zpath, 0, &data) == 0) return .{};
        if ((data.dwFileAttributes & c.FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
            return .{ .exists = true, .is_dir = false, .is_file = false };
        }
        const is_dir = (data.dwFileAttributes & c.FILE_ATTRIBUTE_DIRECTORY) != 0;
        const size = (@as(u64, data.nFileSizeHigh) << 32) | data.nFileSizeLow;
        const ticks = (@as(u64, data.ftLastWriteTime.dwHighDateTime) << 32) | data.ftLastWriteTime.dwLowDateTime;
        const mtime: i64 = @intCast((ticks -| 116444736000000000) / 10000000);
        return .{
            .exists = true,
            .is_dir = is_dir,
            .is_file = !is_dir,
            .size = size,
            .mtime_sec = mtime,
        };
    } else if (builtin.os.tag == .linux) {
        var stx: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(
            std.os.linux.AT.FDCWD,
            zpath,
            0x100, // AT_SYMLINK_NOFOLLOW
            .{ .TYPE = true, .SIZE = true, .MTIME = true },
            &stx,
        )) != .SUCCESS) return .{};
        const fmt = stx.mode & 0o170000;
        return .{
            .exists = true,
            .is_dir = fmt == 0o040000,
            .is_file = fmt == 0o100000,
            .size = stx.size,
            .mtime_sec = stx.mtime.sec,
        };
    } else {
        var st: std.c.Stat = undefined;
        if (util.posix.lstat(zpath, &st) != 0) return .{};
        const fmt: u32 = @as(u32, @intCast(st.mode)) & 0o170000;
        return .{
            .exists = true,
            .is_dir = fmt == 0o040000,
            .is_file = fmt == 0o100000,
            .size = @intCast(@max(0, st.size)),
            .mtime_sec = @intCast(st.mtime().sec),
        };
    }
}

pub const FileBufRead = struct {
    slice: []const u8,
    size: u64,
    mtime_sec: i64,
};

pub fn readFileIntoBuf(gpa: std.mem.Allocator, path: []const u8, buf: *std.ArrayList(u8), max_bytes: usize) ?FileBufRead {
    if (path.len == 0 or path.len >= types.max_path) return null;
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];

    if (builtin.os.tag == .windows) {
        const st = lstatPath(path);
        if (!st.is_file or st.size > max_bytes) return null;
        const len: usize = @intCast(st.size);
        buf.clearRetainingCapacity();
        if (len == 0) return .{ .slice = &.{}, .size = 0, .mtime_sec = st.mtime_sec };
        buf.ensureTotalCapacity(gpa, len) catch return null;
        const fp = c.fopen(zpath, "rb") orelse return null;
        defer _ = c.fclose(fp);
        buf.items.len = len;
        const n = c.fread(buf.items.ptr, 1, len, fp);
        buf.items.len = n;
        return .{ .slice = buf.items, .size = st.size, .mtime_sec = st.mtime_sec };
    } else {
        const fd = c.open(zpath, util.O_RDONLY | util.O_CLOEXEC);
        if (fd < 0) return null;
        defer _ = c.close(fd);

        var file_size: u64 = 0;
        var mtime_sec: i64 = 0;
        if (builtin.os.tag == .linux) {
            var stx: std.os.linux.Statx = undefined;
            if (std.os.linux.errno(std.os.linux.statx(fd, "", 0x1000, .{ .TYPE = true, .SIZE = true, .MTIME = true }, &stx)) != .SUCCESS) {
                return null;
            }
            if ((stx.mode & 0o170000) != 0o100000) return null;
            file_size = stx.size;
            mtime_sec = stx.mtime.sec;
        } else {
            var st: std.c.Stat = undefined;
            if (std.c.fstat(fd, &st) != 0) return null;
            if ((@as(u32, @intCast(st.mode)) & 0o170000) != 0o100000) return null;
            file_size = @intCast(@max(0, st.size));
            mtime_sec = @intCast(st.mtime().sec);
        }

        if (file_size > max_bytes) return null;
        const len: usize = @intCast(file_size);
        buf.clearRetainingCapacity();
        if (len == 0) return .{ .slice = &.{}, .size = 0, .mtime_sec = mtime_sec };
        buf.ensureTotalCapacity(gpa, len) catch return null;

        var off: usize = 0;
        while (off < len) {
            const n = c.read(fd, buf.items.ptr + off, len - off);
            if (n <= 0) break;
            off += @intCast(n);
        }
        buf.items.len = off;
        return .{ .slice = buf.items, .size = file_size, .mtime_sec = mtime_sec };
    }
}

pub fn statPath(path: []const u8) StatInfo {
    if (path.len == 0 or path.len >= types.max_path) return .{};
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];

    if (builtin.os.tag == .windows) {
        var data: c.WIN32_FILE_ATTRIBUTE_DATA = undefined;
        if (c.GetFileAttributesExA(zpath, 0, &data) == 0) return .{};
        const is_dir = (data.dwFileAttributes & c.FILE_ATTRIBUTE_DIRECTORY) != 0;
        const size = (@as(u64, data.nFileSizeHigh) << 32) | data.nFileSizeLow;
        const ticks = (@as(u64, data.ftLastWriteTime.dwHighDateTime) << 32) | data.ftLastWriteTime.dwLowDateTime;
        const mtime: i64 = @intCast((ticks -| 116444736000000000) / 10000000);
        return .{
            .exists = true,
            .is_dir = is_dir,
            .is_file = !is_dir,
            .size = size,
            .mtime_sec = mtime,
        };
    } else if (builtin.os.tag == .linux) {
        var stx: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(
            std.os.linux.AT.FDCWD,
            zpath,
            0,
            .{ .TYPE = true, .SIZE = true, .MTIME = true },
            &stx,
        )) != .SUCCESS) return .{};
        const fmt = stx.mode & 0o170000;
        return .{
            .exists = true,
            .is_dir = fmt == 0o040000,
            .is_file = fmt == 0o100000,
            .size = stx.size,
            .mtime_sec = stx.mtime.sec,
        };
    } else {
        var st: std.c.Stat = undefined;
        if (util.posix.stat(zpath, &st) != 0) return .{};
        const fmt: u32 = @as(u32, @intCast(st.mode)) & 0o170000;
        return .{
            .exists = true,
            .is_dir = fmt == 0o040000,
            .is_file = fmt == 0o100000,
            .size = @intCast(@max(0, st.size)),
            .mtime_sec = @intCast(st.mtime().sec),
        };
    }
}

pub fn readFileAlloc(gpa: std.mem.Allocator, path: []const u8, max_bytes: usize) ?[]u8 {
    if (path.len == 0 or path.len >= types.max_path) return null;
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];

    const fp = c.fopen(zpath, "rb") orelse return null;
    defer _ = c.fclose(fp);

    if (c.fseek(fp, 0, c.SEEK_END) != 0) return null;
    const fsize = c.ftell(fp);
    if (fsize < 0) return null;
    const len: usize = @intCast(fsize);
    if (len > max_bytes) return null;
    if (c.fseek(fp, 0, c.SEEK_SET) != 0) return null;

    if (len == 0) return gpa.alloc(u8, 0) catch null;
    const buf = gpa.alloc(u8, len) catch return null;
    const n = c.fread(buf.ptr, 1, len, fp);
    if (n < len) {
        return gpa.realloc(buf, n) catch blk: {
            gpa.free(buf);
            break :blk null;
        };
    }
    return buf;
}

fn readFileRangeFp(gpa: std.mem.Allocator, fp: *std.c.FILE, offset: u64, len: usize) ?[]u8 {
    if (len == 0 or offset > std.math.maxInt(c_long)) return null;
    if (c.fseek(fp, @intCast(offset), c.SEEK_SET) != 0) return null;

    const buf = gpa.alloc(u8, len) catch return null;
    const n = c.fread(buf.ptr, 1, len, fp);
    if (n == 0) {
        gpa.free(buf);
        return null;
    }
    if (n < len) {
        return gpa.realloc(buf, n) catch buf[0..n];
    }
    return buf;
}

pub fn freeDirEntries(gpa: std.mem.Allocator, entries: []DirEntry) void {
    for (entries) |e| gpa.free(e.name);
    gpa.free(entries);
}

pub fn listDir(gpa: std.mem.Allocator, dir_path: []const u8) []DirEntry {
    var list: std.ArrayList(DirEntry) = .empty;
    errdefer {
        for (list.items) |e| gpa.free(e.name);
        list.deinit(gpa);
    }

    if (dir_path.len == 0 or dir_path.len + 4 >= types.max_path) return &.{};

    if (builtin.os.tag == .windows) {
        var pat_buf: [types.max_path]u8 = undefined;
        const pat = std.fmt.bufPrint(&pat_buf, "{s}\\*", .{dir_path}) catch return &.{};
        if (pat.len >= pat_buf.len) return &.{};
        pat_buf[pat.len] = 0;

        var fd: c.WIN32_FIND_DATAA = undefined;
        const handle = c.FindFirstFileA(pat_buf[0..pat.len :0], &fd);
        if (handle == c.INVALID_HANDLE_VALUE) return &.{};
        defer _ = c.FindClose(handle);

        while (true) {
            const name = std.mem.sliceTo(&fd.cFileName, 0);
            if (!std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..") and
                (fd.dwFileAttributes & c.FILE_ATTRIBUTE_REPARSE_POINT) == 0)
            {
                const is_dir = (fd.dwFileAttributes & c.FILE_ATTRIBUTE_DIRECTORY) != 0;
                const copy = gpa.dupe(u8, name) catch break;
                list.append(gpa, .{
                    .name = copy,
                    .is_dir = is_dir,
                    .is_file = !is_dir,
                }) catch {
                    gpa.free(copy);
                    break;
                };
            }
            if (c.FindNextFileA(handle, &fd) == 0) break;
        }
    } else {
        var zbuf: [types.max_path]u8 = undefined;
        @memcpy(zbuf[0..dir_path.len], dir_path);
        zbuf[dir_path.len] = 0;
        const dir = util.posix.opendir(zbuf[0..dir_path.len :0]) orelse return &.{};
        defer _ = util.posix.closedir(dir);

        while (util.posix.readdir(dir)) |ent| {
            if (ent.type == c.DT_LNK) continue;
            const name = std.mem.sliceTo(&ent.name, 0);
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            var is_dir = ent.type == c.DT_DIR;
            var is_file = ent.type == c.DT_REG;
            if (!is_dir and !is_file) {
                var full_buf: [types.max_path]u8 = undefined;
                const full = std.fmt.bufPrint(&full_buf, "{s}/{s}", .{ dir_path, name }) catch continue;
                const st = lstatPath(full);
                is_dir = st.is_dir;
                is_file = st.is_file;
            }
            if (!is_dir and !is_file) continue;
            const copy = gpa.dupe(u8, name) catch break;
            list.append(gpa, .{
                .name = copy,
                .is_dir = is_dir,
                .is_file = is_file,
            }) catch {
                gpa.free(copy);
                break;
            };
        }
    }

    return list.toOwnedSlice(gpa) catch &.{};
}

pub fn resolveAbsPath(gpa: std.mem.Allocator, path: []const u8) ?[]u8 {
    if (path.len == 0 or path.len >= types.max_path) return null;
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;

    var out_buf: [types.max_path]u8 = undefined;
    if (builtin.os.tag == .windows) {
        if (c._fullpath(&out_buf, zbuf[0..path.len :0], out_buf.len) == null) return null;
    } else {
        if (util.posix.realpath(zbuf[0..path.len :0], &out_buf) == null) return null;
    }
    const resolved = std.mem.sliceTo(&out_buf, 0);
    return gpa.dupe(u8, resolved) catch null;
}

pub fn joinPath(gpa: std.mem.Allocator, a: []const u8, b: []const u8) ![]u8 {
    if (a.len == 0) return gpa.dupe(u8, b);
    if (b.len == 0) return gpa.dupe(u8, a);
    const trimmed_a = std.mem.trimEnd(u8, a, "/\\");
    return std.fmt.allocPrint(gpa, "{s}/{s}", .{ trimmed_a, b });
}

fn isAbsPath(p: []const u8) bool {
    if (p.len == 0) return false;
    if (p[0] == '/' or p[0] == '\\') return true;
    if (p.len >= 3 and std.ascii.isAlphabetic(p[0]) and p[1] == ':' and (p[2] == '\\' or p[2] == '/')) return true;
    return false;
}

pub const RepoPaths = struct {
    work_tree: []u8,
    git_dir: []u8,
    common_dir: []u8,

    pub fn deinit(self: *RepoPaths, gpa: std.mem.Allocator) void {
        gpa.free(self.work_tree);
        gpa.free(self.git_dir);
        gpa.free(self.common_dir);
    }
};

fn parentDir(p: []const u8) ?[]const u8 {
    if (p.len <= 1) return null;
    const trimmed = std.mem.trimEnd(u8, p, "/\\");
    if (trimmed.len == 0) return null;
    if (builtin.os.tag == .windows and trimmed.len == 2 and trimmed[1] == ':') return null;
    const slash = std.mem.lastIndexOfAny(u8, trimmed, "/\\") orelse return null;
    if (slash == 0) return trimmed[0..1];
    if (builtin.os.tag == .windows and slash == 2 and trimmed[1] == ':') return trimmed[0..3];
    return trimmed[0..slash];
}

pub fn discoverRepo(gpa: std.mem.Allocator, abs_start: []const u8) ?RepoPaths {
    var cur: []const u8 = abs_start;
    while (true) {
        var dot_git_buf: [types.max_path]u8 = undefined;
        const dot_git = std.fmt.bufPrint(&dot_git_buf, "{s}/.git", .{std.mem.trimEnd(u8, cur, "/\\")}) catch return null;
        const st = statPath(dot_git);
        if (st.exists) {
            if (st.is_dir) {
                const wt = gpa.dupe(u8, cur) catch return null;
                const gd = gpa.dupe(u8, dot_git) catch {
                    gpa.free(wt);
                    return null;
                };
                const cd = gpa.dupe(u8, dot_git) catch {
                    gpa.free(wt);
                    gpa.free(gd);
                    return null;
                };
                return .{ .work_tree = wt, .git_dir = gd, .common_dir = cd };
            } else if (st.is_file) {
                const raw = readFileAlloc(gpa, dot_git, 16 * 1024) orelse return null;
                defer gpa.free(raw);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                if (!std.mem.startsWith(u8, trimmed, "gitdir:")) return null;
                const target_rel = std.mem.trim(u8, trimmed["gitdir:".len..], " \t\r\n");
                const gd_raw = if (isAbsPath(target_rel))
                    gpa.dupe(u8, target_rel) catch return null
                else
                    joinPath(gpa, cur, target_rel) catch return null;
                defer gpa.free(gd_raw);
                const gd = resolveAbsPath(gpa, gd_raw) orelse gpa.dupe(u8, gd_raw) catch return null;

                var cd: []u8 = undefined;
                const commondir_path = joinPath(gpa, gd, "commondir") catch {
                    gpa.free(gd);
                    return null;
                };
                defer gpa.free(commondir_path);
                if (readFileAlloc(gpa, commondir_path, 4096)) |cm_raw| {
                    defer gpa.free(cm_raw);
                    const cm_rel = std.mem.trim(u8, cm_raw, " \t\r\n");
                    const cm_joined = if (isAbsPath(cm_rel))
                        gpa.dupe(u8, cm_rel) catch {
                            gpa.free(gd);
                            return null;
                        }
                    else
                        joinPath(gpa, gd, cm_rel) catch {
                            gpa.free(gd);
                            return null;
                        };
                    defer gpa.free(cm_joined);
                    cd = resolveAbsPath(gpa, cm_joined) orelse gpa.dupe(u8, cm_joined) catch {
                        gpa.free(gd);
                        return null;
                    };
                } else {
                    cd = gpa.dupe(u8, gd) catch {
                        gpa.free(gd);
                        return null;
                    };
                }
                const wt = gpa.dupe(u8, cur) catch {
                    gpa.free(gd);
                    gpa.free(cd);
                    return null;
                };
                return .{ .work_tree = wt, .git_dir = gd, .common_dir = cd };
            }
        }
        cur = parentDir(cur) orelse return null;
    }
}

pub const Oid = [20]u8;

pub fn parseOidHex(hex: []const u8) ?Oid {
    if (hex.len < 40) return null;
    var out: Oid = undefined;
    for (0..20) |i| {
        const hi = hexVal(hex[i * 2]) orelse return null;
        const lo = hexVal(hex[i * 2 + 1]) orelse return null;
        out[i] = (hi << 4) | lo;
    }
    return out;
}

fn hexVal(ch: u8) ?u8 {
    if (ch >= '0' and ch <= '9') return ch - '0';
    if (ch >= 'a' and ch <= 'f') return ch - 'a' + 10;
    if (ch >= 'A' and ch <= 'F') return ch - 'A' + 10;
    return null;
}

pub fn formatOidHex(oid: Oid, out: *[40]u8) void {
    const digits = "0123456789abcdef";
    for (oid, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0f];
    }
}

pub const ObjectType = enum(u3) {
    commit = 1,
    tree = 2,
    blob = 3,
    tag = 4,
};

pub const GitObject = struct {
    kind: ObjectType,
    data: []u8,

    pub fn deinit(self: *const GitObject, gpa: std.mem.Allocator) void {
        gpa.free(self.data);
    }
};

const PackFile = struct {
    idx_data: []u8,
    pack_fp: *std.c.FILE,
    fanout: [256]u32,
    total: u32,
};

const CachedObj = struct {
    kind: ObjectType,
    data: []u8,
};

pub const ObjectStore = struct {
    gpa: std.mem.Allocator,
    common_dir: []const u8,
    packs: []PackFile = &.{},
    window_buf: []u8,
    cache: std.AutoHashMap(Oid, CachedObj),

    pub fn init(gpa: std.mem.Allocator, common_dir: []const u8) !ObjectStore {
        const wbuf = try gpa.alloc(u8, std.compress.flate.max_window_len);
        errdefer gpa.free(wbuf);

        var store = ObjectStore{
            .gpa = gpa,
            .common_dir = common_dir,
            .window_buf = wbuf,
            .cache = std.AutoHashMap(Oid, CachedObj).init(gpa),
        };
        store.loadPacks();
        return store;
    }

    pub fn deinit(self: *ObjectStore) void {
        for (self.packs) |p| {
            self.gpa.free(p.idx_data);
            _ = c.fclose(p.pack_fp);
        }
        self.gpa.free(self.packs);
        var it = self.cache.valueIterator();
        while (it.next()) |v| self.gpa.free(v.data);
        self.cache.deinit();
        self.gpa.free(self.window_buf);
    }

    fn loadPacks(self: *ObjectStore) void {
        const pack_dir = joinPath(self.gpa, self.common_dir, "objects/pack") catch return;
        defer self.gpa.free(pack_dir);

        const entries = listDir(self.gpa, pack_dir);
        defer freeDirEntries(self.gpa, entries);

        var list: std.ArrayList(PackFile) = .empty;
        for (entries) |e| {
            if (!e.is_file) continue;
            if (!std.mem.endsWith(u8, e.name, ".idx")) continue;
            const stem = e.name[0 .. e.name.len - 4];
            const idx_path = joinPath(self.gpa, pack_dir, e.name) catch continue;
            defer self.gpa.free(idx_path);
            const idx_data = readFileAlloc(self.gpa, idx_path, 64 * 1024 * 1024) orelse continue;
            if (idx_data.len < 8 + 256 * 4 + 40 or
                idx_data[0] != 0xff or idx_data[1] != 't' or idx_data[2] != 'O' or idx_data[3] != 'c' or
                std.mem.readInt(u32, idx_data[4..8], .big) != 2)
            {
                self.gpa.free(idx_data);
                continue;
            }
            var fanout: [256]u32 = undefined;
            for (0..256) |i| {
                fanout[i] = std.mem.readInt(u32, idx_data[8 + i * 4 ..][0..4], .big);
            }
            const total = fanout[255];
            const pack_name = std.fmt.allocPrint(self.gpa, "{s}.pack", .{stem}) catch {
                self.gpa.free(idx_data);
                continue;
            };
            defer self.gpa.free(pack_name);
            const pack_path = joinPath(self.gpa, pack_dir, pack_name) catch {
                self.gpa.free(idx_data);
                continue;
            };
            defer self.gpa.free(pack_path);
            if (pack_path.len >= types.max_path) {
                self.gpa.free(idx_data);
                continue;
            }
            var zpack: [types.max_path]u8 = undefined;
            @memcpy(zpack[0..pack_path.len], pack_path);
            zpack[pack_path.len] = 0;
            const pack_fp = c.fopen(zpack[0..pack_path.len :0], "rb") orelse {
                self.gpa.free(idx_data);
                continue;
            };
            list.append(self.gpa, .{
                .idx_data = idx_data,
                .pack_fp = pack_fp,
                .fanout = fanout,
                .total = total,
            }) catch {
                self.gpa.free(idx_data);
                _ = c.fclose(pack_fp);
            };
        }
        self.packs = list.toOwnedSlice(self.gpa) catch &.{};
    }

    fn cachePut(self: *ObjectStore, oid: Oid, kind: ObjectType, data: []const u8) void {
        if (data.len > 512 * 1024) return;
        if (self.cache.count() >= max_cache_entries) return;
        if (self.cache.contains(oid)) return;
        const copy = self.gpa.dupe(u8, data) catch return;
        self.cache.put(oid, .{ .kind = kind, .data = copy }) catch {
            self.gpa.free(copy);
        };
    }

    fn inflateZlib(self: *ObjectStore, compressed: []const u8, max_out: usize) ?[]u8 {
        var in: std.Io.Reader = .fixed(compressed);
        var aw: std.Io.Writer.Allocating = .init(self.gpa);
        errdefer aw.deinit();

        var dec: std.compress.flate.Decompress = .init(&in, .zlib, self.window_buf);
        const total = dec.reader.streamRemaining(&aw.writer) catch {
            aw.deinit();
            return null;
        };
        if (total > max_out) {
            aw.deinit();
            return null;
        }
        return aw.toOwnedSlice() catch {
            aw.deinit();
            return null;
        };
    }

    pub fn readObject(self: *ObjectStore, oid: Oid) ?GitObject {
        return self.readObjectDepth(oid, 0);
    }

    fn readObjectDepth(self: *ObjectStore, oid: Oid, depth: usize) ?GitObject {
        if (depth > max_delta_depth) return null;
        if (self.cache.get(oid)) |cached| {
            const copy = self.gpa.dupe(u8, cached.data) catch return null;
            return .{ .kind = cached.kind, .data = copy };
        }
        if (self.readLoose(oid)) |obj| {
            self.cachePut(oid, obj.kind, obj.data);
            return obj;
        }
        for (self.packs) |*p| {
            if (findInPackIdx(p, oid)) |pack_offset| {
                if (self.readPackObject(p, pack_offset, depth)) |obj| {
                    self.cachePut(oid, obj.kind, obj.data);
                    return obj;
                }
            }
        }
        return null;
    }

    fn readLoose(self: *ObjectStore, oid: Oid) ?GitObject {
        var hex: [40]u8 = undefined;
        formatOidHex(oid, &hex);
        var path_buf: [types.max_path]u8 = undefined;
        const path = std.fmt.bufPrint(&path_buf, "{s}/objects/{s}/{s}", .{
            std.mem.trimEnd(u8, self.common_dir, "/\\"),
            hex[0..2],
            hex[2..40],
        }) catch return null;

        const compressed = readFileAlloc(self.gpa, path, max_object_size) orelse return null;
        defer self.gpa.free(compressed);

        const inflated = self.inflateZlib(compressed, max_object_size) orelse return null;
        defer self.gpa.free(inflated);

        const nul = std.mem.indexOfScalar(u8, inflated, 0) orelse return null;
        const header = inflated[0..nul];
        const sp = std.mem.indexOfScalar(u8, header, ' ') orelse return null;
        const type_str = header[0..sp];
        const kind: ObjectType = if (std.mem.eql(u8, type_str, "commit"))
            .commit
        else if (std.mem.eql(u8, type_str, "tree"))
            .tree
        else if (std.mem.eql(u8, type_str, "blob"))
            .blob
        else if (std.mem.eql(u8, type_str, "tag"))
            .tag
        else
            return null;

        const payload = self.gpa.dupe(u8, inflated[nul + 1 ..]) catch return null;
        return .{ .kind = kind, .data = payload };
    }

    fn findInPackIdx(p: *const PackFile, oid: Oid) ?u64 {
        const b0 = oid[0];
        const start: u32 = if (b0 == 0) 0 else p.fanout[b0 - 1];
        const end: u32 = p.fanout[b0];
        if (start >= end or end > p.total) return null;

        const names_base: usize = 8 + 256 * 4;
        const crcs_base: usize = names_base + @as(usize, p.total) * 20;
        const offs_base: usize = crcs_base + @as(usize, p.total) * 4;
        const large_base: usize = offs_base + @as(usize, p.total) * 4;
        if (p.idx_data.len < large_base) return null;

        var lo: u32 = start;
        var hi: u32 = end;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const entry = p.idx_data[names_base + @as(usize, mid) * 20 ..][0..20];
            const ord = std.mem.order(u8, entry, &oid);
            switch (ord) {
                .eq => {
                    const raw_off = std.mem.readInt(u32, p.idx_data[offs_base + @as(usize, mid) * 4 ..][0..4], .big);
                    if ((raw_off & 0x80000000) == 0) {
                        return raw_off;
                    }
                    const lidx: usize = raw_off & 0x7fffffff;
                    const lpos = large_base + lidx * 8;
                    if (lpos + 8 > p.idx_data.len) return null;
                    return std.mem.readInt(u64, p.idx_data[lpos..][0..8], .big);
                },
                .lt => lo = mid + 1,
                .gt => hi = mid,
            }
        }
        return null;
    }

    fn readPackObject(self: *ObjectStore, p: *const PackFile, entry_off: u64, depth: usize) ?GitObject {
        if (depth > max_delta_depth) return null;

        const win = readFileRangeFp(self.gpa, p.pack_fp, entry_off, 64 * 1024) orelse return null;
        defer self.gpa.free(win);

        if (win.len < 2) return null;
        var pos: usize = 0;
        const b0 = win[pos];
        pos += 1;
        const obj_type: u3 = @intCast((b0 >> 4) & 7);
        var size: usize = b0 & 0x0f;
        var shift: u6 = 4;
        var cur_b = b0;
        while ((cur_b & 0x80) != 0) {
            if (pos >= win.len or shift >= 56) return null;
            cur_b = win[pos];
            pos += 1;
            size |= @as(usize, cur_b & 0x7f) << shift;
            shift += 7;
        }
        if (size > max_object_size) return null;

        var large_slice: ?[]u8 = null;
        defer if (large_slice) |s| self.gpa.free(s);
        var stream_slice: []const u8 = win[pos..];
        if (size + 1024 > stream_slice.len) {
            const need = @min(size + 64 * 1024, max_object_size + 64 * 1024);
            if (readFileRangeFp(self.gpa, p.pack_fp, entry_off + pos, need)) |ls| {
                large_slice = ls;
                stream_slice = ls;
            }
        }

        switch (obj_type) {
            1, 2, 3, 4 => {
                const inflated = self.inflateZlib(stream_slice, max_object_size) orelse return null;
                return .{ .kind = @fromBackingInt(@intCast(obj_type)), .data = inflated };
            },
            6 => { // OBJ_OFS_DELTA
                var dpos: usize = 0;
                if (dpos >= stream_slice.len) return null;
                var db = stream_slice[dpos];
                dpos += 1;
                var back_off: u64 = db & 0x7f;
                while ((db & 0x80) != 0) {
                    if (dpos >= stream_slice.len) return null;
                    db = stream_slice[dpos];
                    dpos += 1;
                    back_off = ((back_off + 1) << 7) | (db & 0x7f);
                }
                if (back_off == 0 or back_off > entry_off) return null;
                const base = self.readPackObject(p, entry_off - back_off, depth + 1) orelse return null;
                defer base.deinit(self.gpa);

                const delta = self.inflateZlib(stream_slice[dpos..], max_object_size) orelse return null;
                defer self.gpa.free(delta);

                const patched = applyDelta(self.gpa, base.data, delta) orelse return null;
                return .{ .kind = base.kind, .data = patched };
            },
            7 => { // OBJ_REF_DELTA
                if (stream_slice.len < 20) return null;
                var base_oid: Oid = undefined;
                @memcpy(&base_oid, stream_slice[0..20]);
                const base = self.readObjectDepth(base_oid, depth + 1) orelse return null;
                defer base.deinit(self.gpa);

                const delta = self.inflateZlib(stream_slice[20..], max_object_size) orelse return null;
                defer self.gpa.free(delta);

                const patched = applyDelta(self.gpa, base.data, delta) orelse return null;
                return .{ .kind = base.kind, .data = patched };
            },
            else => return null,
        }
    }
};

fn readDeltaSize(delta: []const u8, pos: *usize) ?usize {
    var result: usize = 0;
    var shift: u6 = 0;
    while (pos.* < delta.len) {
        const b = delta[pos.*];
        pos.* += 1;
        if (shift >= 56) return null;
        result |= @as(usize, b & 0x7f) << shift;
        if ((b & 0x80) == 0) return result;
        shift += 7;
    }
    return null;
}

pub fn applyDelta(gpa: std.mem.Allocator, base: []const u8, delta: []const u8) ?[]u8 {
    var pos: usize = 0;
    const src_size = readDeltaSize(delta, &pos) orelse return null;
    if (src_size != base.len) return null;
    const dst_size = readDeltaSize(delta, &pos) orelse return null;
    if (dst_size > max_object_size) return null;

    const out = gpa.alloc(u8, dst_size) catch return null;
    errdefer gpa.free(out);
    var out_pos: usize = 0;

    while (pos < delta.len) {
        const cmd = delta[pos];
        pos += 1;
        if ((cmd & 0x80) != 0) {
            var cp_off: usize = 0;
            var cp_size: usize = 0;
            if ((cmd & 0x01) != 0) {
                if (pos >= delta.len) return null;
                cp_off |= delta[pos];
                pos += 1;
            }
            if ((cmd & 0x02) != 0) {
                if (pos >= delta.len) return null;
                cp_off |= @as(usize, delta[pos]) << 8;
                pos += 1;
            }
            if ((cmd & 0x04) != 0) {
                if (pos >= delta.len) return null;
                cp_off |= @as(usize, delta[pos]) << 16;
                pos += 1;
            }
            if ((cmd & 0x08) != 0) {
                if (pos >= delta.len) return null;
                cp_off |= @as(usize, delta[pos]) << 24;
                pos += 1;
            }
            if ((cmd & 0x10) != 0) {
                if (pos >= delta.len) return null;
                cp_size |= delta[pos];
                pos += 1;
            }
            if ((cmd & 0x20) != 0) {
                if (pos >= delta.len) return null;
                cp_size |= @as(usize, delta[pos]) << 8;
                pos += 1;
            }
            if ((cmd & 0x40) != 0) {
                if (pos >= delta.len) return null;
                cp_size |= @as(usize, delta[pos]) << 16;
                pos += 1;
            }
            if (cp_size == 0) cp_size = 0x10000;
            if (cp_off + cp_size > base.len or out_pos + cp_size > dst_size) return null;
            @memcpy(out[out_pos .. out_pos + cp_size], base[cp_off .. cp_off + cp_size]);
            out_pos += cp_size;
        } else if (cmd > 0) {
            const ins_len: usize = cmd;
            if (pos + ins_len > delta.len or out_pos + ins_len > dst_size) return null;
            @memcpy(out[out_pos .. out_pos + ins_len], delta[pos .. pos + ins_len]);
            pos += ins_len;
            out_pos += ins_len;
        } else {
            return null;
        }
    }
    if (out_pos != dst_size) return null;
    return out;
}

fn loadPackedRefs(gpa: std.mem.Allocator, common_dir: []const u8, map: *std.StringHashMap(Oid)) void {
    const path = joinPath(gpa, common_dir, "packed-refs") catch return;
    defer gpa.free(path);
    const content = readFileAlloc(gpa, path, 16 * 1024 * 1024) orelse return;
    defer gpa.free(content);

    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#' or line[0] == '^') continue;
        const sp = std.mem.indexOfScalar(u8, line, ' ') orelse continue;
        const oid = parseOidHex(line[0..sp]) orelse continue;
        const ref_name = std.mem.trim(u8, line[sp + 1 ..], " \t\r");
        if (ref_name.len == 0) continue;
        if (!map.contains(ref_name)) {
            const k = gpa.dupe(u8, ref_name) catch continue;
            map.put(k, oid) catch gpa.free(k);
        }
    }
}

fn collectLooseRefs(
    gpa: std.mem.Allocator,
    base_dir: []const u8,
    prefix: []const u8,
    seen: *std.StringHashMap(void),
) void {
    const entries = listDir(gpa, base_dir);
    defer freeDirEntries(gpa, entries);

    for (entries) |e| {
        const full = joinPath(gpa, base_dir, e.name) catch continue;
        defer gpa.free(full);
        const rel = if (prefix.len == 0)
            gpa.dupe(u8, e.name) catch continue
        else
            std.fmt.allocPrint(gpa, "{s}/{s}", .{ prefix, e.name }) catch continue;

        if (e.is_dir) {
            collectLooseRefs(gpa, full, rel, seen);
            gpa.free(rel);
        } else {
            if (!seen.contains(rel)) {
                seen.put(rel, {}) catch gpa.free(rel);
            } else {
                gpa.free(rel);
            }
        }
    }
}

fn resolveRefOid(
    gpa: std.mem.Allocator,
    paths: *const RepoPaths,
    ref_name: []const u8,
    packed_refs: *const std.StringHashMap(Oid),
) ?Oid {
    const candidates = [_][]const u8{ paths.git_dir, paths.common_dir };
    for (candidates) |dir| {
        const p = joinPath(gpa, dir, ref_name) catch continue;
        defer gpa.free(p);
        if (readFileAlloc(gpa, p, 4096)) |raw| {
            defer gpa.free(raw);
            const trimmed = std.mem.trim(u8, raw, " \t\r\n");
            if (std.mem.startsWith(u8, trimmed, "ref: ")) {
                return resolveRefOid(gpa, paths, std.mem.trim(u8, trimmed[5..], " \t\r\n"), packed_refs);
            }
            if (parseOidHex(trimmed)) |oid| return oid;
        }
    }
    return packed_refs.get(ref_name);
}

fn isVersionTag(tag: []const u8) bool {
    if (tag.len == 0) return false;
    if (tag[0] >= '0' and tag[0] <= '9') return true;
    if ((tag[0] == 'v' or tag[0] == 'V') and tag.len > 1 and tag[1] >= '0' and tag[1] <= '9') return true;
    return false;
}

fn compareVersionTags(a_in: []const u8, b_in: []const u8) std.math.Order {
    const a = if (a_in.len > 0 and (a_in[0] == 'v' or a_in[0] == 'V')) a_in[1..] else a_in;
    const b = if (b_in.len > 0 and (b_in[0] == 'v' or b_in[0] == 'V')) b_in[1..] else b_in;
    var ia: usize = 0;
    var ib: usize = 0;
    while (ia < a.len and ib < b.len) {
        const da = a[ia] >= '0' and a[ia] <= '9';
        const db = b[ib] >= '0' and b[ib] <= '9';
        if (da and db) {
            var va: u64 = 0;
            while (ia < a.len and a[ia] >= '0' and a[ia] <= '9') : (ia += 1) {
                va = va *| 10 +| (a[ia] - '0');
            }
            var vb: u64 = 0;
            while (ib < b.len and b[ib] >= '0' and b[ib] <= '9') : (ib += 1) {
                vb = vb *| 10 +| (b[ib] - '0');
            }
            if (va != vb) return std.math.order(va, vb);
        } else {
            if (a[ia] != b[ib]) return std.math.order(a[ia], b[ib]);
            ia += 1;
            ib += 1;
        }
    }
    return std.math.order(a.len, b.len);
}

fn parseOriginUrl(gpa: std.mem.Allocator, common_dir: []const u8) ?[]u8 {
    const cfg_path = joinPath(gpa, common_dir, "config") catch return null;
    defer gpa.free(cfg_path);
    const content = readFileAlloc(gpa, cfg_path, 512 * 1024) orelse return null;
    defer gpa.free(content);

    var in_origin = false;
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#' or line[0] == ';') continue;
        if (line[0] == '[') {
            in_origin = std.mem.eql(u8, line, "[remote \"origin\"]");
            continue;
        }
        if (in_origin) {
            if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
                const k = std.mem.trim(u8, line[0..eq], " \t");
                if (std.mem.eql(u8, k, "url")) {
                    const v = std.mem.trim(u8, line[eq + 1 ..], " \t");
                    if (v.len > 0) return gpa.dupe(u8, v) catch null;
                }
            }
        }
    }
    return null;
}

pub const AuthorStat = struct {
    name: []u8,
    commits: usize,
    percentage: f64,
};

pub const GitRepoResult = struct {
    branch: []u8,
    head_oid: ?Oid,
    branches_count: usize,
    tags_count: usize,
    version: ?[]u8,
    repo_url: ?[]u8,
    commits_count: usize,
    commits_capped: bool,
    created_at: ?i64,
    last_change: ?i64,
    contributors_count: usize,
    authors: []AuthorStat,
    head_tree_oid: ?Oid,
    contrib_days: [371]u32 = @splat(0),
    contrib_start_day: i64 = 0,
    contrib_len: usize = 0,
    contrib_year_total: u32 = 0,

    pub fn deinit(self: *GitRepoResult, gpa: std.mem.Allocator) void {
        gpa.free(self.branch);
        if (self.version) |v| gpa.free(v);
        if (self.repo_url) |u| gpa.free(u);
        for (self.authors) |a| gpa.free(a.name);
        gpa.free(self.authors);
    }
};

const CommitNode = struct {
    oid: Oid,
    ts: i64,
};

fn compareCommitNode(_: void, a: CommitNode, b: CommitNode) std.math.Order {
    // Max-heap by timestamp (PriorityQueue pops smallest first, so reverse order)
    return std.math.order(b.ts, a.ts);
}

const ParsedCommit = struct {
    tree_oid: ?Oid = null,
    parents: [8]Oid = undefined,
    parent_count: usize = 0,
    author_name: []const u8 = "",
    timestamp: i64 = 0,
    has_timestamp: bool = false,
};

fn parseCommit(data: []const u8) ParsedCommit {
    var res = ParsedCommit{};
    var pos: usize = 0;
    while (pos < data.len) {
        const nl = std.mem.indexOfScalarPos(u8, data, pos, '\n') orelse data.len;
        const line = data[pos..nl];
        pos = if (nl < data.len) nl + 1 else data.len;
        if (line.len == 0) break;

        if (std.mem.startsWith(u8, line, "tree ")) {
            res.tree_oid = parseOidHex(line[5..]);
        } else if (std.mem.startsWith(u8, line, "parent ")) {
            if (res.parent_count < res.parents.len) {
                if (parseOidHex(line[7..])) |poid| {
                    res.parents[res.parent_count] = poid;
                    res.parent_count += 1;
                }
            }
        } else if (std.mem.startsWith(u8, line, "author ")) {
            const rest = line[7..];
            if (std.mem.lastIndexOfScalar(u8, rest, '<')) |lt| {
                res.author_name = std.mem.trim(u8, rest[0..lt], " \t");
                if (std.mem.indexOfScalarPos(u8, rest, lt, '>')) |gt| {
                    const after = std.mem.trim(u8, rest[gt + 1 ..], " \t");
                    const sp = std.mem.indexOfScalar(u8, after, ' ') orelse after.len;
                    if (std.fmt.parseInt(i64, after[0..sp], 10)) |ts| {
                        res.timestamp = ts;
                        res.has_timestamp = true;
                    } else |_| {}
                }
            }
        }
    }
    return res;
}

pub fn collectRepoMetadata(
    gpa: std.mem.Allocator,
    paths: *const RepoPaths,
    store: *ObjectStore,
    max_commits: u32,
    max_authors: u32,
    need_commits: bool,
) !GitRepoResult {
    var packed_refs = std.StringHashMap(Oid).init(gpa);
    defer {
        var it = packed_refs.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        packed_refs.deinit();
    }
    loadPackedRefs(gpa, paths.common_dir, &packed_refs);

    var branch: []u8 = try gpa.dupe(u8, "HEAD");
    errdefer gpa.free(branch);
    var head_oid: ?Oid = null;

    const head_path = try joinPath(gpa, paths.git_dir, "HEAD");
    defer gpa.free(head_path);
    if (readFileAlloc(gpa, head_path, 4096)) |raw| {
        defer gpa.free(raw);
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (std.mem.startsWith(u8, trimmed, "ref:")) {
            const ref_name = std.mem.trim(u8, trimmed[4..], " \t\r\n");
            const short = if (std.mem.startsWith(u8, ref_name, "refs/heads/"))
                ref_name["refs/heads/".len..]
            else
                ref_name;
            gpa.free(branch);
            branch = try gpa.dupe(u8, short);
            head_oid = resolveRefOid(gpa, paths, ref_name, &packed_refs);
        } else if (parseOidHex(trimmed)) |oid| {
            head_oid = oid;
            gpa.free(branch);
            branch = try gpa.dupe(u8, trimmed[0..7]);
        }
    }

    var branch_set = std.StringHashMap(void).init(gpa);
    defer {
        var it = branch_set.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        branch_set.deinit();
    }
    const heads_dir = try joinPath(gpa, paths.common_dir, "refs/heads");
    defer gpa.free(heads_dir);
    collectLooseRefs(gpa, heads_dir, "", &branch_set);
    {
        var pit = packed_refs.keyIterator();
        while (pit.next()) |k| {
            if (std.mem.startsWith(u8, k.*, "refs/heads/")) {
                const name = k.*["refs/heads/".len..];
                if (!branch_set.contains(name)) {
                    const copy = gpa.dupe(u8, name) catch continue;
                    branch_set.put(copy, {}) catch gpa.free(copy);
                }
            }
        }
    }

    var tag_set = std.StringHashMap(void).init(gpa);
    defer {
        var it = tag_set.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        tag_set.deinit();
    }
    const tags_dir = try joinPath(gpa, paths.common_dir, "refs/tags");
    defer gpa.free(tags_dir);
    collectLooseRefs(gpa, tags_dir, "", &tag_set);
    {
        var pit = packed_refs.keyIterator();
        while (pit.next()) |k| {
            if (std.mem.startsWith(u8, k.*, "refs/tags/")) {
                const name = k.*["refs/tags/".len..];
                if (!tag_set.contains(name)) {
                    const copy = gpa.dupe(u8, name) catch continue;
                    tag_set.put(copy, {}) catch gpa.free(copy);
                }
            }
        }
    }

    var best_tag: ?[]const u8 = null;
    {
        var tit = tag_set.keyIterator();
        while (tit.next()) |k| {
            if (!isVersionTag(k.*)) continue;
            if (best_tag == null or compareVersionTags(k.*, best_tag.?) == .gt) {
                best_tag = k.*;
            }
        }
    }
    const version = if (best_tag) |bt| try gpa.dupe(u8, bt) else null;
    errdefer if (version) |v| gpa.free(v);

    const repo_url = parseOriginUrl(gpa, paths.common_dir);
    errdefer if (repo_url) |u| gpa.free(u);

    var commits_count: usize = 0;
    var commits_capped = false;
    var created_at: ?i64 = null;
    var last_change: ?i64 = null;
    var head_tree_oid: ?Oid = null;

    const now_ts = nowUnixSeconds();
    const today_day: i64 = @divFloor(now_ts, 86400);
    const today_dow: usize = @intCast(@mod(today_day + 4, 7)); // 0=Sun..6=Sat (1970-01-01 was Thursday)
    const contrib_len: usize = 52 * 7 + today_dow + 1;
    const contrib_start_day: i64 = today_day - @as(i64, @intCast(contrib_len - 1));
    var contrib_days: [371]u32 = @splat(0);
    var contrib_year_total: u32 = 0;

    var author_counts = std.StringHashMap(usize).init(gpa);
    defer {
        var ait = author_counts.keyIterator();
        while (ait.next()) |k| gpa.free(k.*);
        author_counts.deinit();
    }

    if (head_oid) |hoid| {
        if (!need_commits) {
            if (store.readObject(hoid)) |obj| {
                defer obj.deinit(gpa);
                if (obj.kind == .commit) {
                    const pc = parseCommit(obj.data);
                    head_tree_oid = pc.tree_oid;
                }
            }
        } else {
            var visited = std.AutoHashMap(Oid, void).init(gpa);
            defer visited.deinit();
            var pq = std.PriorityQueue(CommitNode, void, compareCommitNode).empty;
            defer pq.deinit(gpa);

            const first_ts: i64 = blk: {
                if (store.readObject(hoid)) |obj| {
                    defer obj.deinit(gpa);
                    if (obj.kind == .commit) {
                        const pc = parseCommit(obj.data);
                        break :blk if (pc.has_timestamp) pc.timestamp else 0;
                    }
                }
                break :blk 0;
            };
            try visited.put(hoid, {});
            try pq.push(gpa, .{ .oid = hoid, .ts = first_ts });

            while (pq.pop()) |node| {
                if (commits_count >= max_commits) {
                    commits_capped = true;
                    break;
                }
                const obj = store.readObject(node.oid) orelse continue;
                defer obj.deinit(gpa);
                if (obj.kind != .commit) continue;

                const pc = parseCommit(obj.data);
                if (commits_count == 0) head_tree_oid = pc.tree_oid;
                commits_count += 1;

                if (pc.has_timestamp) {
                    if (last_change == null or pc.timestamp > last_change.?) last_change = pc.timestamp;
                    if (created_at == null or pc.timestamp < created_at.?) created_at = pc.timestamp;
                    const c_day = @divFloor(pc.timestamp, 86400);
                    if (c_day >= contrib_start_day and c_day <= today_day) {
                        const c_idx: usize = @intCast(c_day - contrib_start_day);
                        contrib_days[c_idx] +|= 1;
                        contrib_year_total +|= 1;
                    }
                }

                if (pc.author_name.len > 0) {
                    const gop = try author_counts.getOrPut(pc.author_name);
                    if (!gop.found_existing) {
                        gop.key_ptr.* = try gpa.dupe(u8, pc.author_name);
                        gop.value_ptr.* = 0;
                    }
                    gop.value_ptr.* += 1;
                }

                for (pc.parents[0..pc.parent_count]) |poid| {
                    if (!visited.contains(poid)) {
                        try visited.put(poid, {});
                        var pts: i64 = pc.timestamp - 1;
                        if (store.readObject(poid)) |pobj| {
                            defer pobj.deinit(gpa);
                            if (pobj.kind == .commit) {
                                const ppc = parseCommit(pobj.data);
                                if (ppc.has_timestamp) pts = ppc.timestamp;
                            }
                        }
                        try pq.push(gpa, .{ .oid = poid, .ts = pts });
                    }
                }
            }
            if (pq.items.len > 0) commits_capped = true;
        }
    }

    const contributors_count = author_counts.count();
    var all_authors: std.ArrayList(AuthorStat) = .empty;
    errdefer {
        for (all_authors.items) |a| gpa.free(a.name);
        all_authors.deinit(gpa);
    }
    {
        var ait = author_counts.iterator();
        while (ait.next()) |kv| {
            const pct: f64 = if (commits_count > 0)
                (@as(f64, @floatFromInt(kv.value_ptr.*)) / @as(f64, @floatFromInt(commits_count))) * 100.0
            else
                0.0;
            try all_authors.append(gpa, .{
                .name = try gpa.dupe(u8, kv.key_ptr.*),
                .commits = kv.value_ptr.*,
                .percentage = pct,
            });
        }
    }
    std.mem.sort(AuthorStat, all_authors.items, {}, struct {
        fn less(_: void, a: AuthorStat, b: AuthorStat) bool {
            return a.commits > b.commits;
        }
    }.less);

    const keep = @min(all_authors.items.len, max_authors);
    for (all_authors.items[keep..]) |a| gpa.free(a.name);
    all_authors.shrinkAndFree(gpa, keep);

    return .{
        .branch = branch,
        .head_oid = head_oid,
        .branches_count = branch_set.count(),
        .tags_count = tag_set.count(),
        .version = version,
        .repo_url = repo_url,
        .commits_count = commits_count,
        .commits_capped = commits_capped,
        .created_at = created_at,
        .last_change = last_change,
        .contributors_count = contributors_count,
        .authors = try all_authors.toOwnedSlice(gpa),
        .head_tree_oid = head_tree_oid,
        .contrib_days = contrib_days,
        .contrib_start_day = contrib_start_day,
        .contrib_len = contrib_len,
        .contrib_year_total = contrib_year_total,
    };
}

pub const IndexEntry = struct {
    oid: Oid,
    mode: u32,
    mtime_sec: u32,
    size: u32,
    slot: u32,
};

pub const ParsedIndex = struct {
    raw: []u8,
    v4_arena: std.heap.ArenaAllocator,
    entries: std.StringHashMap(IndexEntry),
    paths: [][]const u8,
    cache_tree_root_oid: ?Oid,

    pub fn deinit(self: *ParsedIndex, gpa: std.mem.Allocator) void {
        self.entries.deinit();
        gpa.free(self.paths);
        self.v4_arena.deinit();
        gpa.free(self.raw);
    }
};

fn readIndexVarint(data: []const u8, pos: *usize) ?usize {
    if (pos.* >= data.len) return null;
    var b = data[pos.*];
    pos.* += 1;
    var val: usize = b & 0x7f;
    while ((b & 0x80) != 0) {
        if (pos.* >= data.len) return null;
        b = data[pos.*];
        pos.* += 1;
        val = ((val + 1) << 7) | (b & 0x7f);
    }
    return val;
}

pub fn parseIndexBytes(gpa: std.mem.Allocator, raw: []u8) ?ParsedIndex {
    if (raw.len < 12 or !std.mem.eql(u8, raw[0..4], "DIRC")) {
        gpa.free(raw);
        return null;
    }
    const ver = std.mem.readInt(u32, raw[4..8], .big);
    if (ver < 2 or ver > 4) {
        gpa.free(raw);
        return null;
    }
    const count = std.mem.readInt(u32, raw[8..12], .big);

    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    var entries = std.StringHashMap(IndexEntry).init(gpa);
    errdefer entries.deinit();
    entries.ensureTotalCapacity(count) catch {
        gpa.free(raw);
        return null;
    };
    const paths = gpa.alloc([]const u8, count) catch {
        gpa.free(raw);
        return null;
    };
    errdefer gpa.free(paths);

    var pos: usize = 12;
    var prev_name: []const u8 = "";
    var parsed_count: usize = 0;

    var i: u32 = 0;
    while (i < count and pos + 62 <= raw.len) : (i += 1) {
        const entry_start = pos;
        const mtime_sec = std.mem.readInt(u32, raw[pos + 8 ..][0..4], .big);
        const mode = std.mem.readInt(u32, raw[pos + 24 ..][0..4], .big);
        const file_size = std.mem.readInt(u32, raw[pos + 36 ..][0..4], .big);
        var oid: Oid = undefined;
        @memcpy(&oid, raw[pos + 40 ..][0..20]);
        const flags = std.mem.readInt(u16, raw[pos + 60 ..][0..2], .big);
        pos += 62;
        if (ver >= 3 and (flags & 0x4000) != 0) {
            if (pos + 2 > raw.len) break;
            pos += 2;
        }

        var name_slice: []const u8 = undefined;
        if (ver == 4) {
            const strip = readIndexVarint(raw, &pos) orelse break;
            const nul = std.mem.indexOfScalarPos(u8, raw, pos, 0) orelse break;
            const suffix = raw[pos..nul];
            pos = nul + 1;
            const keep = if (strip <= prev_name.len) prev_name.len - strip else 0;
            const buf = arena.allocator().alloc(u8, keep + suffix.len) catch break;
            if (keep > 0) @memcpy(buf[0..keep], prev_name[0..keep]);
            @memcpy(buf[keep..], suffix);
            name_slice = buf;
            prev_name = buf;
        } else {
            const nul = std.mem.indexOfScalarPos(u8, raw, pos, 0) orelse break;
            name_slice = raw[pos..nul];
            const entry_len = (nul + 1) - entry_start;
            const pad = (8 - (entry_len % 8)) % 8;
            pos = nul + 1 + pad;
        }

        const slot: u32 = @intCast(parsed_count);
        if (!entries.contains(name_slice)) {
            entries.putAssumeCapacity(name_slice, .{
                .oid = oid,
                .mode = mode,
                .mtime_sec = mtime_sec,
                .size = file_size,
                .slot = slot,
            });
            paths[parsed_count] = name_slice;
            parsed_count += 1;
        }
    }

    var cache_tree_root_oid: ?Oid = null;
    if (raw.len >= 20) {
        const ext_limit = raw.len - 20;
        while (pos + 8 <= ext_limit) {
            const ext_sig = raw[pos .. pos + 4];
            const ext_len = std.mem.readInt(u32, raw[pos + 4 ..][0..4], .big);
            pos += 8;
            if (pos + ext_len > ext_limit) break;
            if (std.mem.eql(u8, ext_sig, "TREE")) {
                const body = raw[pos .. pos + ext_len];
                if (std.mem.indexOfScalar(u8, body, 0)) |nul| {
                    if (nul == 0) {
                        if (std.mem.indexOfScalarPos(u8, body, nul + 1, '\n')) |nl| {
                            const counts_line = body[nul + 1 .. nl];
                            const sp = std.mem.indexOfScalar(u8, counts_line, ' ') orelse counts_line.len;
                            const ec = std.fmt.parseInt(i64, counts_line[0..sp], 10) catch -1;
                            if (ec >= 0 and nl + 1 + 20 <= body.len) {
                                var root_oid: Oid = undefined;
                                @memcpy(&root_oid, body[nl + 1 ..][0..20]);
                                cache_tree_root_oid = root_oid;
                            }
                        }
                    }
                }
                break;
            }
            pos += ext_len;
        }
    }

    const final_paths = gpa.realloc(paths, parsed_count) catch paths[0..parsed_count];
    return .{
        .raw = raw,
        .v4_arena = arena,
        .entries = entries,
        .paths = final_paths,
        .cache_tree_root_oid = cache_tree_root_oid,
    };
}

pub fn loadParsedIndex(gpa: std.mem.Allocator, git_dir: []const u8) ?ParsedIndex {
    const idx_path = joinPath(gpa, git_dir, "index") catch return null;
    defer gpa.free(idx_path);
    const data = readFileAlloc(gpa, idx_path, 64 * 1024 * 1024) orelse return null;
    return parseIndexBytes(gpa, data);
}

pub fn indexMatchesHeadTree(idx: *const ParsedIndex, head_tree_oid: ?Oid) bool {
    const root_oid = idx.cache_tree_root_oid orelse return false;
    const head_oid = head_tree_oid orelse return false;
    return std.mem.eql(u8, &root_oid, &head_oid);
}

fn loadTreeRecursive(
    gpa: std.mem.Allocator,
    store: *ObjectStore,
    tree_oid: Oid,
    prefix: []const u8,
    out: *std.StringHashMap(Oid),
) void {
    const obj = store.readObject(tree_oid) orelse return;
    defer obj.deinit(gpa);
    if (obj.kind != .tree) return;

    var pos: usize = 0;
    while (pos < obj.data.len) {
        const sp = std.mem.indexOfScalarPos(u8, obj.data, pos, ' ') orelse break;
        const mode = obj.data[pos..sp];
        const nul = std.mem.indexOfScalarPos(u8, obj.data, sp + 1, 0) orelse break;
        const name = obj.data[sp + 1 .. nul];
        if (nul + 1 + 20 > obj.data.len) break;
        var oid: Oid = undefined;
        @memcpy(&oid, obj.data[nul + 1 ..][0..20]);
        pos = nul + 1 + 20;

        const rel = if (prefix.len == 0)
            gpa.dupe(u8, name) catch continue
        else
            std.fmt.allocPrint(gpa, "{s}/{s}", .{ prefix, name }) catch continue;

        if (std.mem.eql(u8, mode, "40000") or std.mem.eql(u8, mode, "040000")) {
            loadTreeRecursive(gpa, store, oid, rel, out);
            gpa.free(rel);
        } else if (std.mem.eql(u8, mode, "160000") or std.mem.eql(u8, mode, "120000")) {
            gpa.free(rel); // submodule gitlink or symlink
        } else {
            if (!out.contains(rel)) {
                out.put(rel, oid) catch gpa.free(rel);
            } else {
                gpa.free(rel);
            }
        }
    }
}

pub fn isBinaryBytes(data: []const u8) bool {
    const check_len = @min(data.len, 1024);
    return std.mem.indexOfScalar(u8, data[0..check_len], 0) != null;
}

pub fn countRawLines(data: []const u8) usize {
    if (data.len == 0) return 0;
    var count: usize = 0;
    for (data) |b| {
        if (b == '\n') count += 1;
    }
    if (data[data.len - 1] != '\n') count += 1;
    return count;
}

fn splitLinesAlloc(gpa: std.mem.Allocator, data: []const u8) ![]const []const u8 {
    if (data.len == 0) return &.{};
    var lines: std.ArrayList([]const u8) = .empty;
    errdefer lines.deinit(gpa);
    var start: usize = 0;
    for (data, 0..) |b, i| {
        if (b == '\n') {
            var end = i;
            if (end > start and data[end - 1] == '\r') end -= 1;
            try lines.append(gpa, data[start..end]);
            start = i + 1;
        }
    }
    if (start < data.len) {
        var end = data.len;
        if (end > start and data[end - 1] == '\r') end -= 1;
        try lines.append(gpa, data[start..end]);
    }
    return lines.toOwnedSlice(gpa);
}

pub const DiffCounts = struct {
    added: usize = 0,
    removed: usize = 0,
};

pub fn myersLineDiff(gpa: std.mem.Allocator, old_bytes: []const u8, new_bytes: []const u8) DiffCounts {
    const old_all = splitLinesAlloc(gpa, old_bytes) catch return .{};
    defer gpa.free(old_all);
    const new_all = splitLinesAlloc(gpa, new_bytes) catch return .{};
    defer gpa.free(new_all);

    var prefix: usize = 0;
    while (prefix < old_all.len and prefix < new_all.len and std.mem.eql(u8, old_all[prefix], new_all[prefix])) : (prefix += 1) {}

    var old_end = old_all.len;
    var new_end = new_all.len;
    while (old_end > prefix and new_end > prefix and std.mem.eql(u8, old_all[old_end - 1], new_all[new_end - 1])) {
        old_end -= 1;
        new_end -= 1;
    }

    const a = old_all[prefix..old_end];
    const b = new_all[prefix..new_end];
    const n = a.len;
    const m = b.len;
    if (n == 0 and m == 0) return .{};
    if (n == 0) return .{ .added = m, .removed = 0 };
    if (m == 0) return .{ .added = 0, .removed = n };

    const max_d: usize = @min(n + m, max_myers_d);
    const offset: isize = @intCast(max_d);
    const v = gpa.alloc(isize, 2 * max_d + 1) catch return .{ .added = m, .removed = n };
    defer gpa.free(v);
    @memset(v, -1);
    v[@intCast(offset + 1)] = 0;

    var d: usize = 0;
    while (d <= max_d) : (d += 1) {
        const d_i: isize = @intCast(d);
        var k: isize = -d_i;
        while (k <= d_i) : (k += 2) {
            const k_idx: usize = @intCast(k + offset);
            var x: isize = undefined;
            if (k == -d_i or (k != d_i and v[k_idx - 1] < v[k_idx + 1])) {
                x = v[k_idx + 1];
            } else {
                x = v[k_idx - 1] + 1;
            }
            var y = x - k;
            while (x >= 0 and y >= 0 and @as(usize, @intCast(x)) < n and @as(usize, @intCast(y)) < m and
                std.mem.eql(u8, a[@intCast(x)], b[@intCast(y)]))
            {
                x += 1;
                y += 1;
            }
            v[k_idx] = x;
            if (x >= @as(isize, @intCast(n)) and y >= @as(isize, @intCast(m))) {
                const n_i: isize = @intCast(n);
                const m_i: isize = @intCast(m);
                const added: usize = @intCast(@divExact(d_i + m_i - n_i, 2));
                const removed: usize = @intCast(@divExact(d_i - m_i + n_i, 2));
                return .{ .added = added, .removed = removed };
            }
        }
    }

    // Fallback for huge rewrites exceeding max_myers_d: line multiset diff
    var counts = std.StringHashMap(isize).init(gpa);
    defer counts.deinit();
    for (a) |line| {
        const gop = counts.getOrPut(line) catch return .{ .added = m, .removed = n };
        if (!gop.found_existing) gop.value_ptr.* = 0;
        gop.value_ptr.* -= 1;
    }
    for (b) |line| {
        const gop = counts.getOrPut(line) catch return .{ .added = m, .removed = n };
        if (!gop.found_existing) gop.value_ptr.* = 0;
        gop.value_ptr.* += 1;
    }
    var added: usize = 0;
    var removed: usize = 0;
    var it = counts.valueIterator();
    while (it.next()) |val| {
        if (val.* > 0) added += @intCast(val.*) else if (val.* < 0) removed += @intCast(-val.*);
    }
    return .{ .added = added, .removed = removed };
}

pub fn computePendingFromScan(
    gpa: std.mem.Allocator,
    paths: *const RepoPaths,
    store: *ObjectStore,
    idx: *const ParsedIndex,
    seen_slots: []const u8,
    dirty_paths: []const []const u8,
    untracked_added: usize,
) DiffCounts {
    var totals = DiffCounts{ .added = untracked_added, .removed = 0 };

    for (dirty_paths) |rel| {
        const entry = idx.entries.get(rel) orelse continue;
        if ((entry.mode & 0o170000) == 0o120000 or (entry.mode & 0o170000) == 0o160000) continue;

        const full = joinPath(gpa, paths.work_tree, rel) catch continue;
        defer gpa.free(full);

        const disk = readFileAlloc(gpa, full, 8 * 1024 * 1024) orelse continue;
        defer gpa.free(disk);
        if (isBinaryBytes(disk)) continue;

        const obj = store.readObject(entry.oid) orelse continue;
        defer obj.deinit(gpa);
        if (obj.kind != .blob or isBinaryBytes(obj.data)) continue;

        if (!std.mem.eql(u8, obj.data, disk)) {
            const d = myersLineDiff(gpa, obj.data, disk);
            totals.added += d.added;
            totals.removed += d.removed;
        }
    }

    for (idx.paths, 0..) |rel, slot| {
        if (slot < seen_slots.len and seen_slots[slot] != 0) continue;
        const entry = idx.entries.get(rel) orelse continue;
        if ((entry.mode & 0o170000) == 0o120000 or (entry.mode & 0o170000) == 0o160000) continue;

        const full = joinPath(gpa, paths.work_tree, rel) catch continue;
        defer gpa.free(full);
        const st = lstatPath(full);
        if (!st.exists or !st.is_file) {
            if (store.readObject(entry.oid)) |obj| {
                defer obj.deinit(gpa);
                if (obj.kind == .blob and !isBinaryBytes(obj.data)) {
                    totals.removed += countRawLines(obj.data);
                }
            }
        }
    }

    return totals;
}

pub fn computePendingDiff(
    gpa: std.mem.Allocator,
    paths: *const RepoPaths,
    store: *ObjectStore,
    head_tree_oid: ?Oid,
    scanned_rel_paths: []const []const u8,
) DiffCounts {
    var totals = DiffCounts{};
    const tree_oid = head_tree_oid orelse {
        // Unborn branch: all scanned non-ignored files are new
        for (scanned_rel_paths) |rel| {
            const full = joinPath(gpa, paths.work_tree, rel) catch continue;
            defer gpa.free(full);
            const data = readFileAlloc(gpa, full, 8 * 1024 * 1024) orelse continue;
            defer gpa.free(data);
            if (!isBinaryBytes(data)) totals.added += countRawLines(data);
        }
        return totals;
    };

    var head_files = std.StringHashMap(Oid).init(gpa);
    defer {
        var it = head_files.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        head_files.deinit();
    }
    loadTreeRecursive(gpa, store, tree_oid, "", &head_files);

    var idx_opt = loadParsedIndex(gpa, paths.git_dir);
    defer if (idx_opt) |*idx| idx.deinit(gpa);

    var hit = head_files.iterator();
    while (hit.next()) |kv| {
        const rel = kv.key_ptr.*;
        const blob_oid = kv.value_ptr.*;
        const full = joinPath(gpa, paths.work_tree, rel) catch continue;
        defer gpa.free(full);

        const st = lstatPath(full);
        if (!st.exists or !st.is_file) {
            if (store.readObject(blob_oid)) |obj| {
                defer obj.deinit(gpa);
                if (obj.kind == .blob and !isBinaryBytes(obj.data)) {
                    totals.removed += countRawLines(obj.data);
                }
            }
            continue;
        }

        if (idx_opt) |*idx| {
            if (idx.entries.get(rel)) |ent| {
                const mtime32: u32 = @truncate(@as(u64, @bitCast(st.mtime_sec)));
                const size32: u32 = @truncate(st.size);
                if (std.mem.eql(u8, &ent.oid, &blob_oid) and ent.size == size32 and ent.mtime_sec == mtime32) {
                    continue;
                }
            }
        }

        const disk = readFileAlloc(gpa, full, 8 * 1024 * 1024) orelse continue;
        defer gpa.free(disk);
        if (isBinaryBytes(disk)) continue;

        const obj = store.readObject(blob_oid) orelse continue;
        defer obj.deinit(gpa);
        if (obj.kind != .blob or isBinaryBytes(obj.data)) continue;

        if (!std.mem.eql(u8, obj.data, disk)) {
            const d = myersLineDiff(gpa, obj.data, disk);
            totals.added += d.added;
            totals.removed += d.removed;
        }
    }

    for (scanned_rel_paths) |rel| {
        if (head_files.contains(rel)) continue;
        const full = joinPath(gpa, paths.work_tree, rel) catch continue;
        defer gpa.free(full);
        const disk = readFileAlloc(gpa, full, 8 * 1024 * 1024) orelse continue;
        defer gpa.free(disk);
        if (!isBinaryBytes(disk)) totals.added += countRawLines(disk);
    }

    return totals;
}

test "myersLineDiff computes exact added and removed lines" {
    const old = "a\nb\nc\nd\n";
    const new = "a\nx\ny\nc\ne\n";
    const d = myersLineDiff(std.testing.allocator, old, new);
    // Removed: b, d (2); Added: x, y, e (3)
    try std.testing.expectEqual(@as(usize, 3), d.added);
    try std.testing.expectEqual(@as(usize, 2), d.removed);
}

test "applyDelta reconstructs patched output" {
    const base = "hello world\n";
    // src_size = 12, dst_size = 14, copy 6 ("hello "), insert 8 ("ziglang\n")
    const delta = [_]u8{
        12, 14,
        0x80 | 0x10, 6, // copy offset=0, size=6
        8,           'z',
        'i',         'g',
        'l',         'a',
        'n',         'g',
        '\n',
    };
    const out = applyDelta(std.testing.allocator, base, &delta).?;
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("hello ziglang\n", out);
}

test "compareVersionTags orders semver numerically" {
    try std.testing.expectEqual(std.math.Order.gt, compareVersionTags("v2.10.0", "v2.2.0"));
    try std.testing.expectEqual(std.math.Order.lt, compareVersionTags("v1.9.0", "v1.10.0"));
}

test "parseIndexBytes parses v2 entries and TREE cache-tree extension" {
    const gpa = std.testing.allocator;
    // Build a minimal DIRC v2 index with 1 entry ("a.txt") + TREE extension + 20-byte trailer
    var buf: std.ArrayList(u8) = .empty;
    try buf.appendSlice(gpa, "DIRC");
    try buf.appendSlice(gpa, &[_]u8{ 0, 0, 0, 2 }); // ver 2
    try buf.appendSlice(gpa, &[_]u8{ 0, 0, 0, 1 }); // count 1

    const entry_start = buf.items.len;
    try buf.appendNTimes(gpa, 0, 62);
    // set mode = 0o100644 (0x81a4) at +24, size = 42 at +36, oid[0]=0xab at +40
    std.mem.writeInt(u32, buf.items[entry_start + 24 ..][0..4], 0o100644, .big);
    std.mem.writeInt(u32, buf.items[entry_start + 36 ..][0..4], 42, .big);
    buf.items[entry_start + 40] = 0xab;
    try buf.appendSlice(gpa, "a.txt\x00");
    const entry_len = buf.items.len - entry_start;
    const pad = (8 - (entry_len % 8)) % 8;
    try buf.appendNTimes(gpa, 0, pad);

    // TREE extension: "\x001 0\n" + 20-byte root oid (filled with 0xcd)
    const tree_body_len: u32 = 1 + 4 + 20;
    try buf.appendSlice(gpa, "TREE");
    var len_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &len_bytes, tree_body_len, .big);
    try buf.appendSlice(gpa, &len_bytes);
    try buf.appendSlice(gpa, "\x001 0\n");
    try buf.appendNTimes(gpa, 0xcd, 20);
    // 20-byte index checksum trailer
    try buf.appendNTimes(gpa, 0, 20);

    const raw = try buf.toOwnedSlice(gpa);
    var parsed = parseIndexBytes(gpa, raw).?;
    defer parsed.deinit(gpa);

    try std.testing.expectEqual(@as(usize, 1), parsed.paths.len);
    const e = parsed.entries.get("a.txt").?;
    try std.testing.expectEqual(@as(u32, 42), e.size);
    try std.testing.expectEqual(@as(u8, 0xab), e.oid[0]);
    try std.testing.expect(parsed.cache_tree_root_oid != null);
    try std.testing.expectEqual(@as(u8, 0xcd), parsed.cache_tree_root_oid.?[0]);
}
