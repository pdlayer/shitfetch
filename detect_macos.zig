const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_disk = @import("detect_disk.zig");
const detect_display = @import("detect_display.zig");

const StatFs = extern struct {
    f_bsize: u32,
    f_iosize: i32,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_fsid: [2]i32,
    f_owner: u32,
    f_type: u32,
    f_flags: u32,
    f_fssubtype: u32,
    f_fstypename: [16]u8,
    f_mntonname: [1024]u8,
    f_mntfromname: [1024]u8,
    f_flags_ext: u32,
    f_reserved: [7]u32,
};

const c = if (builtin.os.tag == .macos) struct {
    extern "c" fn sysctlbyname(name: [*:0]const u8, oldp: ?*anyopaque, oldlenp: ?*usize, newp: ?*anyopaque, newlen: usize) c_int;
    extern "c" fn gethostname(name: [*]u8, len: usize) c_int;
    extern "c" fn @"getmntinfo$INODE64"(mntbufp: *[*]StatFs, flags: c_int) c_int;
    extern "c" fn getmntinfo(mntbufp: *[*]StatFs, flags: c_int) c_int;
    extern "c" fn host_statistics64(host_priv: u32, flavor: c_int, host_info64_out: [*]u8, count: *u32) c_int;
    extern "c" fn mach_host_self() u32;
    extern "c" fn popen(command: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn pclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
    extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
    extern "c" fn dlclose(handle: ?*anyopaque) c_int;
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn getuid() u32;
    extern "c" fn getpwuid(uid: u32) ?*Passwd;
} else struct {};

fn sysctlStr(name: [*:0]const u8, dst: []u8) bool {
    if (dst.len == 0) return false;
    dst[0] = 0;
    var len: usize = dst.len - 1;
    if (c.sysctlbyname(name, dst.ptr, &len, null, 0) != 0) return false;
    const n = @min(len, dst.len - 1);
    dst[n] = 0;
    const trimmed = std.mem.trim(u8, types.cstrSlice(dst), " \t\r\n");
    if (trimmed.len == 0) {
        dst[0] = 0;
        return false;
    }
    if (trimmed.ptr != dst.ptr) std.mem.copyForwards(u8, dst[0..trimmed.len], trimmed);
    dst[trimmed.len] = 0;
    return true;
}

fn sysctlU64(name: [*:0]const u8) ?u64 {
    var val: u64 = 0;
    var len: usize = @sizeOf(u64);
    if (c.sysctlbyname(name, &val, &len, null, 0) != 0) return null;
    const b = std.mem.asBytes(&val);
    if (len == @sizeOf(u32)) return std.mem.readInt(u32, b[0..4], .little);
    if (len < @sizeOf(u64)) return null;
    return val;
}

fn readLeU64(buf: []const u8, off: usize) u64 {
    if (off + 8 > buf.len) return 0;
    return std.mem.readInt(u64, buf[off..][0..8], .little);
}

fn readLeU32(buf: []const u8, off: usize) u32 {
    if (off + 4 > buf.len) return 0;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

fn macosCodename(version: []const u8) ?[]const u8 {
    if (std.mem.startsWith(u8, version, "10.")) {
        const rest = version[3..];
        var end: usize = 0;
        while (end < rest.len and rest[end] >= '0' and rest[end] <= '9') : (end += 1) {}
        if (end == 0) return null;
        const minor = std.fmt.parseInt(u32, rest[0..end], 10) catch return null;
        return switch (minor) {
            15 => "Catalina",
            14 => "Mojave",
            13 => "High Sierra",
            12 => "Sierra",
            11 => "El Capitan",
            10 => "Yosemite",
            9 => "Mavericks",
            8 => "Mountain Lion",
            7 => "Lion",
            6 => "Snow Leopard",
            else => null,
        };
    }
    const dot = std.mem.indexOfScalar(u8, version, '.') orelse version.len;
    if (dot == 0) return null;
    const major = std.fmt.parseInt(u32, version[0..dot], 10) catch return null;
    return switch (major) {
        26 => "Tahoe",
        15 => "Sequoia",
        14 => "Sonoma",
        13 => "Ventura",
        12 => "Monterey",
        11 => "Big Sur",
        else => null,
    };
}

pub fn detectOs(id: []u8, pretty: []u8) void {
    if (id.len > 0) id[0] = 0;
    if (pretty.len > 0) pretty[0] = 0;
    if (comptime builtin.os.tag != .macos) return;

    types.copyZ(id, "macos");
    var ver: [64]u8 = @splat(0);
    if (sysctlStr("kern.osproductversion", &ver)) {
        const vs = types.cstrSlice(&ver);
        if (macosCodename(vs)) |cn| {
            _ = types.bufPrintZ(pretty, "macOS {s} ({s})", .{ vs, cn });
        } else {
            _ = types.bufPrintZ(pretty, "macOS {s}", .{vs});
        }
        return;
    }
    var rel: [64]u8 = @splat(0);
    if (sysctlStr("kern.osrelease", &rel)) {
        _ = types.bufPrintZ(pretty, "macOS (Darwin {s})", .{types.cstrSlice(&rel)});
    } else {
        types.copyZ(pretty, "macOS");
    }
}

const Passwd = extern struct {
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
};

pub fn detectShell(out: []u8) void {
    if (out.len == 0) return;
    out[0] = 0;
    if (comptime builtin.os.tag != .macos) return;
    if (c.getenv("SHELL")) |p| {
        const s = std.mem.span(p);
        if (s.len > 0) {
            types.copyZ(out, util.basename(s));
            return;
        }
    }
    if (c.getpwuid(c.getuid())) |pw| {
        if (pw.pw_shell) |p| {
            const s = std.mem.span(p);
            if (s.len > 0) {
                types.copyZ(out, util.basename(s));
                return;
            }
        }
    }
    types.copyZ(out, "zsh");
}

pub fn detectDewm(out: []u8) void {
    if (out.len == 0) return;
    if (comptime builtin.os.tag != .macos) return;
    types.copyZ(out, "Aqua");
}

pub fn prettifyTermProgram(tp: []const u8) ?[]const u8 {
    const map = [_]struct { raw: []const u8, pretty: []const u8 }{
        .{ .raw = "Apple_Terminal", .pretty = "Apple Terminal" },
        .{ .raw = "iTerm.app", .pretty = "iTerm2" },
        .{ .raw = "vscode", .pretty = "VS Code" },
        .{ .raw = "ghostty", .pretty = "Ghostty" },
        .{ .raw = "WarpTerminal", .pretty = "Warp" },
    };
    for (map) |m| {
        if (std.mem.eql(u8, tp, m.raw)) return m.pretty;
    }
    return null;
}

pub fn detectKernel(out: []u8) void {
    if (comptime builtin.os.tag != .macos) return;
    if (!sysctlStr("kern.osrelease", out)) types.copyZ(out, "unknown");
}

pub fn uptimeSeconds() i64 {
    if (comptime builtin.os.tag != .macos) return 0;
    var tv: [16]u8 align(8) = @splat(0);
    var len: usize = tv.len;
    if (c.sysctlbyname("kern.boottime", &tv, &len, null, 0) != 0 or len < 8) return 0;
    const boot_sec = std.mem.readInt(i64, tv[0..8], .little);
    if (boot_sec <= 0) return 0;
    var now_ts: std.c.timespec = undefined;
    if (util.posix.clock_gettime(util.CLOCK_REALTIME, &now_ts) != 0) return 0;
    if (now_ts.sec <= boot_sec) return 0;
    return @intCast(now_ts.sec - boot_sec);
}

pub fn detectInit(out: []u8) void {
    if (comptime builtin.os.tag != .macos) return;
    types.copyZ(out, "launchd");
}

fn macModelMarketing(model: []const u8) ?[]const u8 {
    const models = [_]struct { id: []const u8, name: []const u8 }{
        .{ .id = "MacPro7,1", .name = "Mac Pro (2019)" },
        .{ .id = "MacPro6,1", .name = "Mac Pro (Late 2013)" },
        .{ .id = "MacPro5,1", .name = "Mac Pro (Mid 2010/2012)" },
        .{ .id = "iMacPro1,1", .name = "iMac Pro (2017)" },
        .{ .id = "MacBookPro18,1", .name = "MacBook Pro (16-inch, 2021)" },
        .{ .id = "MacBookPro18,2", .name = "MacBook Pro (16-inch, 2021)" },
        .{ .id = "MacBookPro18,3", .name = "MacBook Pro (14-inch, 2021)" },
        .{ .id = "MacBookPro18,4", .name = "MacBook Pro (14-inch, 2021)" },
        .{ .id = "MacBookPro17,1", .name = "MacBook Pro (13-inch, M1, 2020)" },
        .{ .id = "MacBookPro16,1", .name = "MacBook Pro (16-inch, 2019)" },
        .{ .id = "MacBookPro16,2", .name = "MacBook Pro (13-inch, 2020, Four Thunderbolt 3 ports)" },
        .{ .id = "MacBookPro16,3", .name = "MacBook Pro (13-inch, 2020, Two Thunderbolt 3 ports)" },
        .{ .id = "MacBookPro15,1", .name = "MacBook Pro (15-inch, 2018/2019)" },
        .{ .id = "MacBookPro15,2", .name = "MacBook Pro (13-inch, 2018/2019, Four Thunderbolt 3 ports)" },
        .{ .id = "MacBookPro15,3", .name = "MacBook Pro (15-inch, 2019)" },
        .{ .id = "MacBookPro15,4", .name = "MacBook Pro (13-inch, 2019, Two Thunderbolt 3 ports)" },
        .{ .id = "MacBookPro14,1", .name = "MacBook Pro (13-inch, 2017, Two Thunderbolt 3 ports)" },
        .{ .id = "MacBookPro14,2", .name = "MacBook Pro (13-inch, 2017, Four Thunderbolt 3 ports)" },
        .{ .id = "MacBookPro14,3", .name = "MacBook Pro (15-inch, 2017)" },
        .{ .id = "MacBookPro13,1", .name = "MacBook Pro (13-inch, 2016)" },
        .{ .id = "MacBookPro13,2", .name = "MacBook Pro (13-inch, 2016, Four Thunderbolt 3 ports)" },
        .{ .id = "MacBookPro13,3", .name = "MacBook Pro (15-inch, 2016)" },
        .{ .id = "MacBookPro12,1", .name = "MacBook Pro (Retina, 13-inch, Early 2015)" },
        .{ .id = "MacBookPro11,1", .name = "MacBook Pro (Retina, 13-inch, Late 2013/Mid 2014)" },
        .{ .id = "MacBookPro11,2", .name = "MacBook Pro (Retina, 15-inch, Late 2013/Mid 2014)" },
        .{ .id = "MacBookPro11,3", .name = "MacBook Pro (Retina, 15-inch, Late 2013/Mid 2014)" },
        .{ .id = "MacBookPro11,4", .name = "MacBook Pro (Retina, 15-inch, Mid 2015)" },
        .{ .id = "MacBookPro11,5", .name = "MacBook Pro (Retina, 15-inch, Mid 2015)" },
        .{ .id = "MacBookAir10,1", .name = "MacBook Air (M1, 2020)" },
        .{ .id = "MacBookAir9,1", .name = "MacBook Air (2020, Intel)" },
        .{ .id = "MacBookAir8,1", .name = "MacBook Air (2018)" },
        .{ .id = "MacBookAir8,2", .name = "MacBook Air (2019)" },
        .{ .id = "MacBookAir7,1", .name = "MacBook Air (11-inch, Early 2015)" },
        .{ .id = "MacBookAir7,2", .name = "MacBook Air (13-inch, 2015/2017)" },
        .{ .id = "MacBook10,1", .name = "MacBook (Retina, 12-inch, 2017)" },
        .{ .id = "MacBook9,1", .name = "MacBook (Retina, 12-inch, 2016)" },
        .{ .id = "MacBook8,1", .name = "MacBook (Retina, 12-inch, 2015)" },
        .{ .id = "iMac21,1", .name = "iMac (24-inch, M1, 2021)" },
        .{ .id = "iMac21,2", .name = "iMac (24-inch, M1, 2021)" },
        .{ .id = "iMac20,1", .name = "iMac (27-inch, 2020)" },
        .{ .id = "iMac20,2", .name = "iMac (27-inch, 2020)" },
        .{ .id = "iMac19,1", .name = "iMac (Retina 5K, 27-inch, 2019)" },
        .{ .id = "iMac19,2", .name = "iMac (Retina 4K, 21.5-inch, 2019)" },
        .{ .id = "iMac18,3", .name = "iMac (Retina 5K, 27-inch, 2017)" },
        .{ .id = "iMac18,2", .name = "iMac (Retina 4K, 21.5-inch, 2017)" },
        .{ .id = "iMac18,1", .name = "iMac (21.5-inch, 2017)" },
        .{ .id = "Macmini9,1", .name = "Mac mini (M1, 2020)" },
        .{ .id = "Macmini8,1", .name = "Mac mini (2018)" },
        .{ .id = "Macmini7,1", .name = "Mac mini (Late 2014)" },
        .{ .id = "Macmini6,2", .name = "Mac mini (Late 2012)" },
        .{ .id = "Mac14,2", .name = "MacBook Air (M2, 2022)" },
        .{ .id = "Mac14,7", .name = "MacBook Pro (13-inch, M2, 2022)" },
        .{ .id = "Mac14,6", .name = "MacBook Pro (16-inch, 2023)" },
        .{ .id = "Mac14,10", .name = "MacBook Pro (16-inch, 2023)" },
        .{ .id = "Mac14,5", .name = "MacBook Pro (14-inch, 2023)" },
        .{ .id = "Mac14,9", .name = "MacBook Pro (14-inch, 2023)" },
        .{ .id = "Mac14,3", .name = "Mac mini (M2, 2023)" },
        .{ .id = "Mac14,12", .name = "Mac mini (M2 Pro, 2023)" },
        .{ .id = "Mac14,8", .name = "Mac Pro (2023)" },
        .{ .id = "Mac15,3", .name = "MacBook Pro (14-inch, M3, 2023)" },
        .{ .id = "Mac15,6", .name = "MacBook Pro (14-inch, M3 Pro/Max, 2023)" },
        .{ .id = "Mac15,7", .name = "MacBook Pro (16-inch, M3 Pro, 2023)" },
        .{ .id = "Mac15,9", .name = "MacBook Pro (16-inch, M3 Max, 2023)" },
        .{ .id = "Mac15,8", .name = "MacBook Pro (14-inch, M3 Max, 2023)" },
        .{ .id = "Mac15,10", .name = "MacBook Pro (14-inch, M3 Max, 2023)" },
        .{ .id = "Mac15,11", .name = "MacBook Pro (16-inch, M3 Max, 2023)" },
        .{ .id = "Mac15,12", .name = "MacBook Air (13-inch, M3, 2024)" },
        .{ .id = "Mac15,13", .name = "MacBook Air (15-inch, M3, 2024)" },
    };
    for (models) |m| {
        if (std.mem.eql(u8, model, m.id)) return m.name;
    }
    return null;
}

pub fn detectHost(out: []u8) void {
    if (comptime builtin.os.tag != .macos) return;
    var model: [128]u8 = @splat(0);
    if (sysctlStr("hw.model", &model)) {
        const ms = types.cstrSlice(&model);
        if (macModelMarketing(ms)) |marketing| {
            types.copyZ(out, marketing);
            return;
        }
        if (ms.len > 0) {
            types.copyZ(out, ms);
            return;
        }
    }
    var host: [128]u8 = undefined;
    if (c.gethostname(&host, host.len) == 0) {
        host[host.len - 1] = 0;
        types.copyZ(out, types.cstrSlice(&host));
    } else {
        types.copyZ(out, "unknown");
    }
}

pub fn detectCpu(out: []u8) void {
    if (comptime builtin.os.tag != .macos) return;
    if (sysctlStr("machdep.cpu.brand_string", out)) return;
    if (sysctlStr("hw.machine", out)) return;
    types.copyZ(out, "unknown");
}

pub fn detectMemorySwap(mem_out: []u8, swap_out: []u8) void {
    if (mem_out.len > 0) mem_out[0] = 0;
    if (swap_out.len > 0) swap_out[0] = 0;
    if (comptime builtin.os.tag != .macos) return;

    const mem_total = sysctlU64("hw.memsize") orelse 0;
    const page_size = sysctlU64("hw.pagesize") orelse 4096;
    if (mem_total == 0 or page_size == 0) {
        types.copyZ(mem_out, "unknown");
    } else {
        var mem_used: u64 = 0;
        var vm_buf: [248]u8 align(8) = @splat(0);
        var count: u32 = 62;
        if (c.host_statistics64(c.mach_host_self(), 4, &vm_buf, &count) == 0) {
            const active: u64 = readLeU32(&vm_buf, 4);
            const wire: u64 = readLeU32(&vm_buf, 12);
            const compressor: u64 = readLeU32(&vm_buf, 128);
            var used_pages = active +| wire +| compressor;
            const total_pages = mem_total / page_size;
            if (used_pages > total_pages) used_pages = total_pages;
            mem_used = used_pages * page_size;
        }
        const mib: u64 = 1024 * 1024;
        const mb_total = mem_total / mib;
        const mb_used = mem_used / mib;
        const pct: u32 = @intCast((mem_used * 100) / mem_total);
        _ = types.bufPrintZ(mem_out, "{d}MB / {d}MB (%{{{d}}})", .{ mb_used, mb_total, pct });
    }

    var swap_buf: [32]u8 align(8) = @splat(0);
    var slen: usize = swap_buf.len;
    var swap_total: u64 = 0;
    var swap_used: u64 = 0;
    if (c.sysctlbyname("vm.swapusage", &swap_buf, &slen, null, 0) == 0 and slen >= 24) {
        swap_total = readLeU64(&swap_buf, 0);
        swap_used = readLeU64(&swap_buf, 16);
    }
    if (swap_total == 0) {
        types.copyZ(swap_out, "0MB / 0MB (%{0})");
        return;
    }
    if (swap_used > swap_total) swap_used = swap_total;
    const mib: u64 = 1024 * 1024;
    const pct: u32 = @intCast((swap_used * 100) / swap_total);
    _ = types.bufPrintZ(swap_out, "{d}MB / {d}MB (%{{{d}}})", .{ swap_used / mib, swap_total / mib, pct });
}

fn isMacPseudoFs(fs: []const u8) bool {
    const skip = [_][]const u8{
        "devfs", "autofs", "fdesc", "procfs", "volfs", "nullfs", "mtmfs",
    };
    for (skip) |s| {
        if (std.mem.eql(u8, fs, s)) return true;
    }
    return false;
}

pub fn detectDisks(settings: *const types.Settings, data: *types.Data) void {
    if (comptime builtin.os.tag != .macos) return;
    data.disk_count = 0;
    data.disk[0] = 0;

    var mntbuf: [*]StatFs = undefined;
    const raw_count = if (comptime builtin.cpu.arch == .x86_64)
        c.@"getmntinfo$INODE64"(&mntbuf, 2)
    else
        c.getmntinfo(&mntbuf, 2);
    const count: usize = if (raw_count > 0) @intCast(raw_count) else 0;
    if (count == 0) {
        types.copyZ(&data.disk_mounts[0], "/");
        types.copyZ(&data.disk_values[0], "unknown");
        data.disk_count = 1;
        types.copyZ(&data.disk, "unknown");
        return;
    }

    var seen_dev: [types.max_disks][256]u8 = undefined;
    var seen_fs: [types.max_disks][32]u8 = undefined;

    var i: usize = 0;
    while (i < count and data.disk_count < types.max_disks) : (i += 1) {
        const mnt = &mntbuf[i];
        const fstype = types.cstrSlice(&mnt.f_fstypename);
        if (isMacPseudoFs(fstype)) continue;
        const mntpoint = types.cstrSlice(&mnt.f_mntonname);
        const dev = types.cstrSlice(&mnt.f_mntfromname);
        if (std.mem.startsWith(u8, mntpoint, "/System/Volumes/")) continue;
        if (std.mem.startsWith(u8, mntpoint, "/private/var/vm")) continue;
        if (detect_disk.isIgnoredMount(mntpoint)) continue;
        if (!detect_disk.mountSelected(settings, mntpoint)) continue;

        var merged = false;
        for (0..data.disk_count) |j| {
            if (std.mem.eql(u8, types.cstrSlice(&seen_dev[j]), dev) and
                std.mem.eql(u8, types.cstrSlice(&seen_fs[j]), fstype))
            {
                merged = true;
                break;
            }
        }
        if (merged) continue;

        const block_size: u64 = if (mnt.f_bsize != 0) @intCast(mnt.f_bsize) else 4096;
        const total: u64 = mnt.f_blocks *| block_size;
        const avail: u64 = mnt.f_bavail *| block_size;
        if (total == 0) continue;
        const used: u64 = if (total > avail) total - avail else 0;
        const percent: u32 = @intFromFloat((@as(f64, @floatFromInt(used)) * 100.0) / @as(f64, @floatFromInt(total)));

        const idx = data.disk_count;
        data.disk_count += 1;
        types.copyZ(&seen_dev[idx], dev);
        types.copyZ(&seen_fs[idx], fstype);
        types.copyZ(&data.disk_mounts[idx], mntpoint);
        detect_disk.formatDiskUsage(&data.disk_values[idx], used, total, percent, settings.disk_show_fs, fstype);
    }

    if (data.disk_count == 0) {
        types.copyZ(&data.disk_mounts[0], "/");
        types.copyZ(&data.disk_values[0], "unknown");
        data.disk_count = 1;
    }
    types.copyZ(&data.disk, types.cstrSlice(&data.disk_values[0]));
}

// --- Native IOKit / CoreFoundation / CoreGraphics via dlopen ---

const CFStringCreateWithCStringFn = *const fn (?*anyopaque, [*:0]const u8, u32) callconv(.c) ?*anyopaque;
const CFReleaseFn = *const fn (?*anyopaque) callconv(.c) void;
const CFGetTypeIDFn = *const fn (?*anyopaque) callconv(.c) c_ulong;
const CFStringGetTypeIDFn = *const fn () callconv(.c) c_ulong;
const CFDataGetTypeIDFn = *const fn () callconv(.c) c_ulong;
const CFStringGetCStringFn = *const fn (?*anyopaque, [*]u8, c_long, u32) callconv(.c) u8;
const CFDataGetLengthFn = *const fn (?*anyopaque) callconv(.c) c_long;
const CFRange = extern struct { location: c_long, length: c_long };
const CFDataGetBytesFn = *const fn (?*anyopaque, CFRange, [*]u8) callconv(.c) void;

const ServiceMatchingFn = *const fn ([*:0]const u8) callconv(.c) ?*anyopaque;
const GetMatchingServicesFn = *const fn (u32, ?*anyopaque, *u32) callconv(.c) c_int;
const IteratorNextFn = *const fn (u32) callconv(.c) u32;
const ObjectReleaseFn = *const fn (u32) callconv(.c) c_int;
const GetParentEntryFn = *const fn (u32, [*:0]const u8, *u32) callconv(.c) c_int;
const CreateCFPropertyFn = *const fn (u32, ?*anyopaque, ?*anyopaque, u32) callconv(.c) ?*anyopaque;
const GetNameFn = *const fn (u32, [*]u8) callconv(.c) c_int;
const DisplayInfoDictFn = *const fn (u32, u32) callconv(.c) ?*anyopaque;
const CFDictionaryGetValueFn = *const fn (?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque;
const CFDictionaryGetCountFn = *const fn (?*anyopaque) callconv(.c) c_long;
const CFDictionaryGetKeysAndValuesFn = *const fn (?*anyopaque, [*]?*anyopaque, [*]?*anyopaque) callconv(.c) void;

const IoApi = struct {
    cfStringCreateWithCString: CFStringCreateWithCStringFn,
    cfRelease: CFReleaseFn,
    cfGetTypeID: CFGetTypeIDFn,
    cfStringGetTypeID: CFStringGetTypeIDFn,
    cfDataGetTypeID: CFDataGetTypeIDFn,
    cfStringGetCString: CFStringGetCStringFn,
    cfDataGetLength: CFDataGetLengthFn,
    cfDataGetBytes: CFDataGetBytesFn,
    serviceMatching: ServiceMatchingFn,
    getMatchingServices: GetMatchingServicesFn,
    iteratorNext: IteratorNextFn,
    objectRelease: ObjectReleaseFn,
    getParentEntry: GetParentEntryFn,
    createCFProperty: CreateCFPropertyFn,
    getName: GetNameFn,
    displayInfoDict: DisplayInfoDictFn,
    cfDictionaryGetValue: CFDictionaryGetValueFn,
    cfDictionaryGetCount: CFDictionaryGetCountFn,
    cfDictionaryGetKeysAndValues: CFDictionaryGetKeysAndValuesFn,
};

fn symFn(comptime T: type, h: ?*anyopaque, name: [*:0]const u8) ?T {
    const p = c.dlsym(h, name) orelse return null;
    return @ptrCast(@alignCast(p));
}

var g_io_tried = false;
var g_io_api: ?IoApi = null;

fn loadIoApi() ?*const IoApi {
    if (comptime builtin.os.tag != .macos) return null;
    if (!g_io_tried) {
        g_io_tried = true;
        const iok = c.dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", 1);
        const cf = c.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", 1);
        if (iok != null and cf != null) {
            const api = IoApi{
                .cfStringCreateWithCString = symFn(CFStringCreateWithCStringFn, cf, "CFStringCreateWithCString") orelse return null,
                .cfRelease = symFn(CFReleaseFn, cf, "CFRelease") orelse return null,
                .cfGetTypeID = symFn(CFGetTypeIDFn, cf, "CFGetTypeID") orelse return null,
                .cfStringGetTypeID = symFn(CFStringGetTypeIDFn, cf, "CFStringGetTypeID") orelse return null,
                .cfDataGetTypeID = symFn(CFDataGetTypeIDFn, cf, "CFDataGetTypeID") orelse return null,
                .cfStringGetCString = symFn(CFStringGetCStringFn, cf, "CFStringGetCString") orelse return null,
                .cfDataGetLength = symFn(CFDataGetLengthFn, cf, "CFDataGetLength") orelse return null,
                .cfDataGetBytes = symFn(CFDataGetBytesFn, cf, "CFDataGetBytes") orelse return null,
                .serviceMatching = symFn(ServiceMatchingFn, iok, "IOServiceMatching") orelse return null,
                .getMatchingServices = symFn(GetMatchingServicesFn, iok, "IOServiceGetMatchingServices") orelse return null,
                .iteratorNext = symFn(IteratorNextFn, iok, "IOIteratorNext") orelse return null,
                .objectRelease = symFn(ObjectReleaseFn, iok, "IOObjectRelease") orelse return null,
                .getParentEntry = symFn(GetParentEntryFn, iok, "IORegistryEntryGetParentEntry") orelse return null,
                .createCFProperty = symFn(CreateCFPropertyFn, iok, "IORegistryEntryCreateCFProperty") orelse return null,
                .getName = symFn(GetNameFn, iok, "IORegistryEntryGetName") orelse return null,
                .displayInfoDict = symFn(DisplayInfoDictFn, iok, "IODisplayCreateInfoDictionary") orelse return null,
                .cfDictionaryGetValue = symFn(CFDictionaryGetValueFn, cf, "CFDictionaryGetValue") orelse return null,
                .cfDictionaryGetCount = symFn(CFDictionaryGetCountFn, cf, "CFDictionaryGetCount") orelse return null,
                .cfDictionaryGetKeysAndValues = symFn(CFDictionaryGetKeysAndValuesFn, cf, "CFDictionaryGetKeysAndValues") orelse return null,
            };
            g_io_api = api;
        }
    }
    return if (g_io_api) |*p| p else null;
}

const cf_utf8: u32 = 0x08000100;

fn getPropString(api: *const IoApi, obj: u32, key_name: [*:0]const u8, dst: []u8) bool {
    if (dst.len == 0) return false;
    dst[0] = 0;
    const key = api.cfStringCreateWithCString(null, key_name, cf_utf8) orelse return false;
    defer api.cfRelease(key);
    const val = api.createCFProperty(obj, key, null, 0) orelse return false;
    defer api.cfRelease(val);
    const tid = api.cfGetTypeID(val);
    if (tid == api.cfDataGetTypeID()) {
        const l = api.cfDataGetLength(val);
        if (l <= 0) return false;
        var buf: [256]u8 = @splat(0);
        const n: usize = @intCast(@min(l, @as(c_long, buf.len - 1)));
        api.cfDataGetBytes(val, .{ .location = 0, .length = @intCast(n) }, &buf);
        var len = n;
        while (len > 0 and (buf[len - 1] == 0 or buf[len - 1] == '\n' or buf[len - 1] == '\r' or buf[len - 1] == ' ' or buf[len - 1] == '\t')) : (len -= 1) {}
        if (len == 0) return false;
        types.copyZ(dst, buf[0..len]);
        return dst[0] != 0;
    }
    if (tid == api.cfStringGetTypeID()) {
        const ok = api.cfStringGetCString(val, dst.ptr, @intCast(dst.len), cf_utf8);
        if (ok == 0 or dst[0] == 0) return false;
        const trimmed = std.mem.trim(u8, types.cstrSlice(dst), " \t\r\n");
        if (trimmed.len == 0) {
            dst[0] = 0;
            return false;
        }
        if (trimmed.ptr != dst.ptr) std.mem.copyForwards(u8, dst[0..trimmed.len], trimmed);
        dst[trimmed.len] = 0;
        return true;
    }
    return false;
}

fn getPropData(api: *const IoApi, obj: u32, key_name: [*:0]const u8, dst: []u8) ?usize {
    if (dst.len == 0) return null;
    const key = api.cfStringCreateWithCString(null, key_name, cf_utf8) orelse return null;
    defer api.cfRelease(key);
    const val = api.createCFProperty(obj, key, null, 0) orelse return null;
    defer api.cfRelease(val);
    if (api.cfGetTypeID(val) != api.cfDataGetTypeID()) return null;
    const l = api.cfDataGetLength(val);
    if (l <= 0) return null;
    const n: usize = @intCast(@min(l, @as(c_long, @intCast(dst.len))));
    api.cfDataGetBytes(val, .{ .location = 0, .length = @intCast(n) }, dst.ptr);
    return n;
}

fn copyCFString(api: *const IoApi, val: ?*anyopaque, id: []u8) bool {
    if (val == null) return false;
    if (api.cfGetTypeID(val) != api.cfStringGetTypeID()) return false;
    var buf: [128]u8 = @splat(0);
    if (api.cfStringGetCString(val, &buf, @intCast(buf.len), cf_utf8) == 0) return false;
    const name = std.mem.trim(u8, types.cstrSlice(&buf), " \t\r\n");
    if (name.len == 0) return false;
    types.copyZ(id, name);
    return id[0] != 0;
}

fn displayNameFromInfo(api: *const IoApi, svc: u32, id: []u8) bool {
    const info = api.displayInfoDict(svc, 0) orelse return false;
    defer api.cfRelease(info);
    const key = api.cfStringCreateWithCString(null, "DisplayProductName", cf_utf8) orelse return false;
    defer api.cfRelease(key);
    const names = api.cfDictionaryGetValue(info, key) orelse return false;
    // DisplayProductName is a locale -> name dictionary; prefer English.
    const locales = [_][*:0]const u8{ "en_US", "en", "en_GB" };
    for (locales) |loc| {
        const loc_key = api.cfStringCreateWithCString(null, loc, cf_utf8) orelse continue;
        defer api.cfRelease(loc_key);
        if (copyCFString(api, api.cfDictionaryGetValue(names, loc_key), id)) return true;
    }
    // Fall back to any localized name, but only when the entry count fits our buffers.
    const count = api.cfDictionaryGetCount(names);
    var keys: [64]?*anyopaque = @splat(null);
    var vals: [64]?*anyopaque = @splat(null);
    if (count <= 0 or count > keys.len) return false;
    api.cfDictionaryGetKeysAndValues(names, &keys, &vals);
    for (vals[0..@intCast(count)]) |val| {
        if (copyCFString(api, val, id)) return true;
    }
    return false;
}

fn macDisplayNameIOKit(id: []u8) bool {
    if (id.len == 0) return false;
    id[0] = 0;
    const api = loadIoApi() orelse return false;
    const matching = api.serviceMatching("IODisplayConnect") orelse return false;
    var iter: u32 = 0;
    if (api.getMatchingServices(0, matching, &iter) != 0) return false;
    defer _ = api.objectRelease(iter);
    while (true) {
        const svc = api.iteratorNext(iter);
        if (svc == 0) break;
        defer _ = api.objectRelease(svc);
        if (displayNameFromInfo(api, svc, id)) return true;
        var edid: [512]u8 = undefined;
        if (getPropData(api, svc, "IODisplayEDID", &edid)) |n| {
            if (n >= 128) {
                detect_display.getMonitorName(edid[0..n], id);
                if (id[0] != 0) return true;
            }
        }
    }
    return false;
}

fn macGpuNative(data: *types.Data) bool {
    const api = loadIoApi() orelse return false;
    const matching = api.serviceMatching("IOAccelerator") orelse return false;
    var iter: u32 = 0;
    if (api.getMatchingServices(0, matching, &iter) != 0) return false;
    defer _ = api.objectRelease(iter);

    while (true) {
        const svc = api.iteratorNext(iter);
        if (svc == 0) break;
        defer _ = api.objectRelease(svc);

        var model: [256]u8 = @splat(0);
        var parent: u32 = 0;
        if (api.getParentEntry(svc, "IOService", &parent) == 0 and parent != 0) {
            defer _ = api.objectRelease(parent);
            _ = getPropString(api, parent, "model", &model);
            if (model[0] == 0) _ = getPropString(api, parent, "IOClass", &model);
        }
        if (model[0] == 0) _ = getPropString(api, svc, "model", &model);
        if (model[0] == 0) {
            var nbuf: [128]u8 = @splat(0);
            if (api.getName(svc, &nbuf) == 0) {
                types.copyZ(&model, types.cstrSlice(&nbuf));
            }
        }
        if (model[0] == 0) continue;
        const ms = types.cstrSlice(&model);
        var dup = false;
        for (0..data.gpu_count) |j| {
            if (std.mem.eql(u8, types.cstrSlice(&data.gpu_values[j]), ms)) {
                dup = true;
                break;
            }
        }
        if (dup or data.gpu_count >= types.max_gpus) continue;
        const idx = data.gpu_count;
        var idbuf: [32]u8 = undefined;
        _ = types.bufPrintZ(&idbuf, "gpu{d}", .{idx});
        types.copyZ(&data.gpu_ids[idx], types.cstrSlice(&idbuf));
        types.copyZ(&data.gpu_values[idx], ms);
        data.gpu_count += 1;
    }
    if (data.gpu_count > 0) {
        types.copyZ(&data.gpu, types.cstrSlice(&data.gpu_values[0]));
        return true;
    }
    return false;
}

var g_prof_loaded = false;
var g_prof_ok = false;
var g_prof_buf: [131072]u8 = undefined;
var g_prof_len: usize = 0;

fn systemProfilerJson() ?[]const u8 {
    if (comptime builtin.os.tag != .macos) return null;
    if (!g_prof_loaded) {
        g_prof_loaded = true;
        const fp = c.popen("system_profiler SPDisplaysDataType -json 2>/dev/null", "r") orelse return null;
        defer _ = c.pclose(fp);
        var len: usize = 0;
        while (len + 1 < g_prof_buf.len) {
            const n = c.fread(g_prof_buf[len..].ptr, 1, g_prof_buf.len - 1 - len, fp);
            if (n == 0) break;
            len += n;
        }
        if (len > 0) {
            g_prof_buf[len] = 0;
            g_prof_len = len;
            g_prof_ok = true;
        }
    }
    return if (g_prof_ok) g_prof_buf[0..g_prof_len] else null;
}

fn findJsonStringValue(buf: []const u8, from: usize, key: []const u8, out: []u8) bool {
    if (out.len == 0 or from >= buf.len) return false;
    out[0] = 0;
    var i = from;
    while (i < buf.len) {
        const q = std.mem.indexOfScalarPos(u8, buf, i, '"') orelse return false;
        var prev = q;
        while (prev > 0 and (buf[prev - 1] == ' ' or buf[prev - 1] == '\t' or buf[prev - 1] == '\r' or buf[prev - 1] == '\n')) : (prev -= 1) {}
        if (prev > 0 and buf[prev - 1] != '{' and buf[prev - 1] != ',') {
            i = q + 1;
            continue;
        }
        const ks = q + 1;
        const qe = std.mem.indexOfScalarPos(u8, buf, ks, '"') orelse return false;
        if (std.mem.eql(u8, buf[ks..qe], key)) {
            var j = qe + 1;
            while (j < buf.len and (buf[j] == ' ' or buf[j] == '\t' or buf[j] == '\r' or buf[j] == '\n' or buf[j] == ':')) : (j += 1) {}
            if (j < buf.len and buf[j] == '"') {
                const vs = j + 1;
                var e = vs;
                while (e < buf.len and buf[e] != '"') {
                    if (buf[e] == '\\' and e + 1 < buf.len) e += 2 else e += 1;
                }
                if (e <= buf.len) {
                    var o: usize = 0;
                    var k = vs;
                    while (k < e and o + 1 < out.len) {
                        var ch = buf[k];
                        if (ch == '\\' and k + 1 < e) {
                            k += 1;
                            ch = switch (buf[k]) {
                                'n' => '\n',
                                't' => '\t',
                                'r' => '\r',
                                else => buf[k],
                            };
                        }
                        out[o] = ch;
                        o += 1;
                        k += 1;
                    }
                    out[o] = 0;
                    return o > 0;
                }
            }
        }
        i = qe + 1;
    }
    return false;
}

fn detectGpuProfiler(data: *types.Data) bool {
    const json = systemProfilerJson() orelse return false;
    var name: [256]u8 = @splat(0);
    if (!findJsonStringValue(json, 0, "_name", &name)) return false;
    types.copyZ(&data.gpu_ids[0], "gpu0");
    types.copyZ(&data.gpu_values[0], types.cstrSlice(&name));
    data.gpu_count = 1;
    types.copyZ(&data.gpu, types.cstrSlice(&data.gpu_values[0]));
    return true;
}

pub fn detectGpu(data: *types.Data) void {
    if (comptime builtin.os.tag != .macos) return;
    data.gpu[0] = 0;
    data.gpu_count = 0;
    if (macGpuNative(data)) return;
    if (detectGpuProfiler(data)) return;
    types.copyZ(&data.gpu, "unknown");
}

const CgApi = struct {
    mainDisplayId: *const fn () callconv(.c) u32,
    copyDisplayMode: *const fn (u32) callconv(.c) ?*anyopaque,
    modePixelWidth: *const fn (?*anyopaque) callconv(.c) usize,
    modePixelHeight: *const fn (?*anyopaque) callconv(.c) usize,
    modeWidth: *const fn (?*anyopaque) callconv(.c) usize,
    modeHeight: *const fn (?*anyopaque) callconv(.c) usize,
    modeRefreshRate: *const fn (?*anyopaque) callconv(.c) f64,
    modeRelease: *const fn (?*anyopaque) callconv(.c) void,
    displayIsBuiltin: *const fn (u32) callconv(.c) c_int,
    displayScreenSize: *const fn (u32) callconv(.c) CGSize,
    pixelsWide: *const fn (u32) callconv(.c) usize,
    pixelsHigh: *const fn (u32) callconv(.c) usize,
};

const CGSize = extern struct { width: f64, height: f64 };

var g_cg_tried = false;
var g_cg_api: ?CgApi = null;

fn loadCgApi() ?*const CgApi {
    if (comptime builtin.os.tag != .macos) return null;
    if (!g_cg_tried) {
        g_cg_tried = true;
        const h = c.dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", 1) orelse return null;
        g_cg_api = .{
            .mainDisplayId = symFn(@TypeOf(@as(CgApi, undefined).mainDisplayId), h, "CGMainDisplayID") orelse return null,
            .copyDisplayMode = symFn(@TypeOf(@as(CgApi, undefined).copyDisplayMode), h, "CGDisplayCopyDisplayMode") orelse return null,
            .modePixelWidth = symFn(@TypeOf(@as(CgApi, undefined).modePixelWidth), h, "CGDisplayModeGetPixelWidth") orelse return null,
            .modePixelHeight = symFn(@TypeOf(@as(CgApi, undefined).modePixelHeight), h, "CGDisplayModeGetPixelHeight") orelse return null,
            .modeWidth = symFn(@TypeOf(@as(CgApi, undefined).modeWidth), h, "CGDisplayModeGetWidth") orelse return null,
            .modeHeight = symFn(@TypeOf(@as(CgApi, undefined).modeHeight), h, "CGDisplayModeGetHeight") orelse return null,
            .modeRefreshRate = symFn(@TypeOf(@as(CgApi, undefined).modeRefreshRate), h, "CGDisplayModeGetRefreshRate") orelse return null,
            .modeRelease = symFn(@TypeOf(@as(CgApi, undefined).modeRelease), h, "CGDisplayModeRelease") orelse return null,
            .displayIsBuiltin = symFn(@TypeOf(@as(CgApi, undefined).displayIsBuiltin), h, "CGDisplayIsBuiltin") orelse return null,
            .displayScreenSize = symFn(@TypeOf(@as(CgApi, undefined).displayScreenSize), h, "CGDisplayScreenSize") orelse return null,
            .pixelsWide = symFn(@TypeOf(@as(CgApi, undefined).pixelsWide), h, "CGDisplayPixelsWide") orelse return null,
            .pixelsHigh = symFn(@TypeOf(@as(CgApi, undefined).pixelsHigh), h, "CGDisplayPixelsHigh") orelse return null,
        };
    }
    return if (g_cg_api) |*p| p else null;
}

fn detectDisplayNative(out: []u8) bool {
    if (out.len == 0) return false;
    out[0] = 0;
    const cg = loadCgApi() orelse return false;
    const disp = cg.mainDisplayId();
    var width: usize = 0;
    var height: usize = 0;
    var refresh: f64 = 0;
    if (cg.copyDisplayMode(disp)) |mode| {
        defer cg.modeRelease(mode);
        width = cg.modePixelWidth(mode);
        height = cg.modePixelHeight(mode);
        if (width == 0) width = cg.modeWidth(mode);
        if (height == 0) height = cg.modeHeight(mode);
        refresh = cg.modeRefreshRate(mode);
    }
    if (width == 0 or height == 0) {
        width = cg.pixelsWide(disp);
        height = cg.pixelsHigh(disp);
    }
    if (width == 0 or height == 0) return false;

    var inches: f64 = 0;
    const sizemm = cg.displayScreenSize(disp);
    if (sizemm.width > 0 and sizemm.height > 0) {
        const w = sizemm.width / 25.4;
        const h = sizemm.height / 25.4;
        inches = @sqrt(w * w + h * h);
    }
    const loc: []const u8 = if (cg.displayIsBuiltin(disp) != 0) "Internal" else "External";
    const hz: i64 = if (refresh > 0) @intFromFloat(@round(refresh)) else 0;
    if (hz > 0) {
        if (inches > 0.0) {
            _ = types.bufPrintZ(out, "{d}x{d}@{d}Hz, {d:.1}\" [{s}]", .{ width, height, hz, inches, loc });
        } else {
            _ = types.bufPrintZ(out, "{d}x{d}@{d}Hz, ?\" [{s}]", .{ width, height, hz, loc });
        }
    } else if (inches > 0.0) {
        _ = types.bufPrintZ(out, "{d}x{d}, {d:.1}\" [{s}]", .{ width, height, inches, loc });
    } else {
        _ = types.bufPrintZ(out, "{d}x{d}", .{ width, height });
    }
    return out[0] != 0;
}

fn parseProfilerResolution(s: []const u8, out: []u8) bool {
    if (out.len == 0) return false;
    var i: usize = 0;
    while (i < s.len and (s[i] < '0' or s[i] > '9')) : (i += 1) {}
    if (i >= s.len) return false;
    const w_start = i;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {}
    const w = std.fmt.parseInt(u32, s[w_start..i], 10) catch return false;
    while (i < s.len and s[i] != 'x' and s[i] != 'X') : (i += 1) {}
    if (i >= s.len) return false;
    i += 1;
    while (i < s.len and (s[i] < '0' or s[i] > '9')) : (i += 1) {}
    if (i >= s.len) return false;
    const h_start = i;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {}
    const h = std.fmt.parseInt(u32, s[h_start..i], 10) catch return false;
    var hz: u32 = 0;
    if (std.mem.indexOfScalarPos(u8, s, i, '@')) |at| {
        var j = at + 1;
        while (j < s.len and (s[j] < '0' or s[j] > '9')) : (j += 1) {}
        const hz_start = j;
        while (j < s.len and s[j] >= '0' and s[j] <= '9') : (j += 1) {}
        if (j > hz_start) hz = std.fmt.parseInt(u32, s[hz_start..j], 10) catch 0;
    }
    if (w == 0 or h == 0) return false;
    if (hz > 0) {
        _ = types.bufPrintZ(out, "{d}x{d}@{d}Hz", .{ w, h, hz });
    } else {
        _ = types.bufPrintZ(out, "{d}x{d}", .{ w, h });
    }
    return out[0] != 0;
}

fn detectDisplayProfiler(id: []u8, out: []u8) void {
    const json = systemProfilerJson() orelse return;
    const ndrv_pos = std.mem.indexOf(u8, json, "_spdisplays_ndrvs") orelse
        std.mem.indexOf(u8, json, "spdisplays_ndrvs") orelse 0;
    if (id.len > 0 and id[0] == 0) {
        var name: [128]u8 = @splat(0);
        if (findJsonStringValue(json, ndrv_pos, "_name", &name)) {
            types.copyZ(id, types.cstrSlice(&name));
        }
    }
    if (out.len > 0 and out[0] == 0) {
        var res: [128]u8 = @splat(0);
        if (findJsonStringValue(json, ndrv_pos, "spdisplays_resolution", &res)) {
            _ = parseProfilerResolution(types.cstrSlice(&res), out);
        }
    }
}

pub fn detectDisplay(id: []u8, out: []u8) void {
    if (comptime builtin.os.tag != .macos) return;
    if (id.len > 0) id[0] = 0;
    if (out.len > 0) out[0] = 0;
    if (!macDisplayNameIOKit(id)) {
        // Name may be filled by the profiler fallback below.
    }
    const native_ok = detectDisplayNative(out);
    if (id[0] == 0 or !native_ok) {
        detectDisplayProfiler(id, out);
    }
    if (id[0] == 0) types.copyZ(id, "Display");
    if (out[0] == 0) types.copyZ(out, "unknown");
}

test "macosCodename and macModelMarketing" {
    try std.testing.expectEqualStrings("Tahoe", macosCodename("26.7.4").?);
    try std.testing.expectEqualStrings("Sequoia", macosCodename("15.5").?);
    try std.testing.expectEqualStrings("Catalina", macosCodename("10.15.7").?);
    try std.testing.expect(macosCodename("14.0") != null);
    try std.testing.expectEqualStrings("Mac Pro (2019)", macModelMarketing("MacPro7,1").?);
    try std.testing.expect(macModelMarketing("Unknown1,1") == null);
}

test "findJsonStringValue and parseProfilerResolution" {
    const json = "{\"SPDisplaysDataType\":[{\"_name\":\"GPU X\",\"spdisplays_ndrvs\":[{\"_name\":\"MON\",\"spdisplays_resolution\":\"1920 x 1080 @ 180.00Hz\"}]}]}";
    var buf: [64]u8 = undefined;
    try std.testing.expect(findJsonStringValue(json, 0, "_name", &buf));
    try std.testing.expectEqualStrings("GPU X", types.cstrSlice(&buf));
    const nd = std.mem.indexOf(u8, json, "spdisplays_ndrvs").?;
    try std.testing.expect(findJsonStringValue(json, nd, "_name", &buf));
    try std.testing.expectEqualStrings("MON", types.cstrSlice(&buf));
    try std.testing.expect(findJsonStringValue(json, nd, "spdisplays_resolution", &buf));
    try std.testing.expect(parseProfilerResolution(types.cstrSlice(&buf), &buf));
    try std.testing.expectEqualStrings("1920x1080@180Hz", types.cstrSlice(&buf));
}
