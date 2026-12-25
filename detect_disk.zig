const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_bsd = @import("detect_bsd.zig");
const detect_macos = @import("detect_macos.zig");

const c = if (builtin.os.tag == .windows) struct {
    const DRIVE_FIXED: u32 = 3;
    extern "kernel32" fn GetLogicalDrives() callconv(.winapi) u32;
    extern "kernel32" fn GetDriveTypeA(lpRootPathName: [*:0]const u8) callconv(.winapi) u32;
    extern "kernel32" fn GetDiskFreeSpaceExA(
        lpDirectoryName: [*:0]const u8,
        lpFreeBytesAvailableToCaller: *u64,
        lpTotalNumberOfBytes: *u64,
        lpTotalNumberOfFreeBytes: *u64,
    ) callconv(.winapi) c_int;
    extern "kernel32" fn GetVolumeInformationA(
        lpRootPathName: [*:0]const u8,
        lpVolumeNameBuffer: ?[*]u8,
        nVolumeNameSize: u32,
        lpVolumeSerialNumber: ?*u32,
        lpMaximumComponentLength: ?*u32,
        lpFileSystemFlags: ?*u32,
        lpFileSystemNameBuffer: ?[*]u8,
        nFileSystemNameSize: u32,
    ) callconv(.winapi) c_int;
} else struct {
    // Linux statfs/statvfs via libc statvfs
    pub const StatVfs = extern struct {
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
        __f_spare: [6]c_int,
    };
    extern "c" fn statvfs(path: [*:0]const u8, buf: *StatVfs) c_int;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn fgetc(stream: *std.c.FILE) c_int;
};

pub fn mountSelected(settings: *const types.Settings, mountpoint: []const u8) bool {
    if (settings.disk_mount_filter_count == 0) {
        if (settings.disk_all) return true;
        return std.mem.eql(u8, mountpoint, if (builtin.os.tag == .windows) "C:\\" else "/");
    }
    for (0..settings.disk_mount_filter_count) |i| {
        if (std.mem.eql(u8, types.cstrSlice(&settings.disk_mount_filter[i]), mountpoint))
            return true;
    }
    return false;
}

fn decodeMountToken(src: []const u8, dst: []u8) []const u8 {
    if (dst.len == 0) return "";
    var i: usize = 0;
    var o: usize = 0;
    while (i < src.len and o + 1 < dst.len) {
        if (src[i] == '\\' and i + 3 < src.len and
            src[i + 1] >= '0' and src[i + 1] <= '7' and
            src[i + 2] >= '0' and src[i + 2] <= '7' and
            src[i + 3] >= '0' and src[i + 3] <= '7')
        {
            const v: u8 = @intCast((@as(u16, src[i + 1] - '0') * 64) +
                (@as(u16, src[i + 2] - '0') * 8) +
                @as(u16, src[i + 3] - '0'));
            dst[o] = v;
            o += 1;
            i += 4;
            continue;
        }
        dst[o] = src[i];
        o += 1;
        i += 1;
    }
    dst[o] = 0;
    return dst[0..o];
}

fn isPseudoFs(fs: []const u8) bool {
    const skip = [_][]const u8{
        "proc",       "sysfs",    "devtmpfs", "devpts",     "tmpfs",
        "cgroup",     "cgroup2",  "pstore",   "securityfs", "tracefs",
        "debugfs",    "configfs", "fusectl",  "mqueue",     "hugetlbfs",
        "rpc_pipefs", "autofs",   "overlay",  "squashfs",
    };
    for (skip) |s| {
        if (std.mem.eql(u8, fs, s)) return true;
    }
    return false;
}

pub fn formatDiskUsage(out: []u8, used_bytes: u64, total_bytes: u64, percent: u32, show_fs: bool, fs: []const u8) void {
    if (out.len == 0) return;
    const mib: u64 = 1024 * 1024;
    const gib: u64 = 1024 * mib;
    const use_gib = total_bytes >= gib;
    const div = if (use_gib) gib else mib;
    const unit = if (use_gib) "GiB" else "MiB";
    if (show_fs) {
        _ = types.bufPrintZ(out, "{d} / {d} {s} (%{{{d}}}) - {s}", .{
            used_bytes / div, total_bytes / div, unit, percent, fs,
        });
    } else {
        _ = types.bufPrintZ(out, "{d} / {d} {s} (%{{{d}}})", .{
            used_bytes / div, total_bytes / div, unit, percent,
        });
    }
}

pub fn isIgnoredMount(mountpoint: []const u8) bool {
    const ignored = [_][]const u8{ "/boot", "/boot/efi", "/efi", "/snap" };
    const android_ignored = [_][]const u8{
        "/apex",        "/bootstrap-apex", "/metadata",    "/system",
        "/system_ext",  "/vendor",         "/product",     "/odm",
        "/vendor_dlkm", "/odm_dlkm",       "/system_dlkm", "/mnt/vendor",
        "/mnt/product",
    };

    const list: []const []const u8 = if (util.isAndroid()) &android_ignored else &ignored;
    for (list) |item| {
        if (std.mem.eql(u8, mountpoint, item)) return true;
        if (mountpoint.len > item.len and std.mem.startsWith(u8, mountpoint, item) and mountpoint[item.len] == '/')
            return true;
    }
    if (std.mem.endsWith(u8, mountpoint, "/boot/efi")) return true;
    return false;
}

pub fn detectDisks(settings: *const types.Settings, data: *types.Data) void {
    data.disk_count = 0;
    data.disk[0] = 0;

    if (builtin.os.tag == .windows) {
        const drives = c.GetLogicalDrives();
        var root = [3:0]u8{ 'A', ':', '\\' };
        var letter: u8 = 'A';
        while (letter <= 'Z' and data.disk_count < types.max_disks) : (letter += 1) {
            root[0] = letter;
            if ((drives & (@as(u32, 1) << @intCast(letter - 'A'))) == 0) continue;
            if (c.GetDriveTypeA(&root) != c.DRIVE_FIXED) continue;
            const root_slice: []const u8 = &root;
            if (!mountSelected(settings, root_slice)) continue;

            var free_bytes: u64 = 0;
            var total_bytes: u64 = 0;
            var avail_bytes: u64 = 0;
            if (c.GetDiskFreeSpaceExA(&root, &free_bytes, &total_bytes, &avail_bytes) == 0) continue;

            var fs_name: [32]u8 = undefined;
            types.copyZ(&fs_name, "unknown");
            _ = c.GetVolumeInformationA(&root, null, 0, null, null, null, &fs_name, fs_name.len);

            if (total_bytes == 0) continue;
            const used = if (total_bytes > avail_bytes) total_bytes - avail_bytes else 0;
            const percent: u32 = @intCast((used * 100) / total_bytes);
            const idx = data.disk_count;
            data.disk_count += 1;
            types.copyZ(&data.disk_mounts[idx], root_slice);
            formatDiskUsage(&data.disk_values[idx], used, total_bytes, percent, settings.disk_show_fs, types.cstrSlice(&fs_name));
        }
        if (data.disk_count == 0) {
            types.copyZ(&data.disk_mounts[0], "C:\\");
            types.copyZ(&data.disk_values[0], "unknown");
            data.disk_count = 1;
        }
        types.copyZ(&data.disk, types.cstrSlice(&data.disk_values[0]));
        return;
    }

    if (comptime util.is_macos) {
        detect_macos.detectDisks(settings, data);
        return;
    }

    if (comptime util.is_bsd) {
        detect_bsd.detectDisks(settings, data);
        return;
    }

    const fp = c.fopen("/proc/self/mounts", "r") orelse {
        types.copyZ(&data.disk, "unknown");
        return;
    };
    defer _ = c.fclose(fp);

    var line_buf: [2048]u8 = undefined;
    var seen_dev: [types.max_disks][256]u8 = undefined;
    var seen_fs: [types.max_disks][64]u8 = undefined;

    while (data.disk_count < types.max_disks and c.fgets(&line_buf, line_buf.len, fp) != null) {
        const line = types.cstrSlice(&line_buf);
        if (std.mem.indexOfScalar(u8, line, '\n') == null) {
            while (true) {
                const ch = c.fgetc(fp);
                if (ch == '\n' or ch < 0) break;
            }
        }
        if (line.len == 0 or line[0] == ' ' or line[0] == '\t') continue;

        var it = std.mem.tokenizeAny(u8, line, " \t\r\n");
        const dev_enc = it.next() orelse continue;
        const mnt_enc = it.next() orelse continue;
        const fstype = it.next() orelse continue;

        var dev_buf: [256]u8 = undefined;
        var mnt_buf: [512]u8 = undefined;
        const dev = decodeMountToken(dev_enc, &dev_buf);
        const mnt = decodeMountToken(mnt_enc, &mnt_buf);

        if (mnt.len == 0 or mnt[0] != '/') continue;
        if (isPseudoFs(fstype)) continue;
        const is_zfs = std.mem.eql(u8, fstype, "zfs");
        if ((dev.len == 0 or dev[0] != '/') and !is_zfs) continue;
        if (is_zfs and std.mem.indexOfScalar(u8, dev, '@') != null) continue;
        if (isIgnoredMount(mnt)) continue;
        if (!mountSelected(settings, mnt)) continue;

        var merged = false;
        for (0..data.disk_count) |i| {
            if (std.mem.eql(u8, types.cstrSlice(&seen_dev[i]), dev) and
                std.mem.eql(u8, types.cstrSlice(&seen_fs[i]), fstype))
            {
                if (mnt.len >= types.cstrSlice(&data.disk_mounts[i]).len) merged = true;
                break;
            }
        }
        if (merged) continue;

        var st: c.StatVfs = undefined;
        if (c.statvfs(mnt_buf[0..mnt.len :0], &st) != 0) continue;

        const block_size: u64 = if (st.f_frsize != 0) @intCast(st.f_frsize) else @intCast(st.f_bsize);
        const total: u64 = st.f_blocks *| block_size;
        const avail: u64 = st.f_bavail *| block_size;
        if (total == 0) continue;
        const used: u64 = if (total > avail) total - avail else 0;
        const percent: u32 = @intFromFloat((@as(f64, @floatFromInt(used)) * 100.0) / @as(f64, @floatFromInt(total)));

        for (0..data.disk_count) |i| {
            if (std.mem.eql(u8, types.cstrSlice(&seen_dev[i]), dev) and
                std.mem.eql(u8, types.cstrSlice(&seen_fs[i]), fstype))
            {
                if (mnt.len < types.cstrSlice(&data.disk_mounts[i]).len) {
                    types.copyZ(&data.disk_mounts[i], mnt);
                }
                merged = true;
                break;
            }
        }
        if (merged) continue;

        const idx = data.disk_count;
        data.disk_count += 1;
        types.copyZ(&seen_dev[idx], dev);
        types.copyZ(&seen_fs[idx], fstype);
        types.copyZ(&data.disk_mounts[idx], mnt);

        formatDiskUsage(&data.disk_values[idx], used, total, percent, settings.disk_show_fs, fstype);
    }

    if (data.disk_count == 0) {
        types.copyZ(&data.disk_mounts[0], "/");
        types.copyZ(&data.disk_values[0], "unknown");
        data.disk_count = 1;
    }
    types.copyZ(&data.disk, types.cstrSlice(&data.disk_values[0]));
}

test "formatDiskUsage switches to MiB for sub-GiB volumes" {
    var out: [128]u8 = undefined;
    formatDiskUsage(&out, 18 * 1024 * 1024, 200 * 1024 * 1024, 9, true, "msdos");
    try std.testing.expectEqualStrings("18 / 200 MiB (%{9}) - msdos", types.cstrSlice(&out));
    formatDiskUsage(&out, 80 * 1024 * 1024 * 1024, 894 * 1024 * 1024 * 1024, 8, false, "apfs");
    try std.testing.expectEqualStrings("80 / 894 GiB (%{8})", types.cstrSlice(&out));
}

test "decodeMountToken decodes octal escapes" {
    var out: [64]u8 = undefined;
    try std.testing.expectEqualStrings("/mnt/my disk", decodeMountToken("/mnt/my\\040disk", &out));
    try std.testing.expectEqualStrings("/home", decodeMountToken("/home", &out));
}
