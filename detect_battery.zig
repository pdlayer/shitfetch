const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");

const os_tag = builtin.os.tag;

fn formatBattery(out: []u8, pct_raw: u32, status: []const u8, minutes_left: ?u32) void {
    const pct = @min(pct_raw, 100);
    if (minutes_left) |mins| {
        if (mins > 0 and mins < 6000) {
            const h = mins / 60;
            const m = mins % 60;
            if (h > 0) {
                _ = types.bufPrintZ(out, "{d}% [{s}, {d}h {d}m]", .{ pct, status, h, m });
            } else {
                _ = types.bufPrintZ(out, "{d}% [{s}, {d}m]", .{ pct, status, m });
            }
            return;
        }
    }
    _ = types.bufPrintZ(out, "{d}% [{s}]", .{ pct, status });
}

const readSmallFile = util.readSmallFile;

fn readSysU64(dir: []const u8, name: []const u8) ?u64 {
    var pbuf: [512]u8 = undefined;
    var fbuf: [64]u8 = undefined;
    const p = types.bufPrintZ(&pbuf, "{s}/{s}", .{ dir, name });
    if (p.len == 0) return null;
    const s = readSmallFile(pbuf[0..p.len :0], &fbuf) orelse return null;
    return std.fmt.parseInt(u64, s, 10) catch null;
}

fn detectLinux(out: []u8) void {
    const c = struct {
        const Dirent = extern struct {
            d_ino: u64,
            d_off: i64,
            d_reclen: u16,
            d_type: u8,
            d_name: [256]u8,
        };
        extern "c" fn opendir(path: [*:0]const u8) ?*anyopaque;
        extern "c" fn readdir(dir: *anyopaque) ?*Dirent;
        extern "c" fn closedir(dir: *anyopaque) c_int;
    };
    const base = "/sys/class/power_supply";
    const dp = c.opendir(base) orelse return;
    defer _ = c.closedir(dp);

    while (c.readdir(dp)) |ent| {
        const name = std.mem.sliceTo(&ent.d_name, 0);
        if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;

        var dir_buf: [320]u8 = undefined;
        const dir = types.bufPrintZ(&dir_buf, "{s}/{s}", .{ base, name });
        if (dir.len == 0) continue;

        var pbuf: [512]u8 = undefined;
        var tbuf: [64]u8 = undefined;

        const tp = types.bufPrintZ(&pbuf, "{s}/type", .{dir});
        const typ = readSmallFile(pbuf[0..tp.len :0], &tbuf) orelse continue;
        if (!std.mem.startsWith(u8, typ, "Battery")) continue;

        const sp = types.bufPrintZ(&pbuf, "{s}/scope", .{dir});
        if (readSmallFile(pbuf[0..sp.len :0], &tbuf)) |scope| {
            if (std.mem.eql(u8, scope, "Device")) continue;
        }

        var pct_opt: ?u32 = null;
        var energy_now: ?u64 = null;
        var charge_now: ?u64 = null;

        if (readSysU64(dir, "capacity")) |cap| {
            pct_opt = @intCast(@min(cap, 100));
        } else {
            energy_now = readSysU64(dir, "energy_now");
            const energy_full = readSysU64(dir, "energy_full");
            if (energy_now != null and energy_full != null and energy_full.? > 0) {
                pct_opt = @intCast(@min((energy_now.? * 100) / energy_full.?, 100));
            } else {
                charge_now = readSysU64(dir, "charge_now");
                const charge_full = readSysU64(dir, "charge_full");
                if (charge_now != null and charge_full != null and charge_full.? > 0) {
                    pct_opt = @intCast(@min((charge_now.? * 100) / charge_full.?, 100));
                }
            }
        }
        const pct = pct_opt orelse continue;

        var st_buf: [64]u8 = undefined;
        const stp = types.bufPrintZ(&pbuf, "{s}/status", .{dir});
        const status = readSmallFile(pbuf[0..stp.len :0], &st_buf) orelse "Unknown";

        var mins: ?u32 = null;
        const is_discharging = std.mem.eql(u8, status, "Discharging");
        const is_charging = std.mem.eql(u8, status, "Charging");
        if (is_discharging or is_charging) {
            if (readSysU64(dir, "power_now")) |pnow| {
                if (pnow > 0) {
                    const en = energy_now orelse readSysU64(dir, "energy_now");
                    if (en) |now_v| {
                        if (is_discharging) {
                            mins = @intCast((now_v * 60) / pnow);
                        } else if (readSysU64(dir, "energy_full")) |full_v| {
                            if (full_v > now_v) mins = @intCast(((full_v - now_v) * 60) / pnow);
                        }
                    }
                }
            } else if (readSysU64(dir, "current_now")) |cnow| {
                if (cnow > 0) {
                    const ch = charge_now orelse readSysU64(dir, "charge_now");
                    if (ch) |now_v| {
                        if (is_discharging) {
                            mins = @intCast((now_v * 60) / cnow);
                        } else if (readSysU64(dir, "charge_full")) |full_v| {
                            if (full_v > now_v) mins = @intCast(((full_v - now_v) * 60) / cnow);
                        }
                    }
                }
            }
        }

        formatBattery(out, pct, status, mins);
        return;
    }
}

fn detectMacos(out: []u8) void {
    const c = struct {
        const RTLD_LAZY: c_int = 1;
        const kCFStringEncodingUTF8: u32 = 0x08000100;
        const kCFNumberSInt32Type: c_int = 3;

        extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
        extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
    };

    const iokit = c.dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", c.RTLD_LAZY) orelse return;
    const cf = c.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", c.RTLD_LAZY) orelse return;

    const copy_info_sym = c.dlsym(iokit, "IOPSCopyPowerSourcesInfo") orelse return;
    const copy_list_sym = c.dlsym(iokit, "IOPSCopyPowerSourcesList") orelse return;
    const get_desc_sym = c.dlsym(iokit, "IOPSGetPowerSourceDescription") orelse return;

    const cf_release_sym = c.dlsym(cf, "CFRelease") orelse return;
    const cf_array_count_sym = c.dlsym(cf, "CFArrayGetCount") orelse return;
    const cf_array_at_sym = c.dlsym(cf, "CFArrayGetValueAtIndex") orelse return;
    const cf_dict_get_sym = c.dlsym(cf, "CFDictionaryGetValue") orelse return;
    const cf_str_create_sym = c.dlsym(cf, "CFStringCreateWithCString") orelse return;
    const cf_str_get_sym = c.dlsym(cf, "CFStringGetCString") orelse return;
    const cf_num_get_sym = c.dlsym(cf, "CFNumberGetValue") orelse return;
    const cf_bool_get_sym = c.dlsym(cf, "CFBooleanGetValue") orelse return;

    const copyInfo: *const fn () callconv(.c) ?*anyopaque = @ptrCast(@alignCast(copy_info_sym));
    const copyList: *const fn (*anyopaque) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(copy_list_sym));
    const getDesc: *const fn (*anyopaque, *anyopaque) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(get_desc_sym));

    const cfRelease: *const fn (*anyopaque) callconv(.c) void = @ptrCast(@alignCast(cf_release_sym));
    const cfArrayCount: *const fn (*anyopaque) callconv(.c) isize = @ptrCast(@alignCast(cf_array_count_sym));
    const cfArrayAt: *const fn (*anyopaque, isize) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(cf_array_at_sym));
    const cfDictGet: *const fn (*anyopaque, *anyopaque) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(cf_dict_get_sym));
    const cfStrCreate: *const fn (?*anyopaque, [*:0]const u8, u32) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(cf_str_create_sym));
    const cfStrGet: *const fn (*anyopaque, [*]u8, isize, u32) callconv(.c) u8 = @ptrCast(@alignCast(cf_str_get_sym));
    const cfNumGet: *const fn (*anyopaque, c_int, *anyopaque) callconv(.c) u8 = @ptrCast(@alignCast(cf_num_get_sym));
    const cfBoolGet: *const fn (*anyopaque) callconv(.c) u8 = @ptrCast(@alignCast(cf_bool_get_sym));

    const blob = copyInfo() orelse return;
    defer cfRelease(blob);
    const list = copyList(blob) orelse return;
    defer cfRelease(list);

    const n = cfArrayCount(list);
    if (n <= 0) return;

    const k_cur = cfStrCreate(null, "Current Capacity", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_cur);
    const k_max = cfStrCreate(null, "Max Capacity", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_max);
    const k_state = cfStrCreate(null, "Power Source State", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_state);
    const k_charging = cfStrCreate(null, "Is Charging", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_charging);
    const k_empty = cfStrCreate(null, "Time to Empty", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_empty);
    const k_full = cfStrCreate(null, "Time to Full Charge", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_full);

    var i: isize = 0;
    while (i < n) : (i += 1) {
        const elem = cfArrayAt(list, i) orelse continue;
        const desc = getDesc(blob, elem) orelse continue;

        const cur_ref = cfDictGet(desc, k_cur) orelse continue;
        const max_ref = cfDictGet(desc, k_max) orelse continue;
        var cur: i32 = 0;
        var max: i32 = 0;
        if (cfNumGet(cur_ref, c.kCFNumberSInt32Type, &cur) == 0) continue;
        if (cfNumGet(max_ref, c.kCFNumberSInt32Type, &max) == 0 or max <= 0) continue;
        const pct: u32 = @intCast(std.math.clamp(@divTrunc(@as(i64, cur) * 100, max), 0, 100));

        var ac = false;
        if (cfDictGet(desc, k_state)) |st_ref| {
            var sbuf: [64]u8 = @splat(0);
            if (cfStrGet(st_ref, &sbuf, sbuf.len, c.kCFStringEncodingUTF8) != 0) {
                ac = std.mem.eql(u8, types.cstrSlice(&sbuf), "AC Power");
            }
        }
        var charging = false;
        if (cfDictGet(desc, k_charging)) |ch_ref| {
            charging = cfBoolGet(ch_ref) != 0;
        }

        const status: []const u8 = if (charging)
            "Charging"
        else if (ac)
            (if (pct >= 100) "AC, Full" else "AC")
        else
            "Discharging";

        var mins: ?u32 = null;
        const time_key = if (charging) k_full else k_empty;
        if (cfDictGet(desc, time_key)) |t_ref| {
            var t: i32 = 0;
            if (cfNumGet(t_ref, c.kCFNumberSInt32Type, &t) != 0 and t > 0 and t < 65535) {
                mins = @intCast(t);
            }
        }

        formatBattery(out, pct, status, mins);
        return;
    }
}

fn sysctlI32(name: [*:0]const u8) ?i32 {
    if (comptime !(os_tag == .freebsd or os_tag == .dragonfly)) return null;
    var val: i32 = 0;
    var len: usize = @sizeOf(i32);
    if (std.c.sysctlbyname(name, &val, &len, null, 0) != 0) return null;
    if (len < @sizeOf(i32)) return null;
    return val;
}

fn detectFreeBsd(out: []u8) void {
    const units = sysctlI32("hw.acpi.battery.units") orelse return;
    if (units <= 0) return;

    const life = sysctlI32("hw.acpi.battery.life") orelse return;
    if (life < 0 or life > 100) return;

    const state = sysctlI32("hw.acpi.battery.state") orelse 0;
    if (state == 7) return;

    const pct: u32 = @intCast(life);
    const status: []const u8 = if ((state & 2) != 0)
        "Charging"
    else if ((state & 1) != 0)
        "Discharging"
    else if (pct >= 100)
        "AC, Full"
    else
        "AC";

    const time_raw = sysctlI32("hw.acpi.battery.time") orelse -1;
    const mins: ?u32 = if (time_raw > 0) @intCast(time_raw) else null;
    formatBattery(out, pct, status, mins);
}

fn detectOpenBsd(out: []u8) void {
    const ApmPowerInfo = extern struct {
        battery_state: u8,
        ac_state: u8,
        battery_life: u8,
        spare1: u8,
        minutes_left: u32,
        spare2: [6]u32,
    };
    const c = struct {
        extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
        extern "c" fn ioctl(fd: c_int, req: c_ulong, ...) c_int;
        extern "c" fn close(fd: c_int) c_int;
    };
    const apm_ioc_getpower: c_ulong = 0x40204103;
    const fd = c.open("/dev/apm", util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) return;
    defer _ = c.close(fd);

    var info = std.mem.zeroes(ApmPowerInfo);
    if (c.ioctl(fd, apm_ioc_getpower, &info) != 0) return;
    if (info.battery_state == 3 or info.battery_state == 0xff or info.battery_life > 100) return;

    const pct: u32 = info.battery_life;
    const status: []const u8 = if (info.battery_state == 2)
        "Charging"
    else if (info.ac_state == 1)
        (if (pct >= 100) "AC, Full" else "AC")
    else
        "Discharging";

    const mins: ?u32 = if (info.minutes_left > 0 and info.minutes_left < 0xFFFF) info.minutes_left else null;
    formatBattery(out, pct, status, mins);
}

fn plistIntAfter(slice: []const u8, key: []const u8) ?i64 {
    const pos = std.mem.indexOf(u8, slice, key) orelse return null;
    const int_tag = "<integer>";
    const start_tag = std.mem.indexOfPos(u8, slice, pos + key.len, int_tag) orelse return null;
    const val_start = start_tag + int_tag.len;
    const end_tag = std.mem.indexOfPos(u8, slice, val_start, "</integer>") orelse return null;
    const raw = std.mem.trim(u8, slice[val_start..end_tag], " \t\r\n");
    return std.fmt.parseInt(i64, raw, 0) catch null;
}

fn detectNetBsd(out: []u8) void {
    const PlistRef = extern struct {
        pref_plist: ?[*]u8,
        pref_len: usize,
    };
    const c = struct {
        extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
        extern "c" fn ioctl(fd: c_int, req: c_ulong, ...) c_int;
        extern "c" fn close(fd: c_int) c_int;
        extern "c" fn munmap(addr: *anyopaque, len: usize) c_int;
    };
    const envsys_getdictionary: c_ulong = 0xC0104500;
    const fd = c.open("/dev/sysmon", util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) return;
    defer _ = c.close(fd);

    var pref = std.mem.zeroes(PlistRef);
    if (c.ioctl(fd, envsys_getdictionary, &pref) != 0) return;
    const ptr = pref.pref_plist orelse return;
    if (pref.pref_len == 0) return;
    defer _ = c.munmap(ptr, pref.pref_len);

    const xml = ptr[0..pref.pref_len];
    const bat_pos = std.mem.indexOf(u8, xml, "<key>acpibat") orelse return;
    const section_end = @min(xml.len, bat_pos + 8192);
    const section = xml[bat_pos..section_end];

    const charge_key = "<string>charge</string>";
    const charge_pos = std.mem.indexOf(u8, section, charge_key) orelse return;
    const dict_start = if (charge_pos > 1024) charge_pos - 1024 else 0;
    const dict_end = @min(section.len, charge_pos + 1024);
    const sub = section[dict_start..dict_end];

    const cur = plistIntAfter(sub, "<key>cur-value</key>") orelse return;
    const max = plistIntAfter(sub, "<key>max-value</key>") orelse return;
    if (cur < 0 or max <= 0) return;

    const pct: u32 = @intCast(std.math.clamp(@divTrunc(cur * 100, max), 0, 100));
    const charging = std.mem.indexOf(u8, section, "<key>charging</key>") != null and
        std.mem.indexOf(u8, section, "<true/>") != null;
    const status: []const u8 = if (charging)
        "Charging"
    else if (pct >= 100)
        "AC, Full"
    else
        "Discharging";
    formatBattery(out, pct, status, null);
}

fn detectWindows(out: []u8) void {
    const SystemPowerStatus = extern struct {
        ACLineStatus: u8,
        BatteryFlag: u8,
        BatteryLifePercent: u8,
        SystemStatusFlag: u8,
        BatteryLifeTime: u32,
        BatteryFullLifeTime: u32,
    };
    const c = struct {
        extern "kernel32" fn GetSystemPowerStatus(*SystemPowerStatus) callconv(.winapi) c_int;
    };
    var sps = std.mem.zeroes(SystemPowerStatus);
    if (c.GetSystemPowerStatus(&sps) == 0) return;
    if (sps.BatteryFlag == 128 or sps.BatteryFlag == 255 or sps.BatteryLifePercent > 100) return;

    const pct: u32 = sps.BatteryLifePercent;
    const status: []const u8 = if ((sps.BatteryFlag & 8) != 0)
        "Charging"
    else if (sps.ACLineStatus == 1)
        (if (pct >= 100) "AC, Full" else "AC")
    else
        "Discharging";

    const mins: ?u32 = if (sps.BatteryLifeTime != 0xFFFFFFFF and sps.BatteryLifeTime > 60)
        sps.BatteryLifeTime / 60
    else
        null;
    formatBattery(out, pct, status, mins);
}

pub fn detectBattery(out: []u8) void {
    if (out.len == 0) return;
    out[0] = 0;

    if (comptime os_tag == .linux) {
        detectLinux(out);
    } else if (comptime os_tag == .macos) {
        detectMacos(out);
    } else if (comptime os_tag == .freebsd or os_tag == .dragonfly) {
        detectFreeBsd(out);
    } else if (comptime os_tag == .openbsd) {
        detectOpenBsd(out);
    } else if (comptime os_tag == .netbsd) {
        detectNetBsd(out);
    } else if (comptime os_tag == .windows) {
        detectWindows(out);
    }
}

test "formatBattery formats percent, status, clamping, and remaining time" {
    var buf: [128]u8 = undefined;
    formatBattery(&buf, 85, "Discharging", null);
    try std.testing.expectEqualStrings("85% [Discharging]", types.cstrSlice(&buf));

    formatBattery(&buf, 42, "Discharging", 125);
    try std.testing.expectEqualStrings("42% [Discharging, 2h 5m]", types.cstrSlice(&buf));

    formatBattery(&buf, 90, "Charging", 35);
    try std.testing.expectEqualStrings("90% [Charging, 35m]", types.cstrSlice(&buf));

    formatBattery(&buf, 140, "AC, Full", 9999);
    try std.testing.expectEqualStrings("100% [AC, Full]", types.cstrSlice(&buf));
}
