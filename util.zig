const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");

pub const is_bsd = switch (builtin.os.tag) {
    .freebsd, .netbsd, .openbsd, .dragonfly => true,
    else => false,
};

pub const is_macos = builtin.os.tag == .macos;

pub const O_RDONLY: c_int = 0;
pub const O_WRONLY: c_int = 1;
pub const O_CREAT: c_int = if (builtin.os.tag == .windows) 0 else @bitCast(@as(u32, @bitCast(std.c.O{ .CREAT = true })));
pub const O_TRUNC: c_int = if (builtin.os.tag == .windows) 0 else @bitCast(@as(u32, @bitCast(std.c.O{ .TRUNC = true })));
pub const O_CLOEXEC: c_int = if (builtin.os.tag == .windows) 0 else @bitCast(@as(u32, @bitCast(std.c.O{ .CLOEXEC = true })));
pub const CLOCK_REALTIME: c_int = if (builtin.os.tag == .windows) 0 else @intCast(@backingInt(std.c.CLOCK.REALTIME));
pub const CLOCK_MONOTONIC: c_int = if (builtin.os.tag == .windows) 0 else @intCast(@backingInt(std.c.CLOCK.MONOTONIC));

pub const posix = if (builtin.os.tag == .windows) struct {} else struct {
    pub const passwd = if (builtin.os.tag == .macos) extern struct {
        pw_name: ?[*:0]const u8,
        pw_passwd: ?[*:0]const u8,
        pw_uid: u32,
        pw_gid: u32,
        pw_change: i64,
        pw_class: ?[*:0]const u8,
        pw_gecos: ?[*:0]const u8,
        pw_dir: ?[*:0]const u8,
        pw_shell: ?[*:0]const u8,
        pw_expire: i64,
        pw_fields: c_int,
    } else extern struct {
        pw_name: ?[*:0]const u8,
        pw_passwd: ?[*:0]const u8,
        pw_uid: u32,
        pw_gid: u32,
        pw_gecos: ?[*:0]const u8,
        pw_dir: ?[*:0]const u8,
        pw_shell: ?[*:0]const u8,
    };

    const raw = if (builtin.os.tag == .netbsd) struct {
        extern "c" fn __stat50(path: [*:0]const u8, buf: *std.c.Stat) c_int;
        extern "c" fn __lstat50(path: [*:0]const u8, buf: *std.c.Stat) c_int;
        extern "c" fn __opendir30(name: [*:0]const u8) ?*std.c.DIR;
        extern "c" fn __readdir30(dirp: *std.c.DIR) ?*std.c.dirent;
        extern "c" fn closedir(dirp: *std.c.DIR) c_int;
        extern "c" fn __clock_gettime50(clk_id: c_int, tp: *std.c.timespec) c_int;
        extern "c" fn __nanosleep50(req: *const std.c.timespec, rem: ?*std.c.timespec) c_int;
        extern "c" fn __getpwuid50(uid: u32) ?*passwd;
        extern "c" fn __setlocale50(category: c_int, locale: ?[*:0]const u8) ?[*:0]const u8;
        extern "c" fn __posix_rename(old: [*:0]const u8, new: [*:0]const u8) c_int;
    } else if (builtin.os.tag == .macos) struct {
        const __stat50 = std.c.stat;
        const inode64 = struct {
            extern "c" fn @"lstat$INODE64"(path: [*:0]const u8, buf: *std.c.Stat) c_int;
            extern "c" fn @"opendir$INODE64"(name: [*:0]const u8) ?*std.c.DIR;
            extern "c" fn @"readdir$INODE64"(dirp: *std.c.DIR) ?*std.c.dirent;
        };
        const plain = struct {
            extern "c" fn lstat(path: [*:0]const u8, buf: *std.c.Stat) c_int;
            extern "c" fn opendir(name: [*:0]const u8) ?*std.c.DIR;
            extern "c" fn readdir(dirp: *std.c.DIR) ?*std.c.dirent;
        };
        const lstat = if (builtin.cpu.arch == .x86_64) inode64.@"lstat$INODE64" else plain.lstat;
        const opendir = if (builtin.cpu.arch == .x86_64) inode64.@"opendir$INODE64" else plain.opendir;
        const readdir = if (builtin.cpu.arch == .x86_64) inode64.@"readdir$INODE64" else plain.readdir;
        extern "c" fn closedir(dirp: *std.c.DIR) c_int;
        extern "c" fn clock_gettime(clk_id: c_int, tp: *std.c.timespec) c_int;
        extern "c" fn nanosleep(req: *const std.c.timespec, rem: ?*std.c.timespec) c_int;
        extern "c" fn getpwuid(uid: u32) ?*passwd;
        extern "c" fn setlocale(category: c_int, locale: ?[*:0]const u8) ?[*:0]const u8;
        extern "c" fn rename(old: [*:0]const u8, new: [*:0]const u8) c_int;
    } else struct {
        const __stat50 = std.c.stat;
        extern "c" fn lstat(path: [*:0]const u8, buf: *std.c.Stat) c_int;
        extern "c" fn opendir(name: [*:0]const u8) ?*std.c.DIR;
        extern "c" fn readdir(dirp: *std.c.DIR) ?*std.c.dirent;
        extern "c" fn closedir(dirp: *std.c.DIR) c_int;
        extern "c" fn clock_gettime(clk_id: c_int, tp: *std.c.timespec) c_int;
        extern "c" fn nanosleep(req: *const std.c.timespec, rem: ?*std.c.timespec) c_int;
        extern "c" fn getpwuid(uid: u32) ?*passwd;
        extern "c" fn setlocale(category: c_int, locale: ?[*:0]const u8) ?[*:0]const u8;
        extern "c" fn rename(old: [*:0]const u8, new: [*:0]const u8) c_int;
    };

    pub const stat = raw.__stat50;
    pub const lstat = if (builtin.os.tag == .netbsd) raw.__lstat50 else raw.lstat;
    pub const opendir = if (builtin.os.tag == .netbsd) raw.__opendir30 else raw.opendir;
    pub const readdir = if (builtin.os.tag == .netbsd) raw.__readdir30 else raw.readdir;
    pub const closedir = raw.closedir;
    pub const clock_gettime = if (builtin.os.tag == .netbsd) raw.__clock_gettime50 else raw.clock_gettime;
    pub const nanosleep = if (builtin.os.tag == .netbsd) raw.__nanosleep50 else raw.nanosleep;
    pub const getpwuid = if (builtin.os.tag == .netbsd) raw.__getpwuid50 else raw.getpwuid;
    pub const setlocale = if (builtin.os.tag == .netbsd) raw.__setlocale50 else raw.setlocale;
    pub const rename = if (builtin.os.tag == .netbsd) raw.__posix_rename else raw.rename;
    pub const realpath = std.c.realpath;
};

const c = if (builtin.os.tag == .windows) struct {
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn _write(fd: c_int, buf: [*]const u8, count: c_uint) c_int;
    extern "kernel32" fn GetComputerNameA(lpBuffer: [*]u8, nSize: *u32) callconv(.winapi) c_int;
    extern "kernel32" fn QueryPerformanceFrequency(lpFrequency: *i64) callconv(.winapi) c_int;
    extern "kernel32" fn QueryPerformanceCounter(lpPerformanceCount: *i64) callconv(.winapi) c_int;
    extern "kernel32" fn GetFileAttributesA(lpFileName: [*:0]const u8) callconv(.winapi) u32;
    const INVALID_FILE_ATTRIBUTES: u32 = 0xFFFFFFFF;
    const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
} else struct {
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn _write(fd: c_int, buf: [*]const u8, count: c_uint) c_int;
    extern "c" fn popen(cmd: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn pclose(stream: *std.c.FILE) c_int;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn geteuid() u32;
    extern "c" fn gethostname(name: [*]u8, len: usize) c_int;
    extern "c" fn access(path: [*:0]const u8, mode: c_int) c_int;
    const X_OK: c_int = 1;
};

fn getenvSlice(name: [*:0]const u8) ?[]const u8 {
    const ptr = c.getenv(name) orelse return null;
    const s = std.mem.span(ptr);
    if (s.len == 0) return null;
    return s;
}

pub fn identity(user_out: []u8, host_out: []u8) void {
    if (user_out.len == 0 or host_out.len == 0) return;

    if (builtin.os.tag == .windows) {
        const user = getenvSlice("USERNAME") orelse getenvSlice("USER") orelse "user";
        var host_size: u32 = @intCast(host_out.len);
        if (c.GetComputerNameA(host_out.ptr, &host_size) == 0) {
            types.copyZ(host_out, "host");
        }
        types.copyZ(user_out, user);
    } else {
        var user: []const u8 = getenvSlice("USER") orelse getenvSlice("LOGNAME") orelse "";
        if (user.len == 0) {
            if (posix.getpwuid(c.geteuid())) |pw| {
                if (pw.pw_name) |name_ptr| {
                    const name = std.mem.span(name_ptr);
                    if (name.len > 0) user = name;
                }
            }
        }
        if (user.len == 0) user = "user";

        var host_buf: [128]u8 = undefined;
        var host: []const u8 = "host";
        if (c.gethostname(&host_buf, host_buf.len) == 0) {
            host_buf[host_buf.len - 1] = 0;
            const raw = std.mem.sliceTo(&host_buf, 0);
            if (std.mem.indexOfScalar(u8, raw, '.')) |dot| {
                host = raw[0..dot];
            } else {
                host = raw;
            }
        }
        types.copyZ(user_out, user);
        types.copyZ(host_out, host);
    }
}

pub fn fileExists(path: []const u8) bool {
    if (path.len == 0) return false;
    var zbuf: [types.max_path]u8 = undefined;
    if (path.len >= zbuf.len) return false;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];

    if (builtin.os.tag == .windows) {
        return c.GetFileAttributesA(zpath) != c.INVALID_FILE_ATTRIBUTES;
    } else if (builtin.os.tag == .linux) {
        var stx: std.os.linux.Statx = undefined;
        return std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zpath, 0, .{ .TYPE = true }, &stx)) == .SUCCESS;
    } else {
        var st: std.c.Stat = undefined;
        return posix.stat(zpath, &st) == 0;
    }
}

fn isRegularExecutable(path: []const u8) bool {
    if (path.len == 0) return false;
    var zbuf: [types.max_path]u8 = undefined;
    if (path.len >= zbuf.len) return false;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];

    if (builtin.os.tag == .windows) {
        const attrs = c.GetFileAttributesA(zpath);
        if (attrs == c.INVALID_FILE_ATTRIBUTES) return false;
        return (attrs & c.FILE_ATTRIBUTE_DIRECTORY) == 0;
    } else if (builtin.os.tag == .linux) {
        var stx: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zpath, 0, .{ .TYPE = true }, &stx)) != .SUCCESS) return false;
        const S_IFMT: u16 = 0o170000;
        const S_IFREG: u16 = 0o100000;
        if ((stx.mode & S_IFMT) != S_IFREG) return false;
        return c.access(zpath, c.X_OK) == 0;
    } else {
        var st: std.c.Stat = undefined;
        if (posix.stat(zpath, &st) != 0) return false;
        const S_IFMT: u32 = 0o170000;
        const S_IFREG: u32 = 0o100000;
        if ((@as(u32, @intCast(st.mode)) & S_IFMT) != S_IFREG) return false;
        return c.access(zpath, c.X_OK) == 0;
    }
}

pub fn executableExists(name: []const u8) bool {
    if (name.len == 0) return false;
    var full: [types.max_path]u8 = undefined;

    if (builtin.os.tag == .windows) {
        const exts = [_][]const u8{ "", ".exe", ".cmd", ".bat", ".com" };
        if (std.mem.indexOfAny(u8, name, "/\\") != null) {
            for (exts) |ext| {
                if (name.len + ext.len < full.len) {
                    const s = std.fmt.bufPrint(&full, "{s}{s}", .{ name, ext }) catch continue;
                    if (isRegularExecutable(s)) return true;
                }
            }
            return false;
        }
        const path_env = getenvSlice("PATH") orelse return false;
        var it = std.mem.splitScalar(u8, path_env, ';');
        while (it.next()) |dir| {
            if (dir.len == 0) continue;
            for (exts) |ext| {
                const s = std.fmt.bufPrint(&full, "{s}\\{s}{s}", .{ dir, name, ext }) catch continue;
                if (isRegularExecutable(s)) return true;
            }
        }
        return false;
    } else {
        if (std.mem.indexOfScalar(u8, name, '/') != null) {
            return isRegularExecutable(name);
        }
        const path_env = getenvSlice("PATH") orelse return false;
        var it = std.mem.tokenizeScalar(u8, path_env, ':');
        while (it.next()) |dir| {
            const s = std.fmt.bufPrint(&full, "{s}/{s}", .{ dir, name }) catch continue;
            if (isRegularExecutable(s)) return true;
        }
        return false;
    }
}

pub fn strlowerInPlace(s: []u8) void {
    for (s) |*ch| {
        if (ch.* >= 'A' and ch.* <= 'Z') ch.* += 32;
    }
}

pub fn trimInPlace(s: []u8) usize {
    var len = s.len;
    while (len > 0 and isAsciiSpace(s[len - 1])) : (len -= 1) {}
    var start: usize = 0;
    while (start < len and isAsciiSpace(s[start])) : (start += 1) {}
    const new_len = len - start;
    if (start > 0 and new_len > 0) {
        std.mem.copyForwards(u8, s[0..new_len], s[start..len]);
    }
    return new_len;
}

pub fn isAsciiSpace(ch: u8) bool {
    return ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r' or ch == 0x0b or ch == 0x0c;
}

pub fn basename(path: []const u8) []const u8 {
    var sep_idx = std.mem.lastIndexOfScalar(u8, path, '/');
    if (builtin.os.tag == .windows) {
        if (std.mem.lastIndexOfScalar(u8, path, '\\')) |widx| {
            if (sep_idx == null or widx > sep_idx.?) sep_idx = widx;
        }
    }
    return if (sep_idx) |idx| path[idx + 1 ..] else path;
}

pub fn nowMs() f64 {
    if (builtin.os.tag == .windows) {
        const S = struct {
            var freq: i64 = 0;
        };
        if (S.freq == 0) _ = c.QueryPerformanceFrequency(&S.freq);
        var now: i64 = 0;
        if (S.freq == 0 or c.QueryPerformanceCounter(&now) == 0) return 0.0;
        return (@as(f64, @floatFromInt(now)) * 1000.0) / @as(f64, @floatFromInt(S.freq));
    } else {
        var ts: std.c.timespec = undefined;
        if (posix.clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0.0;
        return @as(f64, @floatFromInt(ts.sec)) * 1000.0 + @as(f64, @floatFromInt(ts.nsec)) / 1e6;
    }
}

pub fn readFirstLine(path: [*:0]const u8, out: []u8) void {
    if (out.len == 0) return;
    out[0] = 0;
    if (builtin.os.tag == .windows) {
        const fp = c.fopen(path, "r") orelse return;
        defer _ = c.fclose(fp);
        if (c.fgets(out.ptr, @intCast(out.len), fp) == null) {
            out[0] = 0;
            return;
        }
        const s = types.cstrSlice(out);
        const n = trimInPlace(out[0..s.len]);
        out[n] = 0;
    } else {
        const fd = c.open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) return;
        const n = c.read(fd, out.ptr, out.len - 1);
        _ = c.close(fd);
        if (n <= 0) {
            out[0] = 0;
            return;
        }
        var len: usize = @intCast(n);
        out[len] = 0;
        if (std.mem.indexOfScalar(u8, out[0..len], '\n')) |nl| {
            len = nl;
            out[len] = 0;
        }
        const trimmed = trimInPlace(out[0..len]);
        out[trimmed] = 0;
    }
}

pub fn readKeyedLine(path: [*:0]const u8, key: []const u8, out: []u8) bool {
    if (out.len == 0) return false;
    out[0] = 0;
    const fp = c.fopen(path, "r") orelse return false;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const line = types.cstrSlice(&line_buf);
        if (std.mem.startsWith(u8, line, key)) {
            const val = std.mem.trim(u8, line[key.len..], " \t\r\n");
            types.copyZ(out, val);
            return true;
        }
    }
    return false;
}

pub fn isAndroid() bool {
    if (builtin.os.tag != .linux) return false;
    const S = struct {
        var cached: i8 = -1;
    };
    if (S.cached >= 0) return S.cached != 0;
    if (fileExists("/system/build.prop")) {
        S.cached = 1;
        return true;
    }
    var uts: std.os.linux.utsname = undefined;
    if (std.os.linux.errno(std.os.linux.uname(&uts)) == .SUCCESS) {
        if (std.mem.indexOf(u8, types.cstrSlice(&uts.release), "android") != null) {
            S.cached = 1;
            return true;
        }
    }
    if (getenvSlice("PREFIX")) |prefix| {
        if (std.mem.indexOf(u8, prefix, "com.termux") != null) {
            S.cached = 1;
            return true;
        }
    }
    S.cached = 0;
    return false;
}

fn isSafePropName(name: []const u8) bool {
    if (name.len == 0 or name.len > 128) return false;
    for (name) |ch| {
        const ok = (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or
            (ch >= '0' and ch <= '9') or ch == '.' or ch == '_' or ch == '-';
        if (!ok) return false;
    }
    return true;
}

pub fn androidProp(name: []const u8, out: []u8) bool {
    if (out.len == 0 or !isSafePropName(name)) return false;
    out[0] = 0;
    if (builtin.os.tag != .linux) return false;

    if (builtin.abi.isAndroid()) {
        const android_c = struct {
            extern "c" fn __system_property_get(name: [*:0]const u8, value: [*]u8) c_int;
        };
        var nbuf: [130]u8 = undefined;
        types.copyZ(&nbuf, name);
        var tmp: [92]u8 = undefined;
        if (android_c.__system_property_get(nbuf[0..name.len :0], &tmp) > 0) {
            types.copyZ(out, types.cstrSlice(&tmp));
            if (out[0] != 0) return true;
        }
    }

    var cmd_buf: [256]u8 = undefined;
    const cmd = types.bufPrintZ(&cmd_buf, "getprop '{s}' 2>/dev/null", .{name});
    if (cmd.len > 0) {
        if (c.popen(cmd_buf[0..cmd.len :0], "r")) |fp| {
            if (c.fgets(out.ptr, @intCast(out.len), fp) != null) {
                const s = types.cstrSlice(out);
                const n = trimInPlace(out[0..s.len]);
                out[n] = 0;
            }
            _ = c.pclose(fp);
            if (out[0] != 0) return true;
        }
    }

    const prop_files = [_][*:0]const u8{
        "/system/build.prop",
        "/vendor/build.prop",
        "/product/build.prop",
        "/odm/build.prop",
    };
    var key_buf: [140]u8 = undefined;
    const key = types.bufPrintZ(&key_buf, "{s}=", .{name});
    var found = false;
    for (prop_files) |pf| {
        var tmp: [256]u8 = undefined;
        if (readKeyedLine(pf, key, &tmp) and tmp[0] != 0) {
            types.copyZ(out, types.cstrSlice(&tmp));
            found = true;
        }
    }
    return found;
}

pub fn writeFd(fd: c_int, bytes: []const u8) void {
    var off: usize = 0;
    while (off < bytes.len) {
        if (builtin.os.tag == .windows) {
            const chunk: c_uint = @intCast(@min(bytes.len - off, 0x7fffffff));
            const n = c._write(fd, bytes[off..].ptr, chunk);
            if (n <= 0) break;
            off += @intCast(n);
        } else {
            const n = c.write(fd, bytes[off..].ptr, bytes.len - off);
            if (n < 0) {
                if (std.c._errno().* == @backingInt(std.posix.E.INTR)) continue;
                break;
            }
            if (n == 0) break;
            off += @intCast(n);
        }
    }
}

pub fn writeStdout(bytes: []const u8) void {
    writeFd(1, bytes);
}

pub fn writeStderr(bytes: []const u8) void {
    writeFd(2, bytes);
}

pub fn containsInsensitive(hay: []const u8, needle: []const u8) bool {
    if (needle.len == 0 or hay.len < needle.len) return false;
    var i: usize = 0;
    while (i + needle.len <= hay.len) : (i += 1) {
        var matched = true;
        for (0..needle.len) |j| {
            if (std.ascii.toLower(hay[i + j]) != std.ascii.toLower(needle[j])) {
                matched = false;
                break;
            }
        }
        if (matched) return true;
    }
    return false;
}

pub fn eqlInsensitive(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (std.ascii.toLower(ca) != std.ascii.toLower(cb)) return false;
    }
    return true;
}

pub fn readSmallFile(path: [*:0]const u8, buf: []u8) ?[]const u8 {
    if (comptime builtin.os.tag == .windows) return null;
    const fc = struct {
        extern "c" fn open(p: [*:0]const u8, flags: c_int, ...) c_int;
        extern "c" fn read(fd: c_int, b: [*]u8, count: usize) isize;
        extern "c" fn close(fd: c_int) c_int;
    };
    const fd = fc.open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return null;
    defer _ = fc.close(fd);
    const n = fc.read(fd, buf.ptr, buf.len);
    if (n <= 0) return null;
    return std.mem.trim(u8, buf[0..@intCast(n)], " \t\r\n");
}

test "strlower, trim, basename, and nowMs" {
    var s = "  HeLLo WoRLd \t\n".*;
    const trimmed = trimInPlace(&s);
    try std.testing.expectEqualStrings("HeLLo WoRLd", s[0..trimmed]);
    strlowerInPlace(s[0..trimmed]);
    try std.testing.expectEqualStrings("hello world", s[0..trimmed]);

    try std.testing.expectEqualStrings("bash", basename("/usr/bin/bash"));
    try std.testing.expectEqualStrings("zsh", basename("zsh"));
    try std.testing.expect(nowMs() >= 0.0);
}
