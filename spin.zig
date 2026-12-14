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

const spin_layers: usize = 5;
const spin_cam_mul: f32 = 7.0;
const spin_cam_pad: f32 = 5.0;
const spin_spec_power: f32 = 8.0;
const spin_normal_flat: f32 = 1.5;
const spin_dither_floor: f32 = 0.35;
const spin_max_span: i32 = 6;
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
    const CLOCK_MONOTONIC: c_int = 1;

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
    extern "c" fn clock_gettime(clk_id: c_int, tp: *std.c.timespec) c_int;
    extern "c" fn nanosleep(req: *const std.c.timespec, rem: ?*std.c.timespec) c_int;
};

const SpinPoint = struct {
    x: f32,
    y: f32,
    z: f32,
    nx: f32,
    ny: f32,
    nz: f32,
    color_idx: u8,
};

const SpinModel = struct {
    points: []SpinPoint = &.{},
    count: usize = 0,
    radius: f32 = 0,
    ext_x: f32 = 0,
    ext_y: f32 = 0,
    ext_z: f32 = 0,

    fn deinit(self: *SpinModel, gpa: std.mem.Allocator) void {
        if (self.points.len > 0) gpa.free(self.points);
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
var g_saved_termios: if (builtin.os.tag == .linux) std.os.linux.termios else u8 = undefined;
var g_prev_sigint: if (builtin.os.tag == .linux) std.os.linux.Sigaction else u8 = undefined;
var g_prev_sigterm: if (builtin.os.tag == .linux) std.os.linux.Sigaction else u8 = undefined;
var g_prev_sighup: if (builtin.os.tag == .linux) std.os.linux.Sigaction else u8 = undefined;
var g_prev_sigwinch: if (builtin.os.tag == .linux) std.os.linux.Sigaction else u8 = undefined;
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

fn asciiDensity(cp: u32) f32 {
    const ch: u8 = @intCast(cp);
    const tiers = [_]struct { chars: []const u8, w: f32 }{
        .{ .chars = ".'`,^\"", .w = 0.12 },
        .{ .chars = ":;_-~!iIl|/\\", .w = 0.22 },
        .{ .chars = "()[]{}<>=+?*rcvxzsenaoutfjy", .w = 0.38 },
        .{ .chars = "1723459JLCTYZFVP", .w = 0.52 },
        .{ .chars = "680kbdpqhmwgHSUXAEGKNRDOQ&%", .w = 0.70 },
        .{ .chars = "#$MW@B", .w = 0.95 },
    };
    for (tiers) |t| {
        if (std.mem.indexOfScalar(u8, t.chars, ch) != null) return t.w;
    }
    return 0.55;
}

fn glyphDensity(cp: u32) f32 {
    const quadrants = [10]f32{ 0.25, 0.25, 0.25, 0.75, 0.5, 0.75, 0.75, 0.25, 0.5, 0.75 };
    if (cp == 0 or cp == ' ' or cp == '\t' or cp == 0x00A0) return 0.0;
    if (cp > ' ' and cp < 0x7F) return asciiDensity(cp);
    if (cp >= 0x2800 and cp <= 0x28FF) {
        const bits: u8 = @truncate(cp);
        return @as(f32, @floatFromInt(@popCount(bits))) / 8.0;
    }
    if (cp == 0x2580 or cp == 0x2590) return 0.5;
    if (cp >= 0x2581 and cp <= 0x2588) return @as(f32, @floatFromInt(cp - 0x2580)) / 8.0;
    if (cp >= 0x2589 and cp <= 0x258F) return @as(f32, @floatFromInt(0x2590 - cp)) / 8.0;
    if (cp == 0x2591) return 0.25;
    if (cp == 0x2592) return 0.5;
    if (cp == 0x2593) return 0.75;
    if (cp == 0x2594 or cp == 0x2595) return 0.125;
    if (cp >= 0x2596 and cp <= 0x259F) return quadrants[cp - 0x2596];
    if (cp >= 0x2500 and cp <= 0x257F) return 0.35;
    if (cp >= 0x25A0 and cp <= 0x25FF) return 0.6;
    return 0.55;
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

fn heightAt(h: []const f32, rows: usize, cols: usize, row: isize, col: isize) f32 {
    if (row < 0 or col < 0 or @as(usize, @intCast(row)) >= rows or @as(usize, @intCast(col)) >= cols)
        return 0.0;
    return h[@as(usize, @intCast(row)) * cols + @as(usize, @intCast(col))];
}

fn autoDepth(h: []const f32) f32 {
    var sum: f64 = 0.0;
    var sumsq: f64 = 0.0;
    var used: usize = 0;
    for (h) |v| {
        if (v <= 0.0) continue;
        sum += v;
        sumsq += @as(f64, v) * @as(f64, v);
        used += 1;
    }
    if (used == 0) return 3.0;
    const mean = sum / @as(f64, @floatFromInt(used));
    const variance = sumsq / @as(f64, @floatFromInt(used)) - mean * mean;
    const stddev: f32 = if (variance > 0.0) @floatCast(@sqrt(variance)) else 0.0;
    return 1.0 + 4.0 * (1.0 - @min(@as(f32, 1.0), stddev / 0.25));
}

fn addPoint(model: *SpinModel, x: f32, y: f32, z: f32, nx_in: f32, ny_in: f32, nz_in: f32, color_idx: u8) void {
    var nx = nx_in;
    var ny = ny_in;
    var nz = nz_in;
    vecNorm(&nx, &ny, &nz);
    model.points[model.count] = .{ .x = x, .y = y, .z = z, .nx = nx, .ny = ny, .nz = nz, .color_idx = color_idx };
    model.count += 1;
    const r = @sqrt(x * x + y * y + z * z);
    if (r > model.radius) model.radius = r;
    if (@abs(x) > model.ext_x) model.ext_x = @abs(x);
    if (@abs(y) > model.ext_y) model.ext_y = @abs(y);
    if (@abs(z) > model.ext_z) model.ext_z = @abs(z);
}

fn buildModel(gpa: std.mem.Allocator, grid: *const types.LogoGrid, spin: *const types.SpinSettings, out: *SpinModel) bool {
    out.* = .{};
    const cells = grid.cells orelse return false;
    const n = grid.rows * grid.cols;
    const h = gpa.alloc(f32, n) catch return false;
    defer gpa.free(h);

    var nonempty: usize = 0;
    for (0..n) |i| {
        h[i] = glyphDensity(cells[i].cp);
        if (h[i] > 0.0) nonempty += 1;
    }
    if (nonempty == 0) return false;

    const depth = clampf(if (spin.depth > 0.0) spin.depth else autoDepth(h), 0.1, 10.0);
    out.points = gpa.alloc(SpinPoint, nonempty * (spin_layers + 4)) catch return false;

    for (0..grid.rows) |row| {
        for (0..grid.cols) |col| {
            const d = h[row * grid.cols + col];
            if (d <= 0.0) continue;
            const hz = d * depth;
            const wx = @as(f32, @floatFromInt(col)) - @as(f32, @floatFromInt(grid.cols - 1)) * 0.5;
            const wy = (@as(f32, @floatFromInt(grid.rows - 1)) * 0.5 - @as(f32, @floatFromInt(row))) * 2.0;
            const ci = cells[row * grid.cols + col].color_idx;
            const r_i: isize = @intCast(row);
            const c_i: isize = @intCast(col);

            const dhx = heightAt(h, grid.rows, grid.cols, r_i, c_i + 1) - heightAt(h, grid.rows, grid.cols, r_i, c_i - 1);
            const dhy = heightAt(h, grid.rows, grid.cols, r_i - 1, c_i) - heightAt(h, grid.rows, grid.cols, r_i + 1, c_i);
            const open_l = heightAt(h, grid.rows, grid.cols, r_i, c_i - 1) <= 0.0;
            const open_r = heightAt(h, grid.rows, grid.cols, r_i, c_i + 1) <= 0.0;
            const open_u = heightAt(h, grid.rows, grid.cols, r_i - 1, c_i) <= 0.0;
            const open_d = heightAt(h, grid.rows, grid.cols, r_i + 1, c_i) <= 0.0;

            if (!open_l and !open_r and !open_u and !open_d) {
                for (0..spin_layers) |k| {
                    const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(spin_layers - 1));
                    const z = -hz * 0.5 + t * hz;
                    if (z < 0.0) {
                        addPoint(out, wx, wy, z, -dhx, -dhy, -spin_normal_flat, ci);
                    } else {
                        addPoint(out, wx, wy, z, dhx, dhy, spin_normal_flat, ci);
                    }
                }
                continue;
            }
            addPoint(out, wx, wy, -hz * 0.5, -dhx, -dhy, -spin_normal_flat, ci);
            addPoint(out, wx, wy, hz * 0.5, dhx, dhy, spin_normal_flat, ci);
            if (open_l) addPoint(out, wx, wy, 0.0, -1.0, 0.0, 0.0, ci);
            if (open_r) addPoint(out, wx, wy, 0.0, 1.0, 0.0, 0.0, ci);
            if (open_u) addPoint(out, wx, wy, 0.0, 0.0, 1.0, 0.0, ci);
            if (open_d) addPoint(out, wx, wy, 0.0, 0.0, -1.0, 0.0, ci);
        }
    }
    if (out.radius <= 1e-3) out.radius = 1.0;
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

const SigArg = if (builtin.os.tag == .linux) std.os.linux.SIG else c_int;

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
    } else if (builtin.os.tag == .linux) {
        _ = std.os.linux.ioctl(c.STDIN_FILENO, std.os.linux.T.CSETSF, @intFromPtr(&g_saved_termios));
        if (g_signals_installed) {
            _ = std.os.linux.sigaction(std.os.linux.SIG.INT, &g_prev_sigint, null);
            _ = std.os.linux.sigaction(std.os.linux.SIG.TERM, &g_prev_sigterm, null);
            _ = std.os.linux.sigaction(std.os.linux.SIG.HUP, &g_prev_sighup, null);
            _ = std.os.linux.sigaction(std.os.linux.SIG.WINCH, &g_prev_sigwinch, null);
            g_signals_installed = false;
        }
    }
}

fn installSignals() void {
    if (builtin.os.tag == .windows) {
        _ = c.signal(c.SIGINT, onStop);
        _ = c.signal(c.SIGTERM, onStop);
    } else if (builtin.os.tag == .linux) {
        var sa = std.mem.zeroes(std.os.linux.Sigaction);
        sa.handler = .{ .handler = onStop };
        _ = std.os.linux.sigaction(std.os.linux.SIG.INT, &sa, &g_prev_sigint);
        _ = std.os.linux.sigaction(std.os.linux.SIG.TERM, &sa, &g_prev_sigterm);
        _ = std.os.linux.sigaction(std.os.linux.SIG.HUP, &sa, &g_prev_sighup);
        sa.handler = .{ .handler = onWinch };
        _ = std.os.linux.sigaction(std.os.linux.SIG.WINCH, &sa, &g_prev_sigwinch);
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
    } else if (builtin.os.tag == .linux) {
        if (c.isatty(c.STDOUT_FILENO) == 0 or c.isatty(c.STDIN_FILENO) == 0) return false;
        if (std.os.linux.errno(std.os.linux.ioctl(c.STDIN_FILENO, std.os.linux.T.CGETS, @intFromPtr(&g_saved_termios))) != .SUCCESS)
            return false;
        var raw = g_saved_termios;
        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        raw.cc[@backingInt(std.os.linux.V.MIN)] = 0;
        raw.cc[@backingInt(std.os.linux.V.TIME)] = 0;
        if (std.os.linux.errno(std.os.linux.ioctl(c.STDIN_FILENO, std.os.linux.T.CSETSF, @intFromPtr(&raw))) != .SUCCESS)
            return false;
    } else return false;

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
    } else if (builtin.os.tag == .linux) {
        var ws: c.Winsize = undefined;
        if (std.os.linux.errno(std.os.linux.ioctl(c.STDOUT_FILENO, std.os.linux.T.IOCGWINSZ, @intFromPtr(&ws))) == .SUCCESS) {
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
        if (c.clock_gettime(c.CLOCK_MONOTONIC, &ts) != 0) return 0.0;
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
        _ = c.nanosleep(&ts, null);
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

fn detectShade(grid: *const types.LogoGrid) types.SpinShade {
    const cells = grid.cells orelse return .ascii;
    var total: usize = 0;
    var braille: usize = 0;
    var blocks: usize = 0;
    for (0..grid.rows * grid.cols) |i| {
        const cp = cells[i].cp;
        if (cp == 0 or cp == ' ') continue;
        total += 1;
        if (cp >= 0x2800 and cp <= 0x28FF) braille += 1 else if (cp >= 0x2580 and cp <= 0x259F) blocks += 1;
    }
    if (total == 0) return .ascii;
    if (braille * 2 >= total) return .braille;
    if (blocks * 2 >= total) return .blocks;
    return .ascii;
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

fn renderFrame(f: *SpinFrame, model: *const SpinModel, spin: *const types.SpinSettings, ax: f32, ay: f32, az: f32, cam: f32, k1: f32) void {
    const sub = f.sub_x > 1 or f.sub_y > 1;
    const width = f.cols * f.sub_x;
    const height = f.rows * f.sub_y;
    const sinx = @sin(ax);
    const cosx = @cos(ax);
    const siny = @sin(ay);
    const cosy = @cos(ay);
    const sinz = @sin(az);
    const cosz = @cos(az);
    const cx = @as(f32, @floatFromInt(width)) * 0.5;
    const cy = @as(f32, @floatFromInt(height)) * 0.5;
    const fx: f32 = @floatFromInt(f.sub_x);
    const fy: f32 = @as(f32, @floatFromInt(f.sub_y)) * 0.5;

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

    for (model.points[0..model.count]) |p| {
        const xr = p.x * cosz + p.y * sinz;
        const yr = p.y * cosz - p.x * sinz;
        const nxr = p.nx * cosz + p.ny * sinz;
        const nyr = p.ny * cosz - p.nx * sinz;
        const y1 = yr * cosx - p.z * sinx;
        const z1 = yr * sinx + p.z * cosx;
        const x2 = xr * cosy + z1 * siny;
        const z2 = -xr * siny + z1 * cosy;
        const ny1 = nyr * cosx - p.nz * sinx;
        const nz1 = nyr * sinx + p.nz * cosx;
        const nx2 = nxr * cosy + nz1 * siny;
        const nz2 = -nxr * siny + nz1 * cosy;
        const denom = z2 + cam;
        if (denom <= 1.0) continue;
        const ooz = 1.0 / denom;
        var sx: i32 = @intFromFloat(cx + fx * k1 * ooz * x2);
        var sy: i32 = @intFromFloat(cy - fy * k1 * ooz * y1);

        const ndotl = @max(@as(f32, 0.0), nx2 * lv[0] + ny1 * lv[1] + nz2 * lv[2]);
        const ndoth = @max(@as(f32, 0.0), nx2 * hx + ny1 * hy + nz2 * hz);
        const bright = clampf(0.15 + 0.65 * ndotl + 0.35 * std.math.pow(f32, ndoth, spin_spec_power), 0.0, 1.0);
        const ink: u32 = if (sub)
            @intFromFloat(bright * 255.0)
        else
            ramp_cps[@intFromFloat(bright * @as(f32, @floatFromInt(ramp_len - 1)))];

        const span_x = std.math.clamp(@as(i32, @intFromFloat(k1 * ooz * fx + 0.999)), 1, spin_max_span * f.sub_x);
        const span_y = std.math.clamp(@as(i32, @intFromFloat(k1 * ooz * fy + 0.999)), 1, spin_max_span * f.sub_y);
        sx -= @divTrunc(span_x - 1, 2);
        sy -= @divTrunc(span_y - 1, 2);

        var dy: i32 = 0;
        while (dy < span_y) : (dy += 1) {
            const py = sy + dy;
            if (py < 0 or py >= height) continue;
            var dx: i32 = 0;
            while (dx < span_x) : (dx += 1) {
                const px = sx + dx;
                if (px < 0 or px >= width) continue;
                const idx: usize = @as(usize, @intCast(py)) * @as(usize, @intCast(width)) + @as(usize, @intCast(px));
                if (ooz <= f.zbuf[idx]) continue;
                f.zbuf[idx] = ooz;
                f.ch[idx] = ink;
                f.color[idx] = p.color_idx;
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
                    f.color[idx] = if (tri.color_idx < obj.max_colors) tri.color_idx else 0;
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
            if (f.zbuf[idx] > best) {
                best = f.zbuf[idx];
                color_out.* = f.color[idx];
                if (f.color[idx] == spin_rgb) {
                    rgb_out.* = f.rgb[idx * 3 ..][0..3].*;
                }
            }
        }
    }

    if (lit == 0) return 0;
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

fn projectionScaleExtents(ext_x: f32, ext_y: f32, ext_z: f32, radius: f32, cols: i32, rows: i32, cam: f32, axis: types.SpinAxis) f32 {
    var wide = @sqrt(ext_x * ext_x + ext_z * ext_z);
    var tall = @sqrt(ext_y * ext_y + ext_z * ext_z);
    if ((@backingInt(axis) & @backingInt(types.SpinAxis.z)) != 0) {
        const diag = @sqrt(ext_x * ext_x + ext_y * ext_y);
        wide = @max(wide, diag);
        tall = @max(tall, diag);
    }
    wide = @max(wide, 1e-3);
    tall = @max(tall, 1e-3);
    const front = @max(@as(f32, 1.0), cam - radius);
    const fit = @min(@as(f32, @floatFromInt(cols)) * 0.5 / wide, @as(f32, @floatFromInt(rows)) / tall);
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
    var grid = std.mem.zeroes(types.LogoGrid);
    defer logo.freeLogoGrid(&grid);
    var mesh = std.mem.zeroes(obj.Mesh);
    defer obj.freeMesh(&mesh);
    var model = SpinModel{};
    defer model.deinit(gpa);
    var frame = SpinFrame{};
    defer frame.deinit(gpa);

    const palette = gpa.create([obj.max_colors][32]u8) catch return false;
    defer gpa.destroy(palette);
    palette.* = std.mem.zeroes([obj.max_colors][32]u8);

    var palette_count: usize = 0;
    var ext_x: f32 = 0;
    var ext_y: f32 = 0;
    var ext_z: f32 = 0;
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
        palette_count = obj.max_colors;
        if (spin.shade == .auto) spin.shade = .braille;
        ext_x = mesh.ext_x;
        ext_y = mesh.ext_y;
        ext_z = mesh.ext_z;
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
        if (spin.shade == .auto) spin.shade = .braille;
        if (!buildModel(gpa, &grid, &spin, &model)) return false;
        ext_x = model.ext_x;
        ext_y = model.ext_y;
        ext_z = model.ext_z;
        radius = model.radius;
    } else {
        if (!logo.loadLogoGridEx(gpa, settings, logo_id, &grid, logo_src)) return false;
        for (0..9) |i| palette[i] = grid.palette[i];
        palette_count = 9;
        if (spin.shade == .auto) spin.shade = detectShade(&grid);
        if (!buildModel(gpa, &grid, &spin, &model)) return false;
        ext_x = model.ext_x;
        ext_y = model.ext_y;
        ext_z = model.ext_z;
        radius = model.radius;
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
    const wide = @sqrt(ext_x * ext_x + ext_z * ext_z);
    const tall = @sqrt(ext_y * ext_y + ext_z * ext_z);

    const want_rows: i32 = if (use_obj)
        (if (spin.height > 0) spin.height else @max(@as(i32, @intCast(side_count)), 16))
    else
        @as(i32, @intFromFloat(tall * spin.size)) + 1;
    const want_cols: i32 = if (use_obj)
        @as(i32, @intFromFloat(2.0 * @as(f32, @floatFromInt(want_rows)) * spin.size)) + 2
    else
        @as(i32, @intFromFloat(2.0 * wide * spin.size)) + 2;

    const target = 1.0 / @as(f64, @floatFromInt(if (spin.fps > 0) spin.fps else 30));
    var last = nowSeconds();
    var tick = last;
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
            k1 = if (use_obj)
                projectionScaleObj(&mesh, frame.cols, frame.rows, cam)
            else
                projectionScaleExtents(ext_x, ext_y, ext_z, radius, frame.cols, frame.rows, cam, spin.axis);
        }

        if (use_obj) {
            renderMeshFrame(&frame, &mesh, &spin, settings.logo_color_spec[0] == 0 and mesh.has_textures, ax, ay, az, cam, k1);
        } else {
            renderFrame(&frame, &model, &spin, ax, ay, az, cam, k1);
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
        const axis_bits = @backingInt(spin.axis);
        if ((axis_bits & @backingInt(types.SpinAxis.x)) != 0) ax = @mod(ax + spin.speed * @as(f32, @floatCast(dt)), 6.283185307);
        if ((axis_bits & @backingInt(types.SpinAxis.y)) != 0) ay = @mod(ay + spin.speed * @as(f32, @floatCast(dt)), 6.283185307);
        if ((axis_bits & @backingInt(types.SpinAxis.z)) != 0) az = @mod(az + spin.speed * @as(f32, @floatCast(dt)), 6.283185307);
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

    var spin = settings.spin;
    if (spin.shade == .auto) spin.shade = .braille;
    buildObjPalette(settings, os_id, &mesh, palette, source);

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
    renderMeshFrame(&frame, &mesh, &spin, settings.logo_color_spec[0] == 0 and mesh.has_textures, ax, ay, az, cam, k1);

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

test "glyphDensity and clampSpin enforce documented bounds" {
    try std.testing.expectEqual(@as(f32, 0.0), glyphDensity(' '));
    try std.testing.expectApproxEqAbs(@as(f32, 0.95), glyphDensity('@'), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), glyphDensity(0x28FF), 1e-4);

    var s = std.mem.zeroes(types.SpinSettings);
    s.speed = 999.0;
    s.fps = 0;
    clampSpin(&s);
    try std.testing.expectEqual(@as(f32, 20.0), s.speed);
    try std.testing.expectEqual(@as(c_int, 1), s.fps);
    try std.testing.expectEqualStrings(types.spin_ramp_default, types.cstrSlice(&s.ramp));
}
