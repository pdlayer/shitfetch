const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");
const color = @import("color.zig");
const obj = @import("obj.zig");

const os_tag = builtin.os.tag;

const max_image_bytes: usize = 32 * 1024 * 1024;
const max_image_dim: u32 = 16384;

const c = if (os_tag == .windows) struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fwrite(ptr: [*]const u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;
} else struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fwrite(ptr: [*]const u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn isatty(fd: c_int) c_int;
    extern "c" fn dlopen(filename: ?[*:0]const u8, flags: c_int) ?*anyopaque;
    extern "c" fn dlsym(handle: *anyopaque, symbol: [*:0]const u8) ?*anyopaque;
    extern "c" fn dlclose(handle: *anyopaque) c_int;
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;
    const RTLD_LAZY: c_int = 1;
};

fn readFileBytes(gpa: std.mem.Allocator, path: []const u8, limit: usize) ?[]u8 {
    var zpath_buf: [types.max_path]u8 = undefined;
    if (path.len == 0 or path.len >= zpath_buf.len) return null;
    @memcpy(zpath_buf[0..path.len], path);
    zpath_buf[path.len] = 0;
    const zpath: [*:0]const u8 = zpath_buf[0..path.len :0];

    const fp = c.fopen(zpath, "rb") orelse return null;
    defer _ = c.fclose(fp);
    if (c.fseek(fp, 0, c.SEEK_END) != 0) return null;
    const sz_l = c.ftell(fp);
    if (sz_l <= 0 or @as(usize, @intCast(sz_l)) > limit) return null;
    if (c.fseek(fp, 0, c.SEEK_SET) != 0) return null;
    const sz: usize = @intCast(sz_l);
    const buf = gpa.alloc(u8, sz) catch return null;
    const got = c.fread(buf.ptr, 1, sz, fp);
    if (got != sz) {
        gpa.free(buf);
        return null;
    }
    return buf;
}

fn writeFileBytes(path: []const u8, data: []const u8) bool {
    var zpath_buf: [types.max_path]u8 = undefined;
    if (path.len == 0 or path.len >= zpath_buf.len) return false;
    @memcpy(zpath_buf[0..path.len], path);
    zpath_buf[path.len] = 0;
    const zpath: [*:0]const u8 = zpath_buf[0..path.len :0];

    const fp = c.fopen(zpath, "wb") orelse return false;
    defer _ = c.fclose(fp);
    var off: usize = 0;
    while (off < data.len) {
        const n = c.fwrite(data[off..].ptr, 1, data.len - off, fp);
        if (n == 0) return false;
        off += n;
    }
    return true;
}

fn decodeImageMacos(gpa: std.mem.Allocator, path: []const u8, max_dim: u32) ?obj.RgbaImage {
    if (comptime os_tag != .macos) return null;
    const file_bytes = readFileBytes(gpa, path, max_image_bytes) orelse return null;
    defer gpa.free(file_bytes);

    const cf = c.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", c.RTLD_LAZY) orelse return null;
    const iio = c.dlopen("/System/Library/Frameworks/ImageIO.framework/ImageIO", c.RTLD_LAZY) orelse return null;
    const cg = c.dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", c.RTLD_LAZY) orelse return null;

    const cfDataCreate: *const fn (?*anyopaque, [*]const u8, isize) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cf, "CFDataCreate") orelse return null));
    const cfRelease: *const fn (*anyopaque) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(cf, "CFRelease") orelse return null));
    const cfDictCreate: ?*const fn (?*anyopaque, [*]const *anyopaque, [*]const *anyopaque, isize, ?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque =
        if (c.dlsym(cf, "CFDictionaryCreate")) |s| @ptrCast(@alignCast(s)) else null;
    const cfNumCreate: ?*const fn (?*anyopaque, c_int, *const anyopaque) callconv(.c) ?*anyopaque =
        if (c.dlsym(cf, "CFNumberCreate")) |s| @ptrCast(@alignCast(s)) else null;
    const cf_true_sym = c.dlsym(cf, "kCFBooleanTrue");
    const cf_key_cb = c.dlsym(cf, "kCFTypeDictionaryKeyCallBacks");
    const cf_val_cb = c.dlsym(cf, "kCFTypeDictionaryValueCallBacks");

    const srcCreate: *const fn (*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(iio, "CGImageSourceCreateWithData") orelse return null));
    const srcImgAt: *const fn (*anyopaque, usize, ?*anyopaque) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(iio, "CGImageSourceCreateImageAtIndex") orelse return null));
    const srcThumbAt: ?*const fn (*anyopaque, usize, ?*anyopaque) callconv(.c) ?*anyopaque =
        if (c.dlsym(iio, "CGImageSourceCreateThumbnailAtIndex")) |s| @ptrCast(@alignCast(s)) else null;
    const k_always_sym = c.dlsym(iio, "kCGImageSourceCreateThumbnailFromImageAlways");
    const k_xform_sym = c.dlsym(iio, "kCGImageSourceCreateThumbnailWithTransform");
    const k_max_sym = c.dlsym(iio, "kCGImageSourceThumbnailMaxPixelSize");

    const CGPoint = extern struct { x: f64, y: f64 };
    const CGSize = extern struct { width: f64, height: f64 };
    const CGRect = extern struct { origin: CGPoint, size: CGSize };

    const imgWidth: *const fn (*anyopaque) callconv(.c) usize =
        @ptrCast(@alignCast(c.dlsym(cg, "CGImageGetWidth") orelse return null));
    const imgHeight: *const fn (*anyopaque) callconv(.c) usize =
        @ptrCast(@alignCast(c.dlsym(cg, "CGImageGetHeight") orelse return null));
    const csDeviceRgb: *const fn () callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cg, "CGColorSpaceCreateDeviceRGB") orelse return null));
    const ctxCreate: *const fn (*anyopaque, usize, usize, usize, usize, *anyopaque, u32) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cg, "CGBitmapContextCreate") orelse return null));
    const ctxDrawImg: *const fn (*anyopaque, CGRect, *anyopaque) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(cg, "CGContextDrawImage") orelse return null));

    const cf_data = cfDataCreate(null, file_bytes.ptr, @intCast(file_bytes.len)) orelse return null;
    defer cfRelease(cf_data);

    const img_src = srcCreate(cf_data, null) orelse return null;
    defer cfRelease(img_src);

    // Apply EXIF orientation (and optional max_dim resize) via thumbnail API when available.
    var cg_img_opt: ?*anyopaque = null;
    if (srcThumbAt != null and cfDictCreate != null and cf_true_sym != null and k_always_sym != null and k_xform_sym != null) {
        const cf_true: *anyopaque = @as(*const *anyopaque, @ptrCast(@alignCast(cf_true_sym.?))).*;
        const k_always: *anyopaque = @as(*const *anyopaque, @ptrCast(@alignCast(k_always_sym.?))).*;
        const k_xform: *anyopaque = @as(*const *anyopaque, @ptrCast(@alignCast(k_xform_sym.?))).*;
        var keys: [3]*anyopaque = undefined;
        var vals: [3]*anyopaque = undefined;
        keys[0] = k_always;
        vals[0] = cf_true;
        keys[1] = k_xform;
        vals[1] = cf_true;
        var n_opts: isize = 2;
        var max_num: ?*anyopaque = null;
        defer if (max_num) |mn| cfRelease(mn);
        if (max_dim > 0 and cfNumCreate != null and k_max_sym != null) {
            const max_i32: i32 = @intCast(max_dim);
            if (cfNumCreate.?(null, 3, &max_i32)) |mn| { // kCFNumberSInt32Type = 3
                max_num = mn;
                keys[2] = @as(*const *anyopaque, @ptrCast(@alignCast(k_max_sym.?))).*;
                vals[2] = mn;
                n_opts = 3;
            }
        }
        if (cfDictCreate.?(null, &keys, &vals, n_opts, cf_key_cb, cf_val_cb)) |opts| {
            defer cfRelease(opts);
            cg_img_opt = srcThumbAt.?(img_src, 0, opts);
        }
    }
    const cg_img = cg_img_opt orelse srcImgAt(img_src, 0, null) orelse return null;
    defer cfRelease(cg_img);

    const src_w = imgWidth(cg_img);
    const src_h = imgHeight(cg_img);
    if (src_w == 0 or src_h == 0 or src_w > max_image_dim or src_h > max_image_dim) return null;

    var w_sz = src_w;
    var h_sz = src_h;
    if (max_dim > 0 and (w_sz > max_dim or h_sz > max_dim)) {
        if (w_sz >= h_sz) {
            w_sz = max_dim;
            h_sz = @max(1, @as(usize, @intCast(@divTrunc(@as(u64, src_h) * max_dim, src_w))));
        } else {
            h_sz = max_dim;
            w_sz = @max(1, @as(usize, @intCast(@divTrunc(@as(u64, src_w) * max_dim, src_h))));
        }
    }

    const byte_len = std.math.mul(usize, std.math.mul(usize, w_sz, h_sz) catch return null, 4) catch return null;
    const rgba = gpa.alloc(u8, byte_len) catch return null;
    @memset(rgba, 0);

    const cs = csDeviceRgb() orelse {
        gpa.free(rgba);
        return null;
    };
    defer cfRelease(cs);

    // kCGImageAlphaPremultipliedLast (1) | kCGBitmapByteOrder32Big (4 << 12 = 0x4000) -> RGBA bytes
    const bitmap_info: u32 = 0x4001;
    const ctx = ctxCreate(rgba.ptr, w_sz, h_sz, 8, w_sz * 4, cs, bitmap_info) orelse {
        gpa.free(rgba);
        return null;
    };
    defer cfRelease(ctx);

    ctxDrawImg(ctx, .{
        .origin = .{ .x = 0, .y = 0 },
        .size = .{ .width = @floatFromInt(w_sz), .height = @floatFromInt(h_sz) },
    }, cg_img);

    // Un-premultiply alpha for crisp truecolor reproduction
    var i: usize = 0;
    while (i + 3 < byte_len) : (i += 4) {
        const a = rgba[i + 3];
        if (a > 0 and a < 255) {
            const af: u32 = a;
            rgba[i] = @intCast(@min(@as(u32, 255), (@as(u32, rgba[i]) * 255 + af / 2) / af));
            rgba[i + 1] = @intCast(@min(@as(u32, 255), (@as(u32, rgba[i + 1]) * 255 + af / 2) / af));
            rgba[i + 2] = @intCast(@min(@as(u32, 255), (@as(u32, rgba[i + 2]) * 255 + af / 2) / af));
        }
    }

    return .{
        .rgba = rgba,
        .width = @intCast(w_sz),
        .height = @intCast(h_sz),
    };
}

pub fn decodeImage(gpa: std.mem.Allocator, path: []const u8, max_dim: u32) ?obj.RgbaImage {
    if (comptime os_tag == .macos) {
        if (decodeImageMacos(gpa, path, max_dim)) |img| return img;
    }
    return obj.loadPngRgba(gpa, path);
}

fn rgbEq(a: [3]u8, b: [3]u8) bool {
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2];
}

const PixelRgba = struct { r: u8, g: u8, b: u8, a: u8 };

fn boxSample(rgba: []const u8, src_w: u32, src_h: u32, ox: usize, oy: usize, out_w: usize, out_h: usize) PixelRgba {
    const x0 = (ox * src_w) / out_w;
    const x1 = @max(x0 + 1, @min(@as(usize, src_w), ((ox + 1) * src_w + out_w - 1) / out_w));
    const y0 = (oy * src_h) / out_h;
    const y1 = @max(y0 + 1, @min(@as(usize, src_h), ((oy + 1) * src_h + out_h - 1) / out_h));

    var sum_r: u64 = 0;
    var sum_g: u64 = 0;
    var sum_b: u64 = 0;
    var sum_a: u64 = 0;
    var count_a: u64 = 0;
    var weight_rgb: u64 = 0;

    var y = y0;
    while (y < y1) : (y += 1) {
        var x = x0;
        while (x < x1) : (x += 1) {
            const idx = (y * @as(usize, src_w) + x) * 4;
            if (idx + 3 >= rgba.len) continue;
            const a: u64 = rgba[idx + 3];
            sum_a += a;
            count_a += 1;
            if (a > 0) {
                sum_r += @as(u64, rgba[idx]) * a;
                sum_g += @as(u64, rgba[idx + 1]) * a;
                sum_b += @as(u64, rgba[idx + 2]) * a;
                weight_rgb += a;
            }
        }
    }
    if (count_a == 0) return .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    const avg_a: u8 = @intCast(@min(255, sum_a / count_a));
    if (weight_rgb == 0) return .{ .r = 0, .g = 0, .b = 0, .a = avg_a };
    return .{
        .r = @intCast(@min(255, sum_r / weight_rgb)),
        .g = @intCast(@min(255, sum_g / weight_rgb)),
        .b = @intCast(@min(255, sum_b / weight_rgb)),
        .a = avg_a,
    };
}

pub fn renderHalfBlocks(
    rgba: []const u8,
    src_w: u32,
    src_h: u32,
    target_rows: usize,
    out_lines: []types.LogoLine,
    accent_out: []u8,
) usize {
    if (src_w == 0 or src_h == 0 or out_lines.len == 0) return 0;
    const rows: usize = @min(out_lines.len, std.math.clamp(target_rows, 10, 22));
    const out_h: usize = rows * 2;
    const raw_w: f64 = @as(f64, @floatFromInt(src_w)) * @as(f64, @floatFromInt(out_h)) / @as(f64, @floatFromInt(src_h));
    const out_w: usize = std.math.clamp(@as(usize, @intFromFloat(@round(raw_w))), 6, 44);

    for (0..rows) |r| {
        const y_top = r * 2;
        const y_bot = y_top + 1;
        var dst = &out_lines[r].text;
        var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
        var last_fg: ?[3]u8 = null;
        var last_bg: ?[3]u8 = null;
        var any_sgr = false;

        for (0..out_w) |x| {
            const top = boxSample(rgba, src_w, src_h, x, y_top, out_w, out_h);
            const bot = boxSample(rgba, src_w, src_h, x, y_bot, out_w, out_h);
            const t_op = top.a >= 64;
            const b_op = bot.a >= 64;

            if (!t_op and !b_op) {
                if (last_bg != null) {
                    w.writeAll("\x1b[0m") catch break;
                    last_fg = null;
                    last_bg = null;
                }
                w.writeByte(' ') catch break;
            } else if (t_op and !b_op) {
                const tfg = [3]u8{ top.r, top.g, top.b };
                if (last_bg != null) {
                    w.print("\x1b[0;38;2;{d};{d};{d}m", .{ tfg[0], tfg[1], tfg[2] }) catch break;
                    last_bg = null;
                    last_fg = tfg;
                } else if (last_fg == null or !rgbEq(last_fg.?, tfg)) {
                    w.print("\x1b[38;2;{d};{d};{d}m", .{ tfg[0], tfg[1], tfg[2] }) catch break;
                    last_fg = tfg;
                }
                any_sgr = true;
                w.writeAll("▀") catch break;
            } else if (!t_op and b_op) {
                const bfg = [3]u8{ bot.r, bot.g, bot.b };
                if (last_bg != null) {
                    w.print("\x1b[0;38;2;{d};{d};{d}m", .{ bfg[0], bfg[1], bfg[2] }) catch break;
                    last_bg = null;
                    last_fg = bfg;
                } else if (last_fg == null or !rgbEq(last_fg.?, bfg)) {
                    w.print("\x1b[38;2;{d};{d};{d}m", .{ bfg[0], bfg[1], bfg[2] }) catch break;
                    last_fg = bfg;
                }
                any_sgr = true;
                w.writeAll("▄") catch break;
            } else {
                const tfg = [3]u8{ top.r, top.g, top.b };
                const bbg = [3]u8{ bot.r, bot.g, bot.b };
                const need_fg = (last_fg == null or !rgbEq(last_fg.?, tfg));
                const need_bg = (last_bg == null or !rgbEq(last_bg.?, bbg));
                if (need_fg and need_bg) {
                    w.print("\x1b[38;2;{d};{d};{d};48;2;{d};{d};{d}m", .{ tfg[0], tfg[1], tfg[2], bbg[0], bbg[1], bbg[2] }) catch break;
                    last_fg = tfg;
                    last_bg = bbg;
                } else if (need_fg) {
                    w.print("\x1b[38;2;{d};{d};{d}m", .{ tfg[0], tfg[1], tfg[2] }) catch break;
                    last_fg = tfg;
                } else if (need_bg) {
                    w.print("\x1b[48;2;{d};{d};{d}m", .{ bbg[0], bbg[1], bbg[2] }) catch break;
                    last_bg = bbg;
                }
                any_sgr = true;
                w.writeAll("▀") catch break;
            }
        }
        if (any_sgr) {
            w.writeAll("\x1b[0m") catch {};
        }
        const written = w.buffered();
        dst[written.len] = 0;
        out_lines[r].visible_len = out_w;
    }

    computeAccent(rgba, src_w, src_h, accent_out);
    return rows;
}

pub const ProtoImage = struct {
    seq: []u8,
    cols: usize,
    rows: usize,
};

fn envSlice(name: [*:0]const u8) []const u8 {
    if (comptime os_tag == .windows) return "";
    const p = c.getenv(name) orelse return "";
    return std.mem.span(p);
}

fn detectProtocolFromEnv(
    req: types.ImageProtocol,
    is_tty: bool,
    tmux: []const u8,
    sty: []const u8,
    kitty_wid: []const u8,
    ghostty_dir: []const u8,
    iterm_sid: []const u8,
    term_prog: []const u8,
    term: []const u8,
) types.ImageProtocol {
    if (req != .auto) return req;
    if (!is_tty) return .halfblock;

    // Multiplexers swallow graphics APC/OSC by default even when outer terminal env leaks in.
    if (tmux.len > 0 or sty.len > 0) return .halfblock;
    if (util.containsInsensitive(term, "tmux") or util.containsInsensitive(term, "screen"))
        return .halfblock;

    if (kitty_wid.len > 0) return .kitty;
    if (ghostty_dir.len > 0) return .kitty;
    if (iterm_sid.len > 0) return .iterm2;

    if (term_prog.len > 0) {
        if (util.eqlInsensitive(term_prog, "ghostty") or util.eqlInsensitive(term_prog, "wezterm") or util.eqlInsensitive(term_prog, "konsole") or util.eqlInsensitive(term_prog, "kitty"))
            return .kitty;
        if (util.eqlInsensitive(term_prog, "iterm.app") or util.eqlInsensitive(term_prog, "warpterminal") or util.eqlInsensitive(term_prog, "tabby") or util.eqlInsensitive(term_prog, "hyper") or util.eqlInsensitive(term_prog, "rio"))
            return .iterm2;
    }

    if (util.containsInsensitive(term, "kitty") or util.containsInsensitive(term, "ghostty"))
        return .kitty;

    return .halfblock;
}

pub fn detectProtocol(req: types.ImageProtocol) types.ImageProtocol {
    if (req != .auto) return req;
    if (comptime os_tag == .windows) return .halfblock;
    return detectProtocolFromEnv(
        req,
        c.isatty(1) != 0,
        envSlice("TMUX"),
        envSlice("STY"),
        envSlice("KITTY_WINDOW_ID"),
        envSlice("GHOSTTY_RESOURCES_DIR"),
        envSlice("ITERM_SESSION_ID"),
        envSlice("TERM_PROGRAM"),
        envSlice("TERM"),
    );
}

fn computeAccent(rgba: []const u8, width: u32, height: u32, accent_out: []u8) void {
    if (accent_out.len == 0) return;
    var acc_r: u64 = 0;
    var acc_g: u64 = 0;
    var acc_b: u64 = 0;
    var acc_w: u64 = 0;
    const total: usize = @as(usize, width) * @as(usize, height);
    const step: usize = @max(1, total / 2048);
    var p: usize = 0;
    while (p < total) : (p += step) {
        const idx = p * 4;
        if (idx + 3 >= rgba.len) break;
        const a = rgba[idx + 3];
        if (a < 128) continue;
        const r: u64 = rgba[idx];
        const g: u64 = rgba[idx + 1];
        const b: u64 = rgba[idx + 2];
        const max_c = @max(r, @max(g, b));
        const min_c = @min(r, @min(g, b));
        const sat = max_c - min_c;
        if (max_c >= 64 and sat >= 24) {
            const wt: u64 = sat * sat * max_c;
            acc_r += r * wt;
            acc_g += g * wt;
            acc_b += b * wt;
            acc_w += wt;
        }
    }
    if (acc_w > 0) {
        const ar: u8 = @intCast(@min(255, acc_r / acc_w));
        const ag: u8 = @intCast(@min(255, acc_g / acc_w));
        const ab: u8 = @intCast(@min(255, acc_b / acc_w));
        _ = types.bufPrintZ(accent_out, "38;2;{d};{d};{d}", .{ ar, ag, ab });
    }
}

fn downsampleRgba(gpa: std.mem.Allocator, rgba: []const u8, src_w: u32, src_h: u32, max_dim: u32) !obj.RgbaImage {
    if (src_w <= max_dim and src_h <= max_dim) {
        const copy = try gpa.dupe(u8, rgba);
        return .{ .rgba = copy, .width = src_w, .height = src_h };
    }
    var nw: u32 = max_dim;
    var nh: u32 = max_dim;
    if (src_w >= src_h) {
        nw = max_dim;
        nh = @max(1, @as(u32, @intCast(@divTrunc(@as(u64, src_h) * max_dim, src_w))));
    } else {
        nh = max_dim;
        nw = @max(1, @as(u32, @intCast(@divTrunc(@as(u64, src_w) * max_dim, src_h))));
    }
    const out = try gpa.alloc(u8, @as(usize, nw) * @as(usize, nh) * 4);
    for (0..nh) |y| {
        for (0..nw) |x| {
            const px = boxSample(rgba, src_w, src_h, x, y, nw, nh);
            const idx = (y * @as(usize, nw) + x) * 4;
            out[idx] = px.r;
            out[idx + 1] = px.g;
            out[idx + 2] = px.b;
            out[idx + 3] = px.a;
        }
    }
    return .{ .rgba = out, .width = nw, .height = nh };
}

pub fn buildKittySeq(gpa: std.mem.Allocator, png: []const u8, cols: usize, rows: usize) ![]u8 {
    const b64_len = std.base64.standard.Encoder.calcSize(png.len);
    const b64 = try gpa.alloc(u8, b64_len);
    defer gpa.free(b64);
    _ = std.base64.standard.Encoder.encode(b64, png);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);

    const chunk_sz: usize = 4096;
    var off: usize = 0;
    var first = true;
    while (off < b64.len or first) {
        const end = @min(off + chunk_sz, b64.len);
        const more: u8 = if (end < b64.len) 1 else 0;
        var hdr_buf: [128]u8 = undefined;
        const hdr = if (first)
            std.fmt.bufPrint(&hdr_buf, "\x1b_Ga=T,f=100,c={d},r={d},C=1,q=2,m={d};", .{ cols, rows, more }) catch return error.OutOfMemory
        else
            std.fmt.bufPrint(&hdr_buf, "\x1b_Gm={d};", .{more}) catch return error.OutOfMemory;
        try out.appendSlice(gpa, hdr);
        if (end > off) try out.appendSlice(gpa, b64[off..end]);
        try out.appendSlice(gpa, "\x1b\\");
        off = end;
        first = false;
        if (off >= b64.len) break;
    }
    return out.toOwnedSlice(gpa);
}

pub fn buildIterm2Seq(gpa: std.mem.Allocator, png: []const u8, cols: usize, rows: usize) ![]u8 {
    const b64_len = std.base64.standard.Encoder.calcSize(png.len);
    const b64 = try gpa.alloc(u8, b64_len);
    defer gpa.free(b64);
    _ = std.base64.standard.Encoder.encode(b64, png);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);

    var hdr_buf: [160]u8 = undefined;
    const hdr = std.fmt.bufPrint(&hdr_buf, "\x1b[s\x1b]1337;File=inline=1;width={d};height={d};preserveAspectRatio=1;size={d}:", .{ cols, rows, png.len }) catch return error.OutOfMemory;
    try out.appendSlice(gpa, hdr);
    try out.appendSlice(gpa, b64);
    try out.appendSlice(gpa, "\x07\x1b[u");
    return out.toOwnedSlice(gpa);
}

pub fn loadImageLogo(
    gpa: std.mem.Allocator,
    path: []const u8,
    req_proto: types.ImageProtocol,
    target_rows: usize,
    out_lines: []types.LogoLine,
    accent_out: []u8,
    proto_out: *?ProtoImage,
    err_out: []u8,
) usize {
    proto_out.* = null;
    const img = decodeImage(gpa, path, 512) orelse {
        _ = types.bufPrintZ(err_out, "cannot decode image: {s}", .{path});
        return 0;
    };
    defer gpa.free(img.rgba);

    const proto = detectProtocol(req_proto);
    if (proto == .halfblock) {
        const n = renderHalfBlocks(img.rgba, img.width, img.height, target_rows, out_lines, accent_out);
        if (n == 0) {
            _ = types.bufPrintZ(err_out, "failed to render image: {s}", .{path});
        }
        return n;
    }

    if (img.width == 0 or img.height == 0 or out_lines.len == 0) {
        _ = types.bufPrintZ(err_out, "invalid image dimensions: {s}", .{path});
        return 0;
    }

    const rows: usize = @min(out_lines.len, std.math.clamp(target_rows, 10, 22));
    const raw_w: f64 = @as(f64, @floatFromInt(img.width)) * @as(f64, @floatFromInt(rows * 2)) / @as(f64, @floatFromInt(img.height));
    const cols: usize = std.math.clamp(@as(usize, @intFromFloat(@round(raw_w))), 8, 44);

    computeAccent(img.rgba, img.width, img.height, accent_out);

    const scaled = downsampleRgba(gpa, img.rgba, img.width, img.height, 512) catch {
        _ = types.bufPrintZ(err_out, "out of memory scaling image", .{});
        return 0;
    };
    defer gpa.free(scaled.rgba);

    const png = encodePngRgba(gpa, scaled.rgba, scaled.width, scaled.height) catch {
        _ = types.bufPrintZ(err_out, "failed to encode image PNG", .{});
        return 0;
    };
    defer gpa.free(png);

    const seq = switch (proto) {
        .kitty => buildKittySeq(gpa, png, cols, rows),
        .iterm2 => buildIterm2Seq(gpa, png, cols, rows),
        else => unreachable,
    } catch {
        _ = types.bufPrintZ(err_out, "out of memory encoding protocol sequence", .{});
        return 0;
    };

    proto_out.* = .{ .seq = seq, .cols = cols, .rows = rows };
    for (0..rows) |r| {
        const dst = &out_lines[r].text;
        @memset(dst[0..cols], ' ');
        dst[cols] = 0;
        out_lines[r].visible_len = cols;
    }
    return rows;
}

// ============================================================
// ANSI Terminal Card Exporter (--save PATH.png)
// ============================================================

const default_fg = [3]u8{ 0xe6, 0xed, 0xf3 };
const card_bg = [3]u8{ 0x16, 0x1b, 0x22 };
const canvas_top = [3]u8{ 0x0d, 0x11, 0x17 };
const canvas_bot = [3]u8{ 0x16, 0x1b, 0x22 };
const card_border = [3]u8{ 0x30, 0x36, 0x3d };

const Cell = struct {
    cp: u21 = ' ',
    fg: [3]u8 = default_fg,
    bg: ?[3]u8 = null,
    bold: bool = false,
};

const AnsiGrid = struct {
    gpa: std.mem.Allocator,
    rows: std.ArrayList(std.ArrayList(Cell)) = .empty,
    max_cols: usize = 0,

    fn deinit(self: *AnsiGrid) void {
        for (self.rows.items) |*row| row.deinit(self.gpa);
        self.rows.deinit(self.gpa);
    }

    fn ensureRow(self: *AnsiGrid, r: usize) !*std.ArrayList(Cell) {
        while (self.rows.items.len <= r) {
            try self.rows.append(self.gpa, .empty);
        }
        return &self.rows.items[r];
    }

    fn setCell(self: *AnsiGrid, r: usize, col: usize, cell: Cell) !void {
        const row = try self.ensureRow(r);
        while (row.items.len <= col) {
            try row.append(self.gpa, .{});
        }
        row.items[col] = cell;
        if (col + 1 > self.max_cols) self.max_cols = col + 1;
    }

    fn trimTrailingEmpty(self: *AnsiGrid) void {
        while (self.rows.items.len > 0) {
            const last = self.rows.items[self.rows.items.len - 1].items;
            var empty = true;
            for (last) |cell| {
                if (cell.cp != ' ' or cell.bg != null) {
                    empty = false;
                    break;
                }
            }
            if (!empty) break;
            var removed = self.rows.pop().?;
            removed.deinit(self.gpa);
        }
    }
};

fn parseSgrParams(params: []const u8, fg: *[3]u8, bg: *?[3]u8, bold: *bool) void {
    if (params.len == 0) {
        fg.* = default_fg;
        bg.* = null;
        bold.* = false;
        return;
    }
    var nums: [16]u32 = undefined;
    var ncount: usize = 0;
    var i: usize = 0;
    while (i <= params.len and ncount < nums.len) {
        var val: u32 = 0;
        var has_digit = false;
        while (i < params.len and params[i] != ';') : (i += 1) {
            if (params[i] >= '0' and params[i] <= '9') {
                has_digit = true;
                if (val < 10000) val = val * 10 + @as(u32, params[i] - '0');
            }
        }
        nums[ncount] = if (has_digit) val else 0;
        ncount += 1;
        if (i >= params.len) break;
        i += 1;
    }

    var k: usize = 0;
    while (k < ncount) : (k += 1) {
        const p = nums[k];
        if (p == 0) {
            fg.* = default_fg;
            bg.* = null;
            bold.* = false;
        } else if (p == 1) {
            bold.* = true;
        } else if (p == 22) {
            bold.* = false;
        } else if (p >= 30 and p <= 37) {
            const idx: u8 = @intCast((p - 30) + @as(u32, if (bold.*) 8 else 0));
            fg.* = color.indexedRgb(idx);
        } else if (p >= 90 and p <= 97) {
            fg.* = color.indexedRgb(@intCast((p - 90) + 8));
        } else if (p == 39) {
            fg.* = default_fg;
        } else if (p >= 40 and p <= 47) {
            bg.* = color.indexedRgb(@intCast(p - 40));
        } else if (p >= 100 and p <= 107) {
            bg.* = color.indexedRgb(@intCast((p - 100) + 8));
        } else if (p == 49) {
            bg.* = null;
        } else if (p == 38 or p == 48) {
            if (k + 1 >= ncount) break;
            const kind = nums[k + 1];
            if (kind == 5 and k + 2 < ncount) {
                const rgb = color.indexedRgb(@intCast(@min(nums[k + 2], 255)));
                if (p == 38) fg.* = rgb else bg.* = rgb;
                k += 2;
            } else if (kind == 2 and k + 4 < ncount) {
                const rgb = [3]u8{
                    @intCast(@min(nums[k + 2], 255)),
                    @intCast(@min(nums[k + 3], 255)),
                    @intCast(@min(nums[k + 4], 255)),
                };
                if (p == 38) fg.* = rgb else bg.* = rgb;
                k += 4;
            }
        }
    }
}

pub fn parseAnsiGrid(gpa: std.mem.Allocator, ansi: []const u8) !AnsiGrid {
    var grid = AnsiGrid{ .gpa = gpa };
    errdefer grid.deinit();

    var row: usize = 0;
    var col: usize = 0;
    var fg: [3]u8 = default_fg;
    var bg: ?[3]u8 = null;
    var bold: bool = false;

    var i: usize = 0;
    while (i < ansi.len) {
        const b = ansi[i];
        if (b == 0x1b and i + 1 < ansi.len) {
            if (ansi[i + 1] == '[') {
                var j = i + 2;
                while (j < ansi.len and ansi[j] >= 0x20 and ansi[j] <= 0x3f) : (j += 1) {}
                if (j < ansi.len) {
                    if (ansi[j] == 'm') {
                        parseSgrParams(ansi[i + 2 .. j], &fg, &bg, &bold);
                    }
                    i = j + 1;
                    continue;
                }
                break;
            }
            if (ansi[i + 1] == '_') { // APC (Kitty Graphics) -> terminated by ESC \
                var j = i + 2;
                var found = false;
                while (j + 1 < ansi.len) : (j += 1) {
                    if (ansi[j] == 0x1b and ansi[j + 1] == '\\') {
                        j += 2;
                        found = true;
                        break;
                    }
                }
                i = if (found) j else ansi.len;
                continue;
            }
            if (ansi[i + 1] == ']') { // OSC (iTerm2 inline images) -> terminated by BEL or ESC \
                var j = i + 2;
                while (j < ansi.len) : (j += 1) {
                    if (ansi[j] == 0x07) {
                        j += 1;
                        break;
                    }
                    if (ansi[j] == 0x1b and j + 1 < ansi.len and ansi[j + 1] == '\\') {
                        j += 2;
                        break;
                    }
                }
                i = j;
                continue;
            }
        }
        if (b == '\n') {
            row += 1;
            col = 0;
            i += 1;
            continue;
        }
        if (b == '\r') {
            col = 0;
            i += 1;
            continue;
        }
        if (b == '\t') {
            col = (col + 8) & ~@as(usize, 7);
            i += 1;
            continue;
        }
        if (b < 0x20) {
            i += 1;
            continue;
        }

        const seq_len = std.unicode.utf8ByteSequenceLength(b) catch {
            i += 1;
            continue;
        };
        if (i + seq_len > ansi.len) break;
        const cp = std.unicode.utf8Decode(ansi[i .. i + seq_len]) catch ' ';
        i += seq_len;

        try grid.setCell(row, col, .{ .cp = cp, .fg = fg, .bg = bg, .bold = bold });
        col += 1;
    }

    grid.trimTrailingEmpty();
    return grid;
}

// 8x8 monospace bitmap font for ASCII 0x20..0x7E (MSB = leftmost pixel)
const font8x8 = [95][8]u8{
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 }, // 0x20 ' '
    .{ 0x18, 0x3C, 0x3C, 0x18, 0x18, 0x00, 0x18, 0x00 }, // 0x21 '!'
    .{ 0x66, 0x66, 0x24, 0x00, 0x00, 0x00, 0x00, 0x00 }, // 0x22 '"'
    .{ 0x6C, 0x6C, 0xFE, 0x6C, 0xFE, 0x6C, 0x6C, 0x00 }, // 0x23 '#'
    .{ 0x18, 0x3E, 0x60, 0x3C, 0x06, 0x7C, 0x18, 0x00 }, // 0x24 '$'
    .{ 0x00, 0xC6, 0xCC, 0x18, 0x30, 0x66, 0xC6, 0x00 }, // 0x25 '%'
    .{ 0x38, 0x6C, 0x38, 0x76, 0xDC, 0xCC, 0x76, 0x00 }, // 0x26 '&'
    .{ 0x18, 0x18, 0x30, 0x00, 0x00, 0x00, 0x00, 0x00 }, // 0x27 '\''
    .{ 0x0C, 0x18, 0x30, 0x30, 0x30, 0x18, 0x0C, 0x00 }, // 0x28 '('
    .{ 0x30, 0x18, 0x0C, 0x0C, 0x0C, 0x18, 0x30, 0x00 }, // 0x29 ')'
    .{ 0x00, 0x66, 0x3C, 0xFF, 0x3C, 0x66, 0x00, 0x00 }, // 0x2A '*'
    .{ 0x00, 0x18, 0x18, 0x7E, 0x18, 0x18, 0x00, 0x00 }, // 0x2B '+'
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x18, 0x18, 0x30 }, // 0x2C ','
    .{ 0x00, 0x00, 0x00, 0x7E, 0x00, 0x00, 0x00, 0x00 }, // 0x2D '-'
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x18, 0x18, 0x00 }, // 0x2E '.'
    .{ 0x06, 0x0C, 0x18, 0x30, 0x60, 0xC0, 0x80, 0x00 }, // 0x2F '/'
    .{ 0x3C, 0x66, 0x6E, 0x76, 0x66, 0x66, 0x3C, 0x00 }, // 0x30 '0'
    .{ 0x18, 0x38, 0x18, 0x18, 0x18, 0x18, 0x7E, 0x00 }, // 0x31 '1'
    .{ 0x3C, 0x66, 0x06, 0x1C, 0x30, 0x66, 0x7E, 0x00 }, // 0x32 '2'
    .{ 0x3C, 0x66, 0x06, 0x1C, 0x06, 0x66, 0x3C, 0x00 }, // 0x33 '3'
    .{ 0x0E, 0x1E, 0x36, 0x66, 0x7F, 0x06, 0x06, 0x00 }, // 0x34 '4'
    .{ 0x7E, 0x60, 0x7C, 0x06, 0x06, 0x66, 0x3C, 0x00 }, // 0x35 '5'
    .{ 0x1C, 0x30, 0x60, 0x7C, 0x66, 0x66, 0x3C, 0x00 }, // 0x36 '6'
    .{ 0x7E, 0x66, 0x06, 0x0C, 0x18, 0x18, 0x18, 0x00 }, // 0x37 '7'
    .{ 0x3C, 0x66, 0x66, 0x3C, 0x66, 0x66, 0x3C, 0x00 }, // 0x38 '8'
    .{ 0x3C, 0x66, 0x66, 0x3E, 0x06, 0x0C, 0x38, 0x00 }, // 0x39 '9'
    .{ 0x00, 0x18, 0x18, 0x00, 0x00, 0x18, 0x18, 0x00 }, // 0x3A ':'
    .{ 0x00, 0x18, 0x18, 0x00, 0x00, 0x18, 0x18, 0x30 }, // 0x3B ';'
    .{ 0x0C, 0x18, 0x30, 0x60, 0x30, 0x18, 0x0C, 0x00 }, // 0x3C '<'
    .{ 0x00, 0x00, 0x7E, 0x00, 0x00, 0x7E, 0x00, 0x00 }, // 0x3D '='
    .{ 0x30, 0x18, 0x0C, 0x06, 0x0C, 0x18, 0x30, 0x00 }, // 0x3E '>'
    .{ 0x3C, 0x66, 0x06, 0x0C, 0x18, 0x00, 0x18, 0x00 }, // 0x3F '?'
    .{ 0x3C, 0x66, 0x6E, 0x6A, 0x6E, 0x60, 0x3C, 0x00 }, // 0x40 '@'
    .{ 0x18, 0x3C, 0x66, 0x66, 0x7E, 0x66, 0x66, 0x00 }, // 0x41 'A'
    .{ 0x7C, 0x66, 0x66, 0x7C, 0x66, 0x66, 0x7C, 0x00 }, // 0x42 'B'
    .{ 0x3C, 0x66, 0x60, 0x60, 0x60, 0x66, 0x3C, 0x00 }, // 0x43 'C'
    .{ 0x78, 0x6C, 0x66, 0x66, 0x66, 0x6C, 0x78, 0x00 }, // 0x44 'D'
    .{ 0x7E, 0x60, 0x60, 0x7C, 0x60, 0x60, 0x7E, 0x00 }, // 0x45 'E'
    .{ 0x7E, 0x60, 0x60, 0x7C, 0x60, 0x60, 0x60, 0x00 }, // 0x46 'F'
    .{ 0x3C, 0x66, 0x60, 0x6E, 0x66, 0x66, 0x3E, 0x00 }, // 0x47 'G'
    .{ 0x66, 0x66, 0x66, 0x7E, 0x66, 0x66, 0x66, 0x00 }, // 0x48 'H'
    .{ 0x3C, 0x18, 0x18, 0x18, 0x18, 0x18, 0x3C, 0x00 }, // 0x49 'I'
    .{ 0x1E, 0x0C, 0x0C, 0x0C, 0x6C, 0x6C, 0x38, 0x00 }, // 0x4A 'J'
    .{ 0x66, 0x6C, 0x78, 0x70, 0x78, 0x6C, 0x66, 0x00 }, // 0x4B 'K'
    .{ 0x60, 0x60, 0x60, 0x60, 0x60, 0x60, 0x7E, 0x00 }, // 0x4C 'L'
    .{ 0x63, 0x77, 0x7F, 0x6B, 0x63, 0x63, 0x63, 0x00 }, // 0x4D 'M'
    .{ 0x66, 0x76, 0x7E, 0x7E, 0x6E, 0x66, 0x66, 0x00 }, // 0x4E 'N'
    .{ 0x3C, 0x66, 0x66, 0x66, 0x66, 0x66, 0x3C, 0x00 }, // 0x4F 'O'
    .{ 0x7C, 0x66, 0x66, 0x7C, 0x60, 0x60, 0x60, 0x00 }, // 0x50 'P'
    .{ 0x3C, 0x66, 0x66, 0x66, 0x6E, 0x3C, 0x0E, 0x00 }, // 0x51 'Q'
    .{ 0x7C, 0x66, 0x66, 0x7C, 0x78, 0x6C, 0x66, 0x00 }, // 0x52 'R'
    .{ 0x3C, 0x66, 0x60, 0x3C, 0x06, 0x66, 0x3C, 0x00 }, // 0x53 'S'
    .{ 0x7E, 0x18, 0x18, 0x18, 0x18, 0x18, 0x18, 0x00 }, // 0x54 'T'
    .{ 0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x3C, 0x00 }, // 0x55 'U'
    .{ 0x66, 0x66, 0x66, 0x66, 0x66, 0x3C, 0x18, 0x00 }, // 0x56 'V'
    .{ 0x63, 0x63, 0x63, 0x6B, 0x7F, 0x77, 0x63, 0x00 }, // 0x57 'W'
    .{ 0x66, 0x66, 0x3C, 0x18, 0x3C, 0x66, 0x66, 0x00 }, // 0x58 'X'
    .{ 0x66, 0x66, 0x66, 0x3C, 0x18, 0x18, 0x18, 0x00 }, // 0x59 'Y'
    .{ 0x7E, 0x06, 0x0C, 0x18, 0x30, 0x60, 0x7E, 0x00 }, // 0x5A 'Z'
    .{ 0x3C, 0x30, 0x30, 0x30, 0x30, 0x30, 0x3C, 0x00 }, // 0x5B '['
    .{ 0xC0, 0x60, 0x30, 0x18, 0x0C, 0x06, 0x02, 0x00 }, // 0x5C '\\'
    .{ 0x3C, 0x0C, 0x0C, 0x0C, 0x0C, 0x0C, 0x3C, 0x00 }, // 0x5D ']'
    .{ 0x18, 0x3C, 0x66, 0x00, 0x00, 0x00, 0x00, 0x00 }, // 0x5E '^'
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x00 }, // 0x5F '_'
    .{ 0x30, 0x18, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x00 }, // 0x60 '`'
    .{ 0x00, 0x00, 0x3C, 0x06, 0x3E, 0x66, 0x3E, 0x00 }, // 0x61 'a'
    .{ 0x60, 0x60, 0x7C, 0x66, 0x66, 0x66, 0x7C, 0x00 }, // 0x62 'b'
    .{ 0x00, 0x00, 0x3C, 0x66, 0x60, 0x66, 0x3C, 0x00 }, // 0x63 'c'
    .{ 0x06, 0x06, 0x3E, 0x66, 0x66, 0x66, 0x3E, 0x00 }, // 0x64 'd'
    .{ 0x00, 0x00, 0x3C, 0x66, 0x7E, 0x60, 0x3C, 0x00 }, // 0x65 'e'
    .{ 0x1C, 0x30, 0x7C, 0x30, 0x30, 0x30, 0x30, 0x00 }, // 0x66 'f'
    .{ 0x00, 0x00, 0x3E, 0x66, 0x66, 0x3E, 0x06, 0x3C }, // 0x67 'g'
    .{ 0x60, 0x60, 0x7C, 0x66, 0x66, 0x66, 0x66, 0x00 }, // 0x68 'h'
    .{ 0x18, 0x00, 0x38, 0x18, 0x18, 0x18, 0x3C, 0x00 }, // 0x69 'i'
    .{ 0x0C, 0x00, 0x1C, 0x0C, 0x0C, 0x6C, 0x6C, 0x38 }, // 0x6A 'j'
    .{ 0x60, 0x60, 0x66, 0x6C, 0x78, 0x6C, 0x66, 0x00 }, // 0x6B 'k'
    .{ 0x38, 0x18, 0x18, 0x18, 0x18, 0x18, 0x3C, 0x00 }, // 0x6C 'l'
    .{ 0x00, 0x00, 0x66, 0x7F, 0x6B, 0x63, 0x63, 0x00 }, // 0x6D 'm'
    .{ 0x00, 0x00, 0x7C, 0x66, 0x66, 0x66, 0x66, 0x00 }, // 0x6E 'n'
    .{ 0x00, 0x00, 0x3C, 0x66, 0x66, 0x66, 0x3C, 0x00 }, // 0x6F 'o'
    .{ 0x00, 0x00, 0x7C, 0x66, 0x66, 0x7C, 0x60, 0x60 }, // 0x70 'p'
    .{ 0x00, 0x00, 0x3E, 0x66, 0x66, 0x3E, 0x06, 0x06 }, // 0x71 'q'
    .{ 0x00, 0x00, 0x7C, 0x66, 0x60, 0x60, 0x60, 0x00 }, // 0x72 'r'
    .{ 0x00, 0x00, 0x3E, 0x60, 0x3C, 0x06, 0x7C, 0x00 }, // 0x73 's'
    .{ 0x30, 0x30, 0x7C, 0x30, 0x30, 0x36, 0x1C, 0x00 }, // 0x74 't'
    .{ 0x00, 0x00, 0x66, 0x66, 0x66, 0x66, 0x3E, 0x00 }, // 0x75 'u'
    .{ 0x00, 0x00, 0x66, 0x66, 0x66, 0x3C, 0x18, 0x00 }, // 0x76 'v'
    .{ 0x00, 0x00, 0x63, 0x6B, 0x7F, 0x7F, 0x36, 0x00 }, // 0x77 'w'
    .{ 0x00, 0x00, 0x66, 0x3C, 0x18, 0x3C, 0x66, 0x00 }, // 0x78 'x'
    .{ 0x00, 0x00, 0x66, 0x66, 0x66, 0x3E, 0x06, 0x3C }, // 0x79 'y'
    .{ 0x00, 0x00, 0x7E, 0x0C, 0x18, 0x30, 0x7E, 0x00 }, // 0x7A 'z'
    .{ 0x0E, 0x18, 0x18, 0x70, 0x18, 0x18, 0x0E, 0x00 }, // 0x7B '{'
    .{ 0x18, 0x18, 0x18, 0x00, 0x18, 0x18, 0x18, 0x00 }, // 0x7C '|'
    .{ 0x70, 0x18, 0x18, 0x0E, 0x18, 0x18, 0x70, 0x00 }, // 0x7D '}'
    .{ 0x32, 0x4C, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 }, // 0x7E '~'
};

fn putPixel(buf: []u8, width: usize, height: usize, x: isize, y: isize, rgb: [3]u8) void {
    if (x < 0 or y < 0) return;
    const ux: usize = @intCast(x);
    const uy: usize = @intCast(y);
    if (ux >= width or uy >= height) return;
    const idx = (uy * width + ux) * 3;
    buf[idx] = rgb[0];
    buf[idx + 1] = rgb[1];
    buf[idx + 2] = rgb[2];
}

fn fillRect(buf: []u8, width: usize, height: usize, x0: usize, y0: usize, w: usize, h: usize, rgb: [3]u8) void {
    var y = y0;
    while (y < @min(y0 + h, height)) : (y += 1) {
        var x = x0;
        while (x < @min(x0 + w, width)) : (x += 1) {
            const idx = (y * width + x) * 3;
            buf[idx] = rgb[0];
            buf[idx + 1] = rgb[1];
            buf[idx + 2] = rgb[2];
        }
    }
}

fn drawCircle(buf: []u8, width: usize, height: usize, cx: isize, cy: isize, r: isize, rgb: [3]u8) void {
    var dy: isize = -r;
    while (dy <= r) : (dy += 1) {
        var dx: isize = -r;
        while (dx <= r) : (dx += 1) {
            if (dx * dx + dy * dy <= r * r) {
                putPixel(buf, width, height, cx + dx, cy + dy, rgb);
            }
        }
    }
}

fn insideRoundedRect(x: isize, y: isize, x0: isize, y0: isize, w: isize, h: isize, r: isize) bool {
    if (x < x0 or y < y0 or x >= x0 + w or y >= y0 + h) return false;
    const rx = if (x < x0 + r) (x0 + r - x) else if (x >= x0 + w - r) (x - (x0 + w - r - 1)) else 0;
    const ry = if (y < y0 + r) (y0 + r - y) else if (y >= y0 + h - r) (y - (y0 + h - r - 1)) else 0;
    if (rx == 0 or ry == 0) return true;
    return rx * rx + ry * ry <= r * r;
}

fn blendRgb(bg: [3]u8, fg: [3]u8, alpha: f32) [3]u8 {
    return .{
        @intFromFloat(@as(f32, @floatFromInt(bg[0])) * (1.0 - alpha) + @as(f32, @floatFromInt(fg[0])) * alpha),
        @intFromFloat(@as(f32, @floatFromInt(bg[1])) * (1.0 - alpha) + @as(f32, @floatFromInt(fg[1])) * alpha),
        @intFromFloat(@as(f32, @floatFromInt(bg[2])) * (1.0 - alpha) + @as(f32, @floatFromInt(fg[2])) * alpha),
    };
}

fn drawCell(buf: []u8, width: usize, height: usize, x0: usize, y0: usize, cell: Cell) void {
    const cw: usize = 10;
    const ch: usize = 18;
    if (cell.bg) |bg| {
        fillRect(buf, width, height, x0, y0, cw, ch, bg);
    }

    const cp = cell.cp;
    if (cp == ' ') return;

    if (cp == 0x2580) { // '▀'
        fillRect(buf, width, height, x0, y0, cw, 9, cell.fg);
        return;
    }
    if (cp == 0x2584) { // '▄'
        fillRect(buf, width, height, x0, y0 + 9, cw, 9, cell.fg);
        return;
    }
    if (cp == 0x2588) { // '█'
        fillRect(buf, width, height, x0, y0, cw, ch, cell.fg);
        return;
    }
    if (cp == 0x25A0) { // '■'
        fillRect(buf, width, height, x0 + 1, y0 + 5, 8, 8, cell.fg);
        return;
    }
    if (cp == 0x2591 or cp == 0x2592 or cp == 0x2593) { // '░▒▓'
        const density: f32 = if (cp == 0x2591) 0.25 else if (cp == 0x2592) 0.50 else 0.75;
        const base = cell.bg orelse card_bg;
        const col = blendRgb(base, cell.fg, density);
        fillRect(buf, width, height, x0, y0, cw, ch, col);
        return;
    }
    if (cp >= 0x2800 and cp <= 0x28FF) { // Braille 2x4 dots
        const mask = cp - 0x2800;
        const dot_bits = [8]struct { bit: u8, col: usize, row: usize }{
            .{ .bit = 0x01, .col = 0, .row = 0 },
            .{ .bit = 0x02, .col = 0, .row = 1 },
            .{ .bit = 0x04, .col = 0, .row = 2 },
            .{ .bit = 0x40, .col = 0, .row = 3 },
            .{ .bit = 0x08, .col = 1, .row = 0 },
            .{ .bit = 0x10, .col = 1, .row = 1 },
            .{ .bit = 0x20, .col = 1, .row = 2 },
            .{ .bit = 0x80, .col = 1, .row = 3 },
        };
        for (dot_bits) |d| {
            if ((mask & d.bit) != 0) {
                fillRect(buf, width, height, x0 + 1 + d.col * 5, y0 + 2 + d.row * 4, 3, 2, cell.fg);
            }
        }
        return;
    }
    if (cp == 0x00B0) { // '°'
        fillRect(buf, width, height, x0 + 3, y0 + 2, 4, 1, cell.fg);
        fillRect(buf, width, height, x0 + 3, y0 + 6, 4, 1, cell.fg);
        fillRect(buf, width, height, x0 + 2, y0 + 3, 1, 3, cell.fg);
        fillRect(buf, width, height, x0 + 7, y0 + 3, 1, 3, cell.fg);
        return;
    }
    // Box-drawing basics
    const has_left = cp == 0x2500 or cp == 0x2510 or cp == 0x2518 or cp == 0x2524 or cp == 0x252C or cp == 0x2534 or cp == 0x253C;
    const has_right = cp == 0x2500 or cp == 0x250C or cp == 0x2514 or cp == 0x251C or cp == 0x252C or cp == 0x2534 or cp == 0x253C;
    const has_up = cp == 0x2502 or cp == 0x2514 or cp == 0x2518 or cp == 0x251C or cp == 0x2524 or cp == 0x2534 or cp == 0x253C;
    const has_down = cp == 0x2502 or cp == 0x250C or cp == 0x2510 or cp == 0x251C or cp == 0x2524 or cp == 0x252C or cp == 0x253C;
    if (has_left or has_right or has_up or has_down) {
        if (has_left) fillRect(buf, width, height, x0, y0 + 8, 6, 2, cell.fg);
        if (has_right) fillRect(buf, width, height, x0 + 4, y0 + 8, 6, 2, cell.fg);
        if (has_up) fillRect(buf, width, height, x0 + 4, y0, 2, 10, cell.fg);
        if (has_down) fillRect(buf, width, height, x0 + 4, y0 + 8, 2, 10, cell.fg);
        return;
    }

    if (cp >= 0x20 and cp <= 0x7E) {
        const glyph = font8x8[cp - 0x20];
        for (0..8) |gy| {
            const row_bits = glyph[gy];
            for (0..8) |gx| {
                if ((row_bits & (@as(u8, 0x80) >> @intCast(gx))) != 0) {
                    const px = x0 + 1 + gx;
                    const py = y0 + 1 + gy * 2;
                    fillRect(buf, width, height, px, py, if (cell.bold) 2 else 1, 2, cell.fg);
                }
            }
        }
        return;
    }

    // Common Unicode punctuation / symbols for portable fallback
    if (cp == 0x2013 or cp == 0x2014) { // '–' / '—'
        const w: usize = if (cp == 0x2014) 9 else 6;
        const ox: usize = (cw - w) / 2;
        fillRect(buf, width, height, x0 + ox, y0 + 8, w, 2, cell.fg);
        return;
    }
    if (cp == 0x2022) { // '•'
        drawCircle(buf, width, height, @intCast(x0 + 5), @intCast(y0 + 9), 2, cell.fg);
        return;
    }
    if (cp == 0x2026) { // '…'
        fillRect(buf, width, height, x0 + 1, y0 + 13, 1, 2, cell.fg);
        fillRect(buf, width, height, x0 + 4, y0 + 13, 1, 2, cell.fg);
        fillRect(buf, width, height, x0 + 7, y0 + 13, 1, 2, cell.fg);
        return;
    }
    if (cp == 0x00D7) { // '×'
        for (0..7) |d| {
            fillRect(buf, width, height, x0 + 2 + d, y0 + 6 + d, 1, 2, cell.fg);
            fillRect(buf, width, height, x0 + 8 - d, y0 + 6 + d, 1, 2, cell.fg);
        }
        return;
    }
    if (cp == 0x2192 or cp == 0x2190) { // '→' / '←'
        fillRect(buf, width, height, x0 + 1, y0 + 8, 8, 2, cell.fg);
        const ax: usize = if (cp == 0x2192) x0 + 6 else x0 + 3;
        fillRect(buf, width, height, ax, y0 + 6, 1, 2, cell.fg);
        fillRect(buf, width, height, ax, y0 + 10, 1, 2, cell.fg);
        return;
    }

    // Visible replacement box ('□') for any unmapped non-space glyph so nothing is silently dropped.
    fillRect(buf, width, height, x0 + 2, y0 + 4, 6, 1, cell.fg);
    fillRect(buf, width, height, x0 + 2, y0 + 13, 6, 1, cell.fg);
    fillRect(buf, width, height, x0 + 2, y0 + 4, 1, 10, cell.fg);
    fillRect(buf, width, height, x0 + 7, y0 + 4, 1, 10, cell.fg);
}

fn adler32(data: []const u8) u32 {
    const mod_adler: u32 = 65521;
    var a: u32 = 1;
    var b: u32 = 0;
    for (data) |byte| {
        a = (a + byte) % mod_adler;
        b = (b + a) % mod_adler;
    }
    return (b << 16) | a;
}

fn zlibCompressStored(gpa: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.append(gpa, 0x78);
    try out.append(gpa, 0x01);

    var off: usize = 0;
    while (true) {
        const rem = raw.len - off;
        const chunk_len: u16 = @intCast(@min(rem, 65535));
        const is_final: u8 = if (off + chunk_len >= raw.len) 1 else 0;
        try out.append(gpa, is_final);
        var len_bytes: [2]u8 = undefined;
        std.mem.writeInt(u16, &len_bytes, chunk_len, .little);
        try out.appendSlice(gpa, &len_bytes);
        std.mem.writeInt(u16, &len_bytes, ~chunk_len, .little);
        try out.appendSlice(gpa, &len_bytes);
        if (chunk_len > 0) {
            try out.appendSlice(gpa, raw[off .. off + chunk_len]);
        }
        off += chunk_len;
        if (is_final == 1) break;
    }

    var adler_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &adler_bytes, adler32(raw), .big);
    try out.appendSlice(gpa, &adler_bytes);
    return out.toOwnedSlice(gpa);
}

var g_z_tried: bool = false;
var g_z_bound: ?*const fn (c_ulong) callconv(.c) c_ulong = null;
var g_z_compress2: ?*const fn ([*]u8, *c_ulong, [*]const u8, c_ulong, c_int) callconv(.c) c_int = null;

fn ensureZlib() bool {
    if (comptime os_tag == .windows) return false;
    if (!g_z_tried) {
        g_z_tried = true;
        const libs: []const [*:0]const u8 = if (comptime os_tag == .macos)
            &.{ "libz.1.dylib", "libz.dylib" }
        else
            &.{ "libz.so.1", "libz.so" };
        for (libs) |lib| {
            const h = c.dlopen(lib, c.RTLD_LAZY) orelse continue;
            const cb_sym = c.dlsym(h, "compressBound");
            const c2_sym = c.dlsym(h, "compress2");
            if (cb_sym != null and c2_sym != null) {
                g_z_bound = @ptrCast(@alignCast(cb_sym.?));
                g_z_compress2 = @ptrCast(@alignCast(c2_sym.?));
                break;
            }
            _ = c.dlclose(h);
        }
    }
    return g_z_bound != null and g_z_compress2 != null;
}

fn zlibCompress(gpa: std.mem.Allocator, raw: []const u8) ![]u8 {
    if (ensureZlib()) {
        var dest_len: c_ulong = g_z_bound.?(@intCast(raw.len));
        const dest = try gpa.alloc(u8, @intCast(dest_len));
        if (g_z_compress2.?(dest.ptr, &dest_len, raw.ptr, @intCast(raw.len), 6) == 0) {
            if (dest_len < dest.len) {
                return gpa.realloc(dest, @intCast(dest_len));
            }
            return dest;
        }
        gpa.free(dest);
    }
    return zlibCompressStored(gpa, raw);
}

fn appendPngChunk(gpa: std.mem.Allocator, out: *std.ArrayList(u8), chunk_type: *const [4]u8, data: []const u8) !void {
    var len_be: [4]u8 = undefined;
    std.mem.writeInt(u32, &len_be, @intCast(data.len), .big);
    try out.appendSlice(gpa, &len_be);
    try out.appendSlice(gpa, chunk_type);
    if (data.len > 0) try out.appendSlice(gpa, data);

    var hasher = std.hash.Crc32.init();
    hasher.update(chunk_type);
    if (data.len > 0) hasher.update(data);
    var crc_be: [4]u8 = undefined;
    std.mem.writeInt(u32, &crc_be, hasher.final(), .big);
    try out.appendSlice(gpa, &crc_be);
}

fn encodePngInternal(gpa: std.mem.Allocator, pixels: []const u8, width: u32, height: u32, channels: usize, color_type: u8) ![]u8 {
    const stride = @as(usize, width) * channels;
    const raw_len = @as(usize, height) * (1 + stride);
    const raw = try gpa.alloc(u8, raw_len);
    defer gpa.free(raw);

    for (0..height) |y| {
        const dst_off = y * (1 + stride);
        raw[dst_off] = 0; // filter: None
        const src_off = y * stride;
        @memcpy(raw[dst_off + 1 .. dst_off + 1 + stride], pixels[src_off .. src_off + stride]);
    }

    const compressed = try zlibCompress(gpa, raw);
    defer gpa.free(compressed);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, "\x89PNG\r\n\x1a\n");

    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], width, .big);
    std.mem.writeInt(u32, ihdr[4..8], height, .big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = color_type;
    ihdr[10] = 0; // compression
    ihdr[11] = 0; // filter
    ihdr[12] = 0; // interlace
    try appendPngChunk(gpa, &out, "IHDR", &ihdr);
    try appendPngChunk(gpa, &out, "IDAT", compressed);
    try appendPngChunk(gpa, &out, "IEND", "");
    return out.toOwnedSlice(gpa);
}

pub fn encodePngRgb(gpa: std.mem.Allocator, rgb: []const u8, width: u32, height: u32) ![]u8 {
    return encodePngInternal(gpa, rgb, width, height, 3, 2);
}

pub fn encodePngRgba(gpa: std.mem.Allocator, rgba: []const u8, width: u32, height: u32) ![]u8 {
    return encodePngInternal(gpa, rgba, width, height, 4, 6);
}

fn isGeometricCp(cp: u21) bool {
    if (cp == ' ') return true;
    if (cp == 0x2580 or cp == 0x2584 or cp == 0x2588 or cp == 0x25A0) return true;
    if (cp == 0x2591 or cp == 0x2592 or cp == 0x2593) return true;
    if (cp >= 0x2800 and cp <= 0x28FF) return true;
    return cp == 0x2500 or cp == 0x2502 or cp == 0x250C or cp == 0x2510 or
        cp == 0x2514 or cp == 0x2518 or cp == 0x251C or cp == 0x2524 or
        cp == 0x252C or cp == 0x2534 or cp == 0x253C;
}

fn fillRgbaRect(buf: []u8, width: usize, height: usize, x0: usize, y0: usize, w: usize, h: usize, rgb: [3]u8) void {
    var y = y0;
    while (y < @min(y0 + h, height)) : (y += 1) {
        var x = x0;
        while (x < @min(x0 + w, width)) : (x += 1) {
            const idx = (y * width + x) * 4;
            buf[idx] = rgb[0];
            buf[idx + 1] = rgb[1];
            buf[idx + 2] = rgb[2];
            buf[idx + 3] = 255;
        }
    }
}

fn drawCellGeomRgba(buf: []u8, width: usize, height: usize, x0: usize, y0: usize, cw: usize, ch: usize, cell: Cell) void {
    if (cell.bg) |bg| {
        fillRgbaRect(buf, width, height, x0, y0, cw, ch, bg);
    }
    const cp = cell.cp;
    if (cp == ' ') return;
    if (cp == 0x2580) {
        fillRgbaRect(buf, width, height, x0, y0, cw, ch / 2, cell.fg);
    } else if (cp == 0x2584) {
        fillRgbaRect(buf, width, height, x0, y0 + ch / 2, cw, ch - ch / 2, cell.fg);
    } else if (cp == 0x2588) {
        fillRgbaRect(buf, width, height, x0, y0, cw, ch, cell.fg);
    } else if (cp == 0x25A0) {
        const sq = @min(cw, ch - 6);
        fillRgbaRect(buf, width, height, x0 + (cw - sq) / 2, y0 + (ch - sq) / 2, sq, sq, cell.fg);
    } else if (cp == 0x2591 or cp == 0x2592 or cp == 0x2593) {
        const density: f32 = if (cp == 0x2591) 0.25 else if (cp == 0x2592) 0.50 else 0.75;
        fillRgbaRect(buf, width, height, x0, y0, cw, ch, blendRgb(cell.bg orelse card_bg, cell.fg, density));
    } else if (cp >= 0x2800 and cp <= 0x28FF) {
        const mask = cp - 0x2800;
        const dw = @max(@as(usize, 2), cw / 3);
        const dh = @max(@as(usize, 2), ch / 6);
        const dot_bits = [8]struct { bit: u8, col: usize, row: usize }{
            .{ .bit = 0x01, .col = 0, .row = 0 },
            .{ .bit = 0x02, .col = 0, .row = 1 },
            .{ .bit = 0x04, .col = 0, .row = 2 },
            .{ .bit = 0x40, .col = 0, .row = 3 },
            .{ .bit = 0x08, .col = 1, .row = 0 },
            .{ .bit = 0x10, .col = 1, .row = 1 },
            .{ .bit = 0x20, .col = 1, .row = 2 },
            .{ .bit = 0x80, .col = 1, .row = 3 },
        };
        for (dot_bits) |d| {
            if ((mask & d.bit) != 0) {
                const dx = x0 + (cw * (1 + d.col * 2)) / 4 - dw / 2;
                const dy = y0 + (ch * (1 + d.row * 2)) / 8 - dh / 2;
                fillRgbaRect(buf, width, height, dx, dy, dw, dh, cell.fg);
            }
        }
    } else {
        const has_left = cp == 0x2500 or cp == 0x2510 or cp == 0x2518 or cp == 0x2524 or cp == 0x252C or cp == 0x2534 or cp == 0x253C;
        const has_right = cp == 0x2500 or cp == 0x250C or cp == 0x2514 or cp == 0x251C or cp == 0x252C or cp == 0x2534 or cp == 0x253C;
        const has_up = cp == 0x2502 or cp == 0x2514 or cp == 0x2518 or cp == 0x251C or cp == 0x2524 or cp == 0x2534 or cp == 0x253C;
        const has_down = cp == 0x2502 or cp == 0x250C or cp == 0x2510 or cp == 0x251C or cp == 0x2524 or cp == 0x252C or cp == 0x253C;
        const mx = cw / 2;
        const my = ch / 2;
        if (has_left) fillRgbaRect(buf, width, height, x0, y0 + my - 1, mx + 1, 2, cell.fg);
        if (has_right) fillRgbaRect(buf, width, height, x0 + mx - 1, y0 + my - 1, cw - mx + 1, 2, cell.fg);
        if (has_up) fillRgbaRect(buf, width, height, x0 + mx - 1, y0, 2, my + 1, cell.fg);
        if (has_down) fillRgbaRect(buf, width, height, x0 + mx - 1, y0 + my - 1, 2, ch - my + 1, cell.fg);
    }
}

fn fillCleanCardBg(buf: []u8, channels: usize, img_w: usize, img_h: usize, outer_margin: usize, card_w: usize, card_h: usize, radius: isize) void {
    const r_u: usize = @intCast(radius);
    const om: isize = @intCast(outer_margin);
    const cw_i: isize = @intCast(card_w);
    const ch_i: isize = @intCast(card_h);
    for (0..img_h) |y| {
        const t: f32 = if (img_h > 1) @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(img_h - 1)) else 0.0;
        const bg_grad = blendRgb(canvas_top, canvas_bot, t);
        const in_middle = y >= outer_margin + r_u and y < outer_margin + card_h - r_u;
        if (in_middle) {
            for (0..img_w) |x| {
                const px_rgb = if (x == outer_margin or x == outer_margin + card_w - 1)
                    card_border
                else if (x > outer_margin and x < outer_margin + card_w - 1)
                    card_bg
                else
                    bg_grad;
                const idx = (y * img_w + x) * channels;
                buf[idx] = px_rgb[0];
                buf[idx + 1] = px_rgb[1];
                buf[idx + 2] = px_rgb[2];
                if (channels == 4) buf[idx + 3] = 255;
            }
            continue;
        }
        for (0..img_w) |x| {
            const xi: isize = @intCast(x);
            const yi: isize = @intCast(y);
            var px_rgb = bg_grad;
            if (insideRoundedRect(xi, yi, om, om, cw_i, ch_i, radius)) {
                px_rgb = if (!insideRoundedRect(xi, yi, om + 1, om + 1, cw_i - 2, ch_i - 2, radius - 1))
                    card_border
                else
                    card_bg;
            }
            const idx = (y * img_w + x) * channels;
            buf[idx] = px_rgb[0];
            buf[idx + 1] = px_rgb[1];
            buf[idx + 2] = px_rgb[2];
            if (channels == 4) buf[idx + 3] = 255;
        }
    }
}

fn renderAnsiCardMacosRgb(gpa: std.mem.Allocator, grid: *const AnsiGrid, out_w: *u32, out_h: *u32) ?[]u8 {
    if (comptime os_tag != .macos) return null;
    const cf = c.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", c.RTLD_LAZY) orelse return null;
    const cg = c.dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", c.RTLD_LAZY) orelse return null;
    const ct = c.dlopen("/System/Library/Frameworks/CoreText.framework/CoreText", c.RTLD_LAZY) orelse return null;

    const kCFStringEncodingUTF8: u32 = 0x08000100;
    const cfRelease: *const fn (*anyopaque) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(cf, "CFRelease") orelse return null));
    const cfStrCreate: *const fn (?*anyopaque, [*:0]const u8, u32) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cf, "CFStringCreateWithCString") orelse return null));
    const cfDictCreate: *const fn (?*anyopaque, [*]const *anyopaque, [*]const *anyopaque, isize, ?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cf, "CFDictionaryCreate") orelse return null));
    const cfAttrCreate: *const fn (?*anyopaque, *anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cf, "CFAttributedStringCreate") orelse return null));
    const cf_true_sym = c.dlsym(cf, "kCFBooleanTrue") orelse return null;
    const cf_key_cb = c.dlsym(cf, "kCFTypeDictionaryKeyCallBacks");
    const cf_val_cb = c.dlsym(cf, "kCFTypeDictionaryValueCallBacks");

    const csDeviceRgb: *const fn () callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cg, "CGColorSpaceCreateDeviceRGB") orelse return null));
    const ctxCreate: *const fn (*anyopaque, usize, usize, usize, usize, *anyopaque, u32) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(cg, "CGBitmapContextCreate") orelse return null));
    const ctxSetFillRgb: *const fn (*anyopaque, f64, f64, f64, f64) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(cg, "CGContextSetRGBFillColor") orelse return null));
    const ctxSetTextPos: *const fn (*anyopaque, f64, f64) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(cg, "CGContextSetTextPosition") orelse return null));

    const fontCreate: *const fn (*anyopaque, f64, ?*const anyopaque) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(ct, "CTFontCreateWithName") orelse return null));
    const lineCreate: *const fn (*anyopaque) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(ct, "CTLineCreateWithAttributedString") orelse return null));
    const lineDraw: *const fn (*anyopaque, *anyopaque) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(ct, "CTLineDraw") orelse return null));
    const lineBounds: *const fn (*anyopaque, ?*f64, ?*f64, ?*f64) callconv(.c) f64 =
        @ptrCast(@alignCast(c.dlsym(ct, "CTLineGetTypographicBounds") orelse return null));
    const k_font_sym = c.dlsym(ct, "kCTFontAttributeName") orelse return null;
    const k_fgctx_sym = c.dlsym(ct, "kCTForegroundColorFromContextAttributeName") orelse return null;

    const cf_true: *anyopaque = @as(*const *anyopaque, @ptrCast(@alignCast(cf_true_sym))).*;
    const k_font: *anyopaque = @as(*const *anyopaque, @ptrCast(@alignCast(k_font_sym))).*;
    const k_fgctx: *anyopaque = @as(*const *anyopaque, @ptrCast(@alignCast(k_fgctx_sym))).*;

    const font_name = cfStrCreate(null, "Menlo", kCFStringEncodingUTF8) orelse return null;
    defer cfRelease(font_name);
    const font_name_bold = cfStrCreate(null, "Menlo-Bold", kCFStringEncodingUTF8) orelse return null;
    defer cfRelease(font_name_bold);

    const font_reg = fontCreate(font_name, 18.0, null) orelse return null;
    defer cfRelease(font_reg);
    const font_bold = fontCreate(font_name_bold, 18.0, null) orelse font_reg;
    defer if (font_bold != font_reg) cfRelease(font_bold);

    const keys_reg = [2]*anyopaque{ k_font, k_fgctx };
    const vals_reg = [2]*anyopaque{ font_reg, cf_true };
    const attrs_reg = cfDictCreate(null, &keys_reg, &vals_reg, 2, cf_key_cb, cf_val_cb) orelse return null;
    defer cfRelease(attrs_reg);

    const keys_bold = [2]*anyopaque{ k_font, k_fgctx };
    const vals_bold = [2]*anyopaque{ font_bold, cf_true };
    const attrs_bold = cfDictCreate(null, &keys_bold, &vals_bold, 2, cf_key_cb, cf_val_cb) orelse return null;
    defer cfRelease(attrs_bold);

    // Measure monospace cell width for Menlo 18pt.
    var cell_w: usize = 11;
    if (cfStrCreate(null, "M", kCFStringEncodingUTF8)) |m_str| {
        defer cfRelease(m_str);
        if (cfAttrCreate(null, m_str, attrs_reg)) |m_attr| {
            defer cfRelease(m_attr);
            if (lineCreate(m_attr)) |m_line| {
                defer cfRelease(m_line);
                const adv = lineBounds(m_line, null, null, null);
                if (adv >= 6.0 and adv <= 32.0) cell_w = @intFromFloat(@ceil(adv));
            }
        }
    }
    const cell_h: usize = 24;
    const outer_margin: usize = 20;
    const pad_x: usize = 24;
    const pad_y: usize = 20;
    const radius: isize = 10;

    const card_w = grid.max_cols * cell_w + pad_x * 2;
    const card_h = grid.rows.items.len * cell_h + pad_y * 2;
    const img_w = card_w + outer_margin * 2;
    const img_h = card_h + outer_margin * 2;

    const rgba = gpa.alloc(u8, img_w * img_h * 4) catch return null;
    defer gpa.free(rgba);

    fillCleanCardBg(rgba, 4, img_w, img_h, outer_margin, card_w, card_h, radius);

    const text_x0 = outer_margin + pad_x;
    const text_y0 = outer_margin + pad_y;
    for (grid.rows.items, 0..) |row, r| {
        for (row.items, 0..) |cell, col| {
            drawCellGeomRgba(rgba, img_w, img_h, text_x0 + col * cell_w, text_y0 + r * cell_h, cell_w, cell_h, cell);
        }
    }

    const cs = csDeviceRgb() orelse return null;
    defer cfRelease(cs);
    const ctx = ctxCreate(rgba.ptr, img_w, img_h, 8, img_w * 4, cs, 0x4001) orelse return null;
    defer cfRelease(ctx);

    var run_buf: std.ArrayList(u8) = .empty;
    defer run_buf.deinit(gpa);

    for (grid.rows.items, 0..) |row, r| {
        const baseline_y: f64 = @floatFromInt(img_h - (text_y0 + (r + 1) * cell_h) + 6);
        var col: usize = 0;
        while (col < row.items.len) {
            const c0 = row.items[col];
            if (isGeometricCp(c0.cp)) {
                col += 1;
                continue;
            }
            run_buf.clearRetainingCapacity();
            const start_col = col;
            while (col < row.items.len) : (col += 1) {
                const cc = row.items[col];
                if (isGeometricCp(cc.cp) or !rgbEq(cc.fg, c0.fg) or cc.bold != c0.bold) break;
                var utf8: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(cc.cp, &utf8) catch continue;
                run_buf.appendSlice(gpa, utf8[0..n]) catch break;
            }
            if (run_buf.items.len == 0) continue;
            run_buf.append(gpa, 0) catch continue;
            const zslice: [*:0]const u8 = @ptrCast(run_buf.items.ptr);
            const cf_s = cfStrCreate(null, zslice, kCFStringEncodingUTF8) orelse continue;
            defer cfRelease(cf_s);
            const attr_dict = if (c0.bold) attrs_bold else attrs_reg;
            const attr_s = cfAttrCreate(null, cf_s, attr_dict) orelse continue;
            defer cfRelease(attr_s);
            const line = lineCreate(attr_s) orelse continue;
            defer cfRelease(line);

            ctxSetFillRgb(
                ctx,
                @as(f64, @floatFromInt(c0.fg[0])) / 255.0,
                @as(f64, @floatFromInt(c0.fg[1])) / 255.0,
                @as(f64, @floatFromInt(c0.fg[2])) / 255.0,
                1.0,
            );
            ctxSetTextPos(ctx, @floatFromInt(text_x0 + start_col * cell_w), baseline_y);
            lineDraw(line, ctx);
        }
    }

    const rgb = gpa.alloc(u8, img_w * img_h * 3) catch return null;
    const npx = img_w * img_h;
    for (0..npx) |p| {
        rgb[p * 3] = rgba[p * 4];
        rgb[p * 3 + 1] = rgba[p * 4 + 1];
        rgb[p * 3 + 2] = rgba[p * 4 + 2];
    }
    out_w.* = @intCast(img_w);
    out_h.* = @intCast(img_h);
    return rgb;
}

fn swapRB4(buf: []u8) void {
    var i: usize = 0;
    while (i + 3 < buf.len) : (i += 4) {
        const tmp = buf[i];
        buf[i] = buf[i + 2];
        buf[i + 2] = tmp;
    }
}

fn renderAnsiCardCairoRgb(gpa: std.mem.Allocator, grid: *const AnsiGrid, out_w: *u32, out_h: *u32) ?[]u8 {
    if (comptime !(os_tag == .linux or util.is_bsd)) return null;
    const TextExtents = extern struct {
        x_bearing: f64,
        y_bearing: f64,
        width: f64,
        height: f64,
        x_advance: f64,
        y_advance: f64,
    };

    const h = c.dlopen("libcairo.so.2", c.RTLD_LAZY) orelse c.dlopen("libcairo.so", c.RTLD_LAZY) orelse return null;
    const surfCreate: *const fn ([*]u8, c_int, c_int, c_int, c_int) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_image_surface_create_for_data") orelse return null));
    const surfFlush: *const fn (*anyopaque) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_surface_flush") orelse return null));
    const surfDestroy: *const fn (*anyopaque) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_surface_destroy") orelse return null));
    const crCreate: *const fn (*anyopaque) callconv(.c) ?*anyopaque =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_create") orelse return null));
    const crDestroy: *const fn (*anyopaque) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_destroy") orelse return null));
    const selFont: *const fn (*anyopaque, [*:0]const u8, c_int, c_int) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_select_font_face") orelse return null));
    const setSize: *const fn (*anyopaque, f64) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_set_font_size") orelse return null));
    const textExt: *const fn (*anyopaque, [*:0]const u8, *TextExtents) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_text_extents") orelse return null));
    const setSrcRgb: *const fn (*anyopaque, f64, f64, f64) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_set_source_rgb") orelse return null));
    const moveTo: *const fn (*anyopaque, f64, f64) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_move_to") orelse return null));
    const showText: *const fn (*anyopaque, [*:0]const u8) callconv(.c) void =
        @ptrCast(@alignCast(c.dlsym(h, "cairo_show_text") orelse return null));

    // Measure cell width using a 1x1 scratch surface.
    var scratch: [4]u8 = .{ 0, 0, 0, 255 };
    var cell_w: usize = 11;
    if (surfCreate(&scratch, 0, 1, 1, 4)) |msurf| {
        defer surfDestroy(msurf);
        if (crCreate(msurf)) |mcr| {
            defer crDestroy(mcr);
            selFont(mcr, "monospace", 0, 0);
            setSize(mcr, 18.0);
            var ext = std.mem.zeroes(TextExtents);
            textExt(mcr, "M", &ext);
            if (ext.x_advance >= 6.0 and ext.x_advance <= 32.0) {
                cell_w = @intFromFloat(@ceil(ext.x_advance));
            }
        }
    }

    const cell_h: usize = 24;
    const outer_margin: usize = 20;
    const pad_x: usize = 24;
    const pad_y: usize = 20;
    const radius: isize = 10;

    const card_w = grid.max_cols * cell_w + pad_x * 2;
    const card_h = grid.rows.items.len * cell_h + pad_y * 2;
    const img_w = card_w + outer_margin * 2;
    const img_h = card_h + outer_margin * 2;

    const bgra = gpa.alloc(u8, img_w * img_h * 4) catch return null;
    defer gpa.free(bgra);

    fillCleanCardBg(bgra, 4, img_w, img_h, outer_margin, card_w, card_h, radius);

    const text_x0 = outer_margin + pad_x;
    const text_y0 = outer_margin + pad_y;
    for (grid.rows.items, 0..) |row, r| {
        for (row.items, 0..) |cell, col| {
            drawCellGeomRgba(bgra, img_w, img_h, text_x0 + col * cell_w, text_y0 + r * cell_h, cell_w, cell_h, cell);
        }
    }
    swapRB4(bgra);

    const surf = surfCreate(bgra.ptr, 0, @intCast(img_w), @intCast(img_h), @intCast(img_w * 4)) orelse return null;
    defer surfDestroy(surf);
    const cr = crCreate(surf) orelse return null;
    defer crDestroy(cr);
    setSize(cr, 18.0);

    var run_buf: std.ArrayList(u8) = .empty;
    defer run_buf.deinit(gpa);
    var cur_bold: ?bool = null;

    for (grid.rows.items, 0..) |row, r| {
        const baseline_y: f64 = @floatFromInt(text_y0 + (r + 1) * cell_h - 6);
        var col: usize = 0;
        while (col < row.items.len) {
            const c0 = row.items[col];
            if (isGeometricCp(c0.cp)) {
                col += 1;
                continue;
            }
            run_buf.clearRetainingCapacity();
            const start_col = col;
            while (col < row.items.len) : (col += 1) {
                const cc = row.items[col];
                if (isGeometricCp(cc.cp) or !rgbEq(cc.fg, c0.fg) or cc.bold != c0.bold) break;
                var utf8: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(cc.cp, &utf8) catch continue;
                run_buf.appendSlice(gpa, utf8[0..n]) catch break;
            }
            if (run_buf.items.len == 0) continue;
            run_buf.append(gpa, 0) catch continue;

            if (cur_bold == null or cur_bold.? != c0.bold) {
                selFont(cr, "monospace", 0, if (c0.bold) 1 else 0);
                setSize(cr, 18.0);
                cur_bold = c0.bold;
            }
            setSrcRgb(
                cr,
                @as(f64, @floatFromInt(c0.fg[0])) / 255.0,
                @as(f64, @floatFromInt(c0.fg[1])) / 255.0,
                @as(f64, @floatFromInt(c0.fg[2])) / 255.0,
            );
            moveTo(cr, @floatFromInt(text_x0 + start_col * cell_w), baseline_y);
            showText(cr, @ptrCast(run_buf.items.ptr));
        }
    }
    surfFlush(surf);

    const rgb = gpa.alloc(u8, img_w * img_h * 3) catch return null;
    const npx = img_w * img_h;
    for (0..npx) |p| {
        rgb[p * 3] = bgra[p * 4 + 2];
        rgb[p * 3 + 1] = bgra[p * 4 + 1];
        rgb[p * 3 + 2] = bgra[p * 4];
    }
    out_w.* = @intCast(img_w);
    out_h.* = @intCast(img_h);
    return rgb;
}

fn renderAnsiCardWindowsRgb(gpa: std.mem.Allocator, grid: *const AnsiGrid, out_w: *u32, out_h: *u32) ?[]u8 {
    if (comptime os_tag != .windows) return null;
    const k32 = struct {
        extern "kernel32" fn LoadLibraryA([*:0]const u8) callconv(.winapi) ?*anyopaque;
        extern "kernel32" fn GetProcAddress(*anyopaque, [*:0]const u8) callconv(.winapi) ?*anyopaque;
    };
    const BITMAPINFOHEADER = extern struct {
        biSize: u32,
        biWidth: i32,
        biHeight: i32,
        biPlanes: u16,
        biBitCount: u16,
        biCompression: u32,
        biSizeImage: u32,
        biXPelsPerMeter: i32,
        biYPelsPerMeter: i32,
        biClrUsed: u32,
        biClrImportant: u32,
    };
    const BITMAPINFO = extern struct {
        bmiHeader: BITMAPINFOHEADER,
        bmiColors: [1]u32,
    };
    const SIZE = extern struct { cx: i32, cy: i32 };

    const gdi = k32.LoadLibraryA("gdi32.dll") orelse return null;
    const createDC: *const fn (?*anyopaque) callconv(.winapi) ?*anyopaque =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "CreateCompatibleDC") orelse return null));
    const deleteDC: *const fn (*anyopaque) callconv(.winapi) c_int =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "DeleteDC") orelse return null));
    const createDIB: *const fn (?*anyopaque, *const BITMAPINFO, u32, *?*anyopaque, ?*anyopaque, u32) callconv(.winapi) ?*anyopaque =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "CreateDIBSection") orelse return null));
    const selectObj: *const fn (*anyopaque, *anyopaque) callconv(.winapi) ?*anyopaque =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "SelectObject") orelse return null));
    const deleteObj: *const fn (*anyopaque) callconv(.winapi) c_int =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "DeleteObject") orelse return null));
    const createFont: *const fn (i32, i32, i32, i32, i32, u32, u32, u32, u32, u32, u32, u32, u32, [*:0]const u8) callconv(.winapi) ?*anyopaque =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "CreateFontA") orelse return null));
    const setBkMode: *const fn (*anyopaque, c_int) callconv(.winapi) c_int =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "SetBkMode") orelse return null));
    const setTextColor: *const fn (*anyopaque, u32) callconv(.winapi) u32 =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "SetTextColor") orelse return null));
    const textOutW: *const fn (*anyopaque, i32, i32, [*]const u16, i32) callconv(.winapi) c_int =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "TextOutW") orelse return null));
    const getExtentA: *const fn (*anyopaque, [*]const u8, i32, *SIZE) callconv(.winapi) c_int =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "GetTextExtentPoint32A") orelse return null));
    const gdiFlush: *const fn () callconv(.winapi) c_int =
        @ptrCast(@alignCast(k32.GetProcAddress(gdi, "GdiFlush") orelse return null));

    const hdc = createDC(null) orelse return null;
    defer _ = deleteDC(hdc);
    const font_reg = createFont(-18, 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 4, 0x31, "Consolas") orelse return null;
    defer _ = deleteObj(font_reg);
    const font_bold = createFont(-18, 0, 0, 0, 700, 0, 0, 0, 1, 0, 0, 4, 0x31, "Consolas") orelse font_reg;
    defer if (font_bold != font_reg) {
        _ = deleteObj(font_bold);
    };

    const old_font = selectObj(hdc, font_reg);
    defer if (old_font) |of| {
        _ = selectObj(hdc, of);
    };
    var cell_w: usize = 10;
    var sz = SIZE{ .cx = 0, .cy = 0 };
    if (getExtentA(hdc, "M", 1, &sz) != 0 and sz.cx >= 6 and sz.cx <= 32) {
        cell_w = @intCast(sz.cx);
    }

    const cell_h: usize = 22;
    const outer_margin: usize = 20;
    const pad_x: usize = 24;
    const pad_y: usize = 20;
    const radius: isize = 10;

    const card_w = grid.max_cols * cell_w + pad_x * 2;
    const card_h = grid.rows.items.len * cell_h + pad_y * 2;
    const img_w = card_w + outer_margin * 2;
    const img_h = card_h + outer_margin * 2;

    var bmi = BITMAPINFO{
        .bmiHeader = .{
            .biSize = @sizeOf(BITMAPINFOHEADER),
            .biWidth = @intCast(img_w),
            .biHeight = -@as(i32, @intCast(img_h)),
            .biPlanes = 1,
            .biBitCount = 32,
            .biCompression = 0,
            .biSizeImage = 0,
            .biXPelsPerMeter = 0,
            .biYPelsPerMeter = 0,
            .biClrUsed = 0,
            .biClrImportant = 0,
        },
        .bmiColors = .{0},
    };
    var bits_opt: ?*anyopaque = null;
    const hbmp = createDIB(hdc, &bmi, 0, &bits_opt, null, 0) orelse return null;
    defer _ = deleteObj(hbmp);
    const bits_ptr = bits_opt orelse return null;
    const old_bmp = selectObj(hdc, hbmp);
    defer if (old_bmp) |ob| {
        _ = selectObj(hdc, ob);
    };

    const bgra: []u8 = @as([*]u8, @ptrCast(bits_ptr))[0 .. img_w * img_h * 4];
    fillCleanCardBg(bgra, 4, img_w, img_h, outer_margin, card_w, card_h, radius);

    const text_x0 = outer_margin + pad_x;
    const text_y0 = outer_margin + pad_y;
    for (grid.rows.items, 0..) |row, r| {
        for (row.items, 0..) |cell, col| {
            drawCellGeomRgba(bgra, img_w, img_h, text_x0 + col * cell_w, text_y0 + r * cell_h, cell_w, cell_h, cell);
        }
    }
    swapRB4(bgra);

    _ = setBkMode(hdc, 1); // TRANSPARENT
    var run_buf: std.ArrayList(u8) = .empty;
    defer run_buf.deinit(gpa);
    var utf16_buf: std.ArrayList(u16) = .empty;
    defer utf16_buf.deinit(gpa);

    for (grid.rows.items, 0..) |row, r| {
        var col: usize = 0;
        while (col < row.items.len) {
            const c0 = row.items[col];
            if (isGeometricCp(c0.cp)) {
                col += 1;
                continue;
            }
            run_buf.clearRetainingCapacity();
            const start_col = col;
            while (col < row.items.len) : (col += 1) {
                const cc = row.items[col];
                if (isGeometricCp(cc.cp) or !rgbEq(cc.fg, c0.fg) or cc.bold != c0.bold) break;
                var utf8: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(cc.cp, &utf8) catch continue;
                run_buf.appendSlice(gpa, utf8[0..n]) catch break;
            }
            if (run_buf.items.len == 0) continue;
            utf16_buf.resize(gpa, run_buf.items.len) catch continue;
            const u16_len = std.unicode.utf8ToUtf16Le(utf16_buf.items, run_buf.items) catch continue;
            _ = selectObj(hdc, if (c0.bold) font_bold else font_reg);
            const colorref: u32 = @as(u32, c0.fg[0]) | (@as(u32, c0.fg[1]) << 8) | (@as(u32, c0.fg[2]) << 16);
            _ = setTextColor(hdc, colorref);
            _ = textOutW(hdc, @intCast(text_x0 + start_col * cell_w), @intCast(text_y0 + r * cell_h + 2), utf16_buf.items.ptr, @intCast(u16_len));
        }
    }
    _ = gdiFlush();

    const rgb = gpa.alloc(u8, img_w * img_h * 3) catch return null;
    const npx = img_w * img_h;
    for (0..npx) |p| {
        rgb[p * 3] = bgra[p * 4 + 2];
        rgb[p * 3 + 1] = bgra[p * 4 + 1];
        rgb[p * 3 + 2] = bgra[p * 4];
    }
    out_w.* = @intCast(img_w);
    out_h.* = @intCast(img_h);
    return rgb;
}

fn renderAnsiCardPortableRgb(gpa: std.mem.Allocator, grid: *const AnsiGrid, out_w: *u32, out_h: *u32) ?[]u8 {
    const cell_w: usize = 10;
    const cell_h: usize = 18;
    const outer_margin: usize = 20;
    const pad_x: usize = 24;
    const pad_y: usize = 20;
    const radius: isize = 10;

    const card_w = grid.max_cols * cell_w + pad_x * 2;
    const card_h = grid.rows.items.len * cell_h + pad_y * 2;
    const img_w = card_w + outer_margin * 2;
    const img_h = card_h + outer_margin * 2;

    const rgb = gpa.alloc(u8, img_w * img_h * 3) catch return null;
    fillCleanCardBg(rgb, 3, img_w, img_h, outer_margin, card_w, card_h, radius);

    const text_x0 = outer_margin + pad_x;
    const text_y0 = outer_margin + pad_y;
    for (grid.rows.items, 0..) |row, r| {
        for (row.items, 0..) |cell, col| {
            drawCell(rgb, img_w, img_h, text_x0 + col * cell_w, text_y0 + r * cell_h, cell);
        }
    }
    out_w.* = @intCast(img_w);
    out_h.* = @intCast(img_h);
    return rgb;
}

pub fn saveAnsiCard(gpa: std.mem.Allocator, ansi: []const u8, path: []const u8, err_out: []u8) bool {
    var grid = parseAnsiGrid(gpa, ansi) catch {
        _ = types.bufPrintZ(err_out, "out of memory parsing ANSI output", .{});
        return false;
    };
    defer grid.deinit();

    if (grid.rows.items.len == 0 or grid.max_cols == 0) {
        _ = types.bufPrintZ(err_out, "nothing to export", .{});
        return false;
    }

    var img_w: u32 = 0;
    var img_h: u32 = 0;
    const native_rgb = if (comptime os_tag == .macos)
        renderAnsiCardMacosRgb(gpa, &grid, &img_w, &img_h)
    else if (comptime os_tag == .linux or util.is_bsd)
        renderAnsiCardCairoRgb(gpa, &grid, &img_w, &img_h)
    else if (comptime os_tag == .windows)
        renderAnsiCardWindowsRgb(gpa, &grid, &img_w, &img_h)
    else
        null;
    const rgb = native_rgb orelse
        renderAnsiCardPortableRgb(gpa, &grid, &img_w, &img_h) orelse {
        _ = types.bufPrintZ(err_out, "out of memory allocating canvas", .{});
        return false;
    };
    defer gpa.free(rgb);

    const png = encodePngRgb(gpa, rgb, img_w, img_h) catch {
        _ = types.bufPrintZ(err_out, "failed to encode PNG", .{});
        return false;
    };
    defer gpa.free(png);

    if (!writeFileBytes(path, png)) {
        _ = types.bufPrintZ(err_out, "cannot write file: {s}", .{path});
        return false;
    }
    return true;
}

test "renderHalfBlocks handles opaque and transparent pixels" {
    const rgba = [_]u8{
        255, 0, 0, 255, // top-left opaque red
        0, 0, 0, 0, // top-right transparent
        0, 255, 0, 255, // bot-left opaque green
        0, 0, 255, 255, // bot-right opaque blue
    };
    var lines: [24]types.LogoLine = undefined;
    var accent: [32]u8 = @splat(0);
    const n = renderHalfBlocks(&rgba, 2, 2, 11, &lines, &accent);
    try std.testing.expectEqual(@as(usize, 11), n);
    try std.testing.expect(std.mem.indexOf(u8, types.cstrSlice(&lines[0].text), "▀") != null);
    var found_lower = false;
    for (lines[0..n]) |line| {
        if (std.mem.indexOf(u8, types.cstrSlice(&line.text), "▄") != null) {
            found_lower = true;
            break;
        }
    }
    try std.testing.expect(found_lower);
    try std.testing.expect(std.mem.startsWith(u8, types.cstrSlice(&accent), "38;2;"));
}

test "encodePngRgb emits valid PNG signature and chunks" {
    const gpa = std.testing.allocator;
    const rgb = [_]u8{ 255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255 };
    const png = try encodePngRgb(gpa, &rgb, 2, 2);
    defer gpa.free(png);
    try std.testing.expect(png.len > 30);
    try std.testing.expectEqualSlices(u8, "\x89PNG\r\n\x1a\n", png[0..8]);
    try std.testing.expect(std.mem.indexOf(u8, png, "IHDR") != null);
    try std.testing.expect(std.mem.indexOf(u8, png, "IDAT") != null);
    try std.testing.expect(std.mem.indexOf(u8, png, "IEND") != null);
}

test "parseAnsiGrid parses truecolor, 16-color, bold, reset, and UTF-8 glyphs" {
    const gpa = std.testing.allocator;
    const sample = "\x1b[1;36mHi\x1b[0m \x1b[38;2;10;20;30;48;2;40;50;60m▀\x1b[0m\n■";
    var grid = try parseAnsiGrid(gpa, sample);
    defer grid.deinit();
    try std.testing.expectEqual(@as(usize, 2), grid.rows.items.len);
    try std.testing.expectEqual(@as(u21, 'H'), grid.rows.items[0].items[0].cp);
    try std.testing.expect(grid.rows.items[0].items[0].bold);
    try std.testing.expectEqual(color.indexedRgb(14), grid.rows.items[0].items[0].fg);
    try std.testing.expectEqual(@as(u21, 0x2580), grid.rows.items[0].items[3].cp);
    try std.testing.expectEqual([3]u8{ 10, 20, 30 }, grid.rows.items[0].items[3].fg);
    try std.testing.expectEqual([3]u8{ 40, 50, 60 }, grid.rows.items[0].items[3].bg.?);
    try std.testing.expectEqual(@as(u21, 0x25A0), grid.rows.items[1].items[0].cp);
}

test "buildKittySeq and buildIterm2Seq format protocol payloads and parseAnsiGrid skips APC/OSC" {
    const gpa = std.testing.allocator;
    const fake_png = "PNGDATA";
    const kitty = try buildKittySeq(gpa, fake_png, 20, 10);
    defer gpa.free(kitty);
    try std.testing.expect(std.mem.startsWith(u8, kitty, "\x1b_Ga=T,f=100,c=20,r=10,C=1,q=2,m=0;"));
    try std.testing.expect(std.mem.endsWith(u8, kitty, "\x1b\\"));

    const iterm = try buildIterm2Seq(gpa, fake_png, 20, 10);
    defer gpa.free(iterm);
    try std.testing.expect(std.mem.startsWith(u8, iterm, "\x1b[s\x1b]1337;File=inline=1;width=20;height=10;preserveAspectRatio=1;size=7:"));
    try std.testing.expect(std.mem.endsWith(u8, iterm, "\x07\x1b[u"));

    const mixed = "\x1b_Ga=T,f=100;AAAA\x1b\\\x1b]1337;File=inline=1:BBBB\x07OK";
    var grid = try parseAnsiGrid(gpa, mixed);
    defer grid.deinit();
    try std.testing.expectEqual(@as(usize, 1), grid.rows.items.len);
    try std.testing.expectEqual(@as(usize, 2), grid.rows.items[0].items.len);
    try std.testing.expectEqual(@as(u21, 'O'), grid.rows.items[0].items[0].cp);
    try std.testing.expectEqual(@as(u21, 'K'), grid.rows.items[0].items[1].cp);
}

test "detectProtocolFromEnv falls back to halfblock inside tmux and screen" {
    try std.testing.expectEqual(types.ImageProtocol.kitty, detectProtocolFromEnv(.auto, true, "", "", "1", "", "", "", "xterm-256color"));
    try std.testing.expectEqual(types.ImageProtocol.halfblock, detectProtocolFromEnv(.auto, true, "/tmp/tmux-1000/default,1,0", "", "1", "", "", "", "xterm-256color"));
    try std.testing.expectEqual(types.ImageProtocol.halfblock, detectProtocolFromEnv(.auto, true, "", "1234.pts", "", "", "w0t0p0", "iTerm.app", "screen-256color"));
    try std.testing.expectEqual(types.ImageProtocol.halfblock, detectProtocolFromEnv(.auto, true, "", "", "", "", "", "", "tmux-256color"));
    try std.testing.expectEqual(types.ImageProtocol.kitty, detectProtocolFromEnv(.kitty, true, "/tmp/tmux", "", "", "", "", "", "tmux-256color"));
    try std.testing.expectEqual(types.ImageProtocol.halfblock, detectProtocolFromEnv(.auto, false, "", "", "1", "", "", "", "xterm-kitty"));
}
