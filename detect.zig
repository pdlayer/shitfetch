const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_disk = @import("detect_disk.zig");
const detect_gpu = @import("detect_gpu.zig");
const detect_display = @import("detect_display.zig");
const detect_pkgs = @import("detect_pkgs.zig");
const detect_bsd = @import("detect_bsd.zig");
const detect_macos = @import("detect_macos.zig");
const detect_battery = @import("detect_battery.zig");
const detect_media = @import("detect_media.zig");

const c = if (builtin.os.tag == .windows) struct {
    const HKEY = *anyopaque;
    const HKEY_LOCAL_MACHINE: HKEY = @ptrFromInt(0x80000002);
    const KEY_READ: u32 = 0x20019;
    const REG_SZ: u32 = 1;
    const REG_EXPAND_SZ: u32 = 2;
    const ERROR_SUCCESS: i32 = 0;
    const TH32CS_SNAPPROCESS: u32 = 0x00000002;
    const INVALID_HANDLE_VALUE: *anyopaque = @ptrFromInt(std.math.maxInt(usize));
    const LOCALE_USER_DEFAULT: u32 = 0x0400;
    const LOCALE_SNAME: u32 = 0x0000005c;
    const LOCALE_SABBREVLANGNAME: u32 = 0x00000003;
    const AF_INET: u32 = 2;
    const GAA_FLAG_SKIP_ANYCAST: u32 = 0x0002;
    const GAA_FLAG_SKIP_MULTICAST: u32 = 0x0004;
    const GAA_FLAG_SKIP_DNS_SERVER: u32 = 0x0008;
    const ERROR_BUFFER_OVERFLOW: u32 = 111;
    const NO_ERROR: u32 = 0;
    const IfOperStatusUp: u32 = 1;

    const OSVERSIONINFOW = extern struct {
        dwOSVersionInfoSize: u32,
        dwMajorVersion: u32,
        dwMinorVersion: u32,
        dwBuildNumber: u32,
        dwPlatformId: u32,
        szCSDVersion: [128]u16,
    };

    const PROCESSENTRY32A = extern struct {
        dwSize: u32,
        cntUsage: u32,
        th32ProcessID: u32,
        th32DefaultHeapID: usize,
        th32ModuleID: u32,
        cntThreads: u32,
        th32ParentProcessID: u32,
        pcPriClassBase: i32,
        dwFlags: u32,
        szExeFile: [260]u8,
    };

    const MEMORYSTATUSEX = extern struct {
        dwLength: u32,
        dwMemoryLoad: u32,
        ullTotalPhys: u64,
        ullAvailPhys: u64,
        ullTotalPageFile: u64,
        ullAvailPageFile: u64,
        ullTotalVirtual: u64,
        ullAvailVirtual: u64,
        ullAvailExtendedVirtual: u64,
    };

    const SockAddrIn = extern struct {
        sin_family: u16,
        sin_port: u16,
        sin_addr: [4]u8,
        sin_zero: [8]u8,
    };

    const SOCKET_ADDRESS = extern struct {
        lpSockaddr: ?*SockAddrIn,
        iSockaddrLength: c_int,
    };

    const IP_ADAPTER_UNICAST_ADDRESS = extern struct {
        Length: u32,
        Flags: u32,
        Next: ?*IP_ADAPTER_UNICAST_ADDRESS,
        Address: SOCKET_ADDRESS,
    };

    const IP_ADAPTER_ADDRESSES = extern struct {
        Length: u32,
        IfIndex: u32,
        Next: ?*IP_ADAPTER_ADDRESSES,
        AdapterName: ?[*:0]u8,
        FirstUnicastAddress: ?*IP_ADAPTER_UNICAST_ADDRESS,
        FirstAnycastAddress: ?*anyopaque,
        FirstMulticastAddress: ?*anyopaque,
        FirstDnsServerAddress: ?*anyopaque,
        DnsSuffix: ?[*:0]u16,
        Description: ?[*:0]u16,
        FriendlyName: ?[*:0]u16,
        PhysicalAddress: [8]u8,
        PhysicalAddressLength: u32,
        Flags: u32,
        Mtu: u32,
        IfType: u32,
        OperStatus: u32,
    };

    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn setlocale(category: c_int, locale: ?[*:0]const u8) ?[*:0]const u8;
    extern "kernel32" fn GetModuleHandleA([*:0]const u8) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetProcAddress(*anyopaque, [*:0]const u8) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
    extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;
    extern "kernel32" fn CreateToolhelp32Snapshot(u32, u32) callconv(.winapi) *anyopaque;
    extern "kernel32" fn Process32First(*anyopaque, *PROCESSENTRY32A) callconv(.winapi) c_int;
    extern "kernel32" fn Process32Next(*anyopaque, *PROCESSENTRY32A) callconv(.winapi) c_int;
    extern "kernel32" fn CloseHandle(*anyopaque) callconv(.winapi) c_int;
    extern "kernel32" fn GlobalMemoryStatusEx(*MEMORYSTATUSEX) callconv(.winapi) c_int;
    extern "kernel32" fn GetComputerNameA([*]u8, *u32) callconv(.winapi) c_int;
    extern "kernel32" fn GetLocaleInfoA(u32, u32, [*]u8, c_int) callconv(.winapi) c_int;
    extern "kernel32" fn GetUserDefaultLCID() callconv(.winapi) u32;
    extern "advapi32" fn RegOpenKeyExA(HKEY, [*:0]const u8, u32, u32, *HKEY) callconv(.winapi) i32;
    extern "advapi32" fn RegQueryValueExA(HKEY, [*:0]const u8, ?*u32, ?*u32, ?[*]u8, ?*u32) callconv(.winapi) i32;
    extern "advapi32" fn RegCloseKey(HKEY) callconv(.winapi) i32;
    extern "iphlpapi" fn GetAdaptersAddresses(u32, u32, ?*anyopaque, ?*IP_ADAPTER_ADDRESSES, *u32) callconv(.winapi) u32;
} else struct {
    const AF_INET: if (util.is_bsd or util.is_macos) u8 else u16 = 2;
    const IFF_UP: c_uint = 1;
    const IFF_LOOPBACK: c_uint = 8;
    const DT_DIR: u8 = 4;
    const LC_CTYPE: c_int = if (util.is_bsd or util.is_macos) 2 else 0;

    const SockAddr = if (util.is_bsd or util.is_macos) extern struct {
        sa_len: u8,
        sa_family: u8,
        sa_data: [14]u8,
    } else extern struct {
        sa_family: u16,
        sa_data: [14]u8,
    };

    const SockAddrIn = if (util.is_bsd or util.is_macos) extern struct {
        sin_len: u8,
        sin_family: u8,
        sin_port: u16,
        sin_addr: [4]u8,
        sin_zero: [8]u8,
    } else extern struct {
        sin_family: u16,
        sin_port: u16,
        sin_addr: [4]u8,
        sin_zero: [8]u8,
    };

    const IfAddrs = extern struct {
        ifa_next: ?*IfAddrs,
        ifa_name: ?[*:0]u8,
        ifa_flags: c_uint,
        ifa_addr: ?*SockAddr,
        ifa_netmask: ?*SockAddr,
        ifa_ifu: ?*SockAddr,
        ifa_data: ?*anyopaque,
    };

    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn readlink(path: [*:0]const u8, buf: [*]u8, bufsiz: usize) isize;
    extern "c" fn getuid() u32;
    extern "c" fn getppid() i32;
    extern "c" fn gethostname(name: [*]u8, len: usize) c_int;
    extern "c" fn getifaddrs(ifap: *?*IfAddrs) c_int;
    extern "c" fn freeifaddrs(ifa: *IfAddrs) void;
};

fn getenvSlice(name: [*:0]const u8) ?[]const u8 {
    const p = c.getenv(name) orelse return null;
    const s = std.mem.span(p);
    return if (s.len > 0) s else null;
}

fn formatDuration(sec: u64, out: []u8) void {
    const days = sec / 86400;
    const hours = (sec % 86400) / 3600;
    const mins = (sec % 3600) / 60;
    if (days > 0) {
        _ = types.bufPrintZ(out, "{d}d {d}h {d}m", .{ days, hours, mins });
    } else if (hours > 0) {
        _ = types.bufPrintZ(out, "{d}h {d}m", .{ hours, mins });
    } else {
        _ = types.bufPrintZ(out, "{d}m", .{mins});
    }
}

// --- Windows detectors ---

fn detectWindowsVersion() struct { major: u32, minor: u32, build: u32 } {
    if (builtin.os.tag != .windows) return .{ .major = 0, .minor = 0, .build = 0 };
    const ntdll = c.GetModuleHandleA("ntdll.dll") orelse return .{ .major = 0, .minor = 0, .build = 0 };
    const proc = c.GetProcAddress(ntdll, "RtlGetVersion") orelse return .{ .major = 0, .minor = 0, .build = 0 };
    const RtlGetVersionFn = *const fn (*c.OSVERSIONINFOW) callconv(.winapi) i32;
    const func: RtlGetVersionFn = @ptrCast(@alignCast(proc));
    var info = std.mem.zeroes(c.OSVERSIONINFOW);
    info.dwOSVersionInfoSize = @sizeOf(c.OSVERSIONINFOW);
    if (func(&info) == 0) {
        return .{ .major = info.dwMajorVersion, .minor = info.dwMinorVersion, .build = info.dwBuildNumber };
    }
    return .{ .major = 0, .minor = 0, .build = 0 };
}

fn readWindowsOs(id: []u8, pretty: []u8) void {
    const v = detectWindowsVersion();
    if (v.major == 10 and v.build >= 22000) {
        types.copyZ(id, "windows_11");
        _ = types.bufPrintZ(pretty, "Windows 11 (build {d})", .{v.build});
    } else if (v.major == 10) {
        types.copyZ(id, "windows_10");
        _ = types.bufPrintZ(pretty, "Windows 10 (build {d})", .{v.build});
    } else if (v.major == 6 and v.minor == 3) {
        types.copyZ(id, "windows_8.1");
        types.copyZ(pretty, "Windows 8.1");
    } else if (v.major == 6 and v.minor == 2) {
        types.copyZ(id, "windows_8");
        types.copyZ(pretty, "Windows 8");
    } else if (v.major == 6 and v.minor == 1) {
        types.copyZ(id, "windows_7");
        types.copyZ(pretty, "Windows 7");
    } else if (v.major != 0) {
        types.copyZ(id, "windows");
        _ = types.bufPrintZ(pretty, "Windows {d}.{d} (build {d})", .{ v.major, v.minor, v.build });
    } else {
        types.copyZ(id, "windows");
        types.copyZ(pretty, "Windows");
    }
}

// --- Linux / Android detectors ---

fn readProcStat(pid: i32, comm_out: []u8) ?i32 {
    if (builtin.os.tag == .windows) return null;
    if (comm_out.len > 0) comm_out[0] = 0;
    var pbuf: [64]u8 = undefined;
    const p = types.bufPrintZ(&pbuf, "/proc/{d}/stat", .{pid});
    const fp = c.fopen(pbuf[0..p.len :0], "r") orelse return null;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    if (c.fgets(&line_buf, line_buf.len, fp) == null) return null;
    const line = types.cstrSlice(&line_buf);
    const lparen = std.mem.indexOfScalar(u8, line, '(') orelse return null;
    const rparen = std.mem.lastIndexOfScalar(u8, line, ')') orelse return null;
    if (rparen <= lparen) return null;
    types.copyZ(comm_out, line[lparen + 1 .. rparen]);
    var it = std.mem.tokenizeAny(u8, line[rparen + 1 ..], " \t\r\n");
    _ = it.next() orelse return null; // state
    const ppid_s = it.next() orelse return null;
    return std.fmt.parseInt(i32, ppid_s, 10) catch null;
}

fn isShellName(s: []const u8) bool {
    const names = [_][]const u8{ "sh", "bash", "zsh", "fish", "dash", "ash", "nu", "xonsh", "elvish" };
    for (names) |n| if (std.mem.eql(u8, s, n)) return true;
    return false;
}

fn isWrapperName(s: []const u8) bool {
    const names = [_][]const u8{ "sudo", "doas", "login", "systemd", "tmux", "screen" };
    for (names) |n| if (std.mem.eql(u8, s, n)) return true;
    return false;
}

fn isKnownDewmName(s: []const u8) bool {
    const known = [_][]const u8{
        "hyprland",        "niri",         "sway",         "river",
        "wayfire",         "labwc",        "waybox",       "hikari",
        "kwin_wayland",    "kwin",         "mutter",       "gnome-shell",
        "cinnamon",        "xfwm4",        "openbox",      "bspwm",
        "i3",              "i3wm",         "dwm",          "xmonad",
        "awesome",         "qtile",        "spectrwm",     "icewm",
        "jwm",             "blackbox",     "fluxbox",      "enlightenment",
        "weston",          "mate-session", "lxqt-session", "startplasma-wayland",
        "startplasma-x11",
    };
    for (known) |k| if (std.ascii.eqlIgnoreCase(s, k)) return true;
    return false;
}

fn readOsReleaseFields(path: [*:0]const u8, id: []u8, name: []u8, version_id: []u8) void {
    if (id.len > 0) id[0] = 0;
    if (name.len > 0) name[0] = 0;
    if (version_id.len > 0) version_id[0] = 0;
    if (builtin.os.tag == .windows) return;
    const fp = c.fopen(path, "r") orelse return;
    defer _ = c.fclose(fp);
    var line_buf: [512]u8 = undefined;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const line = std.mem.trim(u8, types.cstrSlice(&line_buf), " \t\r\n");
        if (line.len == 0 or line[0] == '#') continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = line[0..eq];
        var val = line[eq + 1 ..];
        if (val.len >= 2 and (val[0] == '"' or val[0] == '\'') and val[val.len - 1] == val[0]) {
            val = val[1 .. val.len - 1];
        }
        if (std.mem.eql(u8, key, "ID")) {
            types.copyZ(id, val);
        } else if (std.mem.eql(u8, key, "NAME")) {
            types.copyZ(name, val);
        } else if (std.mem.eql(u8, key, "VERSION_ID")) {
            types.copyZ(version_id, val);
        }
    }
}

fn readOsRelease(id: []u8, pretty: []u8) void {
    id[0] = 0;
    pretty[0] = 0;

    if (util.isAndroid()) {
        var model: [128]u8 = @splat(0);
        var release: [64]u8 = @splat(0);
        _ = util.androidProp("ro.build.version.release", &release);
        _ = util.androidProp("ro.product.model", &model);
        types.copyZ(id, "android");
        const r = types.cstrSlice(&release);
        const m = types.cstrSlice(&model);
        if (r.len > 0 and m.len > 0) {
            _ = types.bufPrintZ(pretty, "Android {s} ({s})", .{ r, m });
        } else if (r.len > 0) {
            _ = types.bufPrintZ(pretty, "Android {s}", .{r});
        } else if (m.len > 0) {
            _ = types.bufPrintZ(pretty, "Android ({s})", .{m});
        } else {
            types.copyZ(pretty, "Android");
        }
        return;
    }

    var name: [128]u8 = @splat(0);
    var version_id: [64]u8 = @splat(0);
    readOsReleaseFields("/etc/os-release", id, &name, &version_id);

    if (util.fileExists("/bedrock/etc/bedrock-release")) {
        var bid: [64]u8 = @splat(0);
        var bname: [128]u8 = @splat(0);
        var bver: [64]u8 = @splat(0);
        readOsReleaseFields("/bedrock/etc/os-release", &bid, &bname, &bver);
        types.copyZ(id, "bedrock");
        if (bname[0] != 0) types.copyZ(&name, types.cstrSlice(&bname)) else types.copyZ(&name, "Bedrock Linux");
        if (bver[0] != 0) types.copyZ(&version_id, types.cstrSlice(&bver));
    }

    const ns = types.cstrSlice(&name);
    const vs = types.cstrSlice(&version_id);
    const ids = types.cstrSlice(id);
    if (ns.len > 0 and vs.len > 0) {
        _ = types.bufPrintZ(pretty, "{s} {s}", .{ ns, vs });
    } else if (ns.len > 0) {
        types.copyZ(pretty, ns);
    } else if (ids.len > 0) {
        types.copyZ(pretty, ids);
    }
    util.strlowerInPlace(id[0..types.cstrSlice(id).len]);
}

fn detectUptime(out: []u8) void {
    out[0] = 0;
    if (builtin.os.tag == .windows) {
        formatDuration(c.GetTickCount64() / 1000, out);
        return;
    }
    if (comptime util.is_macos) {
        const sec = detect_macos.uptimeSeconds();
        if (sec > 0) formatDuration(@intCast(sec), out);
        return;
    }
    if (comptime util.is_bsd) {
        const sec = detect_bsd.uptimeSeconds();
        if (sec > 0) formatDuration(@intCast(sec), out);
        return;
    }
    var sec: i64 = 0;
    var ts: std.c.timespec = undefined;
    if (builtin.os.tag == .linux and util.posix.clock_gettime(7, &ts) == 0) sec = ts.sec;
    if (sec <= 0 and util.posix.clock_gettime(util.CLOCK_MONOTONIC, &ts) == 0) sec = ts.sec;
    if (sec <= 0) {
        var buf: [64]u8 = @splat(0);
        util.readFirstLine("/proc/uptime", &buf);
        var it = std.mem.tokenizeAny(u8, types.cstrSlice(&buf), " \t");
        if (it.next()) |tok| {
            if (std.fmt.parseFloat(f64, tok)) |f| sec = @intFromFloat(f) else |_| {}
        }
    }
    if (sec <= 0) return;
    formatDuration(@intCast(sec), out);
}

fn initNamePrettify(name: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, name, "systemd")) return "systemd";
    if (std.mem.eql(u8, name, "openrc-init")) return "OpenRC";
    if (std.mem.eql(u8, name, "uxinit")) return "uxinit";
    if (std.mem.eql(u8, name, "runit") or std.mem.eql(u8, name, "runit-init") or std.mem.eql(u8, name, "sv")) return "runit";
    if (std.mem.eql(u8, name, "s6-svscan") or std.mem.eql(u8, name, "s6-init")) return "s6";
    if (std.mem.eql(u8, name, "dinit")) return "dinit";
    if (std.mem.eql(u8, name, "init")) return "sysvinit";
    if (std.mem.eql(u8, name, "tini")) return "tini";
    if (std.mem.eql(u8, name, "dumb-init")) return "dumb-init";
    return null;
}

fn normalizeInitName(raw: []const u8, out: []u8) ?[]const u8 {
    if (raw.len == 0) return null;
    const base = util.basename(raw);
    var end: usize = 0;
    while (end < base.len and !util.isAsciiSpace(base[end])) : (end += 1) {}
    if (end == 0) return null;
    types.copyZ(out, base[0..end]);
    return types.cstrSlice(out);
}

fn formatInitName(raw: []const u8, out: []u8) bool {
    var norm: [256]u8 = undefined;
    const n = normalizeInitName(raw, &norm) orelse return false;
    types.copyZ(out, initNamePrettify(n) orelse n);
    return true;
}

fn detectInit(out: []u8) void {
    if (builtin.os.tag == .windows) {
        types.copyZ(out, "Service Control Manager");
        return;
    }
    if (comptime util.is_macos) {
        detect_macos.detectInit(out);
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectInit(out);
        return;
    }
    var generic: [256]u8 = @splat(0);
    var raw: [256]u8 = @splat(0);
    var norm: [256]u8 = @splat(0);

    if (c.fopen("/proc/1/cmdline", "rb")) |fp| {
        const len = c.fread(&raw, 1, raw.len - 1, fp);
        _ = c.fclose(fp);
        raw[len] = 0;
        const first_arg = types.cstrSlice(&raw);
        if (normalizeInitName(first_arg, &norm)) |n| {
            if (!std.mem.eql(u8, n, "init")) {
                _ = formatInitName(n, out);
                return;
            }
            _ = formatInitName(n, &generic);
        }
    }

    util.readFirstLine("/proc/1/comm", &raw);
    if (normalizeInitName(types.cstrSlice(&raw), &norm)) |n| {
        if (!std.mem.eql(u8, n, "init")) {
            _ = formatInitName(n, out);
            return;
        }
        if (generic[0] == 0) _ = formatInitName(n, &generic);
    }

    var target: [types.max_path]u8 = undefined;
    const l1 = c.readlink("/proc/1/exe", &target, target.len - 1);
    if (l1 > 0) {
        if (normalizeInitName(target[0..@intCast(l1)], &norm)) |n| {
            if (!std.mem.eql(u8, n, "init")) {
                _ = formatInitName(n, out);
                return;
            }
        }
    }
    const l2 = c.readlink("/sbin/init", &target, target.len - 1);
    if (l2 > 0) {
        _ = formatInitName(target[0..@intCast(l2)], out);
        return;
    }

    if (generic[0] != 0) {
        if (util.fileExists("/run/openrc/softlevel") or util.fileExists("/sbin/openrc-run")) {
            types.copyZ(out, "OpenRC");
            return;
        }
        if (comptime util.is_bsd) {
            detect_bsd.detectHost(out);
            return;
        }
        if (util.isAndroid()) {
            types.copyZ(out, "Android init");
            return;
        }
        types.copyZ(out, types.cstrSlice(&generic));
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectHost(out);
        return;
    }
    if (util.isAndroid()) {
        types.copyZ(out, "Android init");
        return;
    }
    types.copyZ(out, "unknown");
}

fn readPasswdShell(out: []u8) bool {
    out[0] = 0;
    if (builtin.os.tag == .windows) return false;
    const user = getenvSlice("USER") orelse return false;
    const fp = c.fopen("/etc/passwd", "r") orelse return false;
    defer _ = c.fclose(fp);
    var line_buf: [1024]u8 = undefined;
    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const line = types.cstrSlice(&line_buf);
        if (!std.mem.startsWith(u8, line, user) or line.len <= user.len or line[user.len] != ':')
            continue;
        var rest = line[user.len..];
        var field: usize = 0;
        while (field < 6) : (field += 1) {
            const colon = std.mem.indexOfScalar(u8, rest, ':') orelse return false;
            rest = rest[colon + 1 ..];
        }
        const shell = std.mem.trimEnd(u8, rest, "\r\n");
        if (shell.len == 0) return false;
        types.copyZ(out, shell);
        return true;
    }
    return false;
}

fn detectShell(out: []u8) void {
    if (builtin.os.tag == .windows) {
        var name: [128]u8 = @splat(0);
        const pid = c.GetCurrentProcessId();
        var parent: u32 = 0;
        const snap = c.CreateToolhelp32Snapshot(c.TH32CS_SNAPPROCESS, 0);
        if (snap != c.INVALID_HANDLE_VALUE) {
            defer _ = c.CloseHandle(snap);
            var pe = std.mem.zeroes(c.PROCESSENTRY32A);
            pe.dwSize = @sizeOf(c.PROCESSENTRY32A);
            if (c.Process32First(snap, &pe) != 0) {
                while (true) {
                    if (pe.th32ProcessID == pid) {
                        parent = pe.th32ParentProcessID;
                        break;
                    }
                    if (c.Process32Next(snap, &pe) == 0) break;
                }
            }
            if (parent != 0) {
                pe = std.mem.zeroes(c.PROCESSENTRY32A);
                pe.dwSize = @sizeOf(c.PROCESSENTRY32A);
                if (c.Process32First(snap, &pe) != 0) {
                    while (true) {
                        if (pe.th32ProcessID == parent) {
                            types.copyZ(&name, types.cstrSlice(&pe.szExeFile));
                            break;
                        }
                        if (c.Process32Next(snap, &pe) == 0) break;
                    }
                }
            }
        }
        if (name[0] == 0) {
            const sh = getenvSlice("SHELL") orelse getenvSlice("ComSpec") orelse getenvSlice("COMSPEC") orelse "unknown";
            types.copyZ(&name, util.basename(sh));
        }
        var ns = types.cstrSlice(&name);
        if (ns.len > 4 and std.ascii.eqlIgnoreCase(ns[ns.len - 4 ..], ".exe")) {
            ns = ns[0 .. ns.len - 4];
        }
        types.copyZ(out, if (ns.len > 0) ns else "unknown");
        return;
    }

    if (comptime util.is_macos) {
        detect_macos.detectShell(out);
        return;
    }

    var psh: [256]u8 = undefined;
    if (readPasswdShell(&psh)) {
        types.copyZ(out, util.basename(types.cstrSlice(&psh)));
        return;
    }
    if (getenvSlice("SHELL")) |sh| {
        types.copyZ(out, util.basename(sh));
        return;
    }
    var walk_pid = c.getppid();
    var comm: [256]u8 = undefined;
    var i: usize = 0;
    while (i < 24 and walk_pid > 1) : (i += 1) {
        const next_ppid = readProcStat(walk_pid, &comm) orelse break;
        const cs = types.cstrSlice(&comm);
        if (cs.len == 0) break;
        if (isShellName(cs)) {
            types.copyZ(out, cs);
            return;
        }
        walk_pid = next_ppid;
    }
    types.copyZ(out, "unknown");
}

fn detectDewmFromEnv() ?[]const u8 {
    if (c.getenv("HYPRLAND_INSTANCE_SIGNATURE") != null) return "Hyprland";
    if (c.getenv("SWAYSOCK") != null) return "Sway";
    if (c.getenv("NIRI_SOCKET") != null) return "Niri";
    if (c.getenv("RIVER_SOCKET") != null) return "River";
    if (c.getenv("WAYFIRE_SOCKET") != null) return "Wayfire";
    if (c.getenv("LABWC_PID") != null) return "labwc";
    if (c.getenv("I3SOCK") != null) return "i3";
    if (c.getenv("BSPWM_SOCKET") != null) return "bspwm";
    if (getenvSlice("XDG_CURRENT_DESKTOP")) |de| {
        if (std.mem.indexOf(u8, de, "KDE") != null) return "KDE";
        if (std.mem.indexOf(u8, de, "GNOME") != null) return "GNOME";
        if (std.mem.indexOf(u8, de, "X-Cinnamon") != null) return "Cinnamon";
        if (std.mem.indexOf(u8, de, "MATE") != null) return "MATE";
        if (std.mem.indexOf(u8, de, "LXQt") != null) return "LXQt";
        if (std.mem.indexOf(u8, de, "XFCE") != null) return "XFCE";
    }
    return null;
}

fn detectDewm(out: []u8) void {
    if (builtin.os.tag == .windows) {
        types.copyZ(out, "Explorer");
        return;
    }
    if (comptime util.is_macos) {
        detect_macos.detectDewm(out);
        return;
    }
    const session_type = getenvSlice("XDG_SESSION_TYPE");
    if (detectDewmFromEnv()) |env_dewm| {
        if (session_type) |st| {
            _ = types.bufPrintZ(out, "{s} ({s})", .{ env_dewm, st });
        } else {
            types.copyZ(out, env_dewm);
        }
        return;
    }
    const desktop_env = getenvSlice("XDG_CURRENT_DESKTOP") orelse
        getenvSlice("XDG_SESSION_DESKTOP") orelse
        getenvSlice("DESKTOP_SESSION");
    if (desktop_env) |de| {
        const dname = if (std.mem.indexOfScalar(u8, de, ':')) |colon| de[0..colon] else de;
        if (dname.len > 0) {
            if (session_type) |st| {
                _ = types.bufPrintZ(out, "{s} ({s})", .{ dname, st });
            } else {
                types.copyZ(out, dname);
            }
            return;
        }
    }

    if (util.posix.opendir("/proc")) |dir| {
        defer _ = util.posix.closedir(dir);
        const uid = c.getuid();
        while (util.posix.readdir(dir)) |ent| {
            const ename = types.cstrSlice(&ent.name);
            if (ent.type != c.DT_DIR or ename.len == 0 or ename[0] < '0' or ename[0] > '9') continue;
            var pbuf: [types.max_path]u8 = undefined;
            var lbuf: [32]u8 = @splat(0);
            const lp = types.bufPrintZ(&pbuf, "/proc/{s}/loginuid", .{ename});
            util.readFirstLine(pbuf[0..lp.len :0], &lbuf);
            const luid = std.fmt.parseInt(u32, types.cstrSlice(&lbuf), 10) catch continue;
            if (luid != uid) continue;

            var cbuf: [256]u8 = @splat(0);
            const cp = types.bufPrintZ(&pbuf, "/proc/{s}/cmdline", .{ename});
            if (c.fopen(pbuf[0..cp.len :0], "r")) |fp| {
                _ = c.fgets(&cbuf, cbuf.len, fp);
                _ = c.fclose(fp);
            }
            const cmd = types.cstrSlice(&cbuf);
            if (cmd.len == 0) continue;
            const base = util.basename(cmd);
            if (isKnownDewmName(base)) {
                types.copyZ(out, base);
                return;
            }
        }
    }

    if (session_type) |st| {
        types.copyZ(out, st);
        return;
    }
    if (c.getenv("WAYLAND_DISPLAY") != null) {
        types.copyZ(out, "Wayland");
        return;
    }
    if (c.getenv("DISPLAY") != null) {
        types.copyZ(out, "X11");
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectHost(out);
        return;
    }
    if (util.isAndroid()) {
        types.copyZ(out, "WindowManager (SurfaceFlinger)");
        return;
    }
    types.copyZ(out, "unknown");
}

fn detectTerm(out: []u8) void {
    if (builtin.os.tag == .windows) {
        if (getenvSlice("TERM_PROGRAM")) |v| {
            types.copyZ(out, v);
            return;
        }
        if (c.getenv("WT_SESSION") != null) {
            types.copyZ(out, "Windows Terminal");
            return;
        }
        if (c.getenv("ConEmuANSI") != null) {
            types.copyZ(out, "ConEmu");
            return;
        }
        if (c.getenv("ANSICON") != null) {
            types.copyZ(out, "ANSICON");
            return;
        }
        types.copyZ(out, "console");
        return;
    }

    if (comptime util.is_macos) {
        if (getenvSlice("TERM_PROGRAM")) |tp| {
            types.copyZ(out, detect_macos.prettifyTermProgram(tp) orelse tp);
            return;
        }
    }
    if (getenvSlice("EST_TTY") != null) {
        types.copyZ(out, "est");
        return;
    }
    if (getenvSlice("TERMUX_VERSION")) |tv| {
        _ = types.bufPrintZ(out, "Termux {s}", .{tv});
        return;
    }
    if (getenvSlice("TERM_PROGRAM")) |tp| {
        types.copyZ(out, tp);
        return;
    }
    if (c.getenv("KITTY_PID") != null) {
        types.copyZ(out, "kitty");
        return;
    }
    if (c.getenv("WEZTERM_PANE") != null) {
        types.copyZ(out, "wezterm");
        return;
    }
    if (c.getenv("KONSOLE_VERSION") != null) {
        types.copyZ(out, "konsole");
        return;
    }
    if (c.getenv("ALACRITTY_SOCKET") != null or c.getenv("ALACRITTY_LOG") != null) {
        types.copyZ(out, "alacritty");
        return;
    }
    if (c.getenv("GNOME_TERMINAL_SCREEN") != null) {
        types.copyZ(out, "gnome-terminal");
        return;
    }
    if (getenvSlice("TERMINAL")) |e| {
        types.copyZ(out, e);
        return;
    }
    if (getenvSlice("TERM")) |t| {
        if (std.mem.eql(u8, t, "est")) {
            types.copyZ(out, "est");
            return;
        }
    }

    var walk_pid = c.getppid();
    var comm: [256]u8 = undefined;
    var first_term: [128]u8 = @splat(0);
    var i: usize = 0;
    while (i < 24 and walk_pid > 1) : (i += 1) {
        const next_ppid = readProcStat(walk_pid, &comm) orelse break;
        const cs = types.cstrSlice(&comm);
        if (cs.len == 0) break;
        if (std.mem.eql(u8, cs, "est")) {
            types.copyZ(out, "est");
            return;
        }
        if (first_term[0] == 0 and !isShellName(cs) and !isWrapperName(cs)) {
            types.copyZ(&first_term, cs);
        }
        walk_pid = next_ppid;
    }
    if (first_term[0] != 0) {
        const ft = types.cstrSlice(&first_term);
        if (std.mem.eql(u8, ft, "com.termux")) {
            types.copyZ(out, "Termux");
        } else {
            types.copyZ(out, ft);
        }
        return;
    }
    types.copyZ(out, "unknown");
}

fn armCpuPartName(part: u32) ?[]const u8 {
    return switch (part) {
        0xd03 => "Cortex-A53",
        0xd04 => "Cortex-A35",
        0xd05 => "Cortex-A55",
        0xd07 => "Cortex-A57",
        0xd08 => "Cortex-A72",
        0xd09 => "Cortex-A73",
        0xd0a => "Cortex-A75",
        0xd0b => "Cortex-A76",
        0xd0d => "Cortex-A77",
        0xd40, 0xd42 => "Cortex-A78AE",
        0xd41 => "Cortex-A78",
        0xd44 => "Cortex-X1",
        0xd45, 0xd47 => "Cortex-A710",
        0xd46 => "Cortex-A510",
        0xd48 => "Cortex-X2",
        0xd49 => "Cortex-X1C",
        0xd4d => "Cortex-A715",
        0xd4e => "Cortex-X3",
        0xd80 => "Cortex-A520",
        0xd81 => "Cortex-A720",
        0xd82 => "Cortex-X4",
        0x800 => "Kryo 260 Gold",
        0x801 => "Kryo 260 Silver",
        0x802 => "Kryo 280 Gold",
        0x803 => "Kryo 280 Silver",
        0x804 => "Kryo 385 Gold",
        0x805 => "Kryo 385 Silver",
        0x806, 0xc00 => "Kryo 485 Gold",
        0x807 => "Kryo 468",
        0x808 => "Kryo 460 Gold",
        0x809 => "Kryo 460 Silver",
        0xc01 => "Kryo 485 Silver",
        0xf00 => "Kryo 495 Gold",
        0xf01 => "Kryo 495 Silver",
        else => null,
    };
}

fn armImplementerName(impl: u32) ?[]const u8 {
    return switch (impl) {
        0x41 => "ARM",
        0x42 => "Broadcom",
        0x43 => "Cavium",
        0x44 => "NXP",
        0x48 => "HiSilicon",
        0x4e => "NVIDIA",
        0x51 => "Qualcomm",
        0x53 => "Samsung",
        0x56 => "Marvell",
        0x69 => "Intel",
        0xc0 => "Ampere",
        else => null,
    };
}

fn socQualcommName(code: u32) ?[]const u8 {
    return switch (code) {
        8845 => "8 Gen 5",
        8850 => "8 Elite Gen 5",
        8735 => "8s Gen 4",
        8750 => "8 Elite",
        8635 => "8s Gen 3",
        8650 => "8 Gen 3",
        8550 => "8 Gen 2",
        8475 => "8+ Gen 1",
        8450 => "8 Gen 1",
        7750 => "7 Gen 4",
        7675 => "7+ Gen 3",
        7635 => "7s Gen 3",
        7550 => "7 Gen 3",
        7475 => "7+ Gen 2",
        7435 => "7s Gen 2",
        7450 => "7 Gen 1",
        6650 => "6 Gen 4",
        6375 => "6s Gen 3",
        6475 => "6 Gen 3",
        6115 => "6s Gen 1",
        6450 => "6 Gen 1",
        4635 => "4s Gen 2",
        4450 => "4 Gen 2",
        4375 => "4 Gen 1",
        else => null,
    };
}

fn socMediatekName(code: u32) ?[]const u8 {
    return switch (code) {
        6993 => "9500",
        6991 => "9400",
        6989, 8796 => "9300",
        6985 => "9200",
        6983, 8798 => "9000",
        6899 => "8400",
        6897, 8792 => "8300",
        6896 => "8200",
        8795 => "8100",
        6895 => "8000",
        6878 => "7300",
        6877 => "900",
        else => null,
    };
}

fn socExynosName(code: u32) ?[]const u8 {
    return switch (code) {
        9965 => "2600",
        9955 => "2500",
        9945 => "2400",
        9925 => "2200",
        9840 => "2100",
        8855 => "1580",
        8845 => "1480",
        8835 => "1380",
        8535 => "1330",
        8825 => "1280",
        9815 => "1080",
        9830 => "990",
        9630 => "980",
        8805 => "880",
        3830 => "850",
        else => null,
    };
}

fn parseLeadingU32(s: []const u8) u32 {
    var end: usize = 0;
    while (end < s.len and s[end] >= '0' and s[end] <= '9') : (end += 1) {}
    if (end == 0) return 0;
    return std.fmt.parseInt(u32, s[0..end], 10) catch 0;
}

fn androidSocPretty(soc: []const u8, manu: []const u8, out: []u8) void {
    out[0] = 0;
    if (soc.len == 0) return;
    if (soc.len >= 3 and std.mem.startsWith(u8, soc, "SM") and soc[2] >= '0' and soc[2] <= '9') {
        if (socQualcommName(parseLeadingU32(soc[2..]))) |n| {
            _ = types.bufPrintZ(out, "Qualcomm Snapdragon {s} [{s}]", .{ n, soc });
            return;
        }
    } else if (soc.len >= 3 and std.mem.startsWith(u8, soc, "MT") and soc[2] >= '0' and soc[2] <= '9') {
        if (socMediatekName(parseLeadingU32(soc[2..]))) |n| {
            _ = types.bufPrintZ(out, "MediaTek Dimensity {s} [{s}]", .{ n, soc });
            return;
        }
    } else if (soc.len >= 4 and (soc[0] == 's' or soc[0] == 'S') and soc[1] == '5' and (soc[2] == 'e' or soc[2] == 'E')) {
        if (socExynosName(parseLeadingU32(soc[3..]))) |n| {
            _ = types.bufPrintZ(out, "Samsung Exynos {s} [{s}]", .{ n, soc });
            return;
        }
    }

    if (manu.len > 0 and !std.mem.eql(u8, manu, "unknown")) {
        if (std.ascii.eqlIgnoreCase(manu, "MediaTek") or std.ascii.eqlIgnoreCase(manu, "MTK")) {
            _ = types.bufPrintZ(out, "MediaTek {s}", .{soc});
        } else if (std.ascii.eqlIgnoreCase(manu, "QTI") or std.ascii.eqlIgnoreCase(manu, "Qualcomm")) {
            _ = types.bufPrintZ(out, "Qualcomm {s}", .{soc});
        } else {
            _ = types.bufPrintZ(out, "{s} {s}", .{ manu, soc });
        }
    } else {
        types.copyZ(out, soc);
    }
}

fn parseHexU32(s: []const u8) u32 {
    var trimmed = std.mem.trim(u8, s, " \t\r\n");
    if (trimmed.len >= 2 and trimmed[0] == '0' and (trimmed[1] == 'x' or trimmed[1] == 'X')) trimmed = trimmed[2..];
    return std.fmt.parseInt(u32, trimmed, 16) catch 0;
}

fn detectCpu(out: []u8) void {
    out[0] = 0;
    if (builtin.os.tag == .windows) {
        var key: c.HKEY = undefined;
        if (c.RegOpenKeyExA(c.HKEY_LOCAL_MACHINE, "HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", 0, c.KEY_READ, &key) == c.ERROR_SUCCESS) {
            defer _ = c.RegCloseKey(key);
            var val: [256]u8 = @splat(0);
            var vsize: u32 = val.len - 1;
            var reg_type: u32 = 0;
            if (c.RegQueryValueExA(key, "ProcessorNameString", null, &reg_type, &val, &vsize) == c.ERROR_SUCCESS and
                (reg_type == c.REG_SZ or reg_type == c.REG_EXPAND_SZ))
            {
                val[@min(vsize, val.len - 1)] = 0;
                types.copyZ(out, std.mem.trim(u8, types.cstrSlice(&val), " \t\r\n"));
            }
        }
        if (out[0] == 0) types.copyZ(out, "unknown");
        return;
    }

    if (comptime util.is_macos) {
        detect_macos.detectCpu(out);
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectHost(out);
        return;
    }
    if (util.isAndroid()) {
        var manu: [64]u8 = @splat(0);
        var soc: [128]u8 = @splat(0);
        _ = util.androidProp("ro.soc.manufacturer", &manu);
        if (!util.androidProp("ro.soc.model", &soc) and !util.androidProp("ro.board.platform", &soc)) {
            _ = util.androidProp("ro.product.board", &soc);
        }
        if (soc[0] == 0) {
            var dt: [128]u8 = @splat(0);
            util.readFirstLine("/sys/firmware/devicetree/base/compatible", &dt);
            const dts = types.cstrSlice(&dt);
            if (std.mem.indexOfScalar(u8, dts, ',')) |comma| {
                const vendor_s = dts[0..comma];
                if (manu[0] == 0) {
                    if (std.mem.eql(u8, vendor_s, "qcom")) {
                        types.copyZ(&manu, "Qualcomm");
                    } else if (std.mem.eql(u8, vendor_s, "mediatek")) {
                        types.copyZ(&manu, "MediaTek");
                    } else if (std.mem.eql(u8, vendor_s, "samsung")) {
                        types.copyZ(&manu, "Samsung");
                    } else {
                        types.copyZ(&manu, vendor_s);
                        if (manu[0] >= 'a' and manu[0] <= 'z') manu[0] -= 32;
                    }
                }
                types.copyZ(&soc, dts[comma + 1 ..]);
            }
        }
        if (soc[0] != 0) {
            androidSocPretty(types.cstrSlice(&soc), types.cstrSlice(&manu), out);
            return;
        }
    }

    if (comptime util.is_bsd) {
        detect_bsd.detectCpu(out);
        return;
    }
    // Fast path: read first 4KB of /proc/cpuinfo for "model name"
    const fd = c.open("/proc/cpuinfo", util.O_RDONLY | util.O_CLOEXEC);
    if (fd >= 0) {
        var buf: [4096]u8 = undefined;
        const n = c.read(fd, &buf, buf.len);
        _ = c.close(fd);
        if (n > 0) {
            var it = std.mem.splitScalar(u8, buf[0..@intCast(n)], '\n');
            while (it.next()) |line| {
                if (std.mem.startsWith(u8, line, "model name")) {
                    if (std.mem.indexOfScalarPos(u8, line, 10, ':')) |colon| {
                        types.copyZ(out, std.mem.trim(u8, line[colon + 1 ..], " \t\r\n"));
                        return;
                    }
                }
            }
        }
    }

    // Full scan for ARM / fallback fields
    var hardware: [256]u8 = @splat(0);
    var processor: [256]u8 = @splat(0);
    var arm_cpus: [256]u8 = @splat(0);
    var arm_seen: [8]u32 = undefined;
    var seen_count: usize = 0;
    var impl_name: ?[]const u8 = null;

    if (c.fopen("/proc/cpuinfo", "r")) |fp| {
        defer _ = c.fclose(fp);
        var line_buf: [512]u8 = undefined;
        while (c.fgets(&line_buf, line_buf.len, fp) != null) {
            const line = types.cstrSlice(&line_buf);
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const val = std.mem.trim(u8, line[colon + 1 ..], " \t\r\n");
            if (out[0] == 0 and std.mem.startsWith(u8, line, "model name")) {
                types.copyZ(out, val);
                break;
            } else if (hardware[0] == 0 and std.mem.startsWith(u8, line, "Hardware")) {
                types.copyZ(&hardware, val);
            } else if (processor[0] == 0 and std.mem.startsWith(u8, line, "Processor")) {
                types.copyZ(&processor, val);
            } else if (std.mem.startsWith(u8, line, "CPU implementer")) {
                impl_name = armImplementerName(parseHexU32(val));
            } else if (std.mem.startsWith(u8, line, "CPU part")) {
                const part = parseHexU32(val);
                if (armCpuPartName(part)) |pname| {
                    var dup = false;
                    for (0..seen_count) |i| if (arm_seen[i] == part) {
                        dup = true;
                        break;
                    };
                    if (!dup and seen_count < arm_seen.len) {
                        arm_seen[seen_count] = part;
                        seen_count += 1;
                        const have = types.cstrSlice(&arm_cpus).len;
                        const show_vendor = impl_name != null and !std.mem.eql(u8, impl_name.?, "ARM");
                        if (have == 0) {
                            if (show_vendor) {
                                _ = types.bufPrintZ(&arm_cpus, "{s} {s}", .{ impl_name.?, pname });
                            } else {
                                types.copyZ(&arm_cpus, pname);
                            }
                        } else {
                            var tmp: [256]u8 = undefined;
                            types.copyZ(&tmp, types.cstrSlice(&arm_cpus));
                            if (show_vendor) {
                                _ = types.bufPrintZ(&arm_cpus, "{s} / {s} {s}", .{ types.cstrSlice(&tmp), impl_name.?, pname });
                            } else {
                                _ = types.bufPrintZ(&arm_cpus, "{s} / {s}", .{ types.cstrSlice(&tmp), pname });
                            }
                        }
                    }
                }
            }
        }
    }

    if (out[0] == 0 and arm_cpus[0] != 0) types.copyZ(out, types.cstrSlice(&arm_cpus));
    if (out[0] == 0 and hardware[0] != 0) types.copyZ(out, types.cstrSlice(&hardware));
    if (out[0] == 0 and processor[0] != 0) types.copyZ(out, types.cstrSlice(&processor));
    if (out[0] == 0) types.copyZ(out, "unknown");
}

fn parseMemVal(s: []const u8) u64 {
    const t = std.mem.trimStart(u8, s, " \t");
    var end: usize = 0;
    while (end < t.len and t[end] >= '0' and t[end] <= '9') : (end += 1) {}
    if (end == 0) return 0;
    return std.fmt.parseInt(u64, t[0..end], 10) catch 0;
}

fn detectMemorySwap(mem_out: []u8, swap_out: []u8) void {
    mem_out[0] = 0;
    swap_out[0] = 0;

    if (builtin.os.tag == .windows) {
        var st = std.mem.zeroes(c.MEMORYSTATUSEX);
        st.dwLength = @sizeOf(c.MEMORYSTATUSEX);
        if (c.GlobalMemoryStatusEx(&st) == 0) {
            types.copyZ(mem_out, "unknown");
            types.copyZ(swap_out, "unknown");
            return;
        }
        const mib: u64 = 1024 * 1024;
        const total_mb = st.ullTotalPhys / mib;
        const used_mb = if (st.ullTotalPhys >= st.ullAvailPhys) (st.ullTotalPhys - st.ullAvailPhys) / mib else 0;
        _ = types.bufPrintZ(mem_out, "{d}MB / {d}MB (%{{{d}}})", .{ used_mb, total_mb, st.dwMemoryLoad });

        var swap_total_mb: u64 = 0;
        var swap_used_mb: u64 = 0;
        if (st.ullTotalPageFile > st.ullTotalPhys) {
            const pf_total = st.ullTotalPageFile - st.ullTotalPhys;
            var pf_avail = if (st.ullAvailPageFile > st.ullAvailPhys) st.ullAvailPageFile - st.ullAvailPhys else 0;
            if (pf_avail > pf_total) pf_avail = pf_total;
            swap_total_mb = pf_total / mib;
            swap_used_mb = (pf_total - pf_avail) / mib;
        }
        const spct: u32 = if (swap_total_mb == 0) 0 else @intCast((swap_used_mb * 100) / swap_total_mb);
        _ = types.bufPrintZ(swap_out, "{d}MB / {d}MB (%{{{d}}})", .{ swap_used_mb, swap_total_mb, spct });
        return;
    }

    if (comptime util.is_macos) {
        detect_macos.detectMemorySwap(mem_out, swap_out);
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectMemorySwap(mem_out, swap_out);
        return;
    }
    const fd = c.open("/proc/meminfo", util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) {
        types.copyZ(mem_out, "unknown");
        types.copyZ(swap_out, "unknown");
        return;
    }
    var buf: [4096]u8 = undefined;
    const n = c.read(fd, &buf, buf.len);
    _ = c.close(fd);

    var mem_total: u64 = 0;
    var mem_avail: u64 = 0;
    var has_mem_avail = false;
    var mem_free: u64 = 0;
    var buffers: u64 = 0;
    var cached: u64 = 0;
    var swap_total: u64 = 0;
    var swap_free: u64 = 0;
    var have_swap_total = false;
    var have_swap_free = false;

    if (n > 0) {
        var it = std.mem.splitScalar(u8, buf[0..@intCast(n)], '\n');
        while (it.next()) |line| {
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const key = line[0..colon];
            const val = parseMemVal(line[colon + 1 ..]);
            if (std.mem.eql(u8, key, "MemTotal")) {
                mem_total = val;
            } else if (std.mem.eql(u8, key, "MemAvailable")) {
                mem_avail = val;
                has_mem_avail = true;
            } else if (std.mem.eql(u8, key, "MemFree")) {
                mem_free = val;
            } else if (std.mem.eql(u8, key, "Buffers")) {
                buffers = val;
            } else if (std.mem.eql(u8, key, "Cached")) {
                cached = val;
            } else if (std.mem.eql(u8, key, "SwapTotal")) {
                swap_total = val;
                have_swap_total = true;
            } else if (std.mem.eql(u8, key, "SwapFree")) {
                swap_free = val;
                have_swap_free = true;
            }
            if (mem_total > 0 and has_mem_avail and have_swap_total and have_swap_free) break;
        }
    }

    if (mem_total == 0) {
        types.copyZ(mem_out, "unknown");
    } else {
        if (!has_mem_avail) mem_avail = mem_free + buffers + cached;
        if (mem_avail > mem_total) mem_avail = mem_total;
        const used = mem_total - mem_avail;
        const pct: u32 = @intCast((used * 100) / mem_total);
        _ = types.bufPrintZ(mem_out, "{d}MB / {d}MB (%{{{d}}})", .{ used / 1024, mem_total / 1024, pct });
    }

    if (swap_total == 0) {
        types.copyZ(swap_out, "0MB / 0MB (%{0})");
        return;
    }
    if (swap_free > swap_total) swap_free = 0;
    const sused = swap_total - swap_free;
    const spct: u32 = @intCast((sused * 100) / swap_total);
    _ = types.bufPrintZ(swap_out, "{d}MB / {d}MB (%{{{d}}})", .{ sused / 1024, swap_total / 1024, spct });
}

fn detectHost(out: []u8) void {
    if (builtin.os.tag == .windows) {
        var size: u32 = @intCast(out.len);
        if (c.GetComputerNameA(out.ptr, &size) == 0) types.copyZ(out, "unknown");
        return;
    }
    if (comptime util.is_macos) {
        detect_macos.detectHost(out);
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectHost(out);
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectHost(out);
        return;
    }
    if (util.isAndroid()) {
        var vendor: [128]u8 = @splat(0);
        var name: [128]u8 = @splat(0);
        var brand: [128]u8 = @splat(0);
        _ = util.androidProp("ro.product.manufacturer", &vendor);
        _ = util.androidProp("ro.product.brand", &brand);
        if (!util.androidProp("ro.product.marketname", &name)) {
            _ = util.androidProp("ro.product.model", &name);
        }
        if (vendor[0] == 0 and brand[0] != 0) types.copyZ(&vendor, types.cstrSlice(&brand));
        const vs = types.cstrSlice(&vendor);
        const ns = types.cstrSlice(&name);
        if (ns.len > 0) {
            if (vs.len > 0 and !(ns.len >= vs.len and std.ascii.eqlIgnoreCase(ns[0..vs.len], vs))) {
                _ = types.bufPrintZ(out, "{s} {s}", .{ vs, ns });
            } else {
                types.copyZ(out, ns);
            }
            return;
        }
        if (vs.len > 0) {
            types.copyZ(out, vs);
            return;
        }
    }

    var bv: [128]u8 = @splat(0);
    var bn: [128]u8 = @splat(0);
    util.readFirstLine("/sys/devices/virtual/dmi/id/board_vendor", &bv);
    util.readFirstLine("/sys/devices/virtual/dmi/id/board_name", &bn);
    const bvs = types.cstrSlice(&bv);
    const bns = types.cstrSlice(&bn);
    const bv_ok = bvs.len > 0 and !std.mem.eql(u8, bvs, "To Be Filled By O.E.M.");
    const bn_ok = bns.len > 0 and !std.mem.eql(u8, bns, "System Product Name") and !std.mem.eql(u8, bns, "To Be Filled By O.E.M.");

    if (bv_ok and bn_ok) {
        _ = types.bufPrintZ(out, "{s} {s}", .{ bvs, bns });
    } else if (bn_ok) {
        types.copyZ(out, bns);
    } else if (bv_ok) {
        types.copyZ(out, bvs);
    } else {
        var hbuf: [128]u8 = undefined;
        if (c.gethostname(&hbuf, hbuf.len) == 0) {
            hbuf[hbuf.len - 1] = 0;
            types.copyZ(out, types.cstrSlice(&hbuf));
        } else {
            types.copyZ(out, "unknown");
        }
    }
}

fn detectKernel(out: []u8) void {
    if (builtin.os.tag == .windows) {
        const v = detectWindowsVersion();
        if (v.major != 0) {
            _ = types.bufPrintZ(out, "{d}.{d}.{d}", .{ v.major, v.minor, v.build });
        } else {
            types.copyZ(out, "unknown");
        }
        return;
    }
    if (comptime util.is_macos) {
        detect_macos.detectKernel(out);
        return;
    }
    if (comptime util.is_bsd) {
        detect_bsd.detectKernel(out);
        return;
    }
    if (builtin.os.tag == .linux) {
        var uts: std.os.linux.utsname = undefined;
        if (std.os.linux.errno(std.os.linux.uname(&uts)) == .SUCCESS) {
            types.copyZ(out, types.cstrSlice(&uts.release));
            return;
        }
    }
    types.copyZ(out, "unknown");
}

fn detectLocale(out: []u8) void {
    if (builtin.os.tag == .windows) {
        var name: [85]u8 = @splat(0);
        if (c.GetLocaleInfoA(c.LOCALE_USER_DEFAULT, c.LOCALE_SNAME, &name, name.len) > 0) {
            types.copyZ(out, types.cstrSlice(&name));
            return;
        }
        if (c.GetLocaleInfoA(c.LOCALE_USER_DEFAULT, c.LOCALE_SABBREVLANGNAME, &name, name.len) > 0) {
            types.copyZ(out, types.cstrSlice(&name));
            return;
        }
        const lcid = c.GetUserDefaultLCID();
        if (lcid != 0) {
            _ = types.bufPrintZ(out, "{d}", .{lcid});
            return;
        }
        types.copyZ(out, "C");
        return;
    }
    const val = getenvSlice("LC_ALL") orelse
        getenvSlice("LC_CTYPE") orelse
        getenvSlice("LANG") orelse
        (if (util.posix.setlocale(c.LC_CTYPE, null)) |p| std.mem.span(p) else "C");
    types.copyZ(out, if (val.len == 0) "C" else val);
}

fn detectLocalIp(gpa: std.mem.Allocator, out: []u8) void {
    out[0] = 0;
    if (builtin.os.tag == .windows) {
        var len: u32 = 15000;
        var buf = gpa.alloc(u8, len) catch {
            types.copyZ(out, "unknown");
            return;
        };
        defer gpa.free(buf);
        const flags = c.GAA_FLAG_SKIP_ANYCAST | c.GAA_FLAG_SKIP_MULTICAST | c.GAA_FLAG_SKIP_DNS_SERVER;
        var ret = c.GetAdaptersAddresses(c.AF_INET, flags, null, @ptrCast(@alignCast(buf.ptr)), &len);
        if (ret == c.ERROR_BUFFER_OVERFLOW) {
            gpa.free(buf);
            buf = gpa.alloc(u8, len) catch {
                types.copyZ(out, "unknown");
                return;
            };
            ret = c.GetAdaptersAddresses(c.AF_INET, flags, null, @ptrCast(@alignCast(buf.ptr)), &len);
        }
        if (ret != c.NO_ERROR) {
            types.copyZ(out, "unknown");
            return;
        }
        var cur: ?*c.IP_ADAPTER_ADDRESSES = @ptrCast(@alignCast(buf.ptr));
        while (cur) |adapter| : (cur = adapter.Next) {
            if (adapter.OperStatus != c.IfOperStatusUp) continue;
            var ua = adapter.FirstUnicastAddress;
            while (ua) |u| : (ua = u.Next) {
                const sa = u.Address.lpSockaddr orelse continue;
                if (sa.sin_family != c.AF_INET) continue;
                if (sa.sin_addr[0] == 127) continue;
                _ = types.bufPrintZ(out, "{d}.{d}.{d}.{d}", .{ sa.sin_addr[0], sa.sin_addr[1], sa.sin_addr[2], sa.sin_addr[3] });
                return;
            }
        }
        types.copyZ(out, "unknown");
        return;
    }

    var ifaddr: ?*c.IfAddrs = null;
    if (c.getifaddrs(&ifaddr) != 0 or ifaddr == null) {
        types.copyZ(out, "unknown");
        return;
    }
    defer c.freeifaddrs(ifaddr.?);

    var cur = ifaddr;
    while (cur) |ifa| : (cur = ifa.ifa_next) {
        const sa = ifa.ifa_addr orelse continue;
        if (sa.sa_family != c.AF_INET) continue;
        if ((ifa.ifa_flags & c.IFF_LOOPBACK) != 0 or (ifa.ifa_flags & c.IFF_UP) == 0) continue;
        const sin: *const c.SockAddrIn = @ptrCast(@alignCast(sa));
        _ = types.bufPrintZ(out, "{d}.{d}.{d}.{d}", .{ sin.sin_addr[0], sin.sin_addr[1], sin.sin_addr[2], sin.sin_addr[3] });
        return;
    }
    types.copyZ(out, "unknown");
}

pub fn collectData(gpa: std.mem.Allocator, settings: *const types.Settings, data: *types.Data) void {
    const perf = settings.show_perf;
    var t0: f64 = 0.0;

    data.* = std.mem.zeroes(types.Data);

    var async_media: detect_media.AsyncMedia = if (comptime util.is_macos) blk: {
        if (settings.module_enabled[@backingInt(types.Module.media)]) {
            break :blk detect_media.startAsync();
        }
        break :blk .{};
    } else .{};

    if (perf) t0 = util.nowMs();
    if (builtin.os.tag == .windows) {
        readWindowsOs(&data.os_id, &data.os_pretty);
    } else if (comptime util.is_macos) {
        detect_macos.detectOs(&data.os_id, &data.os_pretty);
    } else if (comptime util.is_bsd) {
        detect_bsd.detectOs(&data.os_id, &data.os_pretty);
    } else {
        readOsRelease(&data.os_id, &data.os_pretty);
    }
    if (perf) data.module_time_ms[@backingInt(types.Module.os)] = util.nowMs() - t0;

    if (settings.module_enabled[@backingInt(types.Module.kernel)]) {
        if (perf) t0 = util.nowMs();
        detectKernel(&data.kernel);
        if (perf) data.module_time_ms[@backingInt(types.Module.kernel)] = util.nowMs() - t0;
    } else types.copyZ(&data.kernel, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.init)]) {
        if (perf) t0 = util.nowMs();
        detectInit(&data.init);
        if (perf) data.module_time_ms[@backingInt(types.Module.init)] = util.nowMs() - t0;
    } else types.copyZ(&data.init, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.uptime)]) {
        if (perf) t0 = util.nowMs();
        detectUptime(&data.uptime);
        if (perf) data.module_time_ms[@backingInt(types.Module.uptime)] = util.nowMs() - t0;
    } else types.copyZ(&data.uptime, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.shell)]) {
        if (perf) t0 = util.nowMs();
        detectShell(&data.shell);
        if (perf) data.module_time_ms[@backingInt(types.Module.shell)] = util.nowMs() - t0;
    } else types.copyZ(&data.shell, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.dewm)]) {
        if (perf) t0 = util.nowMs();
        detectDewm(&data.dewm);
        if (perf) data.module_time_ms[@backingInt(types.Module.dewm)] = util.nowMs() - t0;
    } else types.copyZ(&data.dewm, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.host)]) {
        if (perf) t0 = util.nowMs();
        detectHost(&data.host);
        if (perf) data.module_time_ms[@backingInt(types.Module.host)] = util.nowMs() - t0;
    } else types.copyZ(&data.host, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.term)]) {
        if (perf) t0 = util.nowMs();
        detectTerm(&data.term);
        if (perf) data.module_time_ms[@backingInt(types.Module.term)] = util.nowMs() - t0;
    } else types.copyZ(&data.term, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.cpu)]) {
        if (perf) t0 = util.nowMs();
        detectCpu(&data.cpu);
        if (perf) data.module_time_ms[@backingInt(types.Module.cpu)] = util.nowMs() - t0;
    } else types.copyZ(&data.cpu, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.gpu)]) {
        if (perf) t0 = util.nowMs();
        detect_gpu.detectGpu(data);
        if (perf) data.module_time_ms[@backingInt(types.Module.gpu)] = util.nowMs() - t0;
    } else {
        types.copyZ(&data.gpu, "unknown");
        data.gpu_count = 0;
    }

    if (settings.module_enabled[@backingInt(types.Module.memory)] or settings.module_enabled[@backingInt(types.Module.swap)]) {
        if (perf) t0 = util.nowMs();
        detectMemorySwap(&data.memory, &data.swap);
        if (perf) {
            const dt = util.nowMs() - t0;
            if (settings.module_enabled[@backingInt(types.Module.memory)]) data.module_time_ms[@backingInt(types.Module.memory)] = dt;
            if (settings.module_enabled[@backingInt(types.Module.swap)]) data.module_time_ms[@backingInt(types.Module.swap)] = dt;
        }
    }
    if (settings.module_enabled[@backingInt(types.Module.battery)]) {
        if (perf) t0 = util.nowMs();
        detect_battery.detectBattery(&data.battery);
        if (perf) data.module_time_ms[@backingInt(types.Module.battery)] = util.nowMs() - t0;
    } else {
        types.copyZ(&data.memory, "unknown");
        types.copyZ(&data.swap, "unknown");
    }

    if (settings.module_enabled[@backingInt(types.Module.disk)]) {
        if (perf) t0 = util.nowMs();
        detect_disk.detectDisks(settings, data);
        if (perf) data.module_time_ms[@backingInt(types.Module.disk)] = util.nowMs() - t0;
    } else {
        data.disk_count = 1;
        types.copyZ(&data.disk_mounts[0], "/");
        types.copyZ(&data.disk_values[0], "unknown");
        types.copyZ(&data.disk, "unknown");
    }

    if (settings.module_enabled[@backingInt(types.Module.packages)]) {
        if (perf) t0 = util.nowMs();
        detect_pkgs.detectPackages(types.cstrSlice(&data.os_id), &data.packages);
        if (perf) data.module_time_ms[@backingInt(types.Module.packages)] = util.nowMs() - t0;
    } else types.copyZ(&data.packages, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.display)]) {
        if (perf) t0 = util.nowMs();
        detect_display.detectDisplay(gpa, &data.display_id, &data.display);
        if (perf) data.module_time_ms[@backingInt(types.Module.display)] = util.nowMs() - t0;
    } else {
        types.copyZ(&data.display_id, "unknown");
        types.copyZ(&data.display, "unknown");
    }

    if (settings.module_enabled[@backingInt(types.Module.locale)]) {
        if (perf) t0 = util.nowMs();
        detectLocale(&data.locale);
        if (perf) data.module_time_ms[@backingInt(types.Module.locale)] = util.nowMs() - t0;
    } else types.copyZ(&data.locale, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.local_ip)]) {
        if (perf) t0 = util.nowMs();
        detectLocalIp(gpa, &data.local_ip);
        if (perf) data.module_time_ms[@backingInt(types.Module.local_ip)] = util.nowMs() - t0;
    } else types.copyZ(&data.local_ip, "unknown");

    if (settings.module_enabled[@backingInt(types.Module.battery)]) {
        if (perf) t0 = util.nowMs();
        detect_battery.detectBattery(&data.battery);
        if (perf) data.module_time_ms[@backingInt(types.Module.battery)] = util.nowMs() - t0;
    } else data.battery[0] = 0;

    if (settings.module_enabled[@backingInt(types.Module.media)]) {
        if (perf) t0 = util.nowMs();
        if (comptime util.is_macos) {
            detect_media.finishAsync(&async_media, &data.media);
        } else {
            detect_media.detectMedia(&data.media);
        }
        if (perf) data.module_time_ms[@backingInt(types.Module.media)] = util.nowMs() - t0;
    } else data.media[0] = 0;

    if (data.os_pretty[0] == 0) types.copyZ(&data.os_pretty, "unknown");
    if (data.os_id[0] == 0) {
        if (comptime util.is_macos) types.copyZ(&data.os_id, "macos") else types.copyZ(&data.os_id, "linux");
    }
    if (data.gpu[0] == 0) types.copyZ(&data.gpu, "unknown");
    if (data.display[0] == 0) types.copyZ(&data.display, "unknown");
    if (data.locale[0] == 0) types.copyZ(&data.locale, "unknown");
    if (data.local_ip[0] == 0) types.copyZ(&data.local_ip, "unknown");
}

pub fn refreshLive(settings: *const types.Settings, data: *types.Data) void {
    const perf = settings.show_perf;
    var t0: f64 = 0.0;
    if (settings.module_enabled[@backingInt(types.Module.uptime)]) {
        if (perf) t0 = util.nowMs();
        detectUptime(&data.uptime);
        if (perf) data.module_time_ms[@backingInt(types.Module.uptime)] = util.nowMs() - t0;
    }
    if (settings.module_enabled[@backingInt(types.Module.memory)] or settings.module_enabled[@backingInt(types.Module.swap)]) {
        if (perf) t0 = util.nowMs();
        detectMemorySwap(&data.memory, &data.swap);
        if (perf) {
            const dt = util.nowMs() - t0;
            if (settings.module_enabled[@backingInt(types.Module.memory)]) data.module_time_ms[@backingInt(types.Module.memory)] = dt;
            if (settings.module_enabled[@backingInt(types.Module.swap)]) data.module_time_ms[@backingInt(types.Module.swap)] = dt;
        }
    }
    if (settings.module_enabled[@backingInt(types.Module.battery)]) {
        if (perf) t0 = util.nowMs();
        detect_battery.detectBattery(&data.battery);
        if (perf) data.module_time_ms[@backingInt(types.Module.battery)] = util.nowMs() - t0;
    }
}

test "formatDuration and androidSocPretty match C formatting" {
    var buf: [128]u8 = undefined;
    formatDuration(90061, &buf);
    try std.testing.expectEqualStrings("1d 1h 1m", types.cstrSlice(&buf));

    androidSocPretty("SM8650", "Qualcomm", &buf);
    try std.testing.expectEqualStrings("Qualcomm Snapdragon 8 Gen 3 [SM8650]", types.cstrSlice(&buf));
}
