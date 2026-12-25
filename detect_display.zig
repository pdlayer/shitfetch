const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_macos = @import("detect_macos.zig");

// Native Linux DRM UAPI definitions (zero libdrm header dependency).
const drm = struct {
    const DISPLAY_MODE_LEN = 32;
    const PROP_NAME_LEN = 32;
    const MODE_TYPE_PREFERRED: u32 = 1 << 3;
    const MODE_CONNECTED: u32 = 1;
    const CONNECTOR_LVDS: u32 = 7;
    const CONNECTOR_eDP: u32 = 14;
    const CONNECTOR_DSI: u32 = 16;

    const ModeInfo = extern struct {
        clock: u32,
        hdisplay: u16,
        hsync_start: u16,
        hsync_end: u16,
        htotal: u16,
        hskew: u16,
        vdisplay: u16,
        vsync_start: u16,
        vsync_end: u16,
        vtotal: u16,
        vscan: u16,
        vrefresh: u32,
        flags: u32,
        type: u32,
        name: [DISPLAY_MODE_LEN]u8,
    };

    const CardRes = extern struct {
        fb_id_ptr: u64,
        crtc_id_ptr: u64,
        connector_id_ptr: u64,
        encoder_id_ptr: u64,
        count_fbs: u32,
        count_crtcs: u32,
        count_connectors: u32,
        count_encoders: u32,
        min_width: u32,
        max_width: u32,
        min_height: u32,
        max_height: u32,
    };

    const Crtc = extern struct {
        set_connectors_ptr: u64,
        count_connectors: u32,
        crtc_id: u32,
        fb_id: u32,
        x: u32,
        y: u32,
        gamma_size: u32,
        mode_valid: u32,
        mode: ModeInfo,
    };

    const GetEncoder = extern struct {
        encoder_id: u32,
        encoder_type: u32,
        crtc_id: u32,
        possible_crtcs: u32,
        possible_clones: u32,
    };

    const GetConnector = extern struct {
        encoders_ptr: u64,
        modes_ptr: u64,
        props_ptr: u64,
        prop_values_ptr: u64,
        count_modes: u32,
        count_props: u32,
        count_encoders: u32,
        encoder_id: u32,
        connector_id: u32,
        connector_type: u32,
        connector_type_id: u32,
        connection: u32,
        mm_width: u32,
        mm_height: u32,
        subpixel: u32,
        pad: u32,
    };

    const GetProperty = extern struct {
        values_ptr: u64,
        enum_blob_ptr: u64,
        prop_id: u32,
        flags: u32,
        name: [PROP_NAME_LEN]u8,
        count_values: u32,
        count_enum_blobs: u32,
    };

    const GetBlob = extern struct {
        blob_id: u32,
        length: u32,
        data: u64,
    };

    fn iowr(nr: u8, comptime T: type) u32 {
        if (comptime util.is_bsd) {
            return 0xC0000000 | ((@as(u32, @sizeOf(T)) & 0x1FFF) << 16) | (@as(u32, 'd') << 8) | nr;
        }
        return std.os.linux.IOCTL.IOWR('d', nr, T);
    }

    const IOCTL_MODE_GETRESOURCES = iowr(0xA0, CardRes);
    const IOCTL_MODE_GETCRTC = iowr(0xA1, Crtc);
    const IOCTL_MODE_GETENCODER = iowr(0xA6, GetEncoder);
    const IOCTL_MODE_GETCONNECTOR = iowr(0xA7, GetConnector);
    const IOCTL_MODE_GETPROPERTY = iowr(0xAA, GetProperty);
    const IOCTL_MODE_GETPROPBLOB = iowr(0xAC, GetBlob);
};

const win = if (builtin.os.tag == .windows) struct {
    const HKEY = *anyopaque;
    const HKEY_LOCAL_MACHINE: HKEY = @ptrFromInt(0x80000002);
    const KEY_READ: u32 = 0x20019;
    const REG_BINARY: u32 = 3;
    const ERROR_SUCCESS: i32 = 0;
    const SM_CXSCREEN: c_int = 0;
    const SM_CYSCREEN: c_int = 1;
    const ENUM_CURRENT_SETTINGS: u32 = 0xFFFFFFFF;

    const DISPLAY_DEVICEA = extern struct {
        cb: u32,
        DeviceName: [32]u8,
        DeviceString: [128]u8,
        StateFlags: u32,
        DeviceID: [128]u8,
        DeviceKey: [128]u8,
    };

    const DEVMODEA = extern struct {
        dmDeviceName: [32]u8,
        dmSpecVersion: u16,
        dmDriverVersion: u16,
        dmSize: u16,
        dmDriverExtra: u16,
        dmFields: u32,
        dmOrientation: i16,
        dmPaperSize: i16,
        dmPaperLength: i16,
        dmPaperWidth: i16,
        dmScale: i16,
        dmCopies: i16,
        dmDefaultSource: i16,
        dmPrintQuality: i16,
        dmColor: i16,
        dmDuplex: i16,
        dmYResolution: i16,
        dmTTOption: i16,
        dmCollate: i16,
        dmFormName: [32]u8,
        dmLogPixels: u16,
        dmBitsPerPel: u32,
        dmPelsWidth: u32,
        dmPelsHeight: u32,
        dmDisplayFlags: u32,
        dmDisplayFrequency: u32,
        dmICMMethod: u32,
        dmICMIntent: u32,
        dmMediaType: u32,
        dmDitherType: u32,
        dmReserved1: u32,
        dmReserved2: u32,
        dmPanningWidth: u32,
        dmPanningHeight: u32,
    };

    extern "user32" fn GetSystemMetrics(nIndex: c_int) callconv(.winapi) c_int;
    extern "user32" fn EnumDisplayDevicesA(?[*:0]const u8, u32, *DISPLAY_DEVICEA, u32) callconv(.winapi) c_int;
    extern "user32" fn EnumDisplaySettingsA(?[*:0]const u8, u32, *DEVMODEA) callconv(.winapi) c_int;
    extern "advapi32" fn RegOpenKeyExA(HKEY, [*:0]const u8, u32, u32, *HKEY) callconv(.winapi) i32;
    extern "advapi32" fn RegQueryValueExA(HKEY, [*:0]const u8, ?*u32, ?*u32, ?[*]u8, ?*u32) callconv(.winapi) i32;
    extern "advapi32" fn RegEnumKeyExA(HKEY, u32, [*]u8, *u32, ?*u32, ?[*]u8, ?*u32, ?*anyopaque) callconv(.winapi) i32;
    extern "advapi32" fn RegCloseKey(HKEY) callconv(.winapi) i32;
} else struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn ioctl(fd: c_int, req: c_ulong, ...) c_int;
};

pub fn getMonitorName(edid: []const u8, out: []u8) void {
    if (out.len == 0) return;
    out[0] = 0;
    if (edid.len < 128) return;
    var i: usize = 54;
    while (i <= 108) : (i += 18) {
        if (edid[i] == 0 and edid[i + 1] == 0 and edid[i + 2] == 0 and edid[i + 3] == 0xfc) {
            var tmp: [16]u8 = undefined;
            var j: usize = 0;
            while (j < 13) : (j += 1) {
                const ch = edid[i + 5 + j];
                if (ch == 0x0a or ch == 0x0d or ch == 0x00) break;
                tmp[j] = ch;
            }
            types.copyZ(out, std.mem.trim(u8, tmp[0..j], " \t\r\n"));
            return;
        }
    }
}

fn drmIoctlRetry(fd: c_int, req: u32, arg: *anyopaque) bool {
    if (builtin.os.tag == .linux) {
        while (true) {
            const rc = std.os.linux.ioctl(fd, req, @intFromPtr(arg));
            const err = std.os.linux.errno(rc);
            if (err == .SUCCESS) return true;
            if (err == .INTR or err == .AGAIN) continue;
            return false;
        }
    } else if (comptime util.is_bsd) {
        while (true) {
            if (win.ioctl(fd, req, arg) == 0) return true;
            const e = std.c._errno().*;
            if (e == @backingInt(std.c.E.INTR) or e == @backingInt(std.c.E.AGAIN)) continue;
            return false;
        }
    }
    return false;
}

fn formatDisplayMode(mode: *const drm.ModeInfo, conn: *const drm.GetConnector, out: []u8) void {
    if (out.len == 0) return;
    var vrefresh: f64 = @floatFromInt(mode.vrefresh);
    if (vrefresh == 0.0 and mode.clock > 0 and mode.htotal > 0 and mode.vtotal > 0) {
        vrefresh = (@as(f64, @floatFromInt(mode.clock)) * 1000.0) /
            (@as(f64, @floatFromInt(mode.htotal)) * @as(f64, @floatFromInt(mode.vtotal)));
    }
    const is_internal = conn.connector_type == drm.CONNECTOR_eDP or
        conn.connector_type == drm.CONNECTOR_LVDS or
        conn.connector_type == drm.CONNECTOR_DSI;

    var inches: f64 = 0.0;
    if (conn.mm_width > 0 and conn.mm_height > 0) {
        const w = @as(f64, @floatFromInt(conn.mm_width)) / 25.4;
        const h = @as(f64, @floatFromInt(conn.mm_height)) / 25.4;
        inches = @sqrt(w * w + h * h);
    }

    const loc: []const u8 = if (is_internal) "Internal" else "External";
    const hz: i64 = @intFromFloat(@round(vrefresh));
    if (inches > 0.0) {
        _ = types.bufPrintZ(out, "{d}x{d}@{d}Hz, {d:.1}\" [{s}]", .{ mode.hdisplay, mode.vdisplay, hz, inches, loc });
    } else {
        _ = types.bufPrintZ(out, "{d}x{d}@{d}Hz, ?\" [{s}]", .{ mode.hdisplay, mode.vdisplay, hz, loc });
    }
}

fn pickConnectorMode(modes: []const drm.ModeInfo) ?*const drm.ModeInfo {
    if (modes.len == 0) return null;
    for (modes) |*m| {
        if ((m.type & drm.MODE_TYPE_PREFERRED) != 0) return m;
    }
    return &modes[0];
}

fn parseTwoInts(s: []const u8, sep: u8) ?struct { a: i32, b: i32 } {
    const idx = std.mem.indexOfScalar(u8, s, sep) orelse return null;
    const a = std.fmt.parseInt(i32, std.mem.trim(u8, s[0..idx], " \t\r\n"), 10) catch return null;
    // Parse leading digits after sep
    var rest = std.mem.trimStart(u8, s[idx + 1 ..], " \t");
    var end: usize = 0;
    while (end < rest.len and rest[end] >= '0' and rest[end] <= '9') : (end += 1) {}
    if (end == 0) return null;
    const b = std.fmt.parseInt(i32, rest[0..end], 10) catch return null;
    return .{ .a = a, .b = b };
}

fn detectDisplaySysfs(id: []u8, out: []u8) void {
    const drmdir = util.posix.opendir("/sys/class/drm") orelse return;
    defer _ = util.posix.closedir(drmdir);

    while (out[0] == 0) {
        const ent = util.posix.readdir(drmdir) orelse break;
        const name = types.cstrSlice(&ent.name);
        if (!std.mem.startsWith(u8, name, "card")) continue;

        var path_buf: [types.max_path]u8 = undefined;
        var status: [16]u8 = @splat(0);
        const sp = types.bufPrintZ(&path_buf, "/sys/class/drm/{s}/status", .{name});
        util.readFirstLine(path_buf[0..sp.len :0], &status);
        if (!std.mem.eql(u8, types.cstrSlice(&status), "connected")) continue;

        const mp = types.bufPrintZ(&path_buf, "/sys/class/drm/{s}/modes", .{name});
        const mf = win.fopen(path_buf[0..mp.len :0], "r") orelse continue;
        defer _ = win.fclose(mf);

        var mode_buf: [64]u8 = undefined;
        if (win.fgets(&mode_buf, mode_buf.len, mf) != null) {
            const mode_s = std.mem.trim(u8, types.cstrSlice(&mode_buf), " \t\r\n");
            if (parseTwoInts(mode_s, 'x')) |wh| {
                if (wh.a > 0 and wh.b > 0) {
                    if (id[0] == 0) {
                        if (std.mem.indexOfScalar(u8, name, '-')) |dash| {
                            types.copyZ(id, name[dash + 1 ..]);
                        }
                    }
                    _ = types.bufPrintZ(out, "{d}x{d}", .{ wh.a, wh.b });
                }
            }
        }
    }
}

fn readMonitorNameFromRegistry(device_id: []const u8, out: []u8) bool {
    if (builtin.os.tag != .windows or out.len == 0) return false;
    out[0] = 0;
    var path_buf: [512]u8 = undefined;
    const p = if (std.mem.startsWith(u8, device_id, "MONITOR\\"))
        types.bufPrintZ(&path_buf, "SYSTEM\\CurrentControlSet\\Enum\\DISPLAY\\{s}\\Device Parameters", .{device_id[8..]})
    else if (std.mem.startsWith(u8, device_id, "DISPLAY\\"))
        types.bufPrintZ(&path_buf, "SYSTEM\\CurrentControlSet\\Enum\\{s}\\Device Parameters", .{device_id})
    else
        return false;

    var key: win.HKEY = undefined;
    if (win.RegOpenKeyExA(win.HKEY_LOCAL_MACHINE, path_buf[0..p.len :0], 0, win.KEY_READ, &key) != win.ERROR_SUCCESS)
        return false;
    defer _ = win.RegCloseKey(key);

    var edid: [512]u8 = undefined;
    var reg_type: u32 = 0;
    var size: u32 = edid.len;
    if (win.RegQueryValueExA(key, "EDID", null, &reg_type, &edid, &size) == win.ERROR_SUCCESS and
        reg_type == win.REG_BINARY and size >= 128)
    {
        getMonitorName(edid[0..size], out);
    }
    return out[0] != 0;
}

fn findMonitorNameFromRegistry(out: []u8) bool {
    if (builtin.os.tag != .windows or out.len == 0) return false;
    out[0] = 0;
    var display_key: win.HKEY = undefined;
    if (win.RegOpenKeyExA(win.HKEY_LOCAL_MACHINE, "SYSTEM\\CurrentControlSet\\Enum\\DISPLAY", 0, win.KEY_READ, &display_key) != win.ERROR_SUCCESS)
        return false;
    defer _ = win.RegCloseKey(display_key);

    var vendor_idx: u32 = 0;
    while (true) : (vendor_idx += 1) {
        var vendor: [128]u8 = undefined;
        var vendor_len: u32 = vendor.len;
        if (win.RegEnumKeyExA(display_key, vendor_idx, &vendor, &vendor_len, null, null, null, null) != win.ERROR_SUCCESS)
            break;
        vendor[@min(vendor_len, vendor.len - 1)] = 0;

        var vendor_key: win.HKEY = undefined;
        if (win.RegOpenKeyExA(display_key, vendor[0..@min(vendor_len, vendor.len - 1) :0], 0, win.KEY_READ, &vendor_key) != win.ERROR_SUCCESS)
            continue;
        defer _ = win.RegCloseKey(vendor_key);

        var inst_idx: u32 = 0;
        while (true) : (inst_idx += 1) {
            var inst: [128]u8 = undefined;
            var inst_len: u32 = inst.len;
            if (win.RegEnumKeyExA(vendor_key, inst_idx, &inst, &inst_len, null, null, null, null) != win.ERROR_SUCCESS)
                break;
            var params_path: [256]u8 = undefined;
            const pp = types.bufPrintZ(&params_path, "{s}\\Device Parameters", .{inst[0..@min(inst_len, inst.len - 1)]});
            var params_key: win.HKEY = undefined;
            if (win.RegOpenKeyExA(vendor_key, params_path[0..pp.len :0], 0, win.KEY_READ, &params_key) != win.ERROR_SUCCESS)
                continue;
            var edid: [512]u8 = undefined;
            var reg_type: u32 = 0;
            var size: u32 = edid.len;
            if (win.RegQueryValueExA(params_key, "EDID", null, &reg_type, &edid, &size) == win.ERROR_SUCCESS and
                reg_type == win.REG_BINARY and size >= 128)
            {
                getMonitorName(edid[0..size], out);
            }
            _ = win.RegCloseKey(params_key);
            if (out[0] != 0) return true;
        }
    }
    return false;
}

pub fn detectDisplay(gpa: std.mem.Allocator, id: []u8, out: []u8) void {
    if (id.len > 0) id[0] = 0;
    if (out.len > 0) out[0] = 0;

    if (builtin.os.tag == .windows) {
        const width = win.GetSystemMetrics(win.SM_CXSCREEN);
        const height = win.GetSystemMetrics(win.SM_CYSCREEN);
        var adapter = std.mem.zeroes(win.DISPLAY_DEVICEA);
        adapter.cb = @sizeOf(win.DISPLAY_DEVICEA);
        var monitor = std.mem.zeroes(win.DISPLAY_DEVICEA);
        monitor.cb = @sizeOf(win.DISPLAY_DEVICEA);

        if (win.EnumDisplayDevicesA(null, 0, &adapter, 0) != 0) {
            const adapter_name = types.cstrSlice(&adapter.DeviceName);
            if (win.EnumDisplayDevicesA(adapter.DeviceName[0..adapter_name.len :0], 0, &monitor, 0) != 0) {
                if (!readMonitorNameFromRegistry(types.cstrSlice(&monitor.DeviceID), id) and monitor.DeviceString[0] != 0) {
                    types.copyZ(id, types.cstrSlice(&monitor.DeviceString));
                }
            }
        }
        if (id[0] == 0 or std.mem.eql(u8, types.cstrSlice(id), "Generic PnP Monitor")) {
            _ = findMonitorNameFromRegistry(id);
        }
        if (id[0] == 0) types.copyZ(id, "Display");

        var mode = std.mem.zeroes(win.DEVMODEA);
        mode.dmSize = @sizeOf(win.DEVMODEA);
        if (win.EnumDisplaySettingsA(null, win.ENUM_CURRENT_SETTINGS, &mode) != 0 and mode.dmDisplayFrequency > 1) {
            _ = types.bufPrintZ(out, "{d}x{d}@{d}Hz", .{ mode.dmPelsWidth, mode.dmPelsHeight, mode.dmDisplayFrequency });
            return;
        }
        if (width > 0 and height > 0) {
            _ = types.bufPrintZ(out, "{d}x{d}", .{ width, height });
        } else {
            types.copyZ(out, "unknown");
        }
        return;
    }

    if (comptime util.is_macos) {
        detect_macos.detectDisplay(id, out);
        return;
    }

    if (util.isAndroid()) {
        var vs: [64]u8 = @splat(0);
        util.readFirstLine("/sys/class/graphics/fb0/virtual_size", &vs);
        const vs_s = types.cstrSlice(&vs);
        if (vs_s.len > 0) {
            const wh = parseTwoInts(vs_s, ',') orelse parseTwoInts(vs_s, ' ');
            if (wh) |dims| {
                if (dims.a > 0 and dims.b > 0) {
                    _ = types.bufPrintZ(out, "{d}x{d}", .{ dims.a, dims.b });
                    return;
                }
            }
        }
    }

    if (builtin.os.tag == .linux or util.is_bsd) {
        const connector_names = [_][]const u8{
            "None",        "VGA",    "DVI-I",  "DVI-D",     "DVI-A",
            "Composite",   "SVIDEO", "LVDS",   "Component", "9PinDIN",
            "DisplayPort", "HDMI-A", "HDMI-B", "TV",        "eDP",
            "VIRTUAL",     "DSI",    "DPI",    "Writeback", "SPI",
            "USB",
        };

        var card_idx: u32 = 0;
        while (card_idx < 8 and out[0] == 0) : (card_idx += 1) {
            var card_path: [64]u8 = undefined;
            const cp = types.bufPrintZ(&card_path, "/dev/dri/card{d}", .{card_idx});
            const fd = win.open(card_path[0..cp.len :0], util.O_RDONLY | util.O_CLOEXEC);
            if (fd < 0) continue;
            defer _ = win.close(fd);

            var res = std.mem.zeroes(drm.CardRes);
            if (!drmIoctlRetry(fd, drm.IOCTL_MODE_GETRESOURCES, &res) or res.count_connectors == 0) continue;

            var conn_stack: [64]u32 = undefined;
            var conn_alloc: ?[]u32 = null;
            defer if (conn_alloc) |a| gpa.free(a);

            var count_conns = res.count_connectors;
            const conns: []u32 = if (count_conns > conn_stack.len) blk: {
                const a = gpa.alloc(u32, count_conns) catch continue;
                conn_alloc = a;
                break :blk a;
            } else conn_stack[0..count_conns];

            res.fb_id_ptr = 0;
            res.crtc_id_ptr = 0;
            res.encoder_id_ptr = 0;
            res.count_fbs = 0;
            res.count_crtcs = 0;
            res.count_encoders = 0;
            res.connector_id_ptr = @intFromPtr(conns.ptr);
            if (!drmIoctlRetry(fd, drm.IOCTL_MODE_GETRESOURCES, &res)) continue;
            if (res.count_connectors < count_conns) count_conns = res.count_connectors;

            for (0..count_conns) |i| {
                if (out[0] != 0) break;
                var conn = std.mem.zeroes(drm.GetConnector);
                var probe_mode = std.mem.zeroes(drm.ModeInfo);
                var props_stack: [64]u32 = undefined;
                var prop_vals_stack: [64]u64 = undefined;

                conn.connector_id = conns[i];
                conn.modes_ptr = @intFromPtr(&probe_mode);
                conn.count_modes = 1;
                conn.props_ptr = @intFromPtr(&props_stack);
                conn.prop_values_ptr = @intFromPtr(&prop_vals_stack);
                conn.count_props = props_stack.len;
                if (!drmIoctlRetry(fd, drm.IOCTL_MODE_GETCONNECTOR, &conn)) continue;
                if (conn.connection != drm.MODE_CONNECTED) continue;

                const cname = if (conn.connector_type < connector_names.len)
                    connector_names[conn.connector_type]
                else
                    "Unknown";
                _ = types.bufPrintZ(id, "{s}-{d}", .{ cname, conn.connector_type_id });

                var props_alloc: ?[]u32 = null;
                var prop_vals_alloc: ?[]u64 = null;
                defer if (props_alloc) |a| gpa.free(a);
                defer if (prop_vals_alloc) |a| gpa.free(a);

                var count_props = conn.count_props;
                var props: []u32 = props_stack[0..@min(count_props, props_stack.len)];
                var prop_vals: []u64 = prop_vals_stack[0..@min(count_props, prop_vals_stack.len)];

                if (count_props > props_stack.len) {
                    const pa = gpa.alloc(u32, count_props) catch null;
                    const pva = gpa.alloc(u64, count_props) catch null;
                    props_alloc = pa;
                    prop_vals_alloc = pva;
                    if (pa != null and pva != null) {
                        var c2 = std.mem.zeroes(drm.GetConnector);
                        c2.connector_id = conns[i];
                        c2.modes_ptr = @intFromPtr(&probe_mode);
                        c2.count_modes = 1;
                        c2.props_ptr = @intFromPtr(pa.?.ptr);
                        c2.prop_values_ptr = @intFromPtr(pva.?.ptr);
                        c2.count_props = count_props;
                        if (drmIoctlRetry(fd, drm.IOCTL_MODE_GETCONNECTOR, &c2)) {
                            count_props = @min(count_props, c2.count_props);
                            props = pa.?[0..count_props];
                            prop_vals = pva.?[0..count_props];
                        } else {
                            count_props = 0;
                        }
                    } else {
                        count_props = 0;
                    }
                }

                for (0..count_props) |j| {
                    var prop = std.mem.zeroes(drm.GetProperty);
                    prop.prop_id = props[j];
                    if (!drmIoctlRetry(fd, drm.IOCTL_MODE_GETPROPERTY, &prop)) continue;
                    if (std.mem.eql(u8, types.cstrSlice(&prop.name), "EDID")) {
                        if (prop_vals[j] != 0) {
                            var blob = std.mem.zeroes(drm.GetBlob);
                            blob.blob_id = @truncate(prop_vals[j]);
                            if (drmIoctlRetry(fd, drm.IOCTL_MODE_GETPROPBLOB, &blob) and blob.length >= 128) {
                                var edid_stack: [512]u8 = undefined;
                                var edid_alloc: ?[]u8 = null;
                                defer if (edid_alloc) |a| gpa.free(a);
                                const edid_slice: ?[]u8 = if (blob.length > edid_stack.len) blk: {
                                    const a = gpa.alloc(u8, blob.length) catch break :blk null;
                                    edid_alloc = a;
                                    break :blk a;
                                } else edid_stack[0..blob.length];

                                if (edid_slice) |es| {
                                    blob.data = @intFromPtr(es.ptr);
                                    if (drmIoctlRetry(fd, drm.IOCTL_MODE_GETPROPBLOB, &blob) and blob.length >= 128) {
                                        var mon_name: [64]u8 = undefined;
                                        getMonitorName(es[0..@min(es.len, blob.length)], &mon_name);
                                        if (mon_name[0] != 0) types.copyZ(id, types.cstrSlice(&mon_name));
                                    }
                                }
                            }
                        }
                        break;
                    }
                }

                if (conn.encoder_id != 0) {
                    var enc = std.mem.zeroes(drm.GetEncoder);
                    enc.encoder_id = conn.encoder_id;
                    if (drmIoctlRetry(fd, drm.IOCTL_MODE_GETENCODER, &enc) and enc.crtc_id != 0) {
                        var crtc = std.mem.zeroes(drm.Crtc);
                        crtc.crtc_id = enc.crtc_id;
                        if (drmIoctlRetry(fd, drm.IOCTL_MODE_GETCRTC, &crtc) and crtc.mode_valid != 0) {
                            formatDisplayMode(&crtc.mode, &conn, out);
                        }
                    }
                }

                if (out[0] == 0) {
                    var cmodes = std.mem.zeroes(drm.GetConnector);
                    var nmodes = conn.count_modes;
                    if (nmodes == 0) {
                        cmodes.connector_id = conns[i];
                        if (drmIoctlRetry(fd, drm.IOCTL_MODE_GETCONNECTOR, &cmodes)) {
                            conn = cmodes;
                            nmodes = cmodes.count_modes;
                        }
                    }
                    if (nmodes > 0) {
                        var modes_stack: [64]drm.ModeInfo = undefined;
                        var modes_alloc: ?[]drm.ModeInfo = null;
                        defer if (modes_alloc) |a| gpa.free(a);

                        const modes: []drm.ModeInfo = if (nmodes > modes_stack.len) blk: {
                            if (gpa.alloc(drm.ModeInfo, nmodes)) |a| {
                                modes_alloc = a;
                                break :blk a;
                            } else |_| {
                                nmodes = modes_stack.len;
                                break :blk modes_stack[0..nmodes];
                            }
                        } else modes_stack[0..nmodes];

                        cmodes = std.mem.zeroes(drm.GetConnector);
                        cmodes.connector_id = conns[i];
                        cmodes.modes_ptr = @intFromPtr(modes.ptr);
                        cmodes.count_modes = nmodes;
                        if (drmIoctlRetry(fd, drm.IOCTL_MODE_GETCONNECTOR, &cmodes)) {
                            const count = @min(nmodes, cmodes.count_modes);
                            if (pickConnectorMode(modes[0..count])) |mode| {
                                formatDisplayMode(mode, &cmodes, out);
                            }
                        }
                    }
                }
            }
        }
    }

    if (out[0] == 0) detectDisplaySysfs(id, out);
    if (out[0] == 0) types.copyZ(out, "unknown");
}

test "getMonitorName extracts EDID descriptor 0xfc" {
    var edid: [128]u8 = @splat(0);
    edid[54] = 0;
    edid[55] = 0;
    edid[56] = 0;
    edid[57] = 0xfc;
    @memcpy(edid[59..68], "DELL U272");
    edid[68] = 0x0a;
    var out: [64]u8 = undefined;
    getMonitorName(&edid, &out);
    try std.testing.expectEqualStrings("DELL U272", types.cstrSlice(&out));
}
