const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const ansi = @import("ansi.zig");
const color = @import("color.zig");
const util = @import("util.zig");
const ascii = @import("ascii.zig");
const mini_ascii = @import("mini_ascii.zig");
const lang_ascii = @import("lang_ascii.zig");

pub const LogoSource = enum { system, lang };

const max_logo_file_size = 1024 * 1024;

const c = struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    extern "c" fn calloc(nmemb: usize, size: usize) ?*anyopaque;
    extern "c" fn free(ptr: ?*anyopaque) void;
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;
};

fn normalizeLogoName(src: []const u8, dst: []u8) []const u8 {
    if (dst.len == 0) return "";
    if (src.len == 0) {
        dst[0] = 0;
        return "";
    }
    const n = @min(src.len, dst.len - 1);
    for (0..n) |i| {
        var ch = src[i];
        if (ch >= 'A' and ch <= 'Z') ch += 32;
        if (ch == '-' or ch == ' ') ch = '_';
        dst[i] = ch;
    }
    dst[n] = 0;
    return dst[0..n];
}

fn findBuiltinLogoText(template: types.Template, name: []const u8) ?[]const u8 {
    if (template == .mini) {
        for (mini_ascii.entries) |entry| {
            if (std.mem.eql(u8, entry.name, name)) return entry.text;
        }
    } else {
        for (ascii.entries) |entry| {
            if (std.mem.eql(u8, entry.name, name)) return entry.text;
        }
    }
    return null;
}

const ResolvedLogo = struct {
    text: []const u8,
    owned: ?[]u8 = null,
    lang_entry: ?*const lang_ascii.LangLogoEntry = null,

    fn deinit(self: ResolvedLogo, gpa: std.mem.Allocator) void {
        if (self.owned) |buf| gpa.free(buf);
    }
};

fn readCustomLogoFile(gpa: std.mem.Allocator, ascii_dir: []const u8, name: []const u8) ?[]u8 {
    if (std.mem.indexOfAny(u8, name, "/\\") != null or std.mem.indexOf(u8, name, "..") != null)
        return null;

    var path_buf: [types.max_path]u8 = undefined;
    const path = types.bufPrintZ(&path_buf, "{s}/{s}", .{ ascii_dir, name });
    if (path.len == 0) return null;
    const zpath: [*:0]const u8 = path_buf[0..path.len :0];

    // Ensure regular file on Linux via statx; on Windows/other rely on fopen+fseek.
    if (builtin.os.tag == .linux) {
        var stx: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zpath, 0, .{ .TYPE = true, .SIZE = true }, &stx)) != .SUCCESS)
            return null;
        if ((stx.mode & 0o170000) != 0o100000) return null;
        if (stx.size == 0 or stx.size > max_logo_file_size) return null;
    }

    const fp = c.fopen(zpath, "rb") orelse return null;
    defer _ = c.fclose(fp);

    if (c.fseek(fp, 0, c.SEEK_END) != 0) return null;
    const fsize = c.ftell(fp);
    if (fsize <= 0 or fsize > max_logo_file_size) return null;
    if (c.fseek(fp, 0, c.SEEK_SET) != 0) return null;

    const len: usize = @intCast(fsize);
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

fn findLogoText(gpa: std.mem.Allocator, settings: *const types.Settings, name: []const u8, source: LogoSource) ?ResolvedLogo {
    if (name.len == 0) return null;
    if (source == .lang) {
        if (lang_ascii.find(name)) |entry| {
            return .{ .text = entry.text, .owned = null, .lang_entry = entry };
        }
        if (readCustomLogoFile(gpa, types.cstrSlice(&settings.ascii_dir), name)) |buf| {
            return .{ .text = buf, .owned = buf };
        }
        if (findBuiltinLogoText(settings.template, name)) |text| {
            return .{ .text = text, .owned = null };
        }
        return null;
    }
    if (findBuiltinLogoText(settings.template, name)) |text| {
        return .{ .text = text, .owned = null };
    }
    if (readCustomLogoFile(gpa, types.cstrSlice(&settings.ascii_dir), name)) |buf| {
        return .{ .text = buf, .owned = buf };
    }
    return null;
}

fn resolveLogoText(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    name_buf: []u8,
    source: LogoSource,
) ?struct { logo: ResolvedLogo, name: []const u8 } {
    const logo_setting = types.cstrSlice(&settings.logo);
    const requested = if (std.mem.eql(u8, logo_setting, "auto"))
        normalizeLogoName(os_id, name_buf)
    else
        normalizeLogoName(logo_setting, name_buf);

    if (findLogoText(gpa, settings, requested, source)) |res| {
        return .{ .logo = res, .name = requested };
    }

    var distro_buf: [64]u8 = undefined;
    const distro = normalizeLogoName(os_id, &distro_buf);
    if (!std.mem.eql(u8, distro, requested)) {
        if (findLogoText(gpa, settings, distro, source)) |res| {
            types.copyZ(name_buf, distro);
            return .{ .logo = res, .name = types.cstrSlice(name_buf) };
        }
    }

    if (source == .lang) {
        const fb = lang_ascii.fallback();
        types.copyZ(name_buf, fb.name);
        return .{
            .logo = .{ .text = fb.text, .owned = null, .lang_entry = fb },
            .name = types.cstrSlice(name_buf),
        };
    }
    return null;
}

fn resolvePalette(settings: *const types.Settings, logo_name: []const u8, lang_entry: ?*const lang_ascii.LangLogoEntry, out: *[9][32]u8) void {
    const logo_colors = if (lang_entry) |le| le.palette else color.paletteForOs(logo_name);
    var override_buf: [32]u8 = undefined;
    const logo_spec = types.cstrSlice(&settings.logo_color_spec);
    const overridden = logo_spec.len > 0 and color.resolve(logo_spec, logo_colors[0], &override_buf);
    const override_slice = if (overridden) types.cstrSlice(&override_buf) else "";

    for (0..9) |i| {
        const src: []const u8 = if (overridden) override_slice else logo_colors[i];
        types.copyZ(&out[i], if (src.len > 0) src else "39");
    }
}

pub fn logoPalette(settings: *const types.Settings, os_id: []const u8, out: *[9][32]u8) void {
    logoPaletteEx(settings, os_id, out, .system);
}

pub fn logoPaletteEx(settings: *const types.Settings, os_id: []const u8, out: *[9][32]u8, source: LogoSource) void {
    var name_buf: [64]u8 = undefined;
    const logo_setting = types.cstrSlice(&settings.logo);
    const name = if (std.mem.eql(u8, logo_setting, "auto"))
        normalizeLogoName(os_id, &name_buf)
    else
        normalizeLogoName(logo_setting, &name_buf);
    const le = if (source == .lang) lang_ascii.find(name) else null;
    resolvePalette(settings, name, le, out);
}

fn utf8Decode(s: []const u8) struct { cp: u32, adv: usize } {
    if (s.len == 0) return .{ .cp = 0, .adv = 0 };
    const b0 = s[0];
    if (b0 < 0x80) return .{ .cp = b0, .adv = 1 };

    var len: usize = 0;
    var cp: u32 = 0;
    if ((b0 & 0xE0) == 0xC0) {
        len = 2;
        cp = b0 & 0x1F;
    } else if ((b0 & 0xF0) == 0xE0) {
        len = 3;
        cp = b0 & 0x0F;
    } else if ((b0 & 0xF8) == 0xF0) {
        len = 4;
        cp = b0 & 0x07;
    } else {
        return .{ .cp = 0xFFFD, .adv = 1 };
    }

    if (s.len < len) return .{ .cp = 0xFFFD, .adv = 1 };
    for (1..len) |i| {
        if ((s[i] & 0xC0) != 0x80) return .{ .cp = 0xFFFD, .adv = 1 };
        cp = (cp << 6) | (s[i] & 0x3F);
    }
    return .{ .cp = cp, .adv = len };
}

fn gridScan(text: []const u8, grid: *types.LogoGrid, fill: bool) void {
    var i: usize = 0;
    var row: usize = 0;
    var col: usize = 0;
    var col_idx: u8 = 0;

    while (i < text.len and row < types.max_logo_lines) {
        const ch = text[i];
        if (ch == '\n') {
            if (col > grid.cols) grid.cols = col;
            row += 1;
            col = 0;
            col_idx = 0;
            i += 1;
            continue;
        }
        if (ch == '\r') {
            i += 1;
            continue;
        }
        if (ch == 0x1b) {
            i += 1;
            if (i < text.len and text[i] == '[') {
                i += 1;
                while (i < text.len and text[i] != '\n') {
                    const b = text[i];
                    i += 1;
                    if (b >= 0x40 and b <= 0x7E) break;
                }
            }
            continue;
        }
        if (ch == '$' and i + 1 < text.len and text[i + 1] >= '1' and text[i + 1] <= '9') {
            col_idx = text[i + 1] - '1';
            i += 2;
            continue;
        }

        var cp: u32 = 0;
        var adv: usize = 1;
        if (ch == '$' and i + 1 < text.len and text[i + 1] == '$') {
            cp = '$';
            adv = 2;
        } else {
            const dec = utf8Decode(text[i..]);
            cp = dec.cp;
            adv = dec.adv;
        }
        i += adv;

        if (col < types.max_logo_cols) {
            if (fill and cp != ' ') {
                if (grid.cells) |cells| {
                    cells[row * grid.cols + col] = .{
                        .cp = @intCast(cp),
                        .color_idx = col_idx,
                    };
                }
            }
            col += 1;
        }
    }

    if (col > 0) {
        if (col > grid.cols) grid.cols = col;
        row += 1;
    }
    if (!fill) grid.rows = row;
}

pub fn loadLogo(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    lines: []types.LogoLine,
) usize {
    return loadLogoEx(gpa, settings, os_id, lines, .system);
}

pub fn loadLogoEx(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    lines: []types.LogoLine,
    source: LogoSource,
) usize {
    if (!settings.show_logo) return 0;

    var name_buf: [64]u8 = undefined;
    const resolved = resolveLogoText(gpa, settings, os_id, &name_buf, source) orelse return 0;
    defer resolved.logo.deinit(gpa);

    var palette: [9][32]u8 = undefined;
    resolvePalette(settings, resolved.name, resolved.logo.lang_entry, &palette);
    var pal_slices: [9][]const u8 = undefined;
    for (0..9) |i| pal_slices[i] = types.cstrSlice(&palette[i]);

    const text = resolved.logo.text;
    var pos: usize = 0;
    var count: usize = 0;
    while (pos < text.len and count < lines.len) {
        const line_start = pos;
        while (pos < text.len and text[pos] != '\n') : (pos += 1) {}
        const raw_full = text[line_start..pos];
        const raw = raw_full[0..@min(raw_full.len, types.max_line - 1)];
        if (pos < text.len and text[pos] == '\n') pos += 1;

        const parsed = ansi.parseLogoLine(raw, pal_slices, &lines[count].text);
        lines[count].visible_len = parsed.visible_len;
        count += 1;
    }
    return count;
}

pub fn logoMainColor(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    out: []u8,
) void {
    logoMainColorEx(gpa, settings, os_id, out, .system);
}

pub fn logoMainColorEx(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    out: []u8,
    source: LogoSource,
) void {
    if (out.len == 0) return;
    out[0] = 0;

    if (!settings.show_logo) {
        _ = types.bufPrintZ(out, "{d}", .{settings.key_color});
        return;
    }

    var name_buf: [64]u8 = undefined;
    var lang_entry: ?*const lang_ascii.LangLogoEntry = null;
    const logo_name = if (resolveLogoText(gpa, settings, os_id, &name_buf, source)) |resolved| blk: {
        lang_entry = resolved.logo.lang_entry;
        resolved.logo.deinit(gpa);
        break :blk resolved.name;
    } else normalizeLogoName(os_id, &name_buf);

    const logo_colors = if (lang_entry) |le| le.palette else color.paletteForOs(logo_name);
    const chosen = logo_colors[0];

    const logo_spec = types.cstrSlice(&settings.logo_color_spec);
    if (logo_spec.len > 0 and color.resolve(logo_spec, chosen, out)) return;

    types.copyZ(out, if (chosen.len > 0) chosen else "36");
}

pub fn loadLogoGrid(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    out: *types.LogoGrid,
) bool {
    return loadLogoGridEx(gpa, settings, os_id, out, .system);
}

pub fn loadLogoGridEx(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    out: *types.LogoGrid,
    source: LogoSource,
) bool {
    out.* = std.mem.zeroes(types.LogoGrid);
    if (!settings.show_logo) return false;

    var name_buf: [64]u8 = undefined;
    const resolved = resolveLogoText(gpa, settings, os_id, &name_buf, source) orelse return false;
    defer resolved.logo.deinit(gpa);

    resolvePalette(settings, resolved.name, resolved.logo.lang_entry, &out.palette);
    gridScan(resolved.logo.text, out, false);
    if (out.rows == 0 or out.cols == 0) return false;

    const mem = c.calloc(out.rows * out.cols, @sizeOf(types.LogoCell)) orelse return false;
    out.cells = @ptrCast(@alignCast(mem));
    gridScan(resolved.logo.text, out, true);
    return true;
}

pub fn allocLogoGrid(rows: usize, cols: usize, out: *types.LogoGrid) bool {
    out.* = std.mem.zeroes(types.LogoGrid);
    if (rows == 0 or cols == 0) return false;
    const mem = c.calloc(rows * cols, @sizeOf(types.LogoCell)) orelse return false;
    out.cells = @ptrCast(@alignCast(mem));
    out.rows = rows;
    out.cols = cols;
    return true;
}

pub fn freeLogoGrid(grid: *types.LogoGrid) void {
    if (grid.cells) |ptr| c.free(ptr);
    grid.cells = null;
    grid.rows = 0;
    grid.cols = 0;
}

test "loadLogo loads builtin arch and mini logos without leaks" {
    var settings = std.mem.zeroes(types.Settings);
    settings.show_logo = true;
    settings.template = .mini;
    types.copyZ(&settings.logo, "arch");

    var lines: [32]types.LogoLine = undefined;
    const n = loadLogo(std.testing.allocator, &settings, "chimera", &lines);
    try std.testing.expectEqual(@as(usize, 7), n);
    try std.testing.expect(lines[0].visible_len > 0);
}

test "loadLogoEx loads lang logos, fallback git, and OS override without leaks" {
    var settings = std.mem.zeroes(types.Settings);
    settings.show_logo = true;
    settings.template = .default;
    types.copyZ(&settings.logo, "auto");

    var lines: [64]types.LogoLine = undefined;
    try std.testing.expect(loadLogoEx(std.testing.allocator, &settings, "zig", &lines, .lang) > 0);
    try std.testing.expect(loadLogoEx(std.testing.allocator, &settings, "rust", &lines, .lang) > 0);
    try std.testing.expect(loadLogoEx(std.testing.allocator, &settings, "unknown_xyz", &lines, .lang) > 0);

    types.copyZ(&settings.logo, "arch");
    try std.testing.expect(loadLogoEx(std.testing.allocator, &settings, "zig", &lines, .lang) > 0);
}
