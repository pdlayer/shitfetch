const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const color = @import("color.zig");
const util = @import("util.zig");
const logo = @import("logo.zig");
const render_mod = @import("render.zig");
const detect = @import("detect.zig");
const detect_git = @import("detect_git.zig");
const obj = @import("obj.zig");
const uwu = @import("uwu.zig");
const qr = @import("qr.zig");

const spin_cam_mul: f32 = 4.2;
const spin_cam_pad: f32 = 2.0;
const spin_spec_power: f32 = 8.0;
const spin_dither_floor: f32 = 0.35;
const spin_min_cols: i32 = 12;
const spin_min_rows: i32 = 6;
const spin_rgb: u8 = 0xFE;
const spin_empty: u8 = 0xFF;

const c = if (builtin.os.tag == .windows) struct {
    const STD_INPUT_HANDLE: u32 = @bitCast(@as(i32, -10));
    const STD_OUTPUT_HANDLE: u32 = @bitCast(@as(i32, -11));
    const ENABLE_ECHO_INPUT: u32 = 0x0004;
    const ENABLE_LINE_INPUT: u32 = 0x0002;
    const ENABLE_VIRTUAL_TERMINAL_PROCESSING: u32 = 0x0004;
    const SIGINT: c_int = 2;
    const SIGTERM: c_int = 15;

    const COORD = extern struct { X: i16, Y: i16 };
    const SMALL_RECT = extern struct { Left: i16, Top: i16, Right: i16, Bottom: i16 };
    const CONSOLE_SCREEN_BUFFER_INFO = extern struct {
        dwSize: COORD,
        dwCursorPosition: COORD,
        wAttributes: u16,
        srWindow: SMALL_RECT,
        dwMaximumWindowSize: COORD,
    };

    extern "c" fn _isatty(fd: c_int) c_int;
    extern "c" fn _write(fd: c_int, buf: [*]const u8, count: c_uint) c_int;
    extern "c" fn _kbhit() c_int;
    extern "c" fn _getch() c_int;
    extern "c" fn fflush(stream: ?*std.c.FILE) c_int;
    extern "c" fn atexit(func: *const fn () callconv(.c) void) c_int;
    extern "c" fn signal(sig: c_int, handler: *const fn (c_int) callconv(.c) void) ?*anyopaque;
    extern "kernel32" fn GetStdHandle(u32) callconv(.winapi) *anyopaque;
    extern "kernel32" fn GetConsoleMode(*anyopaque, *u32) callconv(.winapi) c_int;
    extern "kernel32" fn SetConsoleMode(*anyopaque, u32) callconv(.winapi) c_int;
    extern "kernel32" fn GetConsoleScreenBufferInfo(*anyopaque, *CONSOLE_SCREEN_BUFFER_INFO) callconv(.winapi) c_int;
    extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
    extern "kernel32" fn Sleep(u32) callconv(.winapi) void;
} else struct {
    const STDIN_FILENO: c_int = 0;
    const STDOUT_FILENO: c_int = 1;

    const Winsize = extern struct {
        ws_row: u16,
        ws_col: u16,
        ws_xpixel: u16,
        ws_ypixel: u16,
    };

    extern "c" fn isatty(fd: c_int) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
    extern "c" fn fflush(stream: ?*std.c.FILE) c_int;
    extern "c" fn atexit(func: *const fn () callconv(.c) void) c_int;
    extern "c" fn ioctl(fd: c_int, req: c_ulong, ...) c_int;
};

const VoxelFace = enum(u3) {
    pos_z = 0,
    neg_z = 1,
    pos_x = 2,
    neg_x = 3,
    pos_y = 4,
    neg_y = 5,
};

const VoxelGrid = struct {
    cells: []u32 = &.{},
    w: i32 = 0,
    h: i32 = 0,

    fn deinit(self: *VoxelGrid, gpa: std.mem.Allocator) void {
        if (self.cells.len > 0) gpa.free(self.cells);
        self.* = .{};
    }
};

const SpinFrame = struct {
    ch: []u32 = &.{},
    color: []u8 = &.{},
    rgb: []u8 = &.{},
    zbuf: []f32 = &.{},
    cols: i32 = 0,
    rows: i32 = 0,
    sub_x: i32 = 1,
    sub_y: i32 = 1,

    fn deinit(self: *SpinFrame, gpa: std.mem.Allocator) void {
        if (self.ch.len > 0) gpa.free(self.ch);
        if (self.color.len > 0) gpa.free(self.color);
        if (self.rgb.len > 0) gpa.free(self.rgb);
        if (self.zbuf.len > 0) gpa.free(self.zbuf);
        self.* = .{};
    }

    fn alloc(self: *SpinFrame, gpa: std.mem.Allocator, cols: i32, rows: i32, shade: types.SpinShade) bool {
        const sub = shadeSubdivision(shade);
        const n: usize = @as(usize, @intCast(cols)) * @as(usize, @intCast(sub.x)) *
            @as(usize, @intCast(rows)) * @as(usize, @intCast(sub.y));
        self.deinit(gpa);
        self.ch = gpa.alloc(u32, n) catch {
            self.deinit(gpa);
            return false;
        };
        self.color = gpa.alloc(u8, n) catch {
            self.deinit(gpa);
            return false;
        };
        self.rgb = gpa.alloc(u8, n * 3) catch {
            self.deinit(gpa);
            return false;
        };
        self.zbuf = gpa.alloc(f32, n) catch {
            self.deinit(gpa);
            return false;
        };
        self.cols = cols;
        self.rows = rows;
        self.sub_x = sub.x;
        self.sub_y = sub.y;
        return true;
    }
};

pub const SpinSide = struct {
    text: [types.max_line * 2]u8 = @splat(0),
};

var g_last_obj_angle_valid: bool = false;
var g_last_obj_ax: f32 = 0.0;
var g_last_obj_ay: f32 = 0.0;
var g_last_obj_az: f32 = 0.0;
var g_last_obj_cols: i32 = 0;
var g_last_obj_rows: i32 = 0;

var g_stop: std.atomic.Value(u8) = std.atomic.Value(u8).init(0);
var g_resized: std.atomic.Value(u8) = std.atomic.Value(u8).init(0);
var g_term_active: bool = false;
var g_keep_frame: bool = false;
var g_block_rows: i32 = 0;

var g_saved_in_mode: u32 = 0;
var g_saved_out_mode: u32 = 0;
var g_saved_termios: if (builtin.os.tag == .windows) u8 else std.c.termios = undefined;
var g_prev_sigint: if (builtin.os.tag == .windows) u8 else std.c.Sigaction = undefined;
var g_prev_sigterm: if (builtin.os.tag == .windows) u8 else std.c.Sigaction = undefined;
var g_prev_sighup: if (builtin.os.tag == .windows) u8 else std.c.Sigaction = undefined;
var g_prev_sigwinch: if (builtin.os.tag == .windows) u8 else std.c.Sigaction = undefined;
var g_signals_installed: bool = false;

pub fn resetLoopState() void {
    g_stop.store(0, .release);
    g_resized.store(1, .release);
    g_block_rows = 0;
    g_keep_frame = false;
}

pub fn shouldStop() bool {
    return g_stop.load(.acquire) != 0;
}

pub fn takeResized() bool {
    return g_resized.swap(0, .acq_rel) != 0;
}

pub fn requestResize() void {
    g_resized.store(1, .release);
}

pub fn setBlockRows(rows: i32) void {
    g_block_rows = rows;
}

pub fn getBlockRows() i32 {
    return g_block_rows;
}

pub fn setKeepFrame(v: bool) void {
    g_keep_frame = v;
}

fn brailleMask(dx: i32, dy: i32) u8 {
    if (dy == 3) return if (dx == 0) 64 else 128;
    const b: u8 = if (dx == 1) 8 else 1;
    if (dy == 1) return b * 2;
    if (dy == 2) return b * 4;
    return b;
}

fn glyphInk(cp: u32, dx: i32, dy: i32) bool {
    if (cp == 0 or cp == ' ' or cp == '\t' or cp == 0x00A0 or cp == 0x2800) return false;
    if (cp > 0x2800 and cp <= 0x28FF) return ((cp - 0x2800) & brailleMask(dx, dy)) != 0;
    if (cp == 0x2580) return dy < 2;
    if (cp >= 0x2581 and cp <= 0x2588) return dy >= 4 - @divTrunc(@as(i32, @intCast(cp - 0x2580 + 1)), 2);
    if (cp >= 0x2589 and cp <= 0x258F) return dx == 0 or cp <= 0x258B;
    if (cp == 0x2590 or cp == 0x2595) return dx == 1;
    if (cp == 0x2594) return dy == 0;
    if (cp >= 0x2596 and cp <= 0x259F) {
        const masks = [10]u8{ 4, 8, 1, 13, 9, 7, 11, 2, 6, 14 };
        const mask = masks[cp - 0x2596];
        const bit: u8 = (if (dx == 1) @as(u8, 2) else @as(u8, 1)) * (if (dy >= 2) @as(u8, 4) else @as(u8, 1));
        return (bit & mask) != 0;
    }
    if (cp == '.' or cp == ',') return dy >= 2 and dx == 0;
    if (cp == '\'' or cp == '`') return dy < 2 and dx == 0;
    if (cp == ':') return dx == 0 and (dy == 1 or dy == 3);
    if (cp == '_') return dy == 3;
    if (cp == '-' or cp == 0x2500 or cp == 0x2501) return dy == 2;
    if (cp == '|' or cp == 0x2502) return dx == 0;
    if (cp == '/') return dx == 1 or dy >= 2;
    if (cp == '\\') return dx == 0 or dy >= 2;
    return cp > 32;
}

fn glyphWeight(cp: u32) f32 {
    if (cp == 0x2591) return 105.0 / 256.0;
    if (cp == 0x2592) return 165.0 / 256.0;
    if (cp == 0x2593) return 212.0 / 256.0;
    if (cp == '+' or cp == '=') return 215.0 / 256.0;
    if (cp == 'o' or cp == '*') return 226.0 / 256.0;
    return 1.0;
}

fn visibleWidth(s: []const u8) usize {
    var w: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == 0x1b) {
            i += 1;
            if (i < s.len and s[i] == '[') {
                i += 1;
                while (i < s.len and s[i] != '\n') {
                    const ch = s[i];
                    i += 1;
                    if (ch >= 0x40 and ch <= 0x7E) break;
                }
            } else if (i < s.len) {
                i += 1;
            }
            continue;
        }
        if ((s[i] & 0xC0) != 0x80) w += 1;
        i += 1;
    }
    return w;
}

fn clampf(v: f32, lo: f32, hi: f32) f32 {
    if (std.math.isNan(v) or v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn vecNorm(x: *f32, y: *f32, z: *f32) void {
    const len = @sqrt(x.* * x.* + y.* * y.* + z.* * z.*);
    if (len <= 1e-6) {
        x.* = 0.0;
        y.* = 0.0;
        z.* = -1.0;
        return;
    }
    x.* /= len;
    y.* /= len;
    z.* /= len;
}

fn nonzero(d: f32) f32 {
    if (@abs(d) > 1e-6) return d;
    return if (d < 0.0) -1e-6 else 1e-6;
}

fn buildVoxelGrid(gpa: std.mem.Allocator, grid: *const types.LogoGrid, palette: *const [9][32]u8, out: *VoxelGrid) bool {
    out.* = .{};
    const cells = grid.cells orelse return false;
    if (grid.rows == 0 or grid.cols == 0) return false;
    if (grid.rows > types.max_logo_lines or grid.cols > types.max_logo_cols) return false;

    var pal_rgb: [9][3]u8 = undefined;
    for (0..9) |i| pal_rgb[i] = color.sgrToRgb(types.cstrSlice(&palette[i]));

    const stride: usize = grid.cols * 2;
    const full_h: usize = grid.rows * 4;
    const raw = gpa.alloc(u32, stride * full_h) catch return false;
    defer gpa.free(raw);
    @memset(raw, 0);

    var minx: usize = stride;
    var miny: usize = full_h;
    var maxx: usize = 0;
    var maxy: usize = 0;
    var any = false;

    for (0..grid.rows) |row| {
        for (0..grid.cols) |col| {
            const cell = cells[row * grid.cols + col];
            const cp: u32 = cell.cp;
            if (cp == 0 or cp == ' ' or cp == '\t' or cp == 0x00A0 or cp == 0x2800) continue;
            const ci: usize = @min(@as(usize, cell.color_idx), 8);
            const w = glyphWeight(cp);
            const rgb = if (w < 1.0) color.shadeRgb(pal_rgb[ci], w) else pal_rgb[ci];
            const packed_col: u32 = 0x01000000 | (@as(u32, rgb[0]) << 16) | (@as(u32, rgb[1]) << 8) | @as(u32, rgb[2]);

            var dy: i32 = 0;
            while (dy < 4) : (dy += 1) {
                var dx: i32 = 0;
                while (dx < 2) : (dx += 1) {
                    if (!glyphInk(cp, dx, dy)) continue;
                    const px = col * 2 + @as(usize, @intCast(dx));
                    const py = row * 4 + @as(usize, @intCast(dy));
                    raw[py * stride + px] = packed_col;
                    if (!any) {
                        minx = px;
                        maxx = px;
                        miny = py;
                        maxy = py;
                        any = true;
                    } else {
                        if (px < minx) minx = px;
                        if (px > maxx) maxx = px;
                        if (py < miny) miny = py;
                        if (py > maxy) maxy = py;
                    }
                }
            }
        }
    }

    if (!any) return false;

    const w_u = maxx - minx + 1;
    const h_u = maxy - miny + 1;
    const compacted = gpa.alloc(u32, w_u * h_u) catch return false;
    for (0..h_u) |yy| {
        const src_off = (miny + yy) * stride + minx;
        @memcpy(compacted[yy * w_u .. (yy + 1) * w_u], raw[src_off .. src_off + w_u]);
    }
    out.cells = compacted;
    out.w = @intCast(w_u);
    out.h = @intCast(h_u);
    return true;
}

pub fn emit(bytes: []const u8) void {
    var off: usize = 0;
    while (off < bytes.len) {
        if (builtin.os.tag == .windows) {
            const chunk: c_uint = @intCast(@min(bytes.len - off, 0x7fffffff));
            const n = c._write(1, bytes[off..].ptr, chunk);
            if (n <= 0) break;
            off += @intCast(n);
        } else {
            const n = c.write(c.STDOUT_FILENO, bytes[off..].ptr, bytes.len - off);
            if (n < 0) {
                if (std.c._errno().* == @backingInt(std.posix.E.INTR)) continue;
                break;
            }
            if (n == 0) break;
            off += @intCast(n);
        }
    }
}

pub fn blockErase() void {
    if (g_block_rows <= 0) return;
    var seq: [32]u8 = undefined;
    const s = if (g_block_rows > 1)
        std.fmt.bufPrint(&seq, "\r\x1b[{d}A\x1b[J", .{g_block_rows - 1}) catch ""
    else
        "\r\x1b[J";
    g_block_rows = 0;
    if (s.len > 0) emit(s);
}

const SigArg = if (builtin.os.tag == .windows) c_int else std.c.SIG;

fn onStop(_: SigArg) callconv(.c) void {
    g_stop.store(1, .release);
}

fn onWinch(_: SigArg) callconv(.c) void {
    g_resized.store(1, .release);
}

pub fn termLeave() callconv(.c) void {
    if (!g_term_active) return;
    g_term_active = false;
    if (g_keep_frame and g_block_rows > 0) {
        g_block_rows = 0;
        emit("\n");
    } else {
        blockErase();
    }
    g_keep_frame = false;
    emit("\x1b[?25h");
    if (builtin.os.tag == .windows) {
        _ = c.SetConsoleMode(c.GetStdHandle(c.STD_INPUT_HANDLE), g_saved_in_mode);
        _ = c.SetConsoleMode(c.GetStdHandle(c.STD_OUTPUT_HANDLE), g_saved_out_mode);
    } else {
        _ = std.c.tcsetattr(c.STDIN_FILENO, std.c.TCSA.FLUSH, &g_saved_termios);
        if (g_signals_installed) {
            _ = std.c.sigaction(std.c.SIG.INT, &g_prev_sigint, null);
            _ = std.c.sigaction(std.c.SIG.TERM, &g_prev_sigterm, null);
            _ = std.c.sigaction(std.c.SIG.HUP, &g_prev_sighup, null);
            _ = std.c.sigaction(std.c.SIG.WINCH, &g_prev_sigwinch, null);
            g_signals_installed = false;
        }
    }
}

fn installSignals() void {
    if (builtin.os.tag == .windows) {
        _ = c.signal(c.SIGINT, onStop);
        _ = c.signal(c.SIGTERM, onStop);
    } else {
        var sa = std.mem.zeroes(std.c.Sigaction);
        sa.handler = .{ .handler = onStop };
        _ = std.c.sigaction(std.c.SIG.INT, &sa, &g_prev_sigint);
        _ = std.c.sigaction(std.c.SIG.TERM, &sa, &g_prev_sigterm);
        _ = std.c.sigaction(std.c.SIG.HUP, &sa, &g_prev_sighup);
        sa.handler = .{ .handler = onWinch };
        _ = std.c.sigaction(std.c.SIG.WINCH, &sa, &g_prev_sigwinch);
        g_signals_installed = true;
    }
}

pub fn termEnter() bool {
    if (builtin.os.tag == .windows) {
        if (c._isatty(1) == 0) return false;
        const in_h = c.GetStdHandle(c.STD_INPUT_HANDLE);
        const out_h = c.GetStdHandle(c.STD_OUTPUT_HANDLE);
        var in_mode: u32 = 0;
        var out_mode: u32 = 0;
        if (c.GetConsoleMode(in_h, &in_mode) == 0 or c.GetConsoleMode(out_h, &out_mode) == 0) return false;
        g_saved_in_mode = in_mode;
        g_saved_out_mode = out_mode;
        if (c.SetConsoleMode(out_h, out_mode | c.ENABLE_VIRTUAL_TERMINAL_PROCESSING) == 0) return false;
        _ = c.SetConsoleMode(in_h, in_mode & ~(c.ENABLE_ECHO_INPUT | c.ENABLE_LINE_INPUT));
    } else {
        if (c.isatty(c.STDOUT_FILENO) == 0 or c.isatty(c.STDIN_FILENO) == 0) return false;
        if (std.c.tcgetattr(c.STDIN_FILENO, &g_saved_termios) != 0) return false;
        var raw = g_saved_termios;
        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        const v_min: usize = if (builtin.os.tag == .dragonfly) 16 else @backingInt(std.c.V.MIN);
        const v_time: usize = if (builtin.os.tag == .dragonfly) 17 else @backingInt(std.c.V.TIME);
        raw.cc[v_min] = 0;
        raw.cc[v_time] = 0;
        if (std.c.tcsetattr(c.STDIN_FILENO, std.c.TCSA.FLUSH, &raw) != 0) return false;
    }

    g_term_active = true;
    _ = c.atexit(termLeave);
    installSignals();
    _ = c.fflush(null);
    emit("\x1b[?25l");
    return true;
}

pub fn termSize() struct { cols: i32, rows: i32 } {
    if (builtin.os.tag == .windows) {
        var csbi: c.CONSOLE_SCREEN_BUFFER_INFO = undefined;
        if (c.GetConsoleScreenBufferInfo(c.GetStdHandle(c.STD_OUTPUT_HANDLE), &csbi) != 0) {
            const cols = @as(i32, csbi.srWindow.Right) - @as(i32, csbi.srWindow.Left) + 1;
            const rows = @as(i32, csbi.srWindow.Bottom) - @as(i32, csbi.srWindow.Top) + 1;
            if (cols > 0 and rows > 0) return .{ .cols = cols, .rows = rows };
        }
    } else {
        const tiocgwinsz: c_ulong = if (builtin.os.tag == .linux) std.os.linux.T.IOCGWINSZ else 0x40087468;
        var ws: c.Winsize = undefined;
        if (c.ioctl(c.STDOUT_FILENO, tiocgwinsz, &ws) == 0) {
            if (ws.ws_col > 0 and ws.ws_row > 0) return .{ .cols = ws.ws_col, .rows = ws.ws_row };
        }
    }
    return .{ .cols = 80, .rows = 24 };
}

pub fn keyPressed() bool {
    if (builtin.os.tag == .windows) {
        if (c._kbhit() != 0) {
            const ch = c._getch();
            if ((ch == 0 or ch == 0xE0) and c._kbhit() != 0) _ = c._getch();
            return true;
        }
        return false;
    } else {
        var b: [1]u8 = undefined;
        return c.read(c.STDIN_FILENO, &b, 1) > 0;
    }
}

pub fn nowSeconds() f64 {
    if (builtin.os.tag == .windows) {
        return @as(f64, @floatFromInt(c.GetTickCount64())) / 1000.0;
    } else {
        var ts: std.c.timespec = undefined;
        if (util.posix.clock_gettime(util.CLOCK_MONOTONIC, &ts) != 0) return 0.0;
        return @as(f64, @floatFromInt(ts.sec)) + @as(f64, @floatFromInt(ts.nsec)) / 1e9;
    }
}

pub fn sleepSeconds(s: f64) void {
    if (s <= 0.0) return;
    if (builtin.os.tag == .windows) {
        c.Sleep(@intFromFloat(s * 1000.0));
    } else {
        var ts: std.c.timespec = undefined;
        ts.sec = @intFromFloat(s);
        var nsec: i64 = @intFromFloat((s - @as(f64, @floatFromInt(ts.sec))) * 1e9);
        if (nsec >= 1_000_000_000) {
            ts.sec += @divTrunc(nsec, 1_000_000_000);
            nsec = @rem(nsec, 1_000_000_000);
        } else if (nsec < 0) {
            nsec = 0;
        }
        ts.nsec = @intCast(nsec);
        _ = util.posix.nanosleep(&ts, null);
    }
}

fn lightVector(light: types.SpinLight) [3]f32 {
    const dirs = [9][3]f32{
        .{ -0.6, 0.6, -0.5 },
        .{ 0.0, 0.7, -0.7 },
        .{ 0.6, 0.6, -0.5 },
        .{ -0.7, 0.0, -0.7 },
        .{ 0.0, 0.0, -1.0 },
        .{ 0.7, 0.0, -0.7 },
        .{ -0.6, -0.6, -0.5 },
        .{ 0.0, -0.7, -0.7 },
        .{ 0.6, -0.6, -0.5 },
    };
    const idx: usize = @intCast(@backingInt(light));
    var v = if (idx < 9) dirs[idx] else dirs[0];
    vecNorm(&v[0], &v[1], &v[2]);
    return v;
}

pub fn clampSpin(spin: *types.SpinSettings) void {
    if (spin.axis != .x and spin.axis != .y and spin.axis != .z) spin.axis = .xy;
    const li = @backingInt(spin.light);
    if (li < 0 or li > 8) spin.light = .top_left;
    if (spin.shade != .auto and spin.shade != .ascii and spin.shade != .braille and spin.shade != .blocks)
        spin.shade = .auto;
    spin.speed = clampf(spin.speed, 0.05, 20.0);
    spin.size = clampf(spin.size, 0.5, 5.0);
    spin.depth = if (spin.depth > 0.0) clampf(spin.depth, 0.1, 10.0) else 0.0;
    if (spin.height > 0) {
        spin.height = std.math.clamp(spin.height, spin_min_rows, 200);
    } else {
        spin.height = 0;
    }
    if (spin.frames < 0) spin.frames = 0;
    spin.fps = std.math.clamp(spin.fps, 1, 120);
    if (spin.ramp[0] == 0) types.copyZ(&spin.ramp, types.spin_ramp_default);
}

fn shadeSubdivision(shade: types.SpinShade) struct { x: i32, y: i32 } {
    return switch (shade) {
        .braille => .{ .x = 2, .y = 4 },
        .blocks => .{ .x = 2, .y = 2 },
        else => .{ .x = 1, .y = 1 },
    };
}

fn decodeRamp(ramp: []const u8, out: *[64]u32) usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < ramp.len and count < 64) {
        const b0 = ramp[i];
        var cp: u32 = b0;
        var adv: usize = 1;
        if (b0 < 0x80) {
            adv = 1;
        } else if ((b0 & 0xE0) == 0xC0 and i + 1 < ramp.len and (ramp[i + 1] & 0xC0) == 0x80) {
            cp = (@as(u32, b0 & 0x1F) << 6) | @as(u32, ramp[i + 1] & 0x3F);
            adv = 2;
        } else if ((b0 & 0xF0) == 0xE0 and i + 2 < ramp.len and (ramp[i + 1] & 0xC0) == 0x80 and (ramp[i + 2] & 0xC0) == 0x80) {
            cp = (@as(u32, b0 & 0x0F) << 12) | (@as(u32, ramp[i + 1] & 0x3F) << 6) | @as(u32, ramp[i + 2] & 0x3F);
            adv = 3;
        } else if ((b0 & 0xF8) == 0xF0 and i + 3 < ramp.len and (ramp[i + 1] & 0xC0) == 0x80 and (ramp[i + 2] & 0xC0) == 0x80 and (ramp[i + 3] & 0xC0) == 0x80) {
            cp = (@as(u32, b0 & 0x07) << 18) | (@as(u32, ramp[i + 1] & 0x3F) << 12) | (@as(u32, ramp[i + 2] & 0x3F) << 6) | @as(u32, ramp[i + 3] & 0x3F);
            adv = 4;
        }
        out[count] = cp;
        count += 1;
        i += adv;
    }
    if (count == 0) {
        out[0] = '#';
        return 1;
    }
    return count;
}

fn renderVoxelFrame(f: *SpinFrame, vg: *const VoxelGrid, spin: *const types.SpinSettings, ax: f32, ay: f32, az: f32) void {
    @memset(f.ch, ' ');
    @memset(f.color, spin_empty);
    if (vg.w <= 0 or vg.h <= 0 or vg.cells.len == 0) return;

    const sub = f.sub_x > 1 or f.sub_y > 1;
    const sw = f.cols * f.sub_x;
    const sh = f.rows * f.sub_y;
    const fw: f32 = @floatFromInt(vg.w);
    const fh: f32 = @floatFromInt(vg.h);
    const span = @max(fw, fh);
    const depth = if (spin.depth > 0.0) @max(@as(f32, 1.0), span * 0.08 * spin.depth) else @max(@as(f32, 2.0), span * 0.16);
    const dist = span * 3.8;

    const y_aspect = (2.0 * @as(f32, @floatFromInt(f.sub_x))) / @as(f32, @floatFromInt(f.sub_y));
    const vis_min = @min(@as(f32, @floatFromInt(sw)), @as(f32, @floatFromInt(sh)) * y_aspect);
    const scale = (span * 1.13) / @max(@as(f32, 1.0), vis_min);

    const sy = @sin(ay);
    const cy = @cos(ay);
    const sp = @sin(ax);
    const cp = @cos(ax);
    const sz = @sin(az);
    const cz = @cos(az);

    const fwd = [3]f32{ sy * cp, sp, -cy * cp };
    const r0 = [3]f32{ cy, 0.0, sy };
    const d0 = [3]f32{ -sy * sp, cp, cy * sp };
    const right = [3]f32{
        r0[0] * cz + d0[0] * sz,
        r0[1] * cz + d0[1] * sz,
        r0[2] * cz + d0[2] * sz,
    };
    const down = [3]f32{
        d0[0] * cz - r0[0] * sz,
        d0[1] * cz - r0[1] * sz,
        d0[2] * cz - r0[2] * sz,
    };

    const ox = fw * 0.5 - fwd[0] * dist;
    const oy = fh * 0.5 - fwd[1] * dist;
    const oz = depth * 0.5 - fwd[2] * dist;

    const lv = lightVector(spin.light);
    const face_normals = [6][3]f32{
        .{ 0.0, 0.0, 1.0 }, // pos_z
        .{ 0.0, 0.0, -1.0 }, // neg_z
        .{ 1.0, 0.0, 0.0 }, // pos_x
        .{ -1.0, 0.0, 0.0 }, // neg_x
        .{ 0.0, 1.0, 0.0 }, // pos_y (bottom)
        .{ 0.0, -1.0, 0.0 }, // neg_y (top)
    };
    var face_light: [6]f32 = undefined;
    for (0..6) |fi| {
        const n = face_normals[fi];
        const nx_c = n[0] * right[0] + n[1] * right[1] + n[2] * right[2];
        const ny_c = -(n[0] * down[0] + n[1] * down[1] + n[2] * down[2]);
        const nz_c = n[0] * fwd[0] + n[1] * fwd[1] + n[2] * fwd[2];
        const ndotl = @max(@as(f32, 0.0), nx_c * lv[0] + ny_c * lv[1] + nz_c * lv[2]);
        face_light[fi] = if (fi < 2)
            0.58 + 0.42 * ndotl
        else if (fi < 4)
            0.36 + 0.40 * ndotl
        else
            0.48 + 0.36 * ndotl;
    }

    var ramp_cps: [64]u32 = undefined;
    const ramp_len = decodeRamp(types.cstrSlice(&spin.ramp), &ramp_cps);
    const inv_dist = 1.0 / dist;
    const half_sw = @as(f32, @floatFromInt(sw)) * 0.5;
    const half_sh = @as(f32, @floatFromInt(sh)) * 0.5;
    const w_u: usize = @intCast(vg.w);

    var py: i32 = 0;
    while (py < sh) : (py += 1) {
        const v = (@as(f32, @floatFromInt(py)) + 0.5 - half_sh) * y_aspect * scale;
        const v_s = v * inv_dist;
        const row_dx = fwd[0] + v_s * down[0];
        const row_dy = fwd[1] + v_s * down[1];
        const row_dz = fwd[2] + v_s * down[2];
        const row_off: usize = @as(usize, @intCast(py)) * @as(usize, @intCast(sw));

        var px: i32 = 0;
        while (px < sw) : (px += 1) {
            const u = (@as(f32, @floatFromInt(px)) + 0.5 - half_sw) * scale;
            const u_s = u * inv_dist;
            const dx = nonzero(row_dx + u_s * right[0]);
            const dy = nonzero(row_dy + u_s * right[1]);
            const dz = nonzero(row_dz + u_s * right[2]);
            const inv_dx = 1.0 / dx;
            const inv_dy = 1.0 / dy;
            const inv_dz = 1.0 / dz;

            const ax0 = -ox * inv_dx;
            const ax1 = (fw - ox) * inv_dx;
            const ay0 = -oy * inv_dy;
            const ay1 = (fh - oy) * inv_dy;
            const az0 = -oz * inv_dz;
            const az1 = (depth - oz) * inv_dz;

            const tx_min = @min(ax0, ax1);
            const tx_max = @max(ax0, ax1);
            const ty_min = @min(ay0, ay1);
            const ty_max = @max(ay0, ay1);
            const tz_min = @min(az0, az1);
            const tz_max = @max(az0, az1);

            var t = @max(tx_min, @max(ty_min, tz_min)) + 1e-4;
            const t_exit = @min(tx_max, @min(ty_max, tz_max));
            if (t >= t_exit) continue;

            var face: VoxelFace = if (tx_min >= ty_min and tx_min >= tz_min)
                (if (dx > 0.0) .neg_x else .pos_x)
            else if (ty_min >= tz_min)
                (if (dy > 0.0) .neg_y else .pos_y)
            else
                (if (dz > 0.0) .neg_z else .pos_z);

            var x = std.math.clamp(@as(i32, @intFromFloat(@floor(ox + t * dx))), 0, vg.w - 1);
            var y = std.math.clamp(@as(i32, @intFromFloat(@floor(oy + t * dy))), 0, vg.h - 1);
            const step_x: i32 = if (dx > 0.0) 1 else -1;
            const step_y: i32 = if (dy > 0.0) 1 else -1;
            var next_x = (@as(f32, @floatFromInt(if (dx > 0.0) x + 1 else x)) - ox) * inv_dx;
            var next_y = (@as(f32, @floatFromInt(if (dy > 0.0) y + 1 else y)) - oy) * inv_dy;
            const delta_x = @abs(inv_dx);
            const delta_y = @abs(inv_dy);

            while (x >= 0 and x < vg.w and y >= 0 and y < vg.h and t < t_exit) {
                const val = vg.cells[@as(usize, @intCast(y)) * w_u + @as(usize, @intCast(x))];
                if (val != 0) {
                    const base_rgb = [3]u8{
                        @truncate(val >> 16),
                        @truncate(val >> 8),
                        @truncate(val),
                    };
                    const light = face_light[@intFromEnum(face)];
                    const shaded = color.shadeRgb(base_rgb, light);
                    const idx = row_off + @as(usize, @intCast(px));
                    f.color[idx] = spin_rgb;
                    @memcpy(f.rgb[idx * 3 .. idx * 3 + 3], &shaded);
                    f.ch[idx] = if (sub)
                        @intFromFloat(clampf(light, 0.0, 1.0) * 255.0)
                    else
                        ramp_cps[@intFromFloat(clampf(light, 0.0, 1.0) * @as(f32, @floatFromInt(ramp_len - 1)))];
                    break;
                }
                if (next_x < next_y) {
                    x += step_x;
                    t = next_x;
                    next_x += delta_x;
                    face = if (step_x > 0) .neg_x else .pos_x;
                } else {
                    y += step_y;
                    t = next_y;
                    next_y += delta_y;
                    face = if (step_y > 0) .neg_y else .pos_y;
                }
            }
        }
    }
}

fn sampleTex(tex: *const obj.Tex, u_in: f32, v_in: f32, shade: f32, out: *[3]u8) void {
    const u = if (std.math.isFinite(u_in)) u_in else 0.0;
    const v = if (std.math.isFinite(v_in)) v_in else 0.0;
    const fu = u - @floor(u);
    const fv = 1.0 - (v - @floor(v));
    const tx = std.math.clamp(@as(i32, @intFromFloat(fu * @as(f32, @floatFromInt(tex.width)))), 0, tex.width - 1);
    const ty = std.math.clamp(@as(i32, @intFromFloat(fv * @as(f32, @floatFromInt(tex.height)))), 0, tex.height - 1);
    const lit = 0.35 + 0.65 * shade;
    const off: usize = (@as(usize, @intCast(ty)) * @as(usize, @intCast(tex.width)) + @as(usize, @intCast(tx))) * 4;
    const px = tex.rgba.? + off;
    out[0] = @intFromFloat(clampf(@as(f32, @floatFromInt(px[0])) * lit, 0.0, 255.0));
    out[1] = @intFromFloat(clampf(@as(f32, @floatFromInt(px[1])) * lit, 0.0, 255.0));
    out[2] = @intFromFloat(clampf(@as(f32, @floatFromInt(px[2])) * lit, 0.0, 255.0));
}

fn renderMeshFrame(
    f: *SpinFrame,
    mesh: *const obj.Mesh,
    palette_rgb: *const [obj.max_colors][3]u8,
    spin: *const types.SpinSettings,
    use_textures: bool,
    ax: f32,
    ay: f32,
    az: f32,
    cam: f32,
    k1: f32,
) void {
    const tris = mesh.tris orelse return;
    const sub = f.sub_x > 1 or f.sub_y > 1;
    const width = f.cols * f.sub_x;
    const height = f.rows * f.sub_y;

    const sinx = @sin(ax);
    const cosx = @cos(ax);
    const siny = @sin(ay);
    const cosy = @cos(ay);
    const sinz = @sin(az);
    const cosz = @cos(az);
    const m00 = cosz * cosy - sinz * sinx * siny;
    const m01 = sinz * cosy + cosz * sinx * siny;
    const m02 = cosx * siny;
    const m10 = -sinz * cosx;
    const m11 = cosz * cosx;
    const m12 = -sinx;
    const m20 = -cosz * siny - sinz * sinx * cosy;
    const m21 = -sinz * siny + cosz * sinx * cosy;
    const m22 = cosx * cosy;

    const cx = @as(f32, @floatFromInt(width)) * 0.5;
    const cy = @as(f32, @floatFromInt(height)) * 0.5;
    const fk_x = @as(f32, @floatFromInt(f.sub_x)) * k1;
    const fk_y = @as(f32, @floatFromInt(f.sub_y)) * 0.5 * k1;
    const cull_sign = mesh.cull_sign;

    const lv = lightVector(spin.light);
    var hx = lv[0];
    var hy = lv[1];
    var hz = lv[2] - 1.0;
    vecNorm(&hx, &hy, &hz);

    var ramp_cps: [64]u32 = undefined;
    const ramp_len = decodeRamp(types.cstrSlice(&spin.ramp), &ramp_cps);

    @memset(f.ch, ' ');
    @memset(f.color, spin_empty);
    @memset(f.zbuf, 0.0);

    for (tris[0..mesh.tri_count]) |*tri| {
        var sx: [3]f32 = undefined;
        var sy: [3]f32 = undefined;
        var ooz: [3]f32 = undefined;
        var behind = false;

        for (0..3) |j| {
            const x = tri.v[j][0];
            const y = tri.v[j][1];
            const z = tri.v[j][2];
            const x2 = m00 * x + m01 * y + m02 * z;
            const y1 = m10 * x + m11 * y + m12 * z;
            const z2 = m20 * x + m21 * y + m22 * z;
            const denom = z2 + cam;
            if (denom <= 1.0) {
                behind = true;
                break;
            }
            ooz[j] = 1.0 / denom;
            sx[j] = cx + fk_x * ooz[j] * x2;
            sy[j] = cy - fk_y * ooz[j] * y1;
        }
        if (behind) continue;

        const area = (sx[1] - sx[0]) * (sy[2] - sy[0]) - (sy[1] - sy[0]) * (sx[2] - sx[0]);
        if (cull_sign != 0.0) {
            if (area * cull_sign <= 1e-4) continue;
        } else if (@abs(area) < 1e-4) {
            continue;
        }

        const fminx = @min(sx[0], @min(sx[1], sx[2]));
        const fmaxx = @max(sx[0], @max(sx[1], sx[2]));
        if (fmaxx < 0.5 or fminx >= @as(f32, @floatFromInt(width)) - 0.5) continue;

        const fminy = @min(sy[0], @min(sy[1], sy[2]));
        const fmaxy = @max(sy[0], @max(sy[1], sy[2]));
        if (fmaxy < 0.5 or fminy >= @as(f32, @floatFromInt(height)) - 0.5) continue;

        const min_x: i32 = if (fminx > 0.5) @intFromFloat(fminx - 0.5) else 0;
        const max_x: i32 = @min(width - 1, @as(i32, @intFromFloat(fmaxx - 0.5)));
        if (min_x > max_x) continue;

        const min_y: i32 = if (fminy > 0.5) @intFromFloat(fminy - 0.5) else 0;
        const max_y: i32 = @min(height - 1, @as(i32, @intFromFloat(fmaxy - 0.5)));
        if (min_y > max_y) continue;

        const inv_area = 1.0 / area;
        const a0 = (sy[1] - sy[2]) * inv_area;
        const b0 = (sx[2] - sx[1]) * inv_area;
        const c0 = (sx[1] * sy[2] - sy[1] * sx[2]) * inv_area;
        const a1 = (sy[2] - sy[0]) * inv_area;
        const b1 = (sx[0] - sx[2]) * inv_area;
        const c1 = (sx[2] * sy[0] - sy[2] * sx[0]) * inv_area;

        var shade_ready = false;
        var tex: ?*const obj.Tex = null;
        var rnx: [3]f32 = undefined;
        var rny: [3]f32 = undefined;
        var rnz: [3]f32 = undefined;
        var uo: [3]f32 = undefined;
        var vo: [3]f32 = undefined;

        var py = min_y;
        while (py <= max_y) : (py += 1) {
            const fpy = @as(f32, @floatFromInt(py)) + 0.5;
            const fpx0 = @as(f32, @floatFromInt(min_x)) + 0.5;
            var w0 = a0 * fpx0 + b0 * fpy + c0;
            var w1 = a1 * fpx0 + b1 * fpy + c1;
            const row_off: usize = @as(usize, @intCast(py)) * @as(usize, @intCast(width));

            var px = min_x;
            while (px <= max_x) : ({
                px += 1;
                w0 += a0;
                w1 += a1;
            }) {
                const w2 = 1.0 - w0 - w1;
                if (w0 < -1e-4 or w1 < -1e-4 or w2 < -1e-4) continue;
                const ooz_p = w0 * ooz[0] + w1 * ooz[1] + w2 * ooz[2];
                const idx = row_off + @as(usize, @intCast(px));
                if (ooz_p <= f.zbuf[idx]) continue;

                if (!shade_ready) {
                    shade_ready = true;
                    if (use_textures and tri.has_uv and tri.color_idx < obj.max_colors) {
                        const tid = mesh.mat_tex[tri.color_idx];
                        if (tid >= 0 and @as(usize, @intCast(tid)) < mesh.texture_count) {
                            const tp = &mesh.textures.?[@intCast(tid)];
                            if (tp.rgba != null and tp.width > 0 and tp.height > 0) tex = tp;
                        }
                    }
                    for (0..3) |j| {
                        const x = tri.n[j][0];
                        const y = tri.n[j][1];
                        const z = tri.n[j][2];
                        rnx[j] = m00 * x + m01 * y + m02 * z;
                        rny[j] = m10 * x + m11 * y + m12 * z;
                        rnz[j] = m20 * x + m21 * y + m22 * z;
                        if (tex != null) {
                            uo[j] = tri.uv[j][0] * ooz[j];
                            vo[j] = tri.uv[j][1] * ooz[j];
                        }
                    }
                }

                var nx = w0 * rnx[0] + w1 * rnx[1] + w2 * rnx[2];
                var ny = w0 * rny[0] + w1 * rny[1] + w2 * rny[2];
                var nz = w0 * rnz[0] + w1 * rnz[1] + w2 * rnz[2];
                vecNorm(&nx, &ny, &nz);
                if (nz > 0.0) {
                    nx = -nx;
                    ny = -ny;
                    nz = -nz;
                }
                const ndotl = @max(@as(f32, 0.0), nx * lv[0] + ny * lv[1] + nz * lv[2]);
                const ndoth = @max(@as(f32, 0.0), nx * hx + ny * hy + nz * hz);
                var spec = ndoth * ndoth;
                spec *= spec;
                spec *= spec;
                const bright = clampf(0.15 + 0.65 * ndotl + 0.35 * spec, 0.0, 1.0);
                const ink: u32 = if (sub)
                    @intFromFloat(bright * 255.0)
                else
                    ramp_cps[@intFromFloat(bright * @as(f32, @floatFromInt(ramp_len - 1)))];

                f.zbuf[idx] = ooz_p;
                f.ch[idx] = ink;
                if (tex != null and ooz_p > 1e-6) {
                    const u = (w0 * uo[0] + w1 * uo[1] + w2 * uo[2]) / ooz_p;
                    const v = (w0 * vo[0] + w1 * vo[1] + w2 * vo[2]) / ooz_p;
                    var rgb_px: [3]u8 = undefined;
                    sampleTex(tex.?, u, v, bright, &rgb_px);
                    @memcpy(f.rgb[idx * 3 .. idx * 3 + 3], &rgb_px);
                    f.color[idx] = spin_rgb;
                } else {
                    const ci: usize = if (tri.color_idx < obj.max_colors) tri.color_idx else 0;
                    const lit = 0.25 + 0.75 * bright;
                    const shaded = color.shadeRgb(palette_rgb[ci], lit);
                    @memcpy(f.rgb[idx * 3 .. idx * 3 + 3], &shaded);
                    f.color[idx] = spin_rgb;
                }
            }
        }
    }
}

fn bufPut(out: []u8, o: *usize, s: []const u8) void {
    if (o.* >= out.len) return;
    const n = @min(s.len, out.len - o.*);
    @memcpy(out[o.* .. o.* + n], s[0..n]);
    o.* += n;
}

fn bufPutCp(out: []u8, o: *usize, cp: u32) void {
    var seq: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(@intCast(cp), &seq) catch return;
    bufPut(out, o, seq[0..n]);
}

fn cellGlyph(f: *const SpinFrame, row: i32, col: i32, color_out: *u8, rgb_out: *[3]u8) u32 {
    const braille_bit = [8]u3{ 0, 3, 1, 4, 2, 5, 6, 7 };
    const braille_thr = [8]u8{ 0, 4, 6, 2, 1, 5, 7, 3 };
    const blocks = [16]u16{
        0x0020, 0x2598, 0x259D, 0x2580, 0x2596, 0x258C, 0x259E, 0x259B,
        0x2597, 0x259A, 0x2590, 0x259C, 0x2584, 0x2599, 0x259F, 0x2588,
    };
    const shades = [4]u16{ 0x2591, 0x2592, 0x2593, 0x2588 };

    const is_braille = f.sub_x == 2 and f.sub_y == 4;
    const width: usize = @intCast(f.cols * f.sub_x);
    const base_x: usize = @intCast(col * f.sub_x);
    const base_y: usize = @intCast(row * f.sub_y);

    var mask: u32 = 0;
    var sum: u32 = 0;
    var r_sum: u32 = 0;
    var g_sum: u32 = 0;
    var b_sum: u32 = 0;
    var rgb_hits: u32 = 0;
    var lit: i32 = 0;
    var best: f32 = 0.0;

    color_out.* = spin_empty;
    rgb_out.* = .{ 0, 0, 0 };

    var sy: usize = 0;
    while (sy < @as(usize, @intCast(f.sub_y))) : (sy += 1) {
        var sx: usize = 0;
        while (sx < @as(usize, @intCast(f.sub_x))) : (sx += 1) {
            const idx = (base_y + sy) * width + (base_x + sx);
            if (f.color[idx] == spin_empty) continue;
            lit += 1;
            sum += @as(u8, @truncate(f.ch[idx]));
            if (is_braille) {
                mask |= @as(u32, 1) << braille_bit[sy * 2 + sx];
            } else {
                const shift: u5 = @intCast(sy * @as(usize, @intCast(f.sub_x)) + sx);
                mask |= @as(u32, 1) << shift;
            }
            if (f.color[idx] == spin_rgb) {
                r_sum += f.rgb[idx * 3];
                g_sum += f.rgb[idx * 3 + 1];
                b_sum += f.rgb[idx * 3 + 2];
                rgb_hits += 1;
            } else if (f.zbuf[idx] > best) {
                best = f.zbuf[idx];
                color_out.* = f.color[idx];
            }
        }
    }

    if (lit == 0) return 0;
    if (rgb_hits > 0) {
        color_out.* = spin_rgb;
        rgb_out.* = .{
            @intCast(r_sum / rgb_hits),
            @intCast(g_sum / rgb_hits),
            @intCast(b_sum / rgb_hits),
        };
        if (f.sub_x == 1 and f.sub_y == 1) return f.ch[base_y * width + base_x];
        return if (is_braille) 0x2800 + mask else blocks[mask & 0xF];
    }
    if (f.sub_x == 1 and f.sub_y == 1) return f.ch[base_y * width + base_x];
    if (lit < f.sub_x * f.sub_y) {
        return if (is_braille) 0x2800 + mask else blocks[mask & 0xF];
    }

    var bright = @as(f32, @floatFromInt(sum)) / @as(f32, @floatFromInt(lit)) / 255.0;
    if (!is_braille) {
        return shades[@intFromFloat(clampf(bright * 4.0, 0.0, 3.0))];
    }
    bright = spin_dither_floor + (1.0 - spin_dither_floor) * bright;
    mask = 0;
    for (0..8) |i| {
        if (@as(f32, @floatFromInt(braille_thr[i])) / 8.0 < bright) {
            mask |= @as(u32, 1) << braille_bit[i];
        }
    }
    return 0x2800 + (if (mask != 0) mask else 1);
}

fn buildObjPalette(settings: *const types.Settings, os_id: []const u8, mesh: *const obj.Mesh, out: *[obj.max_colors][32]u8, source: logo.LogoSource) void {
    var logo_pal: [9][32]u8 = undefined;
    const force_logo = settings.logo_color_spec[0] != 0;
    logo.logoPaletteEx(settings, os_id, &logo_pal, source);
    for (0..obj.max_colors) |i| {
        if (!force_logo and mesh.palette_has_mtl[i]) {
            types.copyZ(&out[i], types.cstrSlice(&mesh.palette[i]));
        } else {
            types.copyZ(&out[i], types.cstrSlice(&logo_pal[i % 9]));
        }
    }
}

fn serialize(
    f: *const SpinFrame,
    palette: []const [32]u8,
    side: []const SpinSide,
    out: []u8,
    rewind_rows: i32,
) usize {
    var o: usize = 0;
    if (rewind_rows > 1) {
        var seq: [32]u8 = undefined;
        const s = std.fmt.bufPrint(&seq, "\r\x1b[{d}A", .{rewind_rows - 1}) catch "";
        bufPut(out, &o, s);
    } else if (rewind_rows == 1) {
        bufPut(out, &o, "\r");
    }

    var row: i32 = 0;
    while (row < f.rows) : (row += 1) {
        var last: u8 = spin_empty;
        var last_rgb = [3]u8{ 0, 0, 0 };
        var col: i32 = 0;
        while (col < f.cols) : (col += 1) {
            var ci: u8 = undefined;
            var rgb: [3]u8 = undefined;
            const cp = cellGlyph(f, row, col, &ci, &rgb);
            if (cp == 0 or cp == ' ' or ci == spin_empty or (ci != spin_rgb and ci >= palette.len)) {
                if (last != spin_empty) {
                    bufPut(out, &o, "\x1b[0m");
                    last = spin_empty;
                }
                bufPut(out, &o, " ");
                continue;
            }
            if (ci == spin_rgb) {
                if (last != spin_rgb or !std.mem.eql(u8, &rgb, &last_rgb)) {
                    var seq: [48]u8 = undefined;
                    const s = std.fmt.bufPrint(&seq, "\x1b[38;2;{d};{d};{d}m", .{ rgb[0], rgb[1], rgb[2] }) catch "";
                    bufPut(out, &o, s);
                    last = spin_rgb;
                    last_rgb = rgb;
                }
            } else if (ci != last) {
                var seq: [48]u8 = undefined;
                const s = std.fmt.bufPrint(&seq, "\x1b[{s}m", .{types.cstrSlice(&palette[ci])}) catch "";
                bufPut(out, &o, s);
                last = ci;
            }
            bufPutCp(out, &o, cp);
        }
        if (last != spin_empty) bufPut(out, &o, "\x1b[0m");
        const r_u: usize = @intCast(row);
        if (r_u < side.len) {
            const stxt = types.cstrSlice(&side[r_u].text);
            if (stxt.len > 0) {
                bufPut(out, &o, "  ");
                bufPut(out, &o, stxt);
            }
        }
        bufPut(out, &o, "\x1b[K");
        if (row + 1 < f.rows) bufPut(out, &o, "\n");
    }
    return o;
}

fn buildSideEx(
    settings: *const types.Settings,
    key_color: []const u8,
    info: []const types.InfoLine,
    info_count: usize,
    header: types.HeaderPair,
    has_colors_entry: bool,
    side: []SpinSide,
) usize {
    var hdr_buf: [32]u8 = undefined;
    const hdr_spec = types.cstrSlice(&settings.header_color_spec);
    const effective_header = if (hdr_spec.len > 0 and color.resolve(hdr_spec, key_color, &hdr_buf))
        types.cstrSlice(&hdr_buf)
    else
        key_color;

    var brd_buf: [32]u8 = undefined;
    const brd_spec = types.cstrSlice(&settings.border_color_spec);
    const effective_border = if (brd_spec.len > 0 and color.resolve(brd_spec, key_color, &brd_buf))
        types.cstrSlice(&brd_buf)
    else
        "38;5;244";

    var left_buf: [128]u8 = undefined;
    var right_buf: [128]u8 = undefined;
    const hdr_left = if (settings.uwu) uwu.transform(header.left, &left_buf) else header.left;
    const hdr_right = if (settings.uwu) uwu.transform(header.right, &right_buf) else header.right;
    const hdr_kao = if (settings.uwu) uwu.kaomoji(hdr_left.len) else "";

    const raw_dash_len = (if (hdr_right.len > 0) hdr_left.len + 1 + hdr_right.len else hdr_left.len) + hdr_kao.len;
    const dash_len = @min(raw_dash_len, 255);
    var dash: [256]u8 = undefined;
    @memset(dash[0..dash_len], '-');

    const header_rows: usize = if (settings.show_header) (if (settings.template == .mini) 1 else 2) else 0;
    var used: usize = 0;

    for (0..header_rows) |i| {
        if (used >= side.len) break;
        if (i == 0) {
            if (hdr_right.len > 0) {
                if (hdr_kao.len > 0) {
                    _ = types.bufPrintZ(&side[used].text, "\x1b[1;{s}m{s}\x1b[0m@{s}\x1b[38;5;213m{s}\x1b[0m", .{ effective_header, hdr_left, hdr_right, hdr_kao });
                } else {
                    _ = types.bufPrintZ(&side[used].text, "\x1b[1;{s}m{s}\x1b[0m@{s}", .{ effective_header, hdr_left, hdr_right });
                }
            } else {
                if (hdr_kao.len > 0) {
                    _ = types.bufPrintZ(&side[used].text, "\x1b[1;{s}m{s}\x1b[0m\x1b[38;5;213m{s}\x1b[0m", .{ effective_header, hdr_left, hdr_kao });
                } else {
                    _ = types.bufPrintZ(&side[used].text, "\x1b[1;{s}m{s}\x1b[0m", .{ effective_header, hdr_left });
                }
            }
        } else {
            _ = types.bufPrintZ(&side[used].text, "\x1b[{s}m{s}\x1b[0m", .{ effective_border, dash[0..dash_len] });
        }
        used += 1;
    }
    for (0..info_count) |i| {
        if (used >= side.len) break;
        types.copyZ(&side[used].text, types.cstrSlice(&info[i].text));
        used += 1;
    }
    if (settings.show_ansi and !has_colors_entry) {
        if (used < side.len) {
            side[used].text[0] = 0;
            used += 1;
        }
        const bases = [2]u32{ 40, 100 };
        for (bases) |base| {
            if (used >= side.len) break;
            var w: std.Io.Writer = .fixed(side[used].text[0 .. side[used].text.len - 1]);
            for (0..8) |j| w.print("\x1b[{d}m   \x1b[0m", .{base + @as(u32, @intCast(j))}) catch break;
            side[used].text[w.buffered().len] = 0;
            used += 1;
        }
    }
    return used;
}

pub fn buildSide(settings: *const types.Settings, data: *const types.Data, key_color: []const u8, info: []types.InfoLine, side: []SpinSide) usize {
    var has_colors_entry = false;
    for (0..settings.entry_count) |i| {
        if (settings.entries[i].kind == .colors and settings.entries[i].enabled) {
            has_colors_entry = true;
            break;
        }
    }

    var user_buf: [128]u8 = undefined;
    var host_buf: [128]u8 = undefined;
    util.identity(&user_buf, &host_buf);
    const info_count = render_mod.buildInfoLines(settings, key_color, data, info);
    return buildSideEx(settings, key_color, info, info_count, .{
        .left = types.cstrSlice(&user_buf),
        .right = types.cstrSlice(&host_buf),
    }, has_colors_entry, side);
}

pub fn buildSideGit(settings: *const types.Settings, git_data: *const detect_git.GitData, key_color: []const u8, info: []types.InfoLine, side: []SpinSide) usize {
    const info_count = render_mod.buildGitInfoLines(settings, key_color, git_data, info);
    return buildSideEx(settings, key_color, info, info_count, .{
        .left = git_data.repoName(),
        .right = git_data.branchName(),
    }, false, side);
}

pub fn sideWidth(side: []const SpinSide) i32 {
    var w: i32 = 0;
    for (side) |*s| {
        const vw: i32 = @intCast(visibleWidth(types.cstrSlice(&s.text)));
        if (vw > w) w = vw;
    }
    return w;
}

fn relayout(
    gpa: std.mem.Allocator,
    frame: *SpinFrame,
    out: *[]u8,
    spin: *const types.SpinSettings,
    side: []const SpinSide,
    want_cols: i32,
    want_rows: i32,
    visible_side: *usize,
) bool {
    const ts = termSize();
    if (ts.cols < spin_min_cols or ts.rows < spin_min_rows) return false;
    const sw = sideWidth(side);
    var avail = if (sw > 0) ts.cols - sw - 2 else ts.cols;
    visible_side.* = side.len;
    if (avail < spin_min_cols) {
        avail = ts.cols;
        visible_side.* = 0;
    }
    var cols = @min(want_cols, avail);
    if (cols < spin_min_cols) cols = @min(avail, spin_min_cols);
    var rows: i32 = if (spin.height > 0) spin.height else blk: {
        var r = @max(@as(i32, @intCast(side.len)), want_rows);
        if (r > ts.rows - 1) r = ts.rows - 1;
        break :blk r;
    };
    if (rows > ts.rows) rows = ts.rows;
    if (rows < spin_min_rows) rows = spin_min_rows;

    if (!frame.alloc(gpa, cols, rows, spin.shade)) return false;
    const cap: usize = @as(usize, @intCast(rows)) * (@as(usize, @intCast(cols)) * 32 + @sizeOf([types.max_line * 2]u8) + 32) + 64;
    if (out.len < cap) {
        if (out.len > 0) gpa.free(out.*);
        out.* = gpa.alloc(u8, cap) catch {
            out.* = &.{};
            return false;
        };
    }
    return true;
}

fn projectionScaleObj(mesh: *const obj.Mesh, cols: i32, rows: i32, cam: f32) f32 {
    const bound = if (mesh.radius > 1e-3) mesh.radius else 1.0;
    const front = @max(@as(f32, 1.0), cam - mesh.radius);
    const fit = @min(@as(f32, @floatFromInt(cols)) * 0.5 / bound, @as(f32, @floatFromInt(rows)) / bound);
    return front * fit;
}

pub fn spinRun(gpa: std.mem.Allocator, settings: *const types.Settings, data: *types.Data, key_color_in: []const u8) bool {
    return spinRunEx(gpa, settings, data, null, key_color_in);
}

pub fn spinRunGit(gpa: std.mem.Allocator, settings: *const types.Settings, git_data: *const detect_git.GitData, key_color_in: []const u8) bool {
    return spinRunEx(gpa, settings, null, git_data, key_color_in);
}

fn spinRunEx(gpa: std.mem.Allocator, settings: *const types.Settings, sys_data: ?*types.Data, git_data: ?*const detect_git.GitData, key_color_in: []const u8) bool {
    const ts = termSize();
    if (ts.cols < spin_min_cols or ts.rows < spin_min_rows) return false;
    const key_color = if (key_color_in.len == 0) "36" else key_color_in;
    const logo_id = if (git_data) |gd| gd.primaryLangKey() else types.cstrSlice(&sys_data.?.os_id);
    const logo_src: logo.LogoSource = if (git_data != null) .lang else .system;

    const use_obj = settings.spin.obj_path[0] != 0;
    var spin = settings.spin;
    if (spin.shade == .auto) spin.shade = .braille;
    var grid = std.mem.zeroes(types.LogoGrid);
    defer logo.freeLogoGrid(&grid);
    var mesh = std.mem.zeroes(obj.Mesh);
    defer obj.freeMesh(&mesh);
    var voxel_grid = VoxelGrid{};
    defer voxel_grid.deinit(gpa);
    var frame = SpinFrame{};
    defer frame.deinit(gpa);

    const palette = gpa.create([obj.max_colors][32]u8) catch return false;
    defer gpa.destroy(palette);
    palette.* = std.mem.zeroes([obj.max_colors][32]u8);

    const palette_rgb = gpa.create([obj.max_colors][3]u8) catch return false;
    defer gpa.destroy(palette_rgb);
    palette_rgb.* = std.mem.zeroes([obj.max_colors][3]u8);

    var palette_count: usize = 0;
    var radius: f32 = 1.0;

    if (use_obj) {
        var obj_err: [256]u8 = @splat(0);
        if (!obj.loadObj(gpa, types.cstrSlice(&settings.spin.obj_path), &mesh, &obj_err)) {
            var msg: [300]u8 = undefined;
            const s = std.fmt.bufPrint(&msg, "shitfetch: obj: {s}\n", .{types.cstrSlice(&obj_err)}) catch "";
            if (s.len > 0) util.writeStderr(s);
            return false;
        }
        buildObjPalette(settings, logo_id, &mesh, palette, logo_src);
        for (0..obj.max_colors) |i| palette_rgb[i] = color.sgrToRgb(types.cstrSlice(&palette[i]));
        palette_count = obj.max_colors;
        radius = mesh.radius;
    } else if (settings.qr_enabled) {
        var qr_buf: [512]u8 = undefined;
        const payload = qr.resolvePayload(settings, sys_data, git_data, &qr_buf);
        var qrm = qr.Matrix{};
        if (!qr.encode(payload, &qrm)) {
            util.writeStderr("shitfetch: qr: text too long (max 271 bytes)\n");
            return false;
        }
        var qr_pal: [9][32]u8 = undefined;
        logo.logoPaletteEx(settings, logo_id, &qr_pal, logo_src);
        if (!qr.fillLogoGrid(&qrm, &qr_pal, &grid)) return false;
        for (0..9) |i| palette[i] = grid.palette[i];
        palette_count = 9;
        if (!buildVoxelGrid(gpa, &grid, &grid.palette, &voxel_grid)) return false;
    } else {
        if (!logo.loadLogoGridEx(gpa, settings, logo_id, &grid, logo_src)) return false;
        for (0..9) |i| palette[i] = grid.palette[i];
        palette_count = 9;
        if (!buildVoxelGrid(gpa, &grid, &grid.palette, &voxel_grid)) return false;
    }

    const side_cap = types.max_info_lines + 5;
    const info = gpa.alloc(types.InfoLine, types.max_info_lines) catch return false;
    defer gpa.free(info);
    const side = gpa.alloc(SpinSide, side_cap) catch return false;
    defer gpa.free(side);

    if (!termEnter()) return false;
    defer termLeave();

    var out: []u8 = &.{};
    defer if (out.len > 0) gpa.free(out);

    var side_count = if (git_data) |gd|
        buildSideGit(settings, gd, key_color, info, side)
    else
        buildSide(settings, sys_data.?, key_color, info, side);
    var visible_side: usize = 0;
    var panel_w: i32 = 0;
    const cam = radius * spin_cam_mul + spin_cam_pad;

    const want_rows: i32 = if (use_obj)
        (if (spin.height > 0) spin.height else @max(@as(i32, @intCast(side_count)), 16))
    else
        (if (spin.height > 0) spin.height else @max(@as(i32, @intCast(side_count)), @max(16, @divTrunc(voxel_grid.h + 3, 4))));
    const want_cols: i32 = @as(i32, @intFromFloat(2.0 * @as(f32, @floatFromInt(want_rows)) * spin.size)) + 2;

    const target = 1.0 / @as(f64, @floatFromInt(if (spin.fps > 0) spin.fps else 30));
    var last = nowSeconds();
    var tick = last;
    var phase: f32 = 0.0;
    var ax: f32 = 0.0;
    var ay: f32 = 0.0;
    var az: f32 = 0.0;
    var k1: f32 = 1.0;
    var frame_no: c_long = 0;
    var ok = true;

    g_stop.store(0, .release);
    g_resized.store(1, .release);

    while (g_stop.load(.acquire) == 0) {
        if (g_resized.swap(0, .acq_rel) != 0) {
            blockErase();
            if (!relayout(gpa, &frame, &out, &spin, side[0..side_count], want_cols, want_rows, &visible_side)) {
                ok = false;
                break;
            }
            panel_w = sideWidth(side[0..visible_side]);
            if (use_obj) k1 = projectionScaleObj(&mesh, frame.cols, frame.rows, cam);
        }

        if (use_obj) {
            renderMeshFrame(&frame, &mesh, palette_rgb, &spin, settings.logo_color_spec[0] == 0 and mesh.has_textures, ax, ay, az, cam, k1);
        } else {
            renderVoxelFrame(&frame, &voxel_grid, &spin, ax, ay, az);
        }
        const len = serialize(&frame, palette[0..palette_count], side[0..visible_side], out, g_block_rows);
        emit(out[0..len]);
        g_block_rows = frame.rows;

        if (keyPressed()) break;
        if (spin.frames > 0) {
            frame_no += 1;
            if (frame_no >= spin.frames) break;
        }

        const now = nowSeconds();
        var dt = now - last;
        if (dt <= 0.0 or dt > 0.25) dt = target;
        last = now;
        if (now - tick >= 1.0) {
            if (sys_data) |data| {
                const prev_side = side_count;
                tick = now;
                detect.refreshLive(settings, data);
                side_count = buildSide(settings, data, key_color, info, side);
                if (side_count != prev_side or sideWidth(side[0..@min(visible_side, side_count)]) != panel_w) {
                    g_resized.store(1, .release);
                }
            } else {
                tick = now;
            }
        }
        phase = @mod(phase + spin.speed * @as(f32, @floatCast(dt)), 12.566370614);
        switch (spin.axis) {
            .xy => {
                ax = @mod(phase, 6.283185307);
                ay = @mod(phase, 6.283185307);
                az = 0.0;
            },
            .x => {
                ax = @mod(phase, 6.283185307);
                ay = 0.0;
                az = 0.0;
            },
            .y => {
                ax = 0.0;
                ay = @mod(phase, 6.283185307);
                az = 0.0;
            },
            .z => {
                ax = 0.0;
                ay = 0.0;
                az = @mod(phase, 6.283185307);
            },
        }
        sleepSeconds(last + target - nowSeconds());
    }

    if (use_obj) {
        g_last_obj_angle_valid = true;
        g_last_obj_ax = ax;
        g_last_obj_ay = ay;
        g_last_obj_az = az;
        g_last_obj_cols = frame.cols;
        g_last_obj_rows = frame.rows;
        if (ok and g_block_rows > 0) g_keep_frame = true;
    }
    return ok;
}

pub fn loadObjLogo(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    info_rows: usize,
    lines: []types.LogoLine,
    err: []u8,
) usize {
    return loadObjLogoEx(gpa, settings, os_id, info_rows, lines, err, .system);
}

pub fn loadObjLogoEx(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    os_id: []const u8,
    info_rows: usize,
    lines: []types.LogoLine,
    err: []u8,
    source: logo.LogoSource,
) usize {
    if (lines.len == 0 or settings.spin.obj_path[0] == 0) return 0;
    var mesh = std.mem.zeroes(obj.Mesh);
    if (!obj.loadObj(gpa, types.cstrSlice(&settings.spin.obj_path), &mesh, err)) return 0;
    defer obj.freeMesh(&mesh);

    const palette = gpa.create([obj.max_colors][32]u8) catch return 0;
    defer gpa.destroy(palette);
    palette.* = std.mem.zeroes([obj.max_colors][32]u8);

    const palette_rgb = gpa.create([obj.max_colors][3]u8) catch return 0;
    defer gpa.destroy(palette_rgb);
    palette_rgb.* = std.mem.zeroes([obj.max_colors][3]u8);

    var spin = settings.spin;
    if (spin.shade == .auto) spin.shade = .braille;
    buildObjPalette(settings, os_id, &mesh, palette, source);
    for (0..obj.max_colors) |i| palette_rgb[i] = color.sgrToRgb(types.cstrSlice(&palette[i]));

    var ax: f32 = 0.30;
    var ay: f32 = 0.55;
    var az: f32 = 0.0;
    var rows: i32 = 0;
    var cols: i32 = 0;

    if (g_last_obj_angle_valid and g_last_obj_cols > 0 and g_last_obj_rows > 0) {
        ax = g_last_obj_ax;
        ay = g_last_obj_ay;
        az = g_last_obj_az;
        cols = g_last_obj_cols;
        rows = g_last_obj_rows;
    } else {
        if (spin.height > 0) {
            rows = spin.height;
        } else {
            rows = @min(36, @max(16, @as(i32, @intCast(info_rows))));
        }
        cols = @as(i32, @intFromFloat(2.0 * @as(f32, @floatFromInt(rows)) * spin.size)) + 2;
    }
    if (rows > @as(i32, @intCast(lines.len))) rows = @intCast(lines.len);
    rows = @max(rows, spin_min_rows);
    cols = std.math.clamp(cols, spin_min_cols, types.max_logo_cols);

    var frame = SpinFrame{};
    defer frame.deinit(gpa);
    if (!frame.alloc(gpa, cols, rows, spin.shade)) return 0;

    const cam = mesh.radius * spin_cam_mul + spin_cam_pad;
    const k1 = projectionScaleObj(&mesh, frame.cols, frame.rows, cam);
    renderMeshFrame(&frame, &mesh, palette_rgb, &spin, settings.logo_color_spec[0] == 0 and mesh.has_textures, ax, ay, az, cam, k1);

    var out_rows: usize = 0;
    var r: i32 = 0;
    while (r < frame.rows and out_rows < lines.len) : (r += 1) {
        const dst = &lines[out_rows].text;
        var o: usize = 0;
        var last: u8 = spin_empty;
        var last_rgb = [3]u8{ 0, 0, 0 };
        var col: i32 = 0;
        while (col < frame.cols) : (col += 1) {
            var ci: u8 = undefined;
            var rgb: [3]u8 = undefined;
            const cp = cellGlyph(&frame, r, col, &ci, &rgb);
            if (cp == 0 or cp == ' ' or ci == spin_empty) {
                if (last != spin_empty) {
                    bufPut(dst[0 .. dst.len - 1], &o, "\x1b[0m");
                    last = spin_empty;
                }
                bufPut(dst[0 .. dst.len - 1], &o, " ");
                continue;
            }
            if (ci == spin_rgb) {
                if (last != spin_rgb or !std.mem.eql(u8, &rgb, &last_rgb)) {
                    var seq: [48]u8 = undefined;
                    const s = std.fmt.bufPrint(&seq, "\x1b[38;2;{d};{d};{d}m", .{ rgb[0], rgb[1], rgb[2] }) catch "";
                    bufPut(dst[0 .. dst.len - 1], &o, s);
                    last = spin_rgb;
                    last_rgb = rgb;
                }
            } else if (ci != last) {
                var seq: [48]u8 = undefined;
                const s = std.fmt.bufPrint(&seq, "\x1b[{s}m", .{types.cstrSlice(&palette[ci])}) catch "";
                bufPut(dst[0 .. dst.len - 1], &o, s);
                last = ci;
            }
            bufPutCp(dst[0 .. dst.len - 1], &o, cp);
        }
        if (last != spin_empty) bufPut(dst[0 .. dst.len - 1], &o, "\x1b[0m");
        dst[o] = 0;
        lines[out_rows].visible_len = @intCast(frame.cols);
        out_rows += 1;
    }
    return out_rows;
}

test "clampSpin enforces documented bounds" {
    var s = std.mem.zeroes(types.SpinSettings);
    s.speed = 999.0;
    s.fps = 0;
    clampSpin(&s);
    try std.testing.expectEqual(@as(f32, 20.0), s.speed);
    try std.testing.expectEqual(@as(c_int, 1), s.fps);
    try std.testing.expectEqualStrings(types.spin_ramp_default, types.cstrSlice(&s.ramp));
}

test "glyphInk decodes braille, blocks, and ascii subpixels" {
    // Upper half block 0x2580: top 2 rows lit, bottom 2 empty.
    try std.testing.expect(glyphInk(0x2580, 0, 0));
    try std.testing.expect(glyphInk(0x2580, 1, 1));
    try std.testing.expect(!glyphInk(0x2580, 0, 2));
    try std.testing.expect(!glyphInk(0x2580, 1, 3));

    // Braille dot 1 (0x2801): top-left only.
    try std.testing.expect(glyphInk(0x2801, 0, 0));
    try std.testing.expect(!glyphInk(0x2801, 1, 0));
    try std.testing.expect(!glyphInk(0x2801, 0, 1));

    // Underscore: bottom row only.
    try std.testing.expect(!glyphInk('_', 0, 2));
    try std.testing.expect(glyphInk('_', 0, 3));
}

test "buildVoxelGrid crops margins and renderVoxelFrame shades solid faces" {
    const gpa = std.testing.allocator;
    var cells = [_]types.LogoCell{
        .{ .cp = ' ', .color_idx = 0 }, .{ .cp = ' ', .color_idx = 0 }, .{ .cp = ' ', .color_idx = 0 },
        .{ .cp = ' ', .color_idx = 0 }, .{ .cp = '#', .color_idx = 0 }, .{ .cp = ' ', .color_idx = 0 },
        .{ .cp = ' ', .color_idx = 0 }, .{ .cp = ' ', .color_idx = 0 }, .{ .cp = ' ', .color_idx = 0 },
    };
    var grid = std.mem.zeroes(types.LogoGrid);
    grid.rows = 3;
    grid.cols = 3;
    grid.cells = &cells;
    types.copyZ(&grid.palette[0], "38;2;200;200;200");

    var vg = VoxelGrid{};
    defer vg.deinit(gpa);
    try std.testing.expect(buildVoxelGrid(gpa, &grid, &grid.palette, &vg));
    try std.testing.expectEqual(@as(i32, 2), vg.w);
    try std.testing.expectEqual(@as(i32, 4), vg.h);

    var frame = SpinFrame{};
    defer frame.deinit(gpa);
    try std.testing.expect(frame.alloc(gpa, 16, 10, .braille));

    var s = std.mem.zeroes(types.SpinSettings);
    s.light = .front;
    s.shade = .braille;
    clampSpin(&s);

    renderVoxelFrame(&frame, &vg, &s, 0.0, 0.0, 0.0);
    const center_idx: usize = @as(usize, @intCast(@divTrunc(frame.rows * frame.sub_y, 2))) * @as(usize, @intCast(frame.cols * frame.sub_x)) + @as(usize, @intCast(@divTrunc(frame.cols * frame.sub_x, 2)));
    try std.testing.expectEqual(spin_rgb, frame.color[center_idx]);
    const front_r = frame.rgb[center_idx * 3];

    // All interior subpixels of a solid cell should render as full braille (0x28FF) with RGB.
    var ci: u8 = undefined;
    var rgb: [3]u8 = undefined;
    const glyph = cellGlyph(&frame, 5, 8, &ci, &rgb);
    try std.testing.expectEqual(spin_rgb, ci);
    try std.testing.expectEqual(@as(u32, 0x28FF), glyph);

    // Side view (90° yaw) should produce a visibly darker side face under front light.
    renderVoxelFrame(&frame, &vg, &s, 0.0, 1.5707963, 0.0);
    try std.testing.expectEqual(spin_rgb, frame.color[center_idx]);
    const side_r = frame.rgb[center_idx * 3];
    try std.testing.expect(side_r < front_r);
}
