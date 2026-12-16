const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_disk = @import("detect_disk.zig");
const detect_gpu = @import("detect_gpu.zig");

const c = if (util.is_bsd) struct {
    extern "c" fn gethostname(name: [*]u8, len: usize) c_int;
    extern "c" fn clock_gettime(clk_id: c_int, tp: *std.c.timespec) c_int;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn ioctl(fd: c_int, req: c_ulong, ...) c_int;
} else struct {};

fn sysctlBytes(mib: []const c_int, dst: []u8) ?usize {
    if (comptime !util.is_bsd) return null;
    var len: usize = dst.len;
    if (std.c.sysctl(mib.ptr, @intCast(mib.len), dst.ptr, &len, null, 0) != 0) return null;
    return @min(len, dst.len);
}

fn sysctlStr(mib: []const c_int, dst: []u8) bool {
    if (dst.len == 0) return false;
    dst[0] = 0;
    const n = sysctlBytes(mib, dst[0 .. dst.len - 1]) orelse return false;
    dst[n] = 0;
    const trimmed = std.mem.trim(u8, types.cstrSlice(dst), " \t\r\n");
    if (trimmed.len == 0) {
        dst[0] = 0;
        return false;
    }
    types.copyZ(dst, trimmed);
    return true;
}

fn sysctlByNameBytes(name: [*:0]const u8, dst: []u8) ?usize {
    if (comptime !(builtin.os.tag == .freebsd or builtin.os.tag == .netbsd or builtin.os.tag == .dragonfly))
        return null;
    var len: usize = dst.len;
    if (std.c.sysctlbyname(name, dst.ptr, &len, null, 0) != 0) return null;
    return @min(len, dst.len);
}

fn sysctlByNameStr(name: [*:0]const u8, dst: []u8) bool {
    if (dst.len == 0) return false;
    dst[0] = 0;
    const n = sysctlByNameBytes(name, dst[0 .. dst.len - 1]) orelse return false;
    dst[n] = 0;
    const trimmed = std.mem.trim(u8, types.cstrSlice(dst), " \t\r\n");
    if (trimmed.len == 0) {
        dst[0] = 0;
        return false;
    }
    types.copyZ(dst, trimmed);
    return true;
}

fn sysctlByNameU32(name: [*:0]const u8) ?u32 {
    var val: u32 align(@alignOf(u32)) = 0;
    const n = sysctlByNameBytes(name, std.mem.asBytes(&val)) orelse return null;
    if (n < @sizeOf(u32)) return null;
    return val;
}

fn sysctlByNameU64(name: [*:0]const u8) ?u64 {
    var val: u64 align(@alignOf(u64)) = 0;
    const n = sysctlByNameBytes(name, std.mem.asBytes(&val)) orelse return null;
    if (n == @sizeOf(u32)) {
        return std.mem.readInt(u32, std.mem.asBytes(&val)[0..4], builtin.cpu.arch.endian());
    }
    if (n < @sizeOf(u64)) return null;
    return val;
}

fn kenvGet(name: [*:0]const u8, dst: []u8) bool {
    if (comptime !(builtin.os.tag == .freebsd or builtin.os.tag == .dragonfly)) return false;
    if (dst.len == 0) return false;
    dst[0] = 0;
    const k = struct {
        extern "c" fn kenv(action: c_int, name: [*:0]const u8, value: [*]u8, len: c_int) c_int;
    };
    const rc = k.kenv(0, name, dst.ptr, @intCast(dst.len));
    if (rc < 0) {
        dst[0] = 0;
        return false;
    }
    dst[dst.len - 1] = 0;
    const trimmed = std.mem.trim(u8, types.cstrSlice(dst), " \t\r\n");
    if (trimmed.len == 0) {
        dst[0] = 0;
        return false;
    }
    types.copyZ(dst, trimmed);
    return true;
}

fn readOsReleaseBasic(id: []u8, pretty: []u8) void {
    if (comptime !util.is_bsd) return;
    const fp = c.fopen("/etc/os-release", "r") orelse return;
    defer _ = c.fclose(fp);
    var name: [128]u8 = @splat(0);
    var version_id: [64]u8 = @splat(0);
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
            types.copyZ(&name, val);
        } else if (std.mem.eql(u8, key, "VERSION_ID")) {
            types.copyZ(&version_id, val);
        }
    }
    const ns = types.cstrSlice(&name);
    const vs = types.cstrSlice(&version_id);
    if (ns.len > 0 and vs.len > 0) {
        _ = types.bufPrintZ(pretty, "{s} {s}", .{ ns, vs });
    } else if (ns.len > 0) {
        types.copyZ(pretty, ns);
    }
}

pub fn detectOs(id: []u8, pretty: []u8) void {
    if (comptime !util.is_bsd) return;
    id[0] = 0;
    pretty[0] = 0;
    readOsReleaseBasic(id, pretty);

    if (id[0] == 0 or pretty[0] == 0) {
        var rel_buf: [128]u8 = @splat(0);
        const rel: []const u8 = if (sysctlStr(&.{ 1, 2 }, &rel_buf)) types.cstrSlice(&rel_buf) else "";
        const os_id: []const u8 = switch (builtin.os.tag) {
            .freebsd => "freebsd",
            .netbsd => "netbsd",
            .openbsd => "openbsd",
            .dragonfly => "dragonfly",
            else => "bsd",
        };
        const os_name: []const u8 = switch (builtin.os.tag) {
            .freebsd => "FreeBSD",
            .netbsd => "NetBSD",
            .openbsd => "OpenBSD",
            .dragonfly => "DragonFly BSD",
            else => "BSD",
        };
        if (id[0] == 0) types.copyZ(id, os_id);
        if (pretty[0] == 0) {
            if (rel.len > 0) {
                _ = types.bufPrintZ(pretty, "{s} {s}", .{ os_name, rel });
            } else {
                types.copyZ(pretty, os_name);
            }
        }
    }
    util.strlowerInPlace(id[0..types.cstrSlice(id).len]);
}

pub fn detectKernel(out: []u8) void {
    if (comptime !util.is_bsd) return;
    if (sysctlStr(&.{ 1, 2 }, out)) return;
    types.copyZ(out, "unknown");
}

pub fn uptimeSeconds() i64 {
    if (comptime !util.is_bsd) return 0;
    const kern_boottime: c_int = if (builtin.os.tag == .netbsd) 83 else 21;
    var boot: extern struct {
        tv_sec: i64,
        tv_usec: c_long,
    } = undefined;
    const mib = [_]c_int{ 1, kern_boottime };
    if (sysctlBytes(&mib, std.mem.asBytes(&boot))) |n| {
        if (n >= @sizeOf(i64) and boot.tv_sec > 0) {
            var now_ts: std.c.timespec = undefined;
            if (c.clock_gettime(util.CLOCK_REALTIME, &now_ts) == 0 and now_ts.sec > boot.tv_sec) {
                return @intCast(now_ts.sec - boot.tv_sec);
            }
        }
    }
    var ts: std.c.timespec = undefined;
    if (c.clock_gettime(util.CLOCK_MONOTONIC, &ts) == 0 and ts.sec > 0) {
        return @intCast(ts.sec);
    }
    return 0;
}

pub fn detectInit(out: []u8) void {
    if (comptime !util.is_bsd) return;
    if (util.fileExists("/etc/rc")) {
        types.copyZ(out, "rc");
    } else {
        types.copyZ(out, "init");
    }
}

pub fn cleanHostString(s: []const u8) bool {
    if (s.len == 0) return false;
    const bad = [_][]const u8{
        "To Be Filled By O.E.M.",
        "System Product Name",
        "Default string",
        "Not Specified",
        "None",
    };
    for (bad) |b| {
        if (std.ascii.eqlIgnoreCase(s, b)) return false;
    }
    return true;
}

pub fn detectHost(out: []u8) void {
    if (comptime !util.is_bsd) return;
    var vendor: [128]u8 = @splat(0);
    var product: [128]u8 = @splat(0);

    switch (builtin.os.tag) {
        .openbsd => {
            _ = sysctlStr(&.{ 6, 14 }, &vendor);
            _ = sysctlStr(&.{ 6, 15 }, &product);
        },
        .netbsd => {
            if (!sysctlByNameStr("machdep.dmi.system-vendor", &vendor)) {
                _ = sysctlByNameStr("machdep.dmi.board-vendor", &vendor);
            }
            if (!sysctlByNameStr("machdep.dmi.system-product", &product)) {
                _ = sysctlByNameStr("machdep.dmi.board-product", &product);
            }
        },
        .freebsd, .dragonfly => {
            if (!kenvGet("smbios.system.maker", &vendor)) {
                _ = kenvGet("smbios.planar.maker", &vendor);
            }
            if (!kenvGet("smbios.system.product", &product)) {
                _ = kenvGet("smbios.planar.product", &product);
            }
        },
        else => {},
    }

    const vs = types.cstrSlice(&vendor);
    const ps = types.cstrSlice(&product);
    const v_ok = cleanHostString(vs);
    const p_ok = cleanHostString(ps);

    if (v_ok and p_ok) {
        if (ps.len >= vs.len and std.ascii.eqlIgnoreCase(ps[0..vs.len], vs)) {
            types.copyZ(out, ps);
        } else {
            _ = types.bufPrintZ(out, "{s} {s}", .{ vs, ps });
        }
        return;
    }
    if (p_ok) {
        types.copyZ(out, ps);
        return;
    }
    if (v_ok) {
        types.copyZ(out, vs);
        return;
    }

    var hbuf: [128]u8 = undefined;
    if (c.gethostname(&hbuf, hbuf.len) == 0) {
        hbuf[hbuf.len - 1] = 0;
        types.copyZ(out, types.cstrSlice(&hbuf));
    } else {
        types.copyZ(out, "unknown");
    }
}

pub fn detectCpu(out: []u8) void {
    if (comptime !util.is_bsd) return;
    if (builtin.os.tag == .openbsd) {
        if (sysctlStr(&.{ 6, 2 }, out)) return;
    } else {
        if (sysctlByNameStr("hw.model", out)) return;
        if (sysctlStr(&.{ 6, 2 }, out)) return;
    }
    types.copyZ(out, "unknown");
}

fn formatMemPair(used_bytes: u64, total_bytes: u64, out: []u8) void {
    if (total_bytes == 0) {
        types.copyZ(out, "unknown");
        return;
    }
    const mib: u64 = 1024 * 1024;
    const pct: u32 = @intCast((@min(used_bytes, total_bytes) * 100) / total_bytes);
    _ = types.bufPrintZ(out, "{d}MB / {d}MB (%{{{d}}})", .{
        @min(used_bytes, total_bytes) / mib,
        total_bytes / mib,
        pct,
    });
}

fn formatSwapPair(used_bytes: u64, total_bytes: u64, out: []u8) void {
    if (total_bytes == 0) {
        types.copyZ(out, "0MB / 0MB (%{0})");
        return;
    }
    const mib: u64 = 1024 * 1024;
    const pct: u32 = @intCast((@min(used_bytes, total_bytes) * 100) / total_bytes);
    _ = types.bufPrintZ(out, "{d}MB / {d}MB (%{{{d}}})", .{
        @min(used_bytes, total_bytes) / mib,
        total_bytes / mib,
        pct,
    });
}

pub fn detectMemorySwap(mem_out: []u8, swap_out: []u8) void {
    if (comptime !util.is_bsd) return;
    mem_out[0] = 0;
    swap_out[0] = 0;

    if (builtin.os.tag == .openbsd) {
        const UvmExp = extern struct {
            pagesize: c_int,
            pagemask: c_int,
            pageshift: c_int,
            npages: c_int,
            free: c_int,
            active: c_int,
            inactive: c_int,
            paging: c_int,
            wired: c_int,
            zeropages: c_int,
            reserve_pagedaemon: c_int,
            reserve_kernel: c_int,
            percpucaches: c_int,
            vnodepages: c_int,
            vtextpages: c_int,
            freemin: c_int,
            freetarg: c_int,
            inactarg: c_int,
            wiredmax: c_int,
            anonmin: c_int,
            vtextmin: c_int,
            vnodemin: c_int,
            anonminpct: c_int,
            vtextminpct: c_int,
            vnodeminpct: c_int,
            nswapdev: c_int,
            swpages: c_int,
            swpginuse: c_int,
        };
        var buf: [1024]u8 align(@alignOf(UvmExp)) = undefined;
        const n = sysctlBytes(&.{ 2, 4 }, &buf) orelse {
            types.copyZ(mem_out, "unknown");
            types.copyZ(swap_out, "unknown");
            return;
        };
        if (n < @sizeOf(UvmExp)) {
            types.copyZ(mem_out, "unknown");
            types.copyZ(swap_out, "unknown");
            return;
        }
        const u: *const UvmExp = @ptrCast(&buf);
        const ps: u64 = if (u.pagesize > 0) @intCast(u.pagesize) else 4096;
        const total = @as(u64, @intCast(@max(0, u.npages))) * ps;
        const used_pg: i64 = @as(i64, @max(0, u.active)) + @as(i64, @max(0, u.wired)) + @as(i64, @max(0, u.paging));
        const used = @min(total, @as(u64, @intCast(used_pg)) * ps);
        formatMemPair(used, total, mem_out);

        const sw_tot = @as(u64, @intCast(@max(0, u.swpages))) * ps;
        const sw_use = @as(u64, @intCast(@max(0, u.swpginuse))) * ps;
        formatSwapPair(sw_use, sw_tot, swap_out);
        return;
    }

    if (builtin.os.tag == .netbsd) {
        const UvmExpSysctl = extern struct {
            pagesize: i64,
            pagemask: i64,
            pageshift: i64,
            npages: i64,
            free: i64,
            active: i64,
            inactive: i64,
            paging: i64,
            wired: i64,
            zeropages: i64,
            reserve_pagedaemon: i64,
            reserve_kernel: i64,
            freemin: i64,
            freetarg: i64,
            inactarg: i64,
            wiredmax: i64,
            nswapdev: i64,
            swpages: i64,
            swpginuse: i64,
        };
        var buf: [1024]u8 align(@alignOf(UvmExpSysctl)) = undefined;
        const n = sysctlBytes(&.{ 2, 5 }, &buf) orelse {
            types.copyZ(mem_out, "unknown");
            types.copyZ(swap_out, "unknown");
            return;
        };
        if (n < @sizeOf(UvmExpSysctl)) {
            types.copyZ(mem_out, "unknown");
            types.copyZ(swap_out, "unknown");
            return;
        }
        const u: *const UvmExpSysctl = @ptrCast(&buf);
        const ps: u64 = if (u.pagesize > 0) @intCast(u.pagesize) else 4096;
        const total = @as(u64, @intCast(@max(0, u.npages))) * ps;
        const used = @min(total, @as(u64, @intCast(@max(0, u.active) + @max(0, u.wired))) * ps);
        formatMemPair(used, total, mem_out);

        const sw_tot = @as(u64, @intCast(@max(0, u.swpages))) * ps;
        const sw_use = @as(u64, @intCast(@max(0, u.swpginuse))) * ps;
        formatSwapPair(sw_use, sw_tot, swap_out);
        return;
    }

    // FreeBSD & DragonFly BSD
    const total = sysctlByNameU64("hw.physmem") orelse 0;
    const ps: u64 = sysctlByNameU32("hw.pagesize") orelse 4096;
    const free_pg: u64 = sysctlByNameU32("vm.stats.vm.v_free_count") orelse 0;
    const inact_pg: u64 = sysctlByNameU32("vm.stats.vm.v_inactive_count") orelse 0;
    const cache_pg: u64 = sysctlByNameU32("vm.stats.vm.v_cache_count") orelse 0;
    const laundry_pg: u64 = sysctlByNameU32("vm.stats.vm.v_laundry_count") orelse 0;
    const arc_bytes: u64 = sysctlByNameU64("kstat.zfs.misc.arcstats.size") orelse 0;
    const avail = (free_pg + inact_pg + cache_pg + laundry_pg) * ps + arc_bytes;
    formatMemPair(total -| avail, total, mem_out);

    if (builtin.os.tag == .freebsd) {
        var sw_tot = sysctlByNameU64("vm.swap_total") orelse 0;
        var sw_use: u64 = 0;
        const XswDev = extern struct {
            xsw_version: c_uint,
            xsw_dev: u64,
            xsw_flags: c_int,
            xsw_nblks: c_int,
            xsw_used: c_int,
        };
        var base_mib: [4]c_int = undefined;
        var mib_len: usize = 3;
        if (std.c.sysctlnametomib("vm.swap_info", &base_mib[0], &mib_len) == 0 and mib_len < base_mib.len) {
            var dev_tot: u64 = 0;
            var dev_idx: c_int = 0;
            while (dev_idx < 16) : (dev_idx += 1) {
                base_mib[mib_len] = dev_idx;
                var xsw: XswDev align(@alignOf(XswDev)) = undefined;
                const n = sysctlBytes(base_mib[0 .. mib_len + 1], std.mem.asBytes(&xsw)) orelse break;
                if (n < @sizeOf(XswDev)) break;
                if (xsw.xsw_nblks > 0) dev_tot += @as(u64, @intCast(xsw.xsw_nblks)) * ps;
                if (xsw.xsw_used > 0) sw_use += @as(u64, @intCast(xsw.xsw_used)) * ps;
            }
            if (sw_tot == 0) sw_tot = dev_tot;
        }
        formatSwapPair(sw_use, sw_tot, swap_out);
    } else {
        const sw_tot = (sysctlByNameU64("vm.swap_size") orelse 0) * ps;
        const sw_use = (sysctlByNameU64("vm.swap_anon_use") orelse 0) * ps;
        formatSwapPair(sw_use, sw_tot, swap_out);
    }
}

pub fn isBsdPseudoFs(fs: []const u8) bool {
    const skip = [_][]const u8{
        "devfs",  "fdescfs",  "procfs", "linprocfs", "linsysfs", "tmpfs",
        "kernfs", "ptyfs",    "nullfs", "autofs",    "mfs",      "unionfs",
        "puffs",  "devtmpfs", "proc",
    };
    for (skip) |s| {
        if (std.mem.eql(u8, fs, s)) return true;
    }
    return false;
}

fn recordBsdMount(
    settings: *const types.Settings,
    data: *types.Data,
    seen_fsid: *[types.max_disks][2]i32,
    fsid: [2]i32,
    mnt: []const u8,
    fstype: []const u8,
    total_bytes: u64,
    avail_bytes: u64,
) void {
    if (data.disk_count >= types.max_disks) return;
    if (mnt.len == 0 or total_bytes == 0) return;
    if (isBsdPseudoFs(fstype)) return;
    if (detect_disk.isIgnoredMount(mnt)) return;
    if (!detect_disk.mountSelected(settings, mnt)) return;

    for (0..data.disk_count) |i| {
        if (seen_fsid[i][0] == fsid[0] and seen_fsid[i][1] == fsid[1]) {
            if (mnt.len < types.cstrSlice(&data.disk_mounts[i]).len) {
                types.copyZ(&data.disk_mounts[i], mnt);
            }
            return;
        }
    }

    const used = if (total_bytes > avail_bytes) total_bytes - avail_bytes else 0;
    const pct: u32 = @intFromFloat((@as(f64, @floatFromInt(used)) * 100.0) / @as(f64, @floatFromInt(total_bytes)));
    const gib: u64 = 1024 * 1024 * 1024;
    const idx = data.disk_count;
    data.disk_count += 1;
    seen_fsid[idx] = fsid;
    types.copyZ(&data.disk_mounts[idx], mnt);

    if (settings.disk_show_fs) {
        _ = types.bufPrintZ(&data.disk_values[idx], "{d} / {d} GiB (%{{{d}}}) - {s}", .{
            used / gib, total_bytes / gib, pct, fstype,
        });
    } else {
        _ = types.bufPrintZ(&data.disk_values[idx], "{d} / {d} GiB (%{{{d}}})", .{
            used / gib, total_bytes / gib, pct,
        });
    }
}

pub fn detectDisks(settings: *const types.Settings, data: *types.Data) void {
    if (comptime !util.is_bsd) return;
    data.disk_count = 0;
    data.disk[0] = 0;
    var seen_fsid: [types.max_disks][2]i32 = undefined;

    if (builtin.os.tag == .freebsd) {
        const StatFs = extern struct {
            f_version: u32,
            f_type: u32,
            f_flags: u64,
            f_bsize: u64,
            f_iosize: u64,
            f_blocks: u64,
            f_bfree: u64,
            f_bavail: i64,
            f_files: u64,
            f_ffree: i64,
            f_syncwrites: u64,
            f_asyncwrites: u64,
            f_syncreads: u64,
            f_asyncreads: u64,
            f_nvnodelistsize: u32,
            f_spare0: u32,
            f_spare: [9]u64,
            f_namemax: u32,
            f_owner: u32,
            f_fsid: [2]i32,
            f_charspare: [80]u8,
            f_fstypename: [16]u8,
            f_mntfromname: [1024]u8,
            f_mntonname: [1024]u8,
        };
        const m = struct {
            extern "c" fn getmntinfo(mntbufp: *?[*]const StatFs, flags: c_int) c_int;
        };
        var buf: ?[*]const StatFs = null;
        const count = m.getmntinfo(&buf, 2);
        if (count > 0 and buf != null) {
            for (buf.?[0..@intCast(count)]) |*st| {
                const avail_blk: u64 = if (st.f_bavail > 0) @intCast(st.f_bavail) else 0;
                recordBsdMount(
                    settings,
                    data,
                    &seen_fsid,
                    st.f_fsid,
                    types.cstrSlice(&st.f_mntonname),
                    types.cstrSlice(&st.f_fstypename),
                    st.f_blocks *| st.f_bsize,
                    avail_blk *| st.f_bsize,
                );
            }
        }
    } else if (builtin.os.tag == .openbsd) {
        const StatFs = extern struct {
            f_flags: u32,
            f_bsize: u32,
            f_iosize: u32,
            f_blocks: u64,
            f_bfree: u64,
            f_bavail: i64,
            f_files: u64,
            f_ffree: i64,
            f_favail: i64,
            f_syncwrites: u64,
            f_syncreads: u64,
            f_asyncwrites: u64,
            f_asyncreads: u64,
            f_fsid: [2]i32,
            f_namemax: u32,
            f_owner: u32,
            f_ctime: u64,
            f_fstypename: [16]u8,
            f_mntonname: [90]u8,
            f_mntfromname: [90]u8,
            f_mntfromspec: [90]u8,
            mount_info: [160]u8 align(8),
        };
        const m = struct {
            extern "c" fn getmntinfo(mntbufp: *?[*]const StatFs, flags: c_int) c_int;
        };
        var buf: ?[*]const StatFs = null;
        const count = m.getmntinfo(&buf, 2);
        if (count > 0 and buf != null) {
            for (buf.?[0..@intCast(count)]) |*st| {
                const avail_blk: u64 = if (st.f_bavail > 0) @intCast(st.f_bavail) else 0;
                const bsz: u64 = st.f_bsize;
                recordBsdMount(
                    settings,
                    data,
                    &seen_fsid,
                    st.f_fsid,
                    types.cstrSlice(&st.f_mntonname),
                    types.cstrSlice(&st.f_fstypename),
                    st.f_blocks *| bsz,
                    avail_blk *| bsz,
                );
            }
        }
    } else if (builtin.os.tag == .netbsd) {
        const StatVfs = extern struct {
            f_flag: c_ulong,
            f_bsize: c_ulong,
            f_frsize: c_ulong,
            f_iosize: c_ulong,
            f_blocks: u64,
            f_bfree: u64,
            f_bavail: u64,
            f_bresvd: u64,
            f_files: u64,
            f_ffree: u64,
            f_favail: u64,
            f_fresvd: u64,
            f_syncreads: u64,
            f_syncwrites: u64,
            f_asyncreads: u64,
            f_asyncwrites: u64,
            f_fsidx: [2]i32,
            f_fsid: c_ulong,
            f_namemax: c_ulong,
            f_owner: u32,
            f_spare: [4]u64,
            f_fstypename: [32]u8,
            f_mntonname: [1024]u8,
            f_mntfromname: [1024]u8,
            f_mntfromlabel: [1024]u8,
        };
        const m = struct {
            extern "c" fn __getmntinfo90(mntbufp: *?[*]const StatVfs, flags: c_int) c_int;
        };
        var buf: ?[*]const StatVfs = null;
        const count = m.__getmntinfo90(&buf, 2);
        if (count > 0 and buf != null) {
            for (buf.?[0..@intCast(count)]) |*st| {
                const bsz: u64 = if (st.f_frsize != 0) @intCast(st.f_frsize) else @intCast(st.f_bsize);
                recordBsdMount(
                    settings,
                    data,
                    &seen_fsid,
                    st.f_fsidx,
                    types.cstrSlice(&st.f_mntonname),
                    types.cstrSlice(&st.f_fstypename),
                    st.f_blocks *| bsz,
                    st.f_bavail *| bsz,
                );
            }
        }
    } else if (builtin.os.tag == .dragonfly) {
        const StatVfs = extern struct {
            f_bsize: c_ulong,
            f_frsize: c_ulong,
            f_blocks: u64,
            f_bfree: u64,
            f_bavail: u64,
            f_files: u64,
            f_ffree: u64,
            f_favail: u64,
            f_fsid: c_ulong,
            f_flag: c_ulong,
            f_namemax: c_ulong,
            f_owner: u32,
            f_type: u32,
            f_syncreads: u64,
            f_syncwrites: u64,
            f_asyncreads: u64,
            f_asyncwrites: u64,
            f_spare: [16]u64,
        };
        const m = struct {
            extern "c" fn statvfs(path: [*:0]const u8, buf: *StatVfs) c_int;
        };
        const probe_mounts = [_][:0]const u8{ "/", "/home", "/var" };
        for (probe_mounts) |mp| {
            var st: StatVfs = undefined;
            if (m.statvfs(mp.ptr, &st) != 0) continue;
            const bsz: u64 = if (st.f_frsize != 0) @intCast(st.f_frsize) else @intCast(st.f_bsize);
            const id_lo: i32 = @truncate(@as(i64, @bitCast(st.f_fsid)));
            const id_hi: i32 = @truncate(@as(i64, @bitCast(st.f_fsid >> 32)));
            recordBsdMount(
                settings,
                data,
                &seen_fsid,
                .{ id_lo, id_hi },
                mp,
                "hammer2",
                st.f_blocks *| bsz,
                st.f_bavail *| bsz,
            );
        }
    }

    if (data.disk_count == 0) {
        types.copyZ(&data.disk_mounts[0], "/");
        types.copyZ(&data.disk_values[0], "unknown");
        data.disk_count = 1;
    }
    types.copyZ(&data.disk, types.cstrSlice(&data.disk_values[0]));
}

fn vendorNameForId(vid: u16) []const u8 {
    return switch (vid) {
        0x10de => "NVIDIA",
        0x1002, 0x1022 => "AMD",
        0x8086 => "Intel",
        0x1234 => "QEMU",
        0x1af4 => "Red Hat Virtio",
        0x15ad => "VMware",
        else => "Unknown",
    };
}

fn detectGpuFreeBsdPci(data: *types.Data) bool {
    if (builtin.os.tag != .freebsd) return false;
    const PciSel = extern struct {
        pc_domain: u32,
        pc_bus: u8,
        pc_dev: u8,
        pc_func: u8,
    };
    const PciConf = extern struct {
        pc_sel: PciSel,
        pc_hdr: u8,
        pc_subvendor: u16,
        pc_subdevice: u16,
        pc_vendor: u16,
        pc_device: u16,
        pc_class: u8,
        pc_subclass: u8,
        pc_progif: u8,
        pc_revid: u8,
        pd_name: [17]u8,
        pd_unit: c_ulong,
        pd_numa_domain: c_int,
        pc_reported_len: usize,
        pc_spare: [64]u8,
    };
    const PciConfIo = extern struct {
        pat_buf_len: u32,
        num_patterns: u32,
        patterns: ?*anyopaque,
        match_buf_len: u32,
        num_matches: u32,
        matches: ?[*]PciConf,
        offset: u32,
        generation: u32,
        status: c_int,
    };

    const fd = c.open("/dev/pci", util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) return false;
    defer _ = c.close(fd);

    const pciocgetconf: c_ulong = 0xC0000000 | ((@as(c_ulong, @sizeOf(PciConfIo)) & 0x1FFF) << 16) | (@as(c_ulong, 'p') << 8) | 10;
    var matches: [64]PciConf = undefined;
    var pc = std.mem.zeroes(PciConfIo);
    pc.match_buf_len = @sizeOf(@TypeOf(matches));
    pc.matches = &matches;

    while (data.gpu_count < types.max_gpus) {
        if (c.ioctl(fd, pciocgetconf, &pc) != 0) break;
        const n: usize = @min(pc.num_matches, matches.len);
        for (matches[0..n]) |*dev| {
            if (dev.pc_class != 0x03) continue;
            if (data.gpu_count >= types.max_gpus) break;

            var vid: [16]u8 = undefined;
            var did: [16]u8 = undefined;
            var svid: [16]u8 = undefined;
            var sdid: [16]u8 = undefined;
            const vids = types.bufPrintZ(&vid, "0x{x:0>4}", .{dev.pc_vendor});
            const dids = types.bufPrintZ(&did, "0x{x:0>4}", .{dev.pc_device});
            const svids = types.bufPrintZ(&svid, "0x{x:0>4}", .{dev.pc_subvendor});
            const sdids = types.bufPrintZ(&sdid, "0x{x:0>4}", .{dev.pc_subdevice});
            const vname = vendorNameForId(dev.pc_vendor);

            var id_buf: [32]u8 = undefined;
            _ = types.bufPrintZ(&id_buf, "{s}{d}", .{ types.cstrSlice(&dev.pd_name), dev.pd_unit });
            types.copyZ(&data.gpu_ids[data.gpu_count], types.cstrSlice(&id_buf));

            var val: [256]u8 = @splat(0);
            if (detect_gpu.lookupPciDeviceName(vids, dids, svids, sdids, &val)) {
                detect_gpu.formatPciGpuName(vname, types.cstrSlice(&val), &data.gpu_values[data.gpu_count]);
            } else {
                _ = types.bufPrintZ(&data.gpu_values[data.gpu_count], "{s} Graphics ({s})", .{ vname, dids });
            }
            data.gpu_count += 1;
        }
        if (pc.status != 2) break; // PCI_GETCONF_MORE_DEVS = 2
    }
    return data.gpu_count > 0;
}

pub fn parseDmesgGpuLine(line: []const u8, out: []u8) bool {
    const trimmed = std.mem.trim(u8, line, " \t\r\n");
    if (trimmed.len == 0) return false;

    // FreeBSD / DragonFly: vgapci0: <VGA-compatible display> ...
    if (std.mem.startsWith(u8, trimmed, "vgapci")) {
        if (std.mem.indexOfScalar(u8, trimmed, '<')) |lt| {
            if (std.mem.indexOfScalarPos(u8, trimmed, lt + 1, '>')) |gt| {
                const desc = std.mem.trim(u8, trimmed[lt + 1 .. gt], " \t");
                if (desc.len > 0) {
                    types.copyZ(out, desc);
                    return true;
                }
            }
        }
        return false;
    }

    // OpenBSD & NetBSD DRM/VGA attachment lines
    const prefixes = [_][]const u8{
        "vga", "inteldrm", "radeondrm", "amdgpu", "i915drmkms", "nouveau", "radeon", "genfb",
    };
    var matched = false;
    for (prefixes) |p| {
        if (std.mem.startsWith(u8, trimmed, p) and trimmed.len > p.len and trimmed[p.len] >= '0' and trimmed[p.len] <= '9') {
            matched = true;
            break;
        }
    }
    if (!matched) return false;
    if (std.mem.indexOf(u8, trimmed, " at pci") == null and std.mem.indexOf(u8, trimmed, " at mainbus") == null)
        return false;

    // OpenBSD: vga0 at pci0 dev 2 function 0 "QEMU Standard VGA"
    if (std.mem.indexOfScalar(u8, trimmed, '"')) |q1| {
        if (std.mem.indexOfScalarPos(u8, trimmed, q1 + 1, '"')) |q2| {
            const desc = std.mem.trim(u8, trimmed[q1 + 1 .. q2], " \t");
            if (desc.len > 0) {
                types.copyZ(out, desc);
                return true;
            }
        }
    }

    // NetBSD: i915drmkms0 at pci0 dev 2 function 0: Intel HD Graphics (rev. 0x09)
    if (std.mem.indexOfScalar(u8, trimmed, ':')) |colon| {
        var desc = std.mem.trim(u8, trimmed[colon + 1 ..], " \t");
        if (std.mem.indexOf(u8, desc, " (")) |par| {
            desc = std.mem.trim(u8, desc[0..par], " \t");
        }
        if (desc.len > 0) {
            types.copyZ(out, desc);
            return true;
        }
    }
    return false;
}

pub fn detectGpu(data: *types.Data) void {
    if (comptime !util.is_bsd) return;
    data.gpu[0] = 0;
    data.gpu_count = 0;

    if (builtin.os.tag == .freebsd and detectGpuFreeBsdPci(data)) {
        types.copyZ(&data.gpu, types.cstrSlice(&data.gpu_values[0]));
        return;
    }

    if (c.fopen("/var/run/dmesg.boot", "r")) |fp| {
        defer _ = c.fclose(fp);
        var line_buf: [512]u8 = undefined;
        while (data.gpu_count < types.max_gpus and c.fgets(&line_buf, line_buf.len, fp) != null) {
            var val: [256]u8 = @splat(0);
            if (!parseDmesgGpuLine(types.cstrSlice(&line_buf), &val)) continue;
            const s = types.cstrSlice(&val);
            var dup = false;
            for (0..data.gpu_count) |j| {
                if (std.mem.eql(u8, types.cstrSlice(&data.gpu_values[j]), s)) {
                    dup = true;
                    break;
                }
            }
            if (dup) continue;
            _ = types.bufPrintZ(&data.gpu_ids[data.gpu_count], "gpu{d}", .{data.gpu_count});
            types.copyZ(&data.gpu_values[data.gpu_count], s);
            data.gpu_count += 1;
        }
    }

    if (data.gpu_count > 0) {
        types.copyZ(&data.gpu, types.cstrSlice(&data.gpu_values[0]));
    } else {
        types.copyZ(&data.gpu, "unknown");
    }
}

test "parseDmesgGpuLine parses FreeBSD, OpenBSD, NetBSD, and DragonFly lines" {
    var out: [256]u8 = undefined;
    try std.testing.expect(parseDmesgGpuLine("vgapci0: <VGA-compatible display> port 0x3000 mem 0xfd000000", &out));
    try std.testing.expectEqualStrings("VGA-compatible display", types.cstrSlice(&out));

    try std.testing.expect(parseDmesgGpuLine("vga0 at pci0 dev 2 function 0 \"QEMU Standard VGA\"", &out));
    try std.testing.expectEqualStrings("QEMU Standard VGA", types.cstrSlice(&out));

    try std.testing.expect(parseDmesgGpuLine("i915drmkms0 at pci0 dev 2 function 0: Intel HD Graphics 520 (rev. 0x07)", &out));
    try std.testing.expectEqualStrings("Intel HD Graphics 520", types.cstrSlice(&out));

    try std.testing.expect(!parseDmesgGpuLine("cpu0: AMD Ryzen 5 5600G", &out));
    try std.testing.expect(isBsdPseudoFs("devfs"));
    try std.testing.expect(!isBsdPseudoFs("ufs"));
    try std.testing.expect(!cleanHostString("To Be Filled By O.E.M."));
}
