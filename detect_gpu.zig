const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_bsd = @import("detect_bsd.zig");

const c = if (builtin.os.tag == .windows) struct {
    const DISPLAY_DEVICE_MIRRORING_DRIVER: u32 = 0x00000008;
    pub const DISPLAY_DEVICEA = extern struct {
        cb: u32,
        DeviceName: [32]u8,
        DeviceString: [128]u8,
        StateFlags: u32,
        DeviceID: [128]u8,
        DeviceKey: [128]u8,
    };
    extern "user32" fn EnumDisplayDevicesA(
        lpDevice: ?[*:0]const u8,
        iDevNum: u32,
        lpDisplayDevice: *DISPLAY_DEVICEA,
        dwFlags: u32,
    ) callconv(.winapi) c_int;
} else struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn opendir(name: [*:0]const u8) ?*std.c.DIR;
    extern "c" fn closedir(dirp: *std.c.DIR) c_int;
    extern "c" fn readdir(dirp: *std.c.DIR) ?*std.c.dirent;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
};

fn findPciIdsPath() ?[:0]const u8 {
    const paths = [_][:0]const u8{
        "/usr/share/hwdata/pci.ids",
        "/usr/share/misc/pci.ids",
        "/usr/share/pci.ids",
        "/usr/local/share/pciids/pci.ids",
    };
    for (paths) |p| {
        if (util.fileExists(p)) return p;
    }
    return null;
}

pub fn formatPciGpuName(vendor: []const u8, device_name: []const u8, out: []u8) void {
    if (out.len == 0) return;
    out[0] = 0;
    if (device_name.len == 0) {
        _ = types.bufPrintZ(out, "{s} Graphics", .{if (vendor.len > 0) vendor else "Unknown"});
        return;
    }
    const v = if (vendor.len > 0) vendor else "Unknown";
    if (std.mem.indexOfScalar(u8, device_name, '[')) |bopen| {
        if (std.mem.indexOfScalarPos(u8, device_name, bopen + 1, ']')) |bclose| {
            if (bclose > bopen + 1) {
                const codename = std.mem.trim(u8, device_name[0..bopen], " \t\r\n");
                const pretty = std.mem.trim(u8, device_name[bopen + 1 .. bclose], " \t\r\n");
                if (pretty.len > 0 and codename.len > 0) {
                    if (std.mem.eql(u8, v, "AMD") and std.mem.indexOf(u8, pretty, "Radeon Vega") != null) {
                        _ = types.bufPrintZ(out, "AMD Radeon Vega {s}", .{codename});
                        return;
                    }
                    _ = types.bufPrintZ(out, "{s} {s} ({s})", .{ v, pretty, codename });
                    return;
                }
                if (pretty.len > 0) {
                    _ = types.bufPrintZ(out, "{s} {s}", .{ v, pretty });
                    return;
                }
            }
        }
    }
    _ = types.bufPrintZ(out, "{s} {s}", .{ v, device_name });
}

fn stripHexPrefixLower(src: []const u8, buf: []u8) []const u8 {
    var s = src;
    if (s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X')) s = s[2..];
    const n = @min(s.len, buf.len);
    for (0..n) |i| {
        var ch = s[i];
        if (ch >= 'A' and ch <= 'Z') ch += 32;
        buf[i] = ch;
    }
    return buf[0..n];
}

pub fn lookupPciDeviceName(
    vendor_id: []const u8,
    device_id: []const u8,
    subsystem_vendor_id: []const u8,
    subsystem_device_id: []const u8,
    out: []u8,
) bool {
    if (out.len == 0) return false;
    out[0] = 0;
    const pci_ids_path = findPciIdsPath() orelse return false;

    var v_buf: [16]u8 = undefined;
    var d_buf: [16]u8 = undefined;
    var sv_buf: [16]u8 = undefined;
    var sd_buf: [16]u8 = undefined;
    const vendor_hex = stripHexPrefixLower(vendor_id, &v_buf);
    const device_hex = stripHexPrefixLower(device_id, &d_buf);
    const subvendor_hex = stripHexPrefixLower(subsystem_vendor_id, &sv_buf);
    const subdevice_hex = stripHexPrefixLower(subsystem_device_id, &sd_buf);

    if (vendor_hex.len < 4 or device_hex.len < 4) return false;

    const fp = c.fopen(pci_ids_path.ptr, "r") orelse return false;
    defer _ = c.fclose(fp);

    var line_buf: [512]u8 = undefined;
    var in_vendor = false;
    var in_device = false;

    while (c.fgets(&line_buf, line_buf.len, fp) != null) {
        const line = types.cstrSlice(&line_buf);
        if (line.len == 0 or line[0] == '#') continue;

        if (line[0] != '\t') {
            if (in_vendor and out[0] != 0) break;
            in_vendor = false;
            in_device = false;
            if (line.len >= 5 and std.mem.eql(u8, line[0..4], vendor_hex[0..4]) and util.isAsciiSpace(line[4])) {
                in_vendor = true;
            }
            continue;
        }
        if (!in_vendor) continue;

        if (line.len >= 2 and line[1] != '\t') {
            in_device = false;
            if (line.len >= 6 and std.mem.eql(u8, line[1..5], device_hex[0..4]) and util.isAsciiSpace(line[5])) {
                in_device = true;
                types.copyZ(out, std.mem.trim(u8, line[6..], " \t\r\n"));
            }
            continue;
        }

        if (!in_device or subvendor_hex.len < 4 or subdevice_hex.len < 4) continue;
        if (line.len >= 12 and
            std.mem.eql(u8, line[2..6], subvendor_hex[0..4]) and util.isAsciiSpace(line[6]) and
            std.mem.eql(u8, line[7..11], subdevice_hex[0..4]) and util.isAsciiSpace(line[11]))
        {
            types.copyZ(out, std.mem.trim(u8, line[12..], " \t\r\n"));
            return true;
        }
    }

    return out[0] != 0;
}

pub fn detectGpu(data: *types.Data) void {
    data.gpu[0] = 0;
    data.gpu_count = 0;

    if (builtin.os.tag == .windows) {
        var i: u32 = 0;
        while (data.gpu_count < types.max_gpus) : (i += 1) {
            var dd = std.mem.zeroes(c.DISPLAY_DEVICEA);
            dd.cb = @sizeOf(c.DISPLAY_DEVICEA);
            if (c.EnumDisplayDevicesA(null, i, &dd, 0) == 0) break;
            if ((dd.StateFlags & c.DISPLAY_DEVICE_MIRRORING_DRIVER) != 0) continue;
            const dev_str = types.cstrSlice(&dd.DeviceString);
            if (dev_str.len == 0) continue;

            var seen = false;
            for (0..data.gpu_count) |j| {
                if (std.mem.eql(u8, types.cstrSlice(&data.gpu_values[j]), dev_str)) {
                    seen = true;
                    break;
                }
            }
            if (seen) continue;
            types.copyZ(&data.gpu_ids[data.gpu_count], types.cstrSlice(&dd.DeviceName));
            types.copyZ(&data.gpu_values[data.gpu_count], dev_str);
            data.gpu_count += 1;
        }
        if (data.gpu_count > 0) {
            types.copyZ(&data.gpu, types.cstrSlice(&data.gpu_values[0]));
        } else {
            types.copyZ(&data.gpu, "unknown");
        }
        return;
    }

    if (comptime util.is_bsd) {
        detect_bsd.detectGpu(data);
        return;
    }

    if (util.isAndroid()) {
        var gpu_model: [256]u8 = @splat(0);
        util.readFirstLine("/sys/class/kgsl/kgsl-3d0/gpu_model", &gpu_model);
        if (gpu_model[0] == 0) util.readFirstLine("/sys/kernel/debug/msm_gpu/gpu_model", &gpu_model);
        if (gpu_model[0] == 0) util.readFirstLine("/sys/kernel/gpu/gpu_model", &gpu_model);
        if (gpu_model[0] != 0) {
            var s = types.cstrSlice(&gpu_model);
            var clean: [256]u8 = undefined;
            if (std.mem.indexOf(u8, s, "(TM)")) |idx| {
                const left = s[0..idx];
                const right = s[idx + 4 ..];
                const joined = types.bufPrintZ(&clean, "{s}{s}", .{ left, right });
                s = std.mem.trim(u8, joined, " \t\r\n");
            }
            var final_buf: [256]u8 = undefined;
            if (s.len >= 2 and (s[0] == 'N' or s[0] == 'A') and (s[1] == ' ' or (s[1] >= '0' and s[1] <= '9'))) {
                const num = std.mem.trimStart(u8, s[1..], " ");
                _ = types.bufPrintZ(&final_buf, "Adreno {s}", .{num});
            } else {
                types.copyZ(&final_buf, s);
                if (final_buf[0] >= 'a' and final_buf[0] <= 'z') final_buf[0] -= 32;
            }
            types.copyZ(&data.gpu_ids[0], "kgsl-3d0");
            types.copyZ(&data.gpu_values[0], types.cstrSlice(&final_buf));
            data.gpu_count = 1;
            types.copyZ(&data.gpu, types.cstrSlice(&final_buf));
            return;
        }
        var egl: [64]u8 = @splat(0);
        if (!util.androidProp("ro.hardware.egl", &egl)) {
            _ = util.androidProp("ro.board.gpu", &egl);
        }
        if (egl[0] != 0) {
            if (std.mem.eql(u8, types.cstrSlice(&egl), "powervr")) {
                types.copyZ(&egl, "PowerVR");
            } else if (egl[0] >= 'a' and egl[0] <= 'z') {
                egl[0] -= 32;
            }
            types.copyZ(&data.gpu_ids[0], "egl");
            types.copyZ(&data.gpu_values[0], types.cstrSlice(&egl));
            data.gpu_count = 1;
            types.copyZ(&data.gpu, types.cstrSlice(&egl));
            return;
        }
    }

    var gpu_count: usize = 0;
    if (c.opendir("/sys/class/drm")) |dir| {
        defer _ = c.closedir(dir);
        while (c.readdir(dir)) |ent| {
            const name = types.cstrSlice(&ent.name);
            if (!std.mem.startsWith(u8, name, "card") or std.mem.indexOfScalar(u8, name, '-') != null)
                continue;
            if (gpu_count >= types.max_gpus) break;

            var vendor_id: [64]u8 = @splat(0);
            var model: [256]u8 = @splat(0);
            var subvendor_id: [64]u8 = @splat(0);
            var subdevice_id: [64]u8 = @splat(0);
            var slot_name: [64]u8 = @splat(0);

            var path_buf: [256]u8 = undefined;
            const uevent_path = types.bufPrintZ(&path_buf, "/sys/class/drm/{s}/device/uevent", .{name[0..@min(name.len, 120)]});
            const ufd = c.open(path_buf[0..uevent_path.len :0], util.O_RDONLY | util.O_CLOEXEC);
            if (ufd >= 0) {
                var ubuf: [1024]u8 = undefined;
                const un = c.read(ufd, &ubuf, ubuf.len - 1);
                _ = c.close(ufd);
                if (un > 0) {
                    var lines_it = std.mem.splitScalar(u8, ubuf[0..@intCast(un)], '\n');
                    while (lines_it.next()) |line| {
                        if (std.mem.startsWith(u8, line, "PCI_ID=")) {
                            const val = line[7..];
                            if (std.mem.indexOfScalar(u8, val, ':')) |colon| {
                                _ = types.bufPrintZ(&vendor_id, "0x{s}", .{val[0..colon]});
                                _ = types.bufPrintZ(&model, "0x{s}", .{val[colon + 1 ..]});
                                util.strlowerInPlace(vendor_id[0..types.cstrSlice(&vendor_id).len]);
                                util.strlowerInPlace(model[0..types.cstrSlice(&model).len]);
                            }
                        } else if (std.mem.startsWith(u8, line, "PCI_SUBSYS_ID=")) {
                            const val = line[14..];
                            if (std.mem.indexOfScalar(u8, val, ':')) |colon| {
                                _ = types.bufPrintZ(&subvendor_id, "0x{s}", .{val[0..colon]});
                                _ = types.bufPrintZ(&subdevice_id, "0x{s}", .{val[colon + 1 ..]});
                                util.strlowerInPlace(subvendor_id[0..types.cstrSlice(&subvendor_id).len]);
                                util.strlowerInPlace(subdevice_id[0..types.cstrSlice(&subdevice_id).len]);
                            }
                        } else if (std.mem.startsWith(u8, line, "PCI_SLOT_NAME=")) {
                            types.copyZ(&slot_name, std.mem.trim(u8, line[14..], " \t\r\n"));
                        }
                    }
                }
            }

            if (vendor_id[0] == 0) {
                const vp = types.bufPrintZ(&path_buf, "/sys/class/drm/{s}/device/vendor", .{name[0..@min(name.len, 120)]});
                util.readFirstLine(path_buf[0..vp.len :0], &vendor_id);
                if (vendor_id[0] == 0) continue;
            }

            const vid = types.cstrSlice(&vendor_id);
            const vendor: []const u8 = if (std.mem.eql(u8, vid, "0x10de"))
                "NVIDIA"
            else if (std.mem.eql(u8, vid, "0x1002") or std.mem.eql(u8, vid, "0x1022"))
                "AMD"
            else if (std.mem.eql(u8, vid, "0x8086"))
                "Intel"
            else
                "Unknown";

            types.copyZ(&data.gpu_ids[gpu_count], name);

            var value: [256]u8 = @splat(0);
            var have_model = false;
            if (std.mem.eql(u8, vid, "0x10de") and slot_name[0] != 0) {
                var info_path: [256]u8 = undefined;
                const ip = types.bufPrintZ(&info_path, "/proc/driver/nvidia/gpus/{s}/information", .{types.cstrSlice(&slot_name)});
                if (util.readKeyedLine(info_path[0..ip.len :0], "Model:", &value) and value[0] != 0) {
                    types.copyZ(&data.gpu_values[gpu_count], types.cstrSlice(&value));
                    have_model = true;
                }
            }

            if (!have_model) {
                if (model[0] == 0) {
                    const dp = types.bufPrintZ(&path_buf, "/sys/class/drm/{s}/device/device", .{name[0..@min(name.len, 120)]});
                    util.readFirstLine(path_buf[0..dp.len :0], &model);
                }
                if (subvendor_id[0] == 0) {
                    const svp = types.bufPrintZ(&path_buf, "/sys/class/drm/{s}/device/subsystem_vendor", .{name[0..@min(name.len, 120)]});
                    util.readFirstLine(path_buf[0..svp.len :0], &subvendor_id);
                }
                if (subdevice_id[0] == 0) {
                    const sdp = types.bufPrintZ(&path_buf, "/sys/class/drm/{s}/device/subsystem_device", .{name[0..@min(name.len, 120)]});
                    util.readFirstLine(path_buf[0..sdp.len :0], &subdevice_id);
                }

                const mdl = types.cstrSlice(&model);
                if (mdl.len > 0 and lookupPciDeviceName(vid, mdl, types.cstrSlice(&subvendor_id), types.cstrSlice(&subdevice_id), &value)) {
                    formatPciGpuName(vendor, types.cstrSlice(&value), &data.gpu_values[gpu_count]);
                } else if (mdl.len > 0) {
                    _ = types.bufPrintZ(&data.gpu_values[gpu_count], "{s} Graphics ({s})", .{ vendor, mdl });
                } else {
                    _ = types.bufPrintZ(&data.gpu_values[gpu_count], "{s} Graphics", .{vendor});
                }
            }
            gpu_count += 1;
        }
    }

    data.gpu_count = gpu_count;
    if (gpu_count > 0) {
        types.copyZ(&data.gpu, types.cstrSlice(&data.gpu_values[0]));
    } else {
        types.copyZ(&data.gpu, "unknown");
    }
}

test "formatPciGpuName handles bracketed codenames and AMD Vega" {
    var out: [128]u8 = undefined;
    formatPciGpuName("AMD", "Navi 21 [Radeon RX 6800 XT]", &out);
    try std.testing.expectEqualStrings("AMD Radeon RX 6800 XT (Navi 21)", types.cstrSlice(&out));

    formatPciGpuName("AMD", "Cezanne [Radeon Vega Series]", &out);
    try std.testing.expectEqualStrings("AMD Radeon Vega Cezanne", types.cstrSlice(&out));
}
