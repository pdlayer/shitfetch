const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const detect_gpu = @import("detect_gpu.zig");
const logo = @import("logo.zig");
const render_mod = @import("render.zig");

const os_tag = builtin.os.tag;

const CpuidRegs = struct {
    eax: u32,
    ebx: u32,
    ecx: u32,
    edx: u32,
};

fn cpuid(leaf: u32, subleaf: u32) CpuidRegs {
    if (comptime builtin.cpu.arch != .x86_64) return .{ .eax = 0, .ebx = 0, .ecx = 0, .edx = 0 };
    var eax: u32 = undefined;
    var ebx: u32 = undefined;
    var ecx: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("cpuid"
        : [eax] "={eax}" (eax),
          [ebx] "={ebx}" (ebx),
          [ecx] "={ecx}" (ecx),
          [edx] "={edx}" (edx),
        : [in_eax] "{eax}" (leaf),
          [in_ecx] "{ecx}" (subleaf),
    );
    return .{ .eax = eax, .ebx = ebx, .ecx = ecx, .edx = edx };
}

const containsInsensitive = util.containsInsensitive;
const readSmallFile = util.readSmallFile;

const Vendor = enum {
    amd,
    intel,
    nvidia,
    apple,
    unknown,

    fn label(self: Vendor) []const u8 {
        return switch (self) {
            .amd => "AMD",
            .intel => "Intel",
            .nvidia => "NVIDIA",
            .apple => "Apple",
            .unknown => "Unknown",
        };
    }

    fn color(self: Vendor) []const u8 {
        return switch (self) {
            .amd => "38;2;237;28;36",
            .intel => "38;2;0;113;197",
            .nvidia => "38;2;118;185;0",
            .apple => "97",
            .unknown => "36",
        };
    }
};

fn detectVendor(text: []const u8) Vendor {
    if (containsInsensitive(text, "nvidia") or containsInsensitive(text, "geforce") or containsInsensitive(text, "quadro") or containsInsensitive(text, "rtx") or containsInsensitive(text, "gtx"))
        return .nvidia;
    if (containsInsensitive(text, "amd") or containsInsensitive(text, "radeon") or containsInsensitive(text, "ryzen") or containsInsensitive(text, "threadripper") or containsInsensitive(text, "epyc") or containsInsensitive(text, "authenticamd"))
        return .amd;
    if (containsInsensitive(text, "intel") or containsInsensitive(text, "genuineintel") or containsInsensitive(text, "core(") or containsInsensitive(text, "xeon") or containsInsensitive(text, "arc "))
        return .intel;
    if (containsInsensitive(text, "apple") or containsInsensitive(text, "m1") or containsInsensitive(text, "m2") or containsInsensitive(text, "m3") or containsInsensitive(text, "m4") or containsInsensitive(text, "m5") or containsInsensitive(text, "m6"))
        return .apple;
    return .unknown;
}

fn x86Microarch(vendor: Vendor, family: u32, model: u32) []const u8 {
    if (vendor == .amd) {
        return switch (family) {
            0x17 => switch (model) {
                0x01, 0x11, 0x18, 0x20 => "Zen",
                0x08 => "Zen+",
                0x31, 0x47, 0x60, 0x68, 0x71, 0x90, 0x98 => "Zen 2",
                else => "Zen (Fam 17h)",
            },
            0x19 => switch (model) {
                0x01, 0x21, 0x50 => "Zen 3",
                0x44, 0x40 => "Zen 3+",
                0x11, 0x18, 0x61, 0x74, 0x78, 0xa0 => "Zen 4",
                else => "Zen 3/4 (Fam 19h)",
            },
            0x1a => "Zen 5",
            0x15 => "Bulldozer/Excavator",
            else => "",
        };
    }
    if (vendor == .intel and family == 6) {
        return switch (model) {
            0x4e, 0x5e => "Skylake",
            0x8e, 0x9e => "Kaby/Coffee Lake",
            0xa5, 0xa6 => "Comet Lake",
            0x7e => "Ice Lake",
            0x8c, 0x8d => "Tiger Lake",
            0xa7 => "Rocket Lake",
            0x97, 0x9a, 0xbf => "Alder Lake",
            0xb7, 0xba => "Raptor Lake",
            0xaa, 0xac => "Meteor Lake",
            0xc6, 0xc5 => "Arrow Lake",
            0xbd => "Lunar Lake",
            else => "",
        };
    }
    return "";
}

fn appleCpuArch(model: []const u8) []const u8 {
    if (containsInsensitive(model, "m6")) return "Apple M6 (2 nm)";
    if (containsInsensitive(model, "m5")) return "Apple M5 (3 nm)";
    if (containsInsensitive(model, "m4")) return "Apple M4 (3 nm)";
    if (containsInsensitive(model, "m3")) return "Apple M3 (3 nm)";
    if (containsInsensitive(model, "m2")) return "Apple M2 (5 nm)";
    if (containsInsensitive(model, "m1")) return "Apple M1 (5 nm)";
    return "";
}

fn formatBytesShort(bytes: u64, out: []u8) []const u8 {
    if (bytes >= 1024 * 1024 * 1024) {
        const gib = @as(f64, @floatFromInt(bytes)) / (1024.0 * 1024.0 * 1024.0);
        return types.bufPrintZ(out, "{d:.1} GiB", .{gib});
    }
    if (bytes >= 1024 * 1024) {
        if (bytes % (1024 * 1024) == 0) {
            return types.bufPrintZ(out, "{d} MiB", .{bytes / (1024 * 1024)});
        }
        const mib = @as(f64, @floatFromInt(bytes)) / (1024.0 * 1024.0);
        return types.bufPrintZ(out, "{d:.1} MiB", .{mib});
    }
    if (bytes >= 1024) {
        return types.bufPrintZ(out, "{d} KiB", .{bytes / 1024});
    }
    return types.bufPrintZ(out, "{d} B", .{bytes});
}

fn formatCacheLine(l1d: u64, l1i: u64, l2: u64, l3: u64, out: []u8) []const u8 {
    var w: std.Io.Writer = .fixed(out[0 .. out.len - 1]);
    var any = false;
    var tmp: [32]u8 = undefined;
    if (l1d > 0 or l1i > 0) {
        if (l1d > 0 and l1i > 0) {
            var tmp2: [32]u8 = undefined;
            w.print("L1d {s}, L1i {s}", .{ formatBytesShort(l1d, &tmp), formatBytesShort(l1i, &tmp2) }) catch {};
        } else {
            w.print("L1 {s}", .{formatBytesShort(if (l1d > 0) l1d else l1i, &tmp)}) catch {};
        }
        any = true;
    }
    if (l2 > 0) {
        if (any) w.writeAll(", ") catch {};
        w.print("L2 {s}", .{formatBytesShort(l2, &tmp)}) catch {};
        any = true;
    }
    if (l3 > 0) {
        if (any) w.writeAll(", ") catch {};
        w.print("L3 {s}", .{formatBytesShort(l3, &tmp)}) catch {};
        any = true;
    }
    const res = w.buffered();
    out[res.len] = 0;
    return res;
}

fn logoForCpuVendor(v: Vendor) []const []const u8 {
    const amd_art = [_][]const u8{
        ":*@@@@@@@@@@@@@@@@@@@@@@",
        "  .+@@@@@@@@@@@@@@@@@@@@",
        "     +************@@@@@@",
        "   .+%            @@@@@@",
        " .+@@@            @@@@@@",
        "*@@@@@            @@@@@@",
        "@@@@@@            @@@@@@",
        "@@@@@@            @@@@@@",
        "@@@@@@*********:  =%@@@@",
        "@@@@@@@@@@@@#-      -#@@",
        "@@@@@@@@@@*:          :*",
    };
    const intel_art = [_][]const u8{
        "@@=            **-             =@@",
        "               @@=             =@@",
        "**- **=+*@#*:  @@#*-  -*#%*+:  =@@",
        "@@= @@%-::=@@- @@+:.:%%-:::*@+ =@@",
        "@@= @@+    *@= @@=  *@%****#@@.=@@",
        "@@= @@=    *@= #@#:.-@#:  .-:  =@@",
        "@@= @@=    *@= .*@@= :+%@@@#+. =@@",
    };
    const generic_art = [_][]const u8{
        "   +--+--+--+--+--+   ",
        " .-+==============+-. ",
        " | |  ..........  | | ",
        " | |  :  CPU   :  | | ",
        " | |  :........:  | | ",
        " '-+==============+-' ",
        "   +--+--+--+--+--+   ",
    };
    return switch (v) {
        .amd => &amd_art,
        .intel => &intel_art,
        else => &generic_art,
    };
}

fn logoForGpuVendor(v: Vendor) []const []const u8 {
    const nvidia_art = [_][]const u8{
        "         :-=+===+*%@@@@@@@@@@@@@@@",
        "     :+*@*=--***=: .-*@@@@@@@@@@@@",
        "  :+%%+: .:=====*@%+: .+%@@@@@@@@@",
        ":#@%+ .-#%*===:   =#@*. .+@@@@@@@@",
        "-@@#  *@@.  :@@* .*@@+  .*@@@@@@@@",
        " =@@*  #@#. :@@@%@@*. :#@@#-+%@@@@",
        "  :%@#: -#@+=%@#*- .+%@@+.    :%@@",
        "   .=%@*: :-+====*#@%+:    :+*@@@@",
        "      -*%#*==**===-.  :-=*%@@@@@@@",
        "         :-=+::===**@@@@@@@@@@@@@@",
        "            :@@@@@@@@@@@@@@@@@@@@@",
    };
    const amd_art = [_][]const u8{
        ":*@@@@@@@@@@@@@@@@@@@@@@",
        "  .+@@@@@@@@@@@@@@@@@@@@",
        "     +************@@@@@@",
        "   .+%            @@@@@@",
        " .+@@@            @@@@@@",
        "*@@@@@            @@@@@@",
        "@@@@@@            @@@@@@",
        "@@@@@@            @@@@@@",
        "@@@@@@*********:  =%@@@@",
        "@@@@@@@@@@@@#-      -#@@",
        "@@@@@@@@@@*:          :*",
    };
    const intel_art = [_][]const u8{
        "@@=            **-             =@@",
        "               @@=             =@@",
        "**- **=+*@#*:  @@#*-  -*#%*+:  =@@",
        "@@= @@%-::=@@- @@+:.:%%-:::*@+ =@@",
        "@@= @@+    *@= @@=  *@%****#@@.=@@",
        "@@= @@=    *@= #@#:.-@#:  .-:  =@@",
        "@@= @@=    *@= .*@@= :+%@@@#+. =@@",
    };
    const generic_art = [_][]const u8{
        " .--------------------. ",
        " |  .-.     .-.   ::: | ",
        " | ( @ )   ( @ )  ::: | ",
        " |  `-'     `-'   ::: | ",
        " '--------------------' ",
        "   ||||||||||||||||||   ",
    };
    return switch (v) {
        .nvidia => &nvidia_art,
        .amd => &amd_art,
        .intel => &intel_art,
        else => &generic_art,
    };
}

fn visibleWidthAscii(s: []const u8) usize {
    var w: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        if ((s[i] & 0xC0) != 0x80) w += 1;
        i += 1;
    }
    return w;
}

fn parseVendorLogo(raw: []const u8) ?Vendor {
    var buf: [32]u8 = undefined;
    if (raw.len == 0 or raw.len > buf.len) return null;
    for (raw, 0..) |ch, i| {
        buf[i] = std.ascii.toLower(ch);
    }
    const low = buf[0..raw.len];
    if (std.mem.eql(u8, low, "amd") or std.mem.eql(u8, low, "radeon")) return .amd;
    if (std.mem.eql(u8, low, "intel") or std.mem.eql(u8, low, "arc")) return .intel;
    if (std.mem.eql(u8, low, "nvidia") or std.mem.eql(u8, low, "geforce")) return .nvidia;
    if (std.mem.eql(u8, low, "apple")) return .apple;
    if (std.mem.eql(u8, low, "generic") or std.mem.eql(u8, low, "cpu") or std.mem.eql(u8, low, "gpu")) return .unknown;
    return null;
}

fn loadHwLogo(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    default_vendor: Vendor,
    is_gpu: bool,
    logo_lines: []types.LogoLine,
    color_out: []u8,
) usize {
    if (!settings.show_logo) {
        types.copyZ(color_out, default_vendor.color());
        return 0;
    }

    const req = types.cstrSlice(&settings.logo);
    var use_vendor = default_vendor;

    if (req.len > 0 and !std.mem.eql(u8, req, "auto")) {
        if (parseVendorLogo(req)) |pv| {
            use_vendor = pv;
        } else {
            const loaded = logo.loadLogo(gpa, settings, req, logo_lines);
            if (loaded > 0) {
                logo.logoMainColor(gpa, settings, req, color_out);
                if (color_out[0] == 0) types.copyZ(color_out, default_vendor.color());
                return loaded;
            }
        }
    }

    types.copyZ(color_out, use_vendor.color());
    if (use_vendor == .apple) {
        var tmp_s = settings.*;
        types.copyZ(&tmp_s.logo, "apple");
        if (settings.logo_color_spec[0] == 0) {
            types.copyZ(&tmp_s.logo_color_spec, "97");
        }
        return logo.loadLogo(gpa, &tmp_s, "apple", logo_lines);
    }

    if (use_vendor == .intel) {
        types.copyZ(color_out, "38;2;0;199;253");
        const art = if (is_gpu) logoForGpuVendor(use_vendor) else logoForCpuVendor(use_vendor);
        var count: usize = 0;
        for (art, 0..) |raw, idx| {
            if (count >= logo_lines.len) break;
            if (idx == 0 and raw.len >= 3) {
                _ = types.bufPrintZ(&logo_lines[count].text, "\x1b[38;2;0;199;253m{s}\x1b[97m{s}\x1b[0m", .{ raw[0..3], raw[3..] });
            } else {
                _ = types.bufPrintZ(&logo_lines[count].text, "\x1b[97m{s}\x1b[0m", .{raw});
            }
            logo_lines[count].visible_len = visibleWidthAscii(raw);
            count += 1;
        }
        return count;
    }

    const art = if (is_gpu) logoForGpuVendor(use_vendor) else logoForCpuVendor(use_vendor);
    return buildLogoLines(art, types.cstrSlice(color_out), logo_lines);
}

fn buildLogoLines(art: []const []const u8, color_code: []const u8, out: []types.LogoLine) usize {
    var count: usize = 0;
    for (art) |raw| {
        if (count >= out.len) break;
        _ = types.bufPrintZ(&out[count].text, "\x1b[{s}m{s}\x1b[0m", .{ color_code, raw });
        out[count].visible_len = visibleWidthAscii(raw);
        count += 1;
    }
    return count;
}

fn addKv(lines: []types.InfoLine, count: *usize, key_color: []const u8, sep: []const u8, key: []const u8, val: []const u8) void {
    if (val.len == 0 or count.* >= lines.len) return;
    _ = types.bufPrintZ(&lines[count.*].text, "\x1b[{s}m{s}\x1b[0m{s}{s}", .{ key_color, key, sep, val });
    count.* += 1;
}

fn appendFeature(buf: []u8, pos: *usize, name: []const u8) void {
    if (pos.* > 0) {
        if (pos.* + 2 >= buf.len) return;
        buf[pos.*] = ' ';
        pos.* += 1;
    }
    const n = @min(name.len, buf.len - 1 - pos.*);
    if (n == 0) return;
    @memcpy(buf[pos.* .. pos.* + n], name[0..n]);
    pos.* += n;
    buf[pos.*] = 0;
}

fn sysctlStrMac(name: [*:0]const u8, out: []u8) bool {
    if (comptime os_tag != .macos) return false;
    const c = struct {
        extern "c" fn sysctlbyname(name: [*:0]const u8, oldp: ?*anyopaque, oldlenp: ?*usize, newp: ?*anyopaque, newlen: usize) c_int;
    };
    var len: usize = out.len - 1;
    if (c.sysctlbyname(name, out.ptr, &len, null, 0) != 0) return false;
    const n = @min(len, out.len - 1);
    out[n] = 0;
    const trimmed = std.mem.trim(u8, types.cstrSlice(out), " \t\r\n");
    types.copyZ(out, trimmed);
    return trimmed.len > 0;
}

fn sysctlU64Mac(name: [*:0]const u8) ?u64 {
    if (comptime os_tag != .macos) return null;
    const c = struct {
        extern "c" fn sysctlbyname(name: [*:0]const u8, oldp: ?*anyopaque, oldlenp: ?*usize, newp: ?*anyopaque, newlen: usize) c_int;
    };
    var val: u64 = 0;
    var len: usize = @sizeOf(u64);
    if (c.sysctlbyname(name, &val, &len, null, 0) != 0) return null;
    if (len == @sizeOf(u32)) return std.mem.readInt(u32, std.mem.asBytes(&val)[0..4], .little);
    if (len < @sizeOf(u64)) return null;
    return val;
}

const CpuInfo = struct {
    model: [128]u8 = @splat(0),
    vendor: Vendor = .unknown,
    arch: [64]u8 = @splat(0),
    family: u32 = 0,
    model_id: u32 = 0,
    stepping: u32 = 0,
    has_fms: bool = false,
    phys_cores: u32 = 0,
    log_cores: u32 = 0,
    freq_mhz: f64 = 0.0,
    max_freq_mhz: f64 = 0.0,
    l1d: u64 = 0,
    l1i: u64 = 0,
    l2: u64 = 0,
    l3: u64 = 0,
    features: [192]u8 = @splat(0),
};

fn fillCpuid(info: *CpuInfo) void {
    if (comptime builtin.cpu.arch != .x86_64) return;
    const r0 = cpuid(0, 0);
    var vbuf: [12]u8 = undefined;
    std.mem.writeInt(u32, vbuf[0..4], r0.ebx, .little);
    std.mem.writeInt(u32, vbuf[4..8], r0.edx, .little);
    std.mem.writeInt(u32, vbuf[8..12], r0.ecx, .little);
    const v = detectVendor(&vbuf);
    if (v != .unknown) info.vendor = v;

    if (r0.eax >= 1) {
        const r1 = cpuid(1, 0);
        const base_family = (r1.eax >> 8) & 0xf;
        const base_model = (r1.eax >> 4) & 0xf;
        const stepping = r1.eax & 0xf;
        const ext_family = (r1.eax >> 20) & 0xff;
        const ext_model = (r1.eax >> 16) & 0xf;
        const family = if (base_family == 0xf) base_family + ext_family else base_family;
        const model = if (base_family == 0x6 or base_family == 0xf) (ext_model << 4) | base_model else base_model;
        info.family = family;
        info.model_id = model;
        info.stepping = stepping;
        info.has_fms = true;

        const ma = x86Microarch(info.vendor, family, model);
        if (ma.len > 0) types.copyZ(&info.arch, ma);

        var fpos: usize = 0;
        if ((r1.ecx & (1 << 20)) != 0) appendFeature(&info.features, &fpos, "SSE4.2");
        if ((r1.ecx & (1 << 25)) != 0) appendFeature(&info.features, &fpos, "AES-NI");
        if ((r1.ecx & (1 << 28)) != 0) appendFeature(&info.features, &fpos, "AVX");
        if ((r1.ecx & (1 << 12)) != 0) appendFeature(&info.features, &fpos, "FMA");
        if ((r1.ecx & (1 << 29)) != 0) appendFeature(&info.features, &fpos, "F16C");

        if (r0.eax >= 7) {
            const r7 = cpuid(7, 0);
            if ((r7.ebx & (1 << 5)) != 0) appendFeature(&info.features, &fpos, "AVX2");
            if ((r7.ebx & (1 << 8)) != 0) appendFeature(&info.features, &fpos, "BMI2");
            if ((r7.ebx & (1 << 29)) != 0) appendFeature(&info.features, &fpos, "SHA");
            if ((r7.ebx & (1 << 16)) != 0) appendFeature(&info.features, &fpos, "AVX-512");
        }
    }

    const rext = cpuid(0x80000000, 0);
    if (rext.eax >= 0x80000004 and info.model[0] == 0) {
        var bbuf: [48]u8 = undefined;
        for (0..3) |k| {
            const rk = cpuid(0x80000002 + @as(u32, @intCast(k)), 0);
            std.mem.writeInt(u32, bbuf[k * 16 ..][0..4], rk.eax, .little);
            std.mem.writeInt(u32, bbuf[k * 16 + 4 ..][0..4], rk.ebx, .little);
            std.mem.writeInt(u32, bbuf[k * 16 + 8 ..][0..4], rk.ecx, .little);
            std.mem.writeInt(u32, bbuf[k * 16 + 12 ..][0..4], rk.edx, .little);
        }
        types.copyZ(&info.model, std.mem.trim(u8, &bbuf, " \t\r\n\x00"));
    }
    if (info.vendor == .amd and rext.eax >= 0x80000006) {
        const r5 = cpuid(0x80000005, 0);
        if (info.l1d == 0) info.l1d = @as(u64, (r5.ecx >> 24) & 0xff) * 1024;
        if (info.l1i == 0) info.l1i = @as(u64, (r5.edx >> 24) & 0xff) * 1024;
        const r6 = cpuid(0x80000006, 0);
        if (info.l2 == 0) info.l2 = @as(u64, (r6.ecx >> 16) & 0xffff) * 1024;
        if (info.l3 == 0) {
            const l3_raw = (r6.edx >> 18) & 0x3fff;
            if (l3_raw > 0) info.l3 = @as(u64, l3_raw) * 512 * 1024;
        }
    }
}

fn parseCacheSizeBytes(raw: []const u8) u64 {
    const s = std.mem.trim(u8, raw, " \t\r\n");
    if (s.len == 0) return 0;
    var end: usize = 0;
    while (end < s.len and s[end] >= '0' and s[end] <= '9') : (end += 1) {}
    if (end == 0) return 0;
    const n = std.fmt.parseInt(u64, s[0..end], 10) catch return 0;
    if (end < s.len) {
        const unit = std.ascii.toUpper(s[end]);
        if (unit == 'K') return n * 1024;
        if (unit == 'M') return n * 1024 * 1024;
        if (unit == 'G') return n * 1024 * 1024 * 1024;
    }
    return n;
}

fn collectCpuInfo(info: *CpuInfo) void {
    info.* = .{};
    fillCpuid(info);

    if (comptime os_tag == .macos) {
        if (info.model[0] == 0) _ = sysctlStrMac("machdep.cpu.brand_string", &info.model);
        if (sysctlU64Mac("hw.physicalcpu")) |v| info.phys_cores = @intCast(v);
        if (sysctlU64Mac("hw.logicalcpu")) |v| info.log_cores = @intCast(v);
        if (sysctlU64Mac("hw.cpufrequency")) |v| info.freq_mhz = @as(f64, @floatFromInt(v)) / 1e6;
        if (sysctlU64Mac("hw.cpufrequency_max")) |v| info.max_freq_mhz = @as(f64, @floatFromInt(v)) / 1e6;
        if (sysctlU64Mac("hw.l1dcachesize")) |v| info.l1d = v;
        if (sysctlU64Mac("hw.l1icachesize")) |v| info.l1i = v;
        if (sysctlU64Mac("hw.l2cachesize")) |v| info.l2 = v;
        if (sysctlU64Mac("hw.l3cachesize")) |v| info.l3 = v;
        if (info.features[0] == 0 and comptime builtin.cpu.arch == .aarch64) {
            var fpos: usize = 0;
            if ((sysctlU64Mac("hw.optional.neon") orelse 0) != 0) appendFeature(&info.features, &fpos, "NEON");
            if ((sysctlU64Mac("hw.optional.arm.FEAT_AES") orelse 0) != 0) appendFeature(&info.features, &fpos, "AES");
            if ((sysctlU64Mac("hw.optional.arm.FEAT_SHA256") orelse 0) != 0) appendFeature(&info.features, &fpos, "SHA256");
            if ((sysctlU64Mac("hw.optional.arm.FEAT_FP16") orelse 0) != 0) appendFeature(&info.features, &fpos, "FP16");
            if ((sysctlU64Mac("hw.optional.amx_version") orelse 0) != 0) appendFeature(&info.features, &fpos, "AMX");
        }
    } else if (comptime os_tag == .linux) {
        const c = struct {
            extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
            extern "c" fn fclose(stream: *std.c.FILE) c_int;
            extern "c" fn fgets(s: [*]u8, size: c_int, stream: *std.c.FILE) ?[*]u8;
        };
        if (c.fopen("/proc/cpuinfo", "r")) |fp| {
            defer _ = c.fclose(fp);
            var line_buf: [1024]u8 = undefined;
            while (c.fgets(&line_buf, line_buf.len, fp) != null) {
                const line = types.cstrSlice(&line_buf);
                const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
                const k = std.mem.trim(u8, line[0..colon], " \t");
                const v = std.mem.trim(u8, line[colon + 1 ..], " \t\r\n");
                if (info.model[0] == 0 and (std.mem.eql(u8, k, "model name") or std.mem.eql(u8, k, "Hardware"))) {
                    types.copyZ(&info.model, v);
                } else if (info.freq_mhz == 0.0 and std.mem.eql(u8, k, "cpu MHz")) {
                    info.freq_mhz = std.fmt.parseFloat(f64, v) catch 0.0;
                } else if (info.phys_cores == 0 and std.mem.eql(u8, k, "cpu cores")) {
                    info.phys_cores = std.fmt.parseInt(u32, v, 10) catch 0;
                }
            }
        }
        var fbuf: [64]u8 = undefined;
        if (readSmallFile("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", &fbuf)) |s| {
            if (std.fmt.parseFloat(f64, s)) |khz| info.max_freq_mhz = khz / 1000.0 else |_| {}
        }
        if (readSmallFile("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq", &fbuf)) |s| {
            if (std.fmt.parseFloat(f64, s)) |khz| info.freq_mhz = khz / 1000.0 else |_| {}
        }
        for (0..4) |idx| {
            var pbuf: [160]u8 = undefined;
            var vbuf: [32]u8 = undefined;
            const lp = types.bufPrintZ(&pbuf, "/sys/devices/system/cpu/cpu0/cache/index{d}/level", .{idx});
            const lvl_s = readSmallFile(pbuf[0..lp.len :0], &vbuf) orelse continue;
            const tp = types.bufPrintZ(&pbuf, "/sys/devices/system/cpu/cpu0/cache/index{d}/type", .{idx});
            const typ_s = readSmallFile(pbuf[0..tp.len :0], &fbuf) orelse "";
            const sp = types.bufPrintZ(&pbuf, "/sys/devices/system/cpu/cpu0/cache/index{d}/size", .{idx});
            const sz_s = readSmallFile(pbuf[0..sp.len :0], &vbuf) orelse continue;
            const sz = parseCacheSizeBytes(sz_s);
            if (std.mem.eql(u8, lvl_s, "1")) {
                if (std.mem.eql(u8, typ_s, "Data")) info.l1d = sz else if (std.mem.eql(u8, typ_s, "Instruction")) info.l1i = sz;
            } else if (std.mem.eql(u8, lvl_s, "2")) {
                info.l2 = sz;
            } else if (std.mem.eql(u8, lvl_s, "3")) {
                info.l3 = sz;
            }
        }
        if (std.Thread.getCpuCount()) |n| info.log_cores = @intCast(n) else |_| {}
    } else if (comptime util.is_bsd) {
        if (comptime os_tag == .freebsd or os_tag == .netbsd or os_tag == .dragonfly) {
            var len: usize = info.model.len - 1;
            if (info.model[0] == 0 and std.c.sysctlbyname("hw.model", &info.model, &len, null, 0) == 0) {
                info.model[@min(len, info.model.len - 1)] = 0;
            }
            var ncpu: i32 = 0;
            var nlen: usize = @sizeOf(i32);
            if (std.c.sysctlbyname("hw.ncpu", &ncpu, &nlen, null, 0) == 0 and ncpu > 0) {
                info.log_cores = @intCast(ncpu);
            }
            var freq: i32 = 0;
            var flen: usize = @sizeOf(i32);
            if (std.c.sysctlbyname("dev.cpu.0.freq", &freq, &flen, null, 0) == 0 and freq > 0) {
                info.freq_mhz = @floatFromInt(freq);
            }
        }
    }

    if (info.log_cores == 0) {
        if (std.Thread.getCpuCount()) |n| info.log_cores = @intCast(n) else |_| {}
    }
    if (info.vendor == .unknown) {
        info.vendor = detectVendor(types.cstrSlice(&info.model));
    }
    if (info.arch[0] == 0 and info.vendor == .apple) {
        const aa = appleCpuArch(types.cstrSlice(&info.model));
        if (aa.len > 0) types.copyZ(&info.arch, aa);
    }
}

pub fn runCpu(gpa: std.mem.Allocator, settings: *const types.Settings) u8 {
    var info = CpuInfo{};
    collectCpuInfo(&info);

    const lines = gpa.alloc(types.InfoLine, 16) catch return 1;
    defer gpa.free(lines);
    const logo_lines = gpa.alloc(types.LogoLine, 64) catch return 1;
    defer gpa.free(logo_lines);

    var key_color_buf: [32]u8 = @splat(0);
    const logo_count = loadHwLogo(gpa, settings, info.vendor, false, logo_lines, &key_color_buf);
    const key_color = types.cstrSlice(&key_color_buf);
    const sep_raw = types.cstrSlice(&settings.separator);
    const sep = if (sep_raw.len > 0) sep_raw else ": ";
    var count: usize = 0;
    var tmp: [192]u8 = undefined;

    addKv(lines, &count, key_color, sep, "model", types.cstrSlice(&info.model));
    addKv(lines, &count, key_color, sep, "arch", types.cstrSlice(&info.arch));

    if (info.phys_cores > 0 and info.log_cores > 0) {
        const s = types.bufPrintZ(&tmp, "{d} cores / {d} threads", .{ info.phys_cores, info.log_cores });
        addKv(lines, &count, key_color, sep, "cores", s);
    } else if (info.log_cores > 0) {
        const s = types.bufPrintZ(&tmp, "{d} threads", .{info.log_cores});
        addKv(lines, &count, key_color, sep, "cores", s);
    }

    if (info.max_freq_mhz > 0.0 and info.freq_mhz > 0.0 and @abs(info.max_freq_mhz - info.freq_mhz) > 50.0) {
        const s = types.bufPrintZ(&tmp, "{d:.2} GHz (max {d:.2} GHz)", .{ info.freq_mhz / 1000.0, info.max_freq_mhz / 1000.0 });
        addKv(lines, &count, key_color, sep, "frequency", s);
    } else if (info.max_freq_mhz > 0.0 or info.freq_mhz > 0.0) {
        const mhz = if (info.max_freq_mhz > 0.0) info.max_freq_mhz else info.freq_mhz;
        const s = types.bufPrintZ(&tmp, "{d:.2} GHz", .{mhz / 1000.0});
        addKv(lines, &count, key_color, sep, "frequency", s);
    }

    const cache_s = formatCacheLine(info.l1d, info.l1i, info.l2, info.l3, &tmp);
    addKv(lines, &count, key_color, sep, "cache", cache_s);

    addKv(lines, &count, key_color, sep, "features", types.cstrSlice(&info.features));

    if (info.has_fms) {
        const s = types.bufPrintZ(&tmp, "{d} (model {d}, stepping {d})", .{ info.family, info.model_id, info.stepping });
        addKv(lines, &count, key_color, sep, "family", s);
    }

    return if (render_mod.renderWithHeader(settings, logo_lines[0..logo_count], lines[0..count], key_color, .{
        .left = "cpu",
        .right = info.vendor.label(),
    })) 0 else 1;
}

const GpuExtra = struct {
    vram_bytes: u64 = 0,
    vid: u16 = 0,
    did: u16 = 0,
    sub_vid: u16 = 0,
    sub_did: u16 = 0,
    rev: u8 = 0,
    has_rev: bool = false,
    pcie_cur_gen: u8 = 0,
    pcie_cur_width: u8 = 0,
    pcie_max_gen: u8 = 0,
    pcie_max_width: u8 = 0,
    pci_slot: [32]u8 = @splat(0),
    pci_id: [48]u8 = @splat(0),
    driver: [64]u8 = @splat(0),
    bus: [96]u8 = @splat(0),
    temp_c: i32 = 0,
    clock_mhz: u32 = 0,
    power_w: u32 = 0,
    gpu_cores: u32 = 0,
};

const GpuSpec = struct {
    match: []const u8,
    vid: u16,
    did: u16,
    arch: []const u8,
    chip: []const u8,
    process: []const u8,
    cores: []const u8,
    mem_type: []const u8,
    bus_bits: u16,
    tdp_w: u16,
};

fn subVendorName(vid: u16) []const u8 {
    return switch (vid) {
        0x1043 => "ASUS",
        0x1458 => "Gigabyte",
        0x1462 => "MSI",
        0x3842 => "EVGA",
        0x1569 => "Palit",
        0x19da => "ZOTAC",
        0x1da2 => "Sapphire",
        0x1682 => "XFX",
        0x148c => "PowerColor",
        0x1849 => "ASRock",
        0x196e => "PNY",
        0x10b0 => "Gainward",
        0x1771 => "Inno3D",
        0x1b4c => "GALAX",
        0x10de => "NVIDIA",
        0x1002 => "AMD",
        0x8086 => "Intel",
        0x106b => "Apple",
        else => "",
    };
}

const gpu_specs = [_]GpuSpec{
    // NVIDIA Pascal
    .{ .match = "GTX 1050 Ti", .vid = 0x10de, .did = 0x1c82, .arch = "Pascal", .chip = "GP107", .process = "14 nm", .cores = "768 CUDA", .mem_type = "GDDR5", .bus_bits = 128, .tdp_w = 75 },
    .{ .match = "GTX 1050", .vid = 0x10de, .did = 0x1c81, .arch = "Pascal", .chip = "GP107", .process = "14 nm", .cores = "640 CUDA", .mem_type = "GDDR5", .bus_bits = 128, .tdp_w = 75 },
    .{ .match = "GTX 1060", .vid = 0x10de, .did = 0x1c03, .arch = "Pascal", .chip = "GP106", .process = "16 nm", .cores = "1280 CUDA", .mem_type = "GDDR5", .bus_bits = 192, .tdp_w = 120 },
    .{ .match = "GTX 1070 Ti", .vid = 0x10de, .did = 0x1b82, .arch = "Pascal", .chip = "GP104", .process = "16 nm", .cores = "2432 CUDA", .mem_type = "GDDR5", .bus_bits = 256, .tdp_w = 180 },
    .{ .match = "GTX 1070", .vid = 0x10de, .did = 0x1b81, .arch = "Pascal", .chip = "GP104", .process = "16 nm", .cores = "1920 CUDA", .mem_type = "GDDR5", .bus_bits = 256, .tdp_w = 150 },
    .{ .match = "GTX 1080 Ti", .vid = 0x10de, .did = 0x1b06, .arch = "Pascal", .chip = "GP102", .process = "16 nm", .cores = "3584 CUDA", .mem_type = "GDDR5X", .bus_bits = 352, .tdp_w = 250 },
    .{ .match = "GTX 1080", .vid = 0x10de, .did = 0x1b80, .arch = "Pascal", .chip = "GP104", .process = "16 nm", .cores = "2560 CUDA", .mem_type = "GDDR5X", .bus_bits = 256, .tdp_w = 180 },
    // NVIDIA Turing
    .{ .match = "GTX 1650 SUPER", .vid = 0x10de, .did = 0x2187, .arch = "Turing", .chip = "TU116", .process = "12 nm", .cores = "1280 CUDA", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 100 },
    .{ .match = "GTX 1650", .vid = 0x10de, .did = 0x1f82, .arch = "Turing", .chip = "TU117", .process = "12 nm", .cores = "896 CUDA", .mem_type = "GDDR5", .bus_bits = 128, .tdp_w = 75 },
    .{ .match = "GTX 1660 SUPER", .vid = 0x10de, .did = 0x21c4, .arch = "Turing", .chip = "TU116", .process = "12 nm", .cores = "1408 CUDA", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 125 },
    .{ .match = "GTX 1660 Ti", .vid = 0x10de, .did = 0x2182, .arch = "Turing", .chip = "TU116", .process = "12 nm", .cores = "1536 CUDA", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 120 },
    .{ .match = "GTX 1660", .vid = 0x10de, .did = 0x2184, .arch = "Turing", .chip = "TU116", .process = "12 nm", .cores = "1408 CUDA", .mem_type = "GDDR5", .bus_bits = 192, .tdp_w = 120 },
    .{ .match = "RTX 2060 SUPER", .vid = 0x10de, .did = 0x1f06, .arch = "Turing", .chip = "TU106", .process = "12 nm", .cores = "2176 CUDA", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 175 },
    .{ .match = "RTX 2060", .vid = 0x10de, .did = 0x1f08, .arch = "Turing", .chip = "TU106", .process = "12 nm", .cores = "1920 CUDA", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 160 },
    .{ .match = "RTX 2070 SUPER", .vid = 0x10de, .did = 0x1e84, .arch = "Turing", .chip = "TU104", .process = "12 nm", .cores = "2560 CUDA", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 215 },
    .{ .match = "RTX 2070", .vid = 0x10de, .did = 0x1f02, .arch = "Turing", .chip = "TU106", .process = "12 nm", .cores = "2304 CUDA", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 175 },
    .{ .match = "RTX 2080 Ti", .vid = 0x10de, .did = 0x1e07, .arch = "Turing", .chip = "TU102", .process = "12 nm", .cores = "4352 CUDA", .mem_type = "GDDR6", .bus_bits = 352, .tdp_w = 250 },
    .{ .match = "RTX 2080 SUPER", .vid = 0x10de, .did = 0x1e81, .arch = "Turing", .chip = "TU104", .process = "12 nm", .cores = "3072 CUDA", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 250 },
    .{ .match = "RTX 2080", .vid = 0x10de, .did = 0x1e87, .arch = "Turing", .chip = "TU104", .process = "12 nm", .cores = "2944 CUDA", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 215 },
    // NVIDIA Ampere
    .{ .match = "RTX 3060 Ti", .vid = 0x10de, .did = 0x2486, .arch = "Ampere", .chip = "GA104", .process = "8 nm", .cores = "4864 CUDA", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 200 },
    .{ .match = "RTX 3060", .vid = 0x10de, .did = 0x2503, .arch = "Ampere", .chip = "GA106", .process = "8 nm", .cores = "3584 CUDA", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 170 },
    .{ .match = "RTX 3070 Ti", .vid = 0x10de, .did = 0x2482, .arch = "Ampere", .chip = "GA104", .process = "8 nm", .cores = "6144 CUDA", .mem_type = "GDDR6X", .bus_bits = 256, .tdp_w = 290 },
    .{ .match = "RTX 3070", .vid = 0x10de, .did = 0x2484, .arch = "Ampere", .chip = "GA104", .process = "8 nm", .cores = "5888 CUDA", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 220 },
    .{ .match = "RTX 3080 Ti", .vid = 0x10de, .did = 0x2208, .arch = "Ampere", .chip = "GA102", .process = "8 nm", .cores = "10240 CUDA", .mem_type = "GDDR6X", .bus_bits = 384, .tdp_w = 350 },
    .{ .match = "RTX 3080", .vid = 0x10de, .did = 0x2206, .arch = "Ampere", .chip = "GA102", .process = "8 nm", .cores = "8704 CUDA", .mem_type = "GDDR6X", .bus_bits = 320, .tdp_w = 320 },
    .{ .match = "RTX 3090 Ti", .vid = 0x10de, .did = 0x2203, .arch = "Ampere", .chip = "GA102", .process = "8 nm", .cores = "10752 CUDA", .mem_type = "GDDR6X", .bus_bits = 384, .tdp_w = 450 },
    .{ .match = "RTX 3090", .vid = 0x10de, .did = 0x2204, .arch = "Ampere", .chip = "GA102", .process = "8 nm", .cores = "10496 CUDA", .mem_type = "GDDR6X", .bus_bits = 384, .tdp_w = 350 },
    // NVIDIA Ada Lovelace
    .{ .match = "RTX 4060 Ti", .vid = 0x10de, .did = 0x2803, .arch = "Ada Lovelace", .chip = "AD106", .process = "4 nm", .cores = "4352 CUDA", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 160 },
    .{ .match = "RTX 4060", .vid = 0x10de, .did = 0x2882, .arch = "Ada Lovelace", .chip = "AD107", .process = "4 nm", .cores = "3072 CUDA", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 115 },
    .{ .match = "RTX 4070 Ti SUPER", .vid = 0x10de, .did = 0x2705, .arch = "Ada Lovelace", .chip = "AD103", .process = "4 nm", .cores = "8448 CUDA", .mem_type = "GDDR6X", .bus_bits = 256, .tdp_w = 285 },
    .{ .match = "RTX 4070 SUPER", .vid = 0x10de, .did = 0x2783, .arch = "Ada Lovelace", .chip = "AD104", .process = "4 nm", .cores = "7168 CUDA", .mem_type = "GDDR6X", .bus_bits = 192, .tdp_w = 220 },
    .{ .match = "RTX 4070 Ti", .vid = 0x10de, .did = 0x2782, .arch = "Ada Lovelace", .chip = "AD104", .process = "4 nm", .cores = "7680 CUDA", .mem_type = "GDDR6X", .bus_bits = 192, .tdp_w = 285 },
    .{ .match = "RTX 4070", .vid = 0x10de, .did = 0x2786, .arch = "Ada Lovelace", .chip = "AD104", .process = "4 nm", .cores = "5888 CUDA", .mem_type = "GDDR6X", .bus_bits = 192, .tdp_w = 200 },
    .{ .match = "RTX 4080 SUPER", .vid = 0x10de, .did = 0x2702, .arch = "Ada Lovelace", .chip = "AD103", .process = "4 nm", .cores = "10240 CUDA", .mem_type = "GDDR6X", .bus_bits = 256, .tdp_w = 320 },
    .{ .match = "RTX 4080", .vid = 0x10de, .did = 0x2704, .arch = "Ada Lovelace", .chip = "AD103", .process = "4 nm", .cores = "9728 CUDA", .mem_type = "GDDR6X", .bus_bits = 256, .tdp_w = 320 },
    .{ .match = "RTX 4090", .vid = 0x10de, .did = 0x2684, .arch = "Ada Lovelace", .chip = "AD102", .process = "4 nm", .cores = "16384 CUDA", .mem_type = "GDDR6X", .bus_bits = 384, .tdp_w = 450 },
    // NVIDIA Blackwell
    .{ .match = "RTX 5050", .vid = 0x10de, .did = 0x2d83, .arch = "Blackwell", .chip = "GB207", .process = "4 nm", .cores = "2560 CUDA", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 130 },
    .{ .match = "RTX 5060 Ti", .vid = 0x10de, .did = 0x2d04, .arch = "Blackwell", .chip = "GB206", .process = "4 nm", .cores = "4608 CUDA", .mem_type = "GDDR7", .bus_bits = 128, .tdp_w = 180 },
    .{ .match = "RTX 5060", .vid = 0x10de, .did = 0x2d05, .arch = "Blackwell", .chip = "GB206", .process = "4 nm", .cores = "3840 CUDA", .mem_type = "GDDR7", .bus_bits = 128, .tdp_w = 150 },
    .{ .match = "RTX 5070 Ti", .vid = 0x10de, .did = 0x2c05, .arch = "Blackwell", .chip = "GB203", .process = "4 nm", .cores = "8960 CUDA", .mem_type = "GDDR7", .bus_bits = 256, .tdp_w = 300 },
    .{ .match = "RTX 5070", .vid = 0x10de, .did = 0x2f04, .arch = "Blackwell", .chip = "GB205", .process = "4 nm", .cores = "6144 CUDA", .mem_type = "GDDR7", .bus_bits = 192, .tdp_w = 250 },
    .{ .match = "RTX 5080", .vid = 0x10de, .did = 0x2c02, .arch = "Blackwell", .chip = "GB203", .process = "4 nm", .cores = "10752 CUDA", .mem_type = "GDDR7", .bus_bits = 256, .tdp_w = 360 },
    .{ .match = "RTX 5090", .vid = 0x10de, .did = 0x2b85, .arch = "Blackwell", .chip = "GB202", .process = "4 nm", .cores = "21760 CUDA", .mem_type = "GDDR7", .bus_bits = 512, .tdp_w = 575 },
    // AMD Polaris / RDNA 1-4
    .{ .match = "RX 580", .vid = 0x1002, .did = 0x67df, .arch = "Polaris 20", .chip = "Ellesmere", .process = "14 nm", .cores = "2304 shaders", .mem_type = "GDDR5", .bus_bits = 256, .tdp_w = 185 },
    .{ .match = "RX 570", .vid = 0x1002, .did = 0x67df, .arch = "Polaris 20", .chip = "Ellesmere", .process = "14 nm", .cores = "2048 shaders", .mem_type = "GDDR5", .bus_bits = 256, .tdp_w = 150 },
    .{ .match = "RX 5700 XT", .vid = 0x1002, .did = 0x731f, .arch = "RDNA 1", .chip = "Navi 10", .process = "7 nm", .cores = "2560 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 225 },
    .{ .match = "RX 5700", .vid = 0x1002, .did = 0x731f, .arch = "RDNA 1", .chip = "Navi 10", .process = "7 nm", .cores = "2304 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 180 },
    .{ .match = "RX 5600 XT", .vid = 0x1002, .did = 0x731f, .arch = "RDNA 1", .chip = "Navi 10", .process = "7 nm", .cores = "2304 shaders", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 150 },
    .{ .match = "RX 6600 XT", .vid = 0x1002, .did = 0x73ff, .arch = "RDNA 2", .chip = "Navi 23", .process = "7 nm", .cores = "2048 shaders", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 160 },
    .{ .match = "RX 6600", .vid = 0x1002, .did = 0x73ff, .arch = "RDNA 2", .chip = "Navi 23", .process = "7 nm", .cores = "1792 shaders", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 132 },
    .{ .match = "RX 6700 XT", .vid = 0x1002, .did = 0x73df, .arch = "RDNA 2", .chip = "Navi 22", .process = "7 nm", .cores = "2560 shaders", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 230 },
    .{ .match = "RX 6800 XT", .vid = 0x1002, .did = 0x73bf, .arch = "RDNA 2", .chip = "Navi 21", .process = "7 nm", .cores = "4608 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 300 },
    .{ .match = "RX 6800", .vid = 0x1002, .did = 0x73bf, .arch = "RDNA 2", .chip = "Navi 21", .process = "7 nm", .cores = "3840 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 250 },
    .{ .match = "RX 6900 XT", .vid = 0x1002, .did = 0x73bf, .arch = "RDNA 2", .chip = "Navi 21", .process = "7 nm", .cores = "5120 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 300 },
    .{ .match = "RX 7600", .vid = 0x1002, .did = 0x7480, .arch = "RDNA 3", .chip = "Navi 33", .process = "6 nm", .cores = "2048 shaders", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 165 },
    .{ .match = "RX 7700 XT", .vid = 0x1002, .did = 0x747e, .arch = "RDNA 3", .chip = "Navi 32", .process = "5 nm", .cores = "3456 shaders", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 245 },
    .{ .match = "RX 7800 XT", .vid = 0x1002, .did = 0x747e, .arch = "RDNA 3", .chip = "Navi 32", .process = "5 nm", .cores = "3840 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 263 },
    .{ .match = "RX 7900 XTX", .vid = 0x1002, .did = 0x744c, .arch = "RDNA 3", .chip = "Navi 31", .process = "5 nm", .cores = "6144 shaders", .mem_type = "GDDR6", .bus_bits = 384, .tdp_w = 355 },
    .{ .match = "RX 7900 XT", .vid = 0x1002, .did = 0x744c, .arch = "RDNA 3", .chip = "Navi 31", .process = "5 nm", .cores = "5376 shaders", .mem_type = "GDDR6", .bus_bits = 320, .tdp_w = 315 },
    .{ .match = "RX 7900 GRE", .vid = 0x1002, .did = 0x744c, .arch = "RDNA 3", .chip = "Navi 31", .process = "5 nm", .cores = "5120 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 260 },
    .{ .match = "RX 9070 XT", .vid = 0x1002, .did = 0x7550, .arch = "RDNA 4", .chip = "Navi 48", .process = "4 nm", .cores = "4096 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 304 },
    .{ .match = "RX 9070", .vid = 0x1002, .did = 0x7550, .arch = "RDNA 4", .chip = "Navi 48", .process = "4 nm", .cores = "3584 shaders", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 220 },
    .{ .match = "RX 9060 XT", .vid = 0x1002, .did = 0x7590, .arch = "RDNA 4", .chip = "Navi 44", .process = "4 nm", .cores = "2048 shaders", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 160 },
    .{ .match = "RX 9060", .vid = 0x1002, .did = 0x7590, .arch = "RDNA 4", .chip = "Navi 44", .process = "4 nm", .cores = "1792 shaders", .mem_type = "GDDR6", .bus_bits = 128, .tdp_w = 132 },
    // Intel Arc
    .{ .match = "Arc A380", .vid = 0x8086, .did = 0x56a5, .arch = "Alchemist", .chip = "DG2-128", .process = "6 nm", .cores = "128 EU (1024 shading)", .mem_type = "GDDR6", .bus_bits = 96, .tdp_w = 75 },
    .{ .match = "Arc A580", .vid = 0x8086, .did = 0x56a2, .arch = "Alchemist", .chip = "DG2-512", .process = "6 nm", .cores = "3072 shading", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 185 },
    .{ .match = "Arc A750", .vid = 0x8086, .did = 0x56a1, .arch = "Alchemist", .chip = "DG2-512", .process = "6 nm", .cores = "3584 shading", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 225 },
    .{ .match = "Arc A770", .vid = 0x8086, .did = 0x56a0, .arch = "Alchemist", .chip = "DG2-512", .process = "6 nm", .cores = "4096 shading", .mem_type = "GDDR6", .bus_bits = 256, .tdp_w = 225 },
    .{ .match = "Arc B580", .vid = 0x8086, .did = 0xe20b, .arch = "Battlemage", .chip = "BMG-G21", .process = "5 nm", .cores = "2560 shading", .mem_type = "GDDR6", .bus_bits = 192, .tdp_w = 190 },
    .{ .match = "Arc B570", .vid = 0x8086, .did = 0xe20c, .arch = "Battlemage", .chip = "BMG-G21", .process = "5 nm", .cores = "2304 shading", .mem_type = "GDDR6", .bus_bits = 160, .tdp_w = 150 },
    // Apple Silicon (ordered Ultra -> Max -> Pro -> base for substring matching)
    .{ .match = "Apple M6", .vid = 0x106b, .did = 0, .arch = "Apple AGX G18", .chip = "M6", .process = "2 nm", .cores = "12 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M5 Ultra", .vid = 0x106b, .did = 0, .arch = "Apple AGX G17", .chip = "M5 Ultra", .process = "3 nm", .cores = "64-80 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M5 Max", .vid = 0x106b, .did = 0, .arch = "Apple AGX G17", .chip = "M5 Max", .process = "3 nm", .cores = "32-40 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M5 Pro", .vid = 0x106b, .did = 0, .arch = "Apple AGX G17", .chip = "M5 Pro", .process = "3 nm", .cores = "16-20 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M5", .vid = 0x106b, .did = 0, .arch = "Apple AGX G17", .chip = "M5", .process = "3 nm", .cores = "8-10 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M4 Max", .vid = 0x106b, .did = 0, .arch = "Apple AGX G16", .chip = "M4 Max", .process = "3 nm", .cores = "32-40 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M4 Pro", .vid = 0x106b, .did = 0, .arch = "Apple AGX G16", .chip = "M4 Pro", .process = "3 nm", .cores = "16-20 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M4", .vid = 0x106b, .did = 0, .arch = "Apple AGX G16", .chip = "M4", .process = "3 nm", .cores = "8-10 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M3 Ultra", .vid = 0x106b, .did = 0, .arch = "Apple AGX G15", .chip = "M3 Ultra", .process = "3 nm", .cores = "60-80 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M3 Max", .vid = 0x106b, .did = 0, .arch = "Apple AGX G15", .chip = "M3 Max", .process = "3 nm", .cores = "30-40 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M3 Pro", .vid = 0x106b, .did = 0, .arch = "Apple AGX G15", .chip = "M3 Pro", .process = "3 nm", .cores = "14-18 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M3", .vid = 0x106b, .did = 0, .arch = "Apple AGX G15", .chip = "M3", .process = "3 nm", .cores = "8-10 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M2 Ultra", .vid = 0x106b, .did = 0, .arch = "Apple AGX G14", .chip = "M2 Ultra", .process = "5 nm", .cores = "60-76 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M2 Max", .vid = 0x106b, .did = 0, .arch = "Apple AGX G14", .chip = "M2 Max", .process = "5 nm", .cores = "30-38 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M2 Pro", .vid = 0x106b, .did = 0, .arch = "Apple AGX G14", .chip = "M2 Pro", .process = "5 nm", .cores = "16-19 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M2", .vid = 0x106b, .did = 0, .arch = "Apple AGX G14", .chip = "M2", .process = "5 nm", .cores = "8-10 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M1 Ultra", .vid = 0x106b, .did = 0, .arch = "Apple AGX G13", .chip = "M1 Ultra", .process = "5 nm", .cores = "48-64 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M1 Max", .vid = 0x106b, .did = 0, .arch = "Apple AGX G13", .chip = "M1 Max", .process = "5 nm", .cores = "24-32 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M1 Pro", .vid = 0x106b, .did = 0, .arch = "Apple AGX G13", .chip = "M1 Pro", .process = "5 nm", .cores = "14-16 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
    .{ .match = "Apple M1", .vid = 0x106b, .did = 0, .arch = "Apple AGX G13", .chip = "M1", .process = "5 nm", .cores = "7-8 cores", .mem_type = "Unified", .bus_bits = 0, .tdp_w = 0 },
};

fn isVariantQualifier(tok: []const u8) bool {
    const quals = [_][]const u8{
        "ti",  "super", "xt",    "xtx", "gre",    "se",     "le", "gt", "gts",
        "pro", "max",   "ultra", "m",   "laptop", "mobile",
    };
    for (quals) |q| {
        if (util.eqlInsensitive(tok, q)) return true;
    }
    return false;
}

fn matchModelToken(model: []const u8, pattern: []const u8) bool {
    if (pattern.len == 0 or model.len < pattern.len) return false;
    var i: usize = 0;
    while (i + pattern.len <= model.len) : (i += 1) {
        var matched = true;
        for (0..pattern.len) |j| {
            if (std.ascii.toLower(model[i + j]) != std.ascii.toLower(pattern[j])) {
                matched = false;
                break;
            }
        }
        if (!matched) continue;
        // Require word boundaries on both sides (blocks "RX 570" matching "RX 5700").
        if (i > 0 and std.ascii.isAlphanumeric(model[i - 1])) continue;
        const end = i + pattern.len;
        if (end < model.len and std.ascii.isAlphanumeric(model[end])) continue;
        // Reject when followed by a variant qualifier token (blocks "GTX 1650" matching "GTX 1650 Ti").
        var k = end;
        while (k < model.len and (model[k] == ' ' or model[k] == '-')) : (k += 1) {}
        var t_end = k;
        while (t_end < model.len and std.ascii.isAlphanumeric(model[t_end])) : (t_end += 1) {}
        if (t_end > k and isVariantQualifier(model[k..t_end])) continue;
        return true;
    }
    return false;
}

fn lookupGpuSpec(model: []const u8, vid: u16, did: u16) ?GpuSpec {
    // Never substitute desktop specs for mobile/laptop GPUs.
    if (containsInsensitive(model, "laptop") or containsInsensitive(model, "mobile") or containsInsensitive(model, "max-q")) {
        return null;
    }
    var best: ?GpuSpec = null;
    for (gpu_specs) |sp| {
        if (matchModelToken(model, sp.match)) {
            if (best == null or sp.match.len > best.?.match.len) {
                best = sp;
            }
        }
    }
    if (best != null) return best;
    // Safe PCI ID fallback: only when (vid, did) is unique in the table AND model is missing/generic.
    if (vid != 0 and did != 0 and (model.len == 0 or std.mem.eql(u8, model, "unknown") or containsInsensitive(model, "vga") or containsInsensitive(model, "3d controller"))) {
        var found: ?GpuSpec = null;
        var count: usize = 0;
        for (gpu_specs) |sp| {
            if (sp.vid == vid and sp.did == did) {
                found = sp;
                count += 1;
            }
        }
        if (count == 1) return found;
    }
    return null;
}

fn readIoKitGpuMacos(extra: *GpuExtra) void {
    if (comptime os_tag != .macos) return;
    const c = struct {
        const RTLD_LAZY: c_int = 1;
        const kCFStringEncodingUTF8: u32 = 0x08000100;
        const kCFNumberSInt64Type: c_int = 4;
        extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
        extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
    };
    const iokit = c.dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", c.RTLD_LAZY) orelse return;
    const cf = c.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", c.RTLD_LAZY) orelse return;

    const match_sym = c.dlsym(iokit, "IOServiceMatching") orelse return;
    const get_iter_sym = c.dlsym(iokit, "IOServiceGetMatchingServices") orelse return;
    const iter_next_sym = c.dlsym(iokit, "IOIteratorNext") orelse return;
    const create_prop_sym = c.dlsym(iokit, "IORegistryEntryCreateCFProperty") orelse return;
    const obj_release_sym = c.dlsym(iokit, "IOObjectRelease") orelse return;

    const cf_release_sym = c.dlsym(cf, "CFRelease") orelse return;
    const cf_str_create_sym = c.dlsym(cf, "CFStringCreateWithCString") orelse return;
    const cf_str_type_sym = c.dlsym(cf, "CFStringGetTypeID") orelse return;
    const cf_str_get_sym = c.dlsym(cf, "CFStringGetCString") orelse return;
    const cf_get_type_sym = c.dlsym(cf, "CFGetTypeID") orelse return;
    const cf_data_type_sym = c.dlsym(cf, "CFDataGetTypeID") orelse return;
    const cf_data_len_sym = c.dlsym(cf, "CFDataGetLength") orelse return;
    const cf_data_ptr_sym = c.dlsym(cf, "CFDataGetBytePtr") orelse return;
    const cf_num_type_sym = c.dlsym(cf, "CFNumberGetTypeID") orelse return;
    const cf_num_get_sym = c.dlsym(cf, "CFNumberGetValue") orelse return;

    const ioMatching: *const fn ([*:0]const u8) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(match_sym));
    const ioGetServices: *const fn (u32, *anyopaque, *u32) callconv(.c) i32 = @ptrCast(@alignCast(get_iter_sym));
    const ioNext: *const fn (u32) callconv(.c) u32 = @ptrCast(@alignCast(iter_next_sym));
    const ioCreateProp: *const fn (u32, *anyopaque, ?*anyopaque, u32) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(create_prop_sym));
    const ioRelease: *const fn (u32) callconv(.c) i32 = @ptrCast(@alignCast(obj_release_sym));

    const cfRelease: *const fn (*anyopaque) callconv(.c) void = @ptrCast(@alignCast(cf_release_sym));
    const cfStrCreate: *const fn (?*anyopaque, [*:0]const u8, u32) callconv(.c) ?*anyopaque = @ptrCast(@alignCast(cf_str_create_sym));
    const cfStrType: *const fn () callconv(.c) c_ulong = @ptrCast(@alignCast(cf_str_type_sym));
    const cfStrGet: *const fn (*anyopaque, [*]u8, isize, u32) callconv(.c) u8 = @ptrCast(@alignCast(cf_str_get_sym));
    const cfGetType: *const fn (*anyopaque) callconv(.c) c_ulong = @ptrCast(@alignCast(cf_get_type_sym));
    const cfDataType: *const fn () callconv(.c) c_ulong = @ptrCast(@alignCast(cf_data_type_sym));
    const cfDataLen: *const fn (*anyopaque) callconv(.c) isize = @ptrCast(@alignCast(cf_data_len_sym));
    const cfDataPtr: *const fn (*anyopaque) callconv(.c) [*]const u8 = @ptrCast(@alignCast(cf_data_ptr_sym));
    const cfNumType: *const fn () callconv(.c) c_ulong = @ptrCast(@alignCast(cf_num_type_sym));
    const cfNumGet: *const fn (*anyopaque, c_int, *anyopaque) callconv(.c) u8 = @ptrCast(@alignCast(cf_num_get_sym));

    const k_class = cfStrCreate(null, "class-code", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_class);
    const k_vid = cfStrCreate(null, "vendor-id", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_vid);
    const k_did = cfStrCreate(null, "device-id", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_did);
    const k_svid = cfStrCreate(null, "subsystem-vendor-id", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_svid);
    const k_sdid = cfStrCreate(null, "subsystem-id", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_sdid);
    const k_rev = cfStrCreate(null, "revision-id", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_rev);
    const k_lstat = cfStrCreate(null, "IOPCIExpressLinkStatus", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_lstat);
    const k_lcap = cfStrCreate(null, "IOPCIExpressLinkCapabilities", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_lcap);
    const k_slot = cfStrCreate(null, "pcidebug", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_slot);
    const k_vram_mb = cfStrCreate(null, "VRAM,totalMB", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_vram_mb);
    const k_vram_sz = cfStrCreate(null, "VRAM,totalsize", c.kCFStringEncodingUTF8) orelse return;
    defer cfRelease(k_vram_sz);

    const match = ioMatching("IOPCIDevice") orelse return;
    var iter: u32 = 0;
    if (ioGetServices(0, match, &iter) != 0) return;
    defer _ = ioRelease(iter);

    const data_tid = cfDataType();
    const num_tid = cfNumType();
    const str_tid = cfStrType();

    while (true) {
        const entry = ioNext(iter);
        if (entry == 0) break;
        defer _ = ioRelease(entry);

        const cc_prop = ioCreateProp(entry, k_class, null, 0) orelse continue;
        defer cfRelease(cc_prop);
        if (cfGetType(cc_prop) != data_tid or cfDataLen(cc_prop) < 3) continue;
        const cc_bytes = cfDataPtr(cc_prop);
        if (cc_bytes[2] != 0x03) continue;

        var vid: u16 = 0;
        var did: u16 = 0;
        var svid: u16 = 0;
        var sdid: u16 = 0;
        var rev: u8 = 0;
        var has_rev = false;
        if (ioCreateProp(entry, k_vid, null, 0)) |p| {
            defer cfRelease(p);
            if (cfGetType(p) == data_tid and cfDataLen(p) >= 2) vid = std.mem.readInt(u16, cfDataPtr(p)[0..2], .little);
        }
        if (ioCreateProp(entry, k_did, null, 0)) |p| {
            defer cfRelease(p);
            if (cfGetType(p) == data_tid and cfDataLen(p) >= 2) did = std.mem.readInt(u16, cfDataPtr(p)[0..2], .little);
        }
        if (ioCreateProp(entry, k_svid, null, 0)) |p| {
            defer cfRelease(p);
            if (cfGetType(p) == data_tid and cfDataLen(p) >= 2) svid = std.mem.readInt(u16, cfDataPtr(p)[0..2], .little);
        }
        if (ioCreateProp(entry, k_sdid, null, 0)) |p| {
            defer cfRelease(p);
            if (cfGetType(p) == data_tid and cfDataLen(p) >= 2) sdid = std.mem.readInt(u16, cfDataPtr(p)[0..2], .little);
        }
        if (ioCreateProp(entry, k_rev, null, 0)) |p| {
            defer cfRelease(p);
            if (cfGetType(p) == data_tid and cfDataLen(p) >= 1) {
                rev = cfDataPtr(p)[0];
                has_rev = true;
            }
        }

        var vram: u64 = 0;
        if (ioCreateProp(entry, k_vram_mb, null, 0)) |p| {
            defer cfRelease(p);
            if (cfGetType(p) == num_tid) {
                var mb: i64 = 0;
                if (cfNumGet(p, c.kCFNumberSInt64Type, &mb) != 0 and mb > 0) {
                    vram = @as(u64, @intCast(mb)) * 1024 * 1024;
                }
            }
        }
        if (vram == 0) {
            if (ioCreateProp(entry, k_vram_sz, null, 0)) |p| {
                defer cfRelease(p);
                const tid = cfGetType(p);
                if (tid == num_tid) {
                    var sz: i64 = 0;
                    if (cfNumGet(p, c.kCFNumberSInt64Type, &sz) != 0 and sz > 0) vram = @intCast(sz);
                } else if (tid == data_tid and cfDataLen(p) >= 8) {
                    vram = std.mem.readInt(u64, cfDataPtr(p)[0..8], .little);
                } else if (tid == data_tid and cfDataLen(p) >= 4) {
                    vram = std.mem.readInt(u32, cfDataPtr(p)[0..4], .little);
                }
            }
        }

        if (vram > extra.vram_bytes or extra.pci_id[0] == 0) {
            if (vram > 0) extra.vram_bytes = vram;
            extra.vid = vid;
            extra.did = did;
            extra.sub_vid = svid;
            extra.sub_did = sdid;
            extra.rev = rev;
            extra.has_rev = has_rev;
            if (vid != 0 or did != 0) {
                if (has_rev) {
                    _ = types.bufPrintZ(&extra.pci_id, "{x:0>4}:{x:0>4} (rev {x:0>2})", .{ vid, did, rev });
                } else {
                    _ = types.bufPrintZ(&extra.pci_id, "{x:0>4}:{x:0>4}", .{ vid, did });
                }
            }
            if (ioCreateProp(entry, k_lstat, null, 0)) |p| {
                defer cfRelease(p);
                if (cfGetType(p) == num_tid) {
                    var ls: i64 = 0;
                    if (cfNumGet(p, c.kCFNumberSInt64Type, &ls) != 0 and ls > 0) {
                        const uls: u64 = @intCast(ls);
                        extra.pcie_cur_gen = @intCast(uls & 0xf);
                        extra.pcie_cur_width = @intCast((uls >> 4) & 0x3f);
                    }
                }
            }
            if (ioCreateProp(entry, k_lcap, null, 0)) |p| {
                defer cfRelease(p);
                if (cfGetType(p) == num_tid) {
                    var lc: i64 = 0;
                    if (cfNumGet(p, c.kCFNumberSInt64Type, &lc) != 0 and lc > 0) {
                        const ulc: u64 = @intCast(lc);
                        extra.pcie_max_gen = @intCast(ulc & 0xf);
                        extra.pcie_max_width = @intCast((ulc >> 4) & 0x3f);
                    }
                }
            }
            if (ioCreateProp(entry, k_slot, null, 0)) |p| {
                defer cfRelease(p);
                if (cfGetType(p) == str_tid) {
                    _ = cfStrGet(p, &extra.pci_slot, extra.pci_slot.len, c.kCFStringEncodingUTF8);
                }
            }
        }
    }

    if (cfStrCreate(null, "gpu-core-count", c.kCFStringEncodingUTF8)) |k_cores| {
        defer cfRelease(k_cores);
        if (ioMatching("IOAccelerator")) |acc_match| {
            var acc_iter: u32 = 0;
            if (ioGetServices(0, acc_match, &acc_iter) == 0) {
                defer _ = ioRelease(acc_iter);
                while (true) {
                    const entry = ioNext(acc_iter);
                    if (entry == 0) break;
                    defer _ = ioRelease(entry);
                    if (ioCreateProp(entry, k_cores, null, 0)) |p| {
                        defer cfRelease(p);
                        if (cfGetType(p) == num_tid) {
                            var cores: i64 = 0;
                            if (cfNumGet(p, c.kCFNumberSInt64Type, &cores) != 0 and cores > 0) {
                                extra.gpu_cores = @intCast(cores);
                                break;
                            }
                        }
                    }
                }
            }
        }
    }
}

fn readLinuxNvml(extra: *GpuExtra) void {
    if (comptime os_tag != .linux) return;
    const c = struct {
        const RTLD_LAZY: c_int = 1;
        extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
        extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
    };
    const h = c.dlopen("libnvidia-ml.so.1", c.RTLD_LAZY) orelse return;
    const init_sym = c.dlsym(h, "nvmlInit_v2") orelse return;
    const shut_sym = c.dlsym(h, "nvmlShutdown") orelse return;
    const dev_sym = c.dlsym(h, "nvmlDeviceGetHandleByIndex_v2") orelse return;

    const nvmlInit: *const fn () callconv(.c) c_int = @ptrCast(@alignCast(init_sym));
    const nvmlShutdown: *const fn () callconv(.c) c_int = @ptrCast(@alignCast(shut_sym));
    const nvmlGetDev: *const fn (u32, *?*anyopaque) callconv(.c) c_int = @ptrCast(@alignCast(dev_sym));

    if (nvmlInit() != 0) return;
    defer _ = nvmlShutdown();

    var dev: ?*anyopaque = null;
    if (nvmlGetDev(0, &dev) != 0 or dev == null) return;

    if (c.dlsym(h, "nvmlDeviceGetTemperature")) |s| {
        const getTemp: *const fn (*anyopaque, c_int, *u32) callconv(.c) c_int = @ptrCast(@alignCast(s));
        var t: u32 = 0;
        if (getTemp(dev.?, 0, &t) == 0 and t > 0 and t < 150) extra.temp_c = @intCast(t);
    }
    if (c.dlsym(h, "nvmlDeviceGetClockInfo")) |s| {
        const getClk: *const fn (*anyopaque, c_int, *u32) callconv(.c) c_int = @ptrCast(@alignCast(s));
        var clk: u32 = 0;
        if (getClk(dev.?, 0, &clk) == 0 and clk > 0) extra.clock_mhz = clk;
    }
    if (c.dlsym(h, "nvmlDeviceGetPowerUsage")) |s| {
        const getPwr: *const fn (*anyopaque, *u32) callconv(.c) c_int = @ptrCast(@alignCast(s));
        var mw: u32 = 0;
        if (getPwr(dev.?, &mw) == 0 and mw > 0) extra.power_w = mw / 1000;
    }
    if (c.dlsym(h, "nvmlSystemGetDriverVersion")) |s| {
        const getDrv: *const fn ([*]u8, u32) callconv(.c) c_int = @ptrCast(@alignCast(s));
        var dbuf: [64]u8 = @splat(0);
        if (getDrv(&dbuf, @intCast(dbuf.len)) == 0 and dbuf[0] != 0) {
            _ = types.bufPrintZ(&extra.driver, "nvidia {s}", .{types.cstrSlice(&dbuf)});
        }
    }
}

fn readLinuxGpuExtra(extra: *GpuExtra) void {
    if (comptime os_tag != .linux) return;
    const c = struct {
        extern "c" fn readlink(path: [*:0]const u8, buf: [*]u8, bufsiz: usize) isize;
    };
    for (0..4) |card| {
        var pbuf: [160]u8 = undefined;
        var vbuf: [64]u8 = undefined;
        var dbuf: [64]u8 = undefined;

        const vp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/vendor", .{card});
        const vendor_s = readSmallFile(pbuf[0..vp.len :0], &vbuf) orelse continue;
        const dp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/device", .{card});
        const dev_s = readSmallFile(pbuf[0..dp.len :0], &dbuf) orelse continue;

        const v_clean = if (std.mem.startsWith(u8, vendor_s, "0x")) vendor_s[2..] else vendor_s;
        const d_clean = if (std.mem.startsWith(u8, dev_s, "0x")) dev_s[2..] else dev_s;
        const vid = std.fmt.parseInt(u16, v_clean, 16) catch 0;
        const did = std.fmt.parseInt(u16, d_clean, 16) catch 0;

        if (extra.pci_id[0] == 0) {
            extra.vid = vid;
            extra.did = did;
            const rp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/revision", .{card});
            if (readSmallFile(pbuf[0..rp.len :0], &dbuf)) |rs| {
                const rc = if (std.mem.startsWith(u8, rs, "0x")) rs[2..] else rs;
                extra.rev = std.fmt.parseInt(u8, rc, 16) catch 0;
                extra.has_rev = true;
                _ = types.bufPrintZ(&extra.pci_id, "{s}:{s} (rev {x:0>2})", .{ v_clean, d_clean, extra.rev });
            } else {
                _ = types.bufPrintZ(&extra.pci_id, "{s}:{s}", .{ v_clean, d_clean });
            }
        }

        const svp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/subsystem_vendor", .{card});
        if (readSmallFile(pbuf[0..svp.len :0], &vbuf)) |svs| {
            const svc = if (std.mem.startsWith(u8, svs, "0x")) svs[2..] else svs;
            if (extra.sub_vid == 0) extra.sub_vid = std.fmt.parseInt(u16, svc, 16) catch 0;
        }
        const sdp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/subsystem_device", .{card});
        if (readSmallFile(pbuf[0..sdp.len :0], &dbuf)) |sds| {
            const sdc = if (std.mem.startsWith(u8, sds, "0x")) sds[2..] else sds;
            if (extra.sub_did == 0) extra.sub_did = std.fmt.parseInt(u16, sdc, 16) catch 0;
        }

        const mp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/mem_info_vram_total", .{card});
        if (readSmallFile(pbuf[0..mp.len :0], &vbuf)) |ms| {
            if (std.fmt.parseInt(u64, ms, 10)) |b| {
                if (b > extra.vram_bytes) extra.vram_bytes = b;
            } else |_| {}
        }

        const lnp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/driver", .{card});
        var link_buf: [256]u8 = undefined;
        const rn = c.readlink(pbuf[0..lnp.len :0], &link_buf, link_buf.len);
        if (rn > 0 and extra.driver[0] == 0) {
            types.copyZ(&extra.driver, util.basename(link_buf[0..@intCast(rn)]));
        }

        var speed_buf: [32]u8 = undefined;
        var width_buf: [32]u8 = undefined;
        const sp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/current_link_speed", .{card});
        const wp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/current_link_width", .{card});
        const speed_opt = readSmallFile(pbuf[0..sp.len :0], &speed_buf);
        const width_opt = readSmallFile(pbuf[0..wp.len :0], &width_buf);
        if (speed_opt != null and width_opt != null and extra.bus[0] == 0) {
            _ = types.bufPrintZ(&extra.bus, "PCIe {s} x{s}", .{ speed_opt.?, width_opt.? });
        }

        if (extra.temp_c == 0) {
            for (0..8) |hw| {
                const tp = types.bufPrintZ(&pbuf, "/sys/class/drm/card{d}/device/hwmon/hwmon{d}/temp1_input", .{ card, hw });
                if (readSmallFile(pbuf[0..tp.len :0], &dbuf)) |ts| {
                    if (std.fmt.parseInt(i32, ts, 10)) |mc| {
                        if (mc > 0 and mc < 150000) {
                            extra.temp_c = @divTrunc(mc, 1000);
                            break;
                        }
                    } else |_| {}
                }
            }
        }
    }
    readLinuxNvml(extra);
}

pub fn runGpu(gpa: std.mem.Allocator, settings: *const types.Settings) u8 {
    const data = gpa.create(types.Data) catch return 1;
    defer gpa.destroy(data);
    data.* = std.mem.zeroes(types.Data);

    detect_gpu.detectGpu(data);

    var extra = GpuExtra{};
    if (comptime os_tag == .macos) {
        readIoKitGpuMacos(&extra);
    } else if (comptime os_tag == .linux) {
        readLinuxGpuExtra(&extra);
    }

    const primary = types.cstrSlice(&data.gpu);
    const vendor = detectVendor(primary);
    const spec = lookupGpuSpec(primary, extra.vid, extra.did);
    const sep_raw = types.cstrSlice(&settings.separator);
    const sep = if (sep_raw.len > 0) sep_raw else ": ";

    const lines = gpa.alloc(types.InfoLine, 20) catch return 1;
    defer gpa.free(lines);
    const logo_lines = gpa.alloc(types.LogoLine, 64) catch return 1;
    defer gpa.free(logo_lines);

    var key_color_buf: [32]u8 = @splat(0);
    const logo_count = loadHwLogo(gpa, settings, vendor, true, logo_lines, &key_color_buf);
    const key_color = types.cstrSlice(&key_color_buf);

    var count: usize = 0;
    var tmp: [128]u8 = undefined;

    if (primary.len > 0 and !std.mem.eql(u8, primary, "unknown")) {
        addKv(lines, &count, key_color, sep, "model", primary);
    }
    if (spec) |sp| {
        if (sp.chip.len > 0) {
            addKv(lines, &count, key_color, sep, "arch", types.bufPrintZ(&tmp, "{s} ({s})", .{ sp.arch, sp.chip }));
        } else {
            addKv(lines, &count, key_color, sep, "arch", sp.arch);
        }
        addKv(lines, &count, key_color, sep, "process", sp.process);
    }

    if (extra.gpu_cores > 0) {
        addKv(lines, &count, key_color, sep, "cores", types.bufPrintZ(&tmp, "{d} cores", .{extra.gpu_cores}));
    } else if (spec) |sp| {
        addKv(lines, &count, key_color, sep, "cores", sp.cores);
    }

    if (extra.vram_bytes > 0) {
        var vbuf: [32]u8 = undefined;
        const vs = formatBytesShort(extra.vram_bytes, &vbuf);
        if (spec) |sp| {
            if (sp.mem_type.len > 0 and sp.bus_bits > 0) {
                addKv(lines, &count, key_color, sep, "memory", types.bufPrintZ(&tmp, "{s} {s} ({d}-bit)", .{ vs, sp.mem_type, sp.bus_bits }));
            } else if (sp.mem_type.len > 0) {
                addKv(lines, &count, key_color, sep, "memory", types.bufPrintZ(&tmp, "{s} {s}", .{ vs, sp.mem_type }));
            } else {
                addKv(lines, &count, key_color, sep, "memory", vs);
            }
        } else {
            addKv(lines, &count, key_color, sep, "memory", vs);
        }
    } else if (comptime os_tag == .macos) {
        if (spec) |sp| {
            if (std.mem.eql(u8, sp.mem_type, "Unified")) {
                if (sysctlU64Mac("hw.memsize")) |msz| {
                    if (msz > 0) {
                        var vbuf: [32]u8 = undefined;
                        addKv(lines, &count, key_color, sep, "memory", types.bufPrintZ(&tmp, "{s} Unified", .{formatBytesShort(msz, &vbuf)}));
                    }
                }
            }
        }
    }

    if (extra.clock_mhz > 0) {
        addKv(lines, &count, key_color, sep, "clock", types.bufPrintZ(&tmp, "{d} MHz", .{extra.clock_mhz}));
    }
    if (extra.temp_c > 0) {
        addKv(lines, &count, key_color, sep, "temp", types.bufPrintZ(&tmp, "{d}°C", .{extra.temp_c}));
    }

    if (extra.power_w > 0) {
        if (spec != null and spec.?.tdp_w > 0) {
            addKv(lines, &count, key_color, sep, "power", types.bufPrintZ(&tmp, "{d} W / {d} W TDP", .{ extra.power_w, spec.?.tdp_w }));
        } else {
            addKv(lines, &count, key_color, sep, "power", types.bufPrintZ(&tmp, "{d} W", .{extra.power_w}));
        }
    } else if (spec != null and spec.?.tdp_w > 0) {
        addKv(lines, &count, key_color, sep, "tdp", types.bufPrintZ(&tmp, "{d} W", .{spec.?.tdp_w}));
    }

    if (extra.sub_vid != 0) {
        const bname = subVendorName(extra.sub_vid);
        if (bname.len > 0) {
            addKv(lines, &count, key_color, sep, "board", types.bufPrintZ(&tmp, "{s} ({x:0>4}:{x:0>4})", .{ bname, extra.sub_vid, extra.sub_did }));
        } else {
            addKv(lines, &count, key_color, sep, "board", types.bufPrintZ(&tmp, "{x:0>4}:{x:0>4}", .{ extra.sub_vid, extra.sub_did }));
        }
    }

    if (extra.pcie_cur_gen > 0 and extra.pcie_cur_width > 0) {
        const slot = types.cstrSlice(&extra.pci_slot);
        if (extra.pcie_max_gen > 0 and (extra.pcie_max_gen != extra.pcie_cur_gen or extra.pcie_max_width != extra.pcie_cur_width)) {
            if (slot.len > 0) {
                addKv(lines, &count, key_color, sep, "bus", types.bufPrintZ(&tmp, "PCIe Gen{d} x{d} (max Gen{d} x{d}) @ {s}", .{ extra.pcie_cur_gen, extra.pcie_cur_width, extra.pcie_max_gen, extra.pcie_max_width, slot }));
            } else {
                addKv(lines, &count, key_color, sep, "bus", types.bufPrintZ(&tmp, "PCIe Gen{d} x{d} (max Gen{d} x{d})", .{ extra.pcie_cur_gen, extra.pcie_cur_width, extra.pcie_max_gen, extra.pcie_max_width }));
            }
        } else if (slot.len > 0) {
            addKv(lines, &count, key_color, sep, "bus", types.bufPrintZ(&tmp, "PCIe Gen{d} x{d} @ {s}", .{ extra.pcie_cur_gen, extra.pcie_cur_width, slot }));
        } else {
            addKv(lines, &count, key_color, sep, "bus", types.bufPrintZ(&tmp, "PCIe Gen{d} x{d}", .{ extra.pcie_cur_gen, extra.pcie_cur_width }));
        }
    } else {
        addKv(lines, &count, key_color, sep, "bus", types.cstrSlice(&extra.bus));
    }

    addKv(lines, &count, key_color, sep, "pci id", types.cstrSlice(&extra.pci_id));
    addKv(lines, &count, key_color, sep, "driver", types.cstrSlice(&extra.driver));

    if (data.gpu_count > 1) {
        for (1..data.gpu_count) |g| {
            var kbuf: [16]u8 = undefined;
            const k = types.bufPrintZ(&kbuf, "gpu {d}", .{g + 1});
            addKv(lines, &count, key_color, sep, k, types.cstrSlice(&data.gpu_values[g]));
        }
    }

    return if (render_mod.renderWithHeader(settings, logo_lines[0..logo_count], lines[0..count], key_color, .{
        .left = "gpu",
        .right = vendor.label(),
    })) 0 else 1;
}

test "x86Microarch, detectVendor, lookupGpuSpec, and formatCacheLine return accurate values" {
    try std.testing.expectEqualStrings("Zen 3", x86Microarch(.amd, 0x19, 0x50));
    try std.testing.expectEqualStrings("Zen 4", x86Microarch(.amd, 0x19, 0x61));
    try std.testing.expectEqualStrings("Alder Lake", x86Microarch(.intel, 6, 0x97));

    try std.testing.expectEqual(Vendor.nvidia, detectVendor("NVIDIA GeForce GTX 1660 SUPER"));
    try std.testing.expectEqual(Vendor.amd, detectVendor("AMD Ryzen 5 5600G with Radeon Graphics"));
    try std.testing.expectEqual(Vendor.intel, detectVendor("GenuineIntel"));

    try std.testing.expectEqualStrings("Gigabyte", subVendorName(0x1458));
    try std.testing.expectEqualStrings("ASUS", subVendorName(0x1043));
    const gspec = lookupGpuSpec("NVIDIA GeForce GTX 1660 SUPER", 0x10de, 0x21c4).?;
    try std.testing.expectEqualStrings("Turing", gspec.arch);
    try std.testing.expectEqualStrings("TU116", gspec.chip);
    try std.testing.expectEqual(@as(u16, 125), gspec.tdp_w);

    try std.testing.expectEqual(Vendor.apple, detectVendor("Apple M5 Max"));
    try std.testing.expectEqualStrings("Apple M5 (3 nm)", appleCpuArch("Apple M5 Pro"));

    const m5max = lookupGpuSpec("Apple M5 Max", 0, 0).?;
    try std.testing.expectEqualStrings("Apple AGX G17", m5max.arch);
    try std.testing.expectEqualStrings("M5 Max", m5max.chip);
    try std.testing.expectEqualStrings("3 nm", m5max.process);

    const m5 = lookupGpuSpec("Apple M5", 0, 0).?;
    try std.testing.expectEqualStrings("M5", m5.chip);

    const rtx5060ti = lookupGpuSpec("NVIDIA GeForce RTX 5060 Ti", 0, 0).?;
    try std.testing.expectEqualStrings("GB206", rtx5060ti.chip);
    try std.testing.expectEqual(@as(u16, 180), rtx5060ti.tdp_w);

    const rx9060xt = lookupGpuSpec("AMD Radeon RX 9060 XT", 0, 0).?;
    try std.testing.expectEqualStrings("Navi 44", rx9060xt.chip);
    try std.testing.expectEqual(@as(u16, 160), rx9060xt.tdp_w);

    const arcb570 = lookupGpuSpec("Intel Arc B570", 0, 0).?;
    try std.testing.expectEqualStrings("BMG-G21", arcb570.chip);
    try std.testing.expectEqual(@as(u16, 150), arcb570.tdp_w);

    try std.testing.expectEqual(Vendor.apple, detectVendor("Apple M6"));
    try std.testing.expectEqualStrings("Apple M6 (2 nm)", appleCpuArch("Apple M6"));
    const m6 = lookupGpuSpec("Apple M6", 0, 0).?;
    try std.testing.expectEqualStrings("Apple AGX G18", m6.arch);
    try std.testing.expectEqualStrings("M6", m6.chip);
    try std.testing.expectEqualStrings("2 nm", m6.process);
    try std.testing.expectEqualStrings("12 cores", m6.cores);

    const rtx5050 = lookupGpuSpec("NVIDIA GeForce RTX 5050", 0, 0).?;
    try std.testing.expectEqualStrings("GB207", rtx5050.chip);
    try std.testing.expectEqual(@as(u16, 130), rtx5050.tdp_w);

    const rx9060 = lookupGpuSpec("AMD Radeon RX 9060", 0, 0).?;
    try std.testing.expectEqualStrings("Navi 44", rx9060.chip);
    try std.testing.expectEqualStrings("1792 shaders", rx9060.cores);

    const rx5700xt = lookupGpuSpec("AMD Radeon RX 5700 XT", 0x1002, 0x731f).?;
    try std.testing.expectEqualStrings("Navi 10", rx5700xt.chip);
    try std.testing.expectEqualStrings("2560 shaders", rx5700xt.cores);

    const rx5700 = lookupGpuSpec("AMD Radeon RX 5700", 0x1002, 0x731f).?;
    try std.testing.expectEqualStrings("Navi 10", rx5700.chip);
    try std.testing.expectEqualStrings("2304 shaders", rx5700.cores);

    const rx6800 = lookupGpuSpec("AMD Radeon RX 6800", 0x1002, 0x73bf).?;
    try std.testing.expectEqualStrings("Navi 21", rx6800.chip);
    try std.testing.expectEqualStrings("3840 shaders", rx6800.cores);

    const rx7900gre = lookupGpuSpec("AMD Radeon RX 7900 GRE", 0x1002, 0x744c).?;
    try std.testing.expectEqualStrings("Navi 31", rx7900gre.chip);
    try std.testing.expectEqualStrings("5120 shaders", rx7900gre.cores);

    try std.testing.expect(lookupGpuSpec("NVIDIA GeForce RTX 4070 Laptop GPU", 0x10de, 0x2820) == null);
    try std.testing.expect(lookupGpuSpec("NVIDIA GeForce GTX 1650 Ti", 0x10de, 0x1f95) == null);
    try std.testing.expect(lookupGpuSpec("AMD Radeon RX 6950 XT", 0x1002, 0x73bf) == null);

    const arca380 = lookupGpuSpec("Intel Arc A380", 0, 0).?;
    try std.testing.expectEqualStrings("128 EU (1024 shading)", arca380.cores);

    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("L1d 32 KiB, L1i 32 KiB, L2 512 KiB, L3 16 MiB", formatCacheLine(32768, 32768, 524288, 16777216, &buf));
}
