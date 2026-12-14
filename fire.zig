const std = @import("std");
const types = @import("types.zig");
const logo = @import("logo.zig");
const spin = @import("spin.zig");
const detect = @import("detect.zig");
const detect_git = @import("detect_git.zig");
const qr = @import("qr.zig");

const fire_palette = [37][3]u8{
    .{ 0x07, 0x07, 0x07 }, .{ 0x1F, 0x07, 0x07 }, .{ 0x2F, 0x0F, 0x07 },
    .{ 0x47, 0x0F, 0x07 }, .{ 0x57, 0x17, 0x07 }, .{ 0x67, 0x1F, 0x07 },
    .{ 0x77, 0x1F, 0x07 }, .{ 0x8F, 0x27, 0x07 }, .{ 0x9F, 0x2F, 0x07 },
    .{ 0xAF, 0x3F, 0x07 }, .{ 0xBF, 0x47, 0x07 }, .{ 0xC7, 0x47, 0x07 },
    .{ 0xDF, 0x4F, 0x07 }, .{ 0xDF, 0x57, 0x07 }, .{ 0xDF, 0x57, 0x07 },
    .{ 0xD7, 0x5F, 0x07 }, .{ 0xD7, 0x5F, 0x07 }, .{ 0xD7, 0x67, 0x0F },
    .{ 0xCF, 0x6F, 0x0F }, .{ 0xCF, 0x77, 0x0F }, .{ 0xCF, 0x7F, 0x0F },
    .{ 0xCF, 0x87, 0x17 }, .{ 0xC7, 0x87, 0x17 }, .{ 0xC7, 0x8F, 0x17 },
    .{ 0xC7, 0x97, 0x1F }, .{ 0xBF, 0x9F, 0x1F }, .{ 0xBF, 0x9F, 0x1F },
    .{ 0xBF, 0xA7, 0x27 }, .{ 0xBF, 0xA7, 0x27 }, .{ 0xBF, 0xAF, 0x2F },
    .{ 0xB7, 0xAF, 0x2F }, .{ 0xB7, 0xB7, 0x2F }, .{ 0xB7, 0xB7, 0x37 },
    .{ 0xCF, 0xCF, 0x6F }, .{ 0xDF, 0xDF, 0x9F }, .{ 0xEF, 0xEF, 0xC7 },
    .{ 0xFF, 0xFF, 0xFF },
};

const Rng = struct {
    state: u32,

    fn init(seed: u32) Rng {
        return .{ .state = if (seed == 0) 0x9E3779B9 else seed };
    }

    fn next(self: *Rng) u32 {
        var x = self.state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.state = x;
        return x;
    }
};

const GridBounds = struct {
    min_r: usize,
    min_c: usize,
    w: usize,
    h: usize,
};

fn gridBounds(grid: *const types.LogoGrid) ?GridBounds {
    const cells = grid.cells orelse return null;
    if (grid.rows == 0 or grid.cols == 0) return null;
    var min_r = grid.rows;
    var max_r: usize = 0;
    var min_c = grid.cols;
    var max_c: usize = 0;
    var any = false;
    for (0..grid.rows) |r| {
        for (0..grid.cols) |c| {
            const cp = cells[r * grid.cols + c].cp;
            if (cp != 0 and cp != ' ') {
                any = true;
                if (r < min_r) min_r = r;
                if (r > max_r) max_r = r;
                if (c < min_c) min_c = c;
                if (c > max_c) max_c = c;
            }
        }
    }
    if (!any) return null;
    return .{
        .min_r = min_r,
        .min_c = min_c,
        .w = max_c - min_c + 1,
        .h = max_r - min_r + 1,
    };
}

pub const FireBuf = struct {
    cols: usize = 0,
    rows: usize = 0,
    w: usize = 0,
    h: usize = 0,
    heat: []u8 = &.{},
    edge_mask: []bool = &.{},
    logo_cp: []u32 = &.{},
    logo_ci: []u8 = &.{},
    logo_palette: [9][32]u8 = @splat(@splat(0)),
    hearth_x0: usize = 0,
    hearth_x1: usize = 0,
    has_logo: bool = false,
    rng: Rng = Rng.init(1),

    pub fn deinit(self: *FireBuf, gpa: std.mem.Allocator) void {
        if (self.heat.len > 0) gpa.free(self.heat);
        if (self.edge_mask.len > 0) gpa.free(self.edge_mask);
        if (self.logo_cp.len > 0) gpa.free(self.logo_cp);
        if (self.logo_ci.len > 0) gpa.free(self.logo_ci);
        self.* = .{};
    }

    pub fn init(
        gpa: std.mem.Allocator,
        cols_in: usize,
        rows_in: usize,
        grid_opt: ?*const types.LogoGrid,
        seed: u32,
    ) !FireBuf {
        const cols = @max(cols_in, 4);
        const rows = @max(rows_in, 4);
        const w = cols;
        const h = rows * 2;
        const sub_total = w * h;
        const cell_total = cols * rows;

        const heat = try gpa.alloc(u8, sub_total);
        errdefer gpa.free(heat);
        const edge_mask = try gpa.alloc(bool, sub_total);
        errdefer gpa.free(edge_mask);
        const logo_cp = try gpa.alloc(u32, cell_total);
        errdefer gpa.free(logo_cp);
        const logo_ci = try gpa.alloc(u8, cell_total);
        errdefer gpa.free(logo_ci);

        @memset(heat, 0);
        @memset(edge_mask, false);
        @memset(logo_cp, 0);
        @memset(logo_ci, 0);

        var fb = FireBuf{
            .cols = cols,
            .rows = rows,
            .w = w,
            .h = h,
            .heat = heat,
            .edge_mask = edge_mask,
            .logo_cp = logo_cp,
            .logo_ci = logo_ci,
            .hearth_x0 = 0,
            .hearth_x1 = cols,
            .rng = Rng.init(seed),
        };

        if (grid_opt) |grid| {
            if (gridBounds(grid)) |gb| {
                const cells = grid.cells.?;
                fb.logo_palette = grid.palette;

                var draw_w = gb.w;
                var draw_h = gb.h;
                var off_x: usize = 0;
                var off_y: usize = 0;

                if (gb.w <= cols and gb.h <= rows) {
                    off_x = (cols - gb.w) / 2;
                    off_y = (rows - gb.h) / 2;
                    for (0..gb.h) |dr| {
                        for (0..gb.w) |dc| {
                            const cell = cells[(gb.min_r + dr) * grid.cols + (gb.min_c + dc)];
                            if (cell.cp != 0 and cell.cp != ' ') {
                                const idx = (off_y + dr) * cols + (off_x + dc);
                                fb.logo_cp[idx] = @intCast(cell.cp);
                                fb.logo_ci[idx] = if (cell.color_idx < 9) cell.color_idx else 0;
                                fb.has_logo = true;
                            }
                        }
                    }
                } else {
                    const scale_x = @as(f32, @floatFromInt(cols)) / @as(f32, @floatFromInt(gb.w));
                    const scale_y = @as(f32, @floatFromInt(rows)) / @as(f32, @floatFromInt(gb.h));
                    const scale = @min(scale_x, scale_y);
                    draw_w = @max(@as(usize, 1), @as(usize, @intFromFloat(@as(f32, @floatFromInt(gb.w)) * scale)));
                    draw_h = @max(@as(usize, 1), @as(usize, @intFromFloat(@as(f32, @floatFromInt(gb.h)) * scale)));
                    off_x = (cols - draw_w) / 2;
                    off_y = (rows - draw_h) / 2;
                    for (0..draw_h) |dr| {
                        const sr = gb.min_r + @min(gb.h - 1, (dr * gb.h) / draw_h);
                        for (0..draw_w) |dc| {
                            const sc = gb.min_c + @min(gb.w - 1, (dc * gb.w) / draw_w);
                            const cell = cells[sr * grid.cols + sc];
                            if (cell.cp != 0 and cell.cp != ' ') {
                                const idx = (off_y + dr) * cols + (off_x + dc);
                                fb.logo_cp[idx] = @intCast(cell.cp);
                                fb.logo_ci[idx] = if (cell.color_idx < 9) cell.color_idx else 0;
                                fb.has_logo = true;
                            }
                        }
                    }
                }

                if (fb.has_logo) {
                    fb.hearth_x0 = off_x;
                    fb.hearth_x1 = @min(cols, off_x + draw_w);
                    for (0..rows) |r| {
                        for (0..cols) |c| {
                            if (fb.logo_cp[r * cols + c] == 0) continue;
                            const is_edge = (r == 0 or fb.logo_cp[(r - 1) * cols + c] == 0) or
                                (r + 1 >= rows or fb.logo_cp[(r + 1) * cols + c] == 0) or
                                (c == 0 or fb.logo_cp[r * cols + (c - 1)] == 0) or
                                (c + 1 >= cols or fb.logo_cp[r * cols + (c + 1)] == 0);
                            if (!is_edge) continue;
                            fb.edge_mask[(r * 2) * w + c] = true;
                            fb.edge_mask[(r * 2 + 1) * w + c] = true;
                        }
                    }
                }
            }
        }

        if (!fb.has_logo) {
            @memset(fb.heat[(h - 1) * w .. h * w], 36);
        }
        for (0..32) |_| fb.step();
        return fb;
    }

    pub fn step(self: *FireBuf) void {
        if (self.w == 0 or self.h < 2) return;
        if (self.has_logo) {
            var x = self.hearth_x0;
            while (x < self.hearth_x1) : (x += 1) {
                const r = self.rng.next();
                self.heat[(self.h - 1) * self.w + x] = if ((r % 7) == 0)
                    16 + @as(u8, @truncate((r >> 3) % 9))
                else
                    26 + @as(u8, @truncate((r >> 3) % 11));
            }
            for (0..self.w * self.h) |i| {
                if (!self.edge_mask[i]) continue;
                const r = self.rng.next();
                if ((r & 7) < 3) {
                    const spark = 20 + @as(u8, @truncate((r >> 3) % 13));
                    if (spark > self.heat[i]) self.heat[i] = spark;
                }
            }
            var y: usize = 1;
            while (y < self.h) : (y += 1) {
                for (0..self.w) |col| {
                    const src = self.heat[y * self.w + col];
                    if (src == 0) {
                        self.heat[(y - 1) * self.w + col] = 0;
                        continue;
                    }
                    const r = self.rng.next();
                    const drift: isize = @as(isize, @intCast(r % 3)) - 1;
                    const decay: u8 = @intCast((r >> 2) % 4);
                    const nx_i = @as(isize, @intCast(col)) + drift;
                    const nx: usize = if (nx_i < 0) 0 else if (nx_i >= @as(isize, @intCast(self.w))) self.w - 1 else @intCast(nx_i);
                    self.heat[(y - 1) * self.w + nx] = src -| decay;
                }
            }
        } else {
            @memset(self.heat[(self.h - 1) * self.w .. self.h * self.w], 36);
            var y: usize = 1;
            while (y < self.h) : (y += 1) {
                for (0..self.w) |col| {
                    const src = self.heat[y * self.w + col];
                    if (src == 0) {
                        self.heat[(y - 1) * self.w + col] = 0;
                        continue;
                    }
                    const r = self.rng.next();
                    const drift: isize = @as(isize, @intCast(r % 3)) - 1;
                    const decay: u8 = @intCast((r >> 2) & 1);
                    const nx_i = @as(isize, @intCast(col)) + drift;
                    const nx: usize = if (nx_i < 0) 0 else if (nx_i >= @as(isize, @intCast(self.w))) self.w - 1 else @intCast(nx_i);
                    self.heat[(y - 1) * self.w + nx] = src -| decay;
                }
            }
        }
    }

    pub fn serializeFrame(
        self: *const FireBuf,
        side: []const spin.SpinSide,
        out: []u8,
        rewind_rows: i32,
    ) usize {
        var w: std.Io.Writer = .fixed(out);
        if (rewind_rows > 1) {
            w.print("\r\x1b[{d}A", .{rewind_rows - 1}) catch {};
        } else if (rewind_rows == 1) {
            w.writeAll("\r") catch {};
        }

        for (0..self.rows) |r| {
            self.writeRow(&w, r, false) catch break;
            if (r < side.len) {
                const stxt = types.cstrSlice(&side[r].text);
                if (stxt.len > 0) {
                    w.writeAll("  ") catch break;
                    w.writeAll(stxt) catch break;
                }
            }
            w.writeAll("\x1b[K") catch break;
            if (r + 1 < self.rows) w.writeByte('\n') catch break;
        }
        return w.buffered().len;
    }

    fn writeRow(self: *const FireBuf, w: *std.Io.Writer, row: usize, reserve_reset: bool) !void {
        const y_top = row * 2;
        const y_bot = y_top + 1;
        var bold = false;
        var last_fg_logo: u8 = 0xFF;
        var last_fg_fire: u8 = 0xFF;
        var last_bg_fire: u8 = 0xFF;

        for (0..self.cols) |x| {
            if (reserve_reset and w.buffered().len + 48 >= w.buffer.len) {
                if (bold or last_fg_logo != 0xFF or last_fg_fire != 0xFF or last_bg_fire != 0xFF) {
                    try w.writeAll("\x1b[0m");
                    bold = false;
                    last_fg_logo = 0xFF;
                    last_fg_fire = 0xFF;
                    last_bg_fire = 0xFF;
                }
                try w.writeByte(' ');
                continue;
            }

            const top = @min(self.heat[y_top * self.w + x], 36);
            const bot = @min(self.heat[y_bot * self.w + x], 36);
            const cell_idx = row * self.cols + x;
            const cp = self.logo_cp[cell_idx];

            if (cp != 0) {
                const ci = self.logo_ci[cell_idx];
                const bg_avg: u8 = @intCast((@as(u16, top) + @as(u16, bot)) / 2);
                const bg_h: u8 = if (bg_avg >= 6) bg_avg else 0xFF;

                if (!bold or last_fg_logo != ci or last_bg_fire != bg_h) {
                    const spec = types.cstrSlice(&self.logo_palette[ci]);
                    const fg_s = if (spec.len > 0) spec else "39";
                    if (bg_h != 0xFF) {
                        const cbg = fire_palette[bg_h];
                        try w.print("\x1b[1;{s};48;2;{d};{d};{d}m", .{
                            fg_s,
                            @as(u8, @intCast((@as(u16, cbg[0]) * 35) / 100)),
                            @as(u8, @intCast((@as(u16, cbg[1]) * 35) / 100)),
                            @as(u8, @intCast((@as(u16, cbg[2]) * 35) / 100)),
                        });
                    } else {
                        try w.print("\x1b[0;1;{s}m", .{fg_s});
                    }
                    bold = true;
                    last_fg_logo = ci;
                    last_fg_fire = 0xFF;
                    last_bg_fire = bg_h;
                }

                var utf8: [4]u8 = undefined;
                const ulen = std.unicode.utf8Encode(@intCast(cp), &utf8) catch 0;
                if (ulen > 0) try w.writeAll(utf8[0..ulen]) else try w.writeByte(' ');
                continue;
            }

            if (top == 0 and bot == 0) {
                if (bold or last_fg_logo != 0xFF or last_fg_fire != 0xFF or last_bg_fire != 0xFF) {
                    try w.writeAll("\x1b[0m");
                    bold = false;
                    last_fg_logo = 0xFF;
                    last_fg_fire = 0xFF;
                    last_bg_fire = 0xFF;
                }
                try w.writeByte(' ');
            } else if (top > 0 and bot > 0) {
                if (bold or last_fg_logo != 0xFF or last_fg_fire != top or last_bg_fire != bot) {
                    const c1 = fire_palette[top];
                    const c2 = fire_palette[bot];
                    if (bold or last_fg_logo != 0xFF) {
                        try w.print("\x1b[0;38;2;{d};{d};{d};48;2;{d};{d};{d}m", .{
                            c1[0], c1[1], c1[2], c2[0], c2[1], c2[2],
                        });
                    } else {
                        try w.print("\x1b[38;2;{d};{d};{d};48;2;{d};{d};{d}m", .{
                            c1[0], c1[1], c1[2], c2[0], c2[1], c2[2],
                        });
                    }
                    bold = false;
                    last_fg_logo = 0xFF;
                    last_fg_fire = top;
                    last_bg_fire = bot;
                }
                try w.writeAll("▀");
            } else if (top > 0) {
                if (bold or last_fg_logo != 0xFF or last_fg_fire != top or last_bg_fire != 0xFF) {
                    const c1 = fire_palette[top];
                    if (bold or last_fg_logo != 0xFF or last_bg_fire != 0xFF) {
                        try w.print("\x1b[0;38;2;{d};{d};{d}m", .{ c1[0], c1[1], c1[2] });
                    } else {
                        try w.print("\x1b[38;2;{d};{d};{d}m", .{ c1[0], c1[1], c1[2] });
                    }
                    bold = false;
                    last_fg_logo = 0xFF;
                    last_fg_fire = top;
                    last_bg_fire = 0xFF;
                }
                try w.writeAll("▀");
            } else {
                if (bold or last_fg_logo != 0xFF or last_fg_fire != bot or last_bg_fire != 0xFF) {
                    const c2 = fire_palette[bot];
                    if (bold or last_fg_logo != 0xFF or last_bg_fire != 0xFF) {
                        try w.print("\x1b[0;38;2;{d};{d};{d}m", .{ c2[0], c2[1], c2[2] });
                    } else {
                        try w.print("\x1b[38;2;{d};{d};{d}m", .{ c2[0], c2[1], c2[2] });
                    }
                    bold = false;
                    last_fg_logo = 0xFF;
                    last_fg_fire = bot;
                    last_bg_fire = 0xFF;
                }
                try w.writeAll("▄");
            }
        }

        if (bold or last_fg_logo != 0xFF or last_fg_fire != 0xFF or last_bg_fire != 0xFF) {
            try w.writeAll("\x1b[0m");
        }
    }
};

fn loadActiveGrid(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    logo_id: []const u8,
    logo_src: logo.LogoSource,
    sys_data: ?*const types.Data,
    git_data: ?*const detect_git.GitData,
    grid: *types.LogoGrid,
) bool {
    if (settings.qr_enabled) {
        var qr_buf: [512]u8 = undefined;
        const payload = qr.resolvePayload(settings, sys_data, git_data, &qr_buf);
        var qrm = qr.Matrix{};
        if (!qr.encode(payload, &qrm)) return false;
        var qr_pal: [9][32]u8 = undefined;
        logo.logoPaletteEx(settings, logo_id, &qr_pal, logo_src);
        return qr.fillBrailleLogoGrid(&qrm, &qr_pal, grid);
    }
    return logo.loadLogoGridEx(gpa, settings, logo_id, grid, logo_src);
}

pub fn run(gpa: std.mem.Allocator, settings: *const types.Settings, data: *types.Data, key_color_in: []const u8) bool {
    return runEx(gpa, settings, data, null, key_color_in);
}

pub fn runGit(gpa: std.mem.Allocator, settings: *const types.Settings, git_data: *const detect_git.GitData, key_color_in: []const u8) bool {
    return runEx(gpa, settings, null, git_data, key_color_in);
}

fn runEx(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    sys_data: ?*types.Data,
    git_data: ?*const detect_git.GitData,
    key_color_in: []const u8,
) bool {
    const ts = spin.termSize();
    if (ts.cols < 12 or ts.rows < 6) return false;
    const key_color = if (key_color_in.len == 0) "36" else key_color_in;
    const logo_id = if (git_data) |gd| gd.primaryLangKey() else types.cstrSlice(&sys_data.?.os_id);
    const logo_src: logo.LogoSource = if (git_data != null) .lang else .system;

    var grid = std.mem.zeroes(types.LogoGrid);
    defer logo.freeLogoGrid(&grid);
    const has_grid = loadActiveGrid(gpa, settings, logo_id, logo_src, sys_data, git_data, &grid);
    const gb_opt = if (has_grid) gridBounds(&grid) else null;

    const side_cap = types.max_info_lines + 5;
    const info = gpa.alloc(types.InfoLine, types.max_info_lines) catch return false;
    defer gpa.free(info);
    const side = gpa.alloc(spin.SpinSide, side_cap) catch return false;
    defer gpa.free(side);

    if (!spin.termEnter()) return false;
    defer spin.termLeave();

    var side_count = if (git_data) |gd|
        spin.buildSideGit(settings, gd, key_color, info, side)
    else
        spin.buildSide(settings, sys_data.?, key_color, info, side);

    const want_cols: i32 = if (gb_opt) |gb| @intCast(gb.w) else 36;
    const want_rows: i32 = if (gb_opt) |gb|
        @max(@as(i32, @intCast(gb.h)), @as(i32, @intCast(side_count)))
    else
        @max(@as(i32, @intCast(side_count)), 16);

    var fb = FireBuf{};
    defer fb.deinit(gpa);
    var out: []u8 = &.{};
    defer if (out.len > 0) gpa.free(out);

    var visible_side: usize = 0;
    var panel_w: i32 = 0;
    const fps = std.math.clamp(settings.spin.fps, 1, 120);
    const target = 1.0 / @as(f64, @floatFromInt(fps));
    var last = spin.nowSeconds();
    var tick = last;
    var frame_no: c_long = 0;
    var ok = true;

    spin.resetLoopState();

    while (!spin.shouldStop()) {
        if (spin.takeResized()) {
            spin.blockErase();
            const cur = spin.termSize();
            if (cur.cols < 12 or cur.rows < 6) {
                ok = false;
                break;
            }
            const sw = spin.sideWidth(side[0..side_count]);
            var avail = if (sw > 0) cur.cols - sw - 2 else cur.cols;
            visible_side = side_count;
            if (avail < 12) {
                avail = cur.cols;
                visible_side = 0;
            }
            var cols = @min(want_cols, avail);
            if (cols < 12) cols = @min(avail, 12);
            var rows = @max(@as(i32, @intCast(side_count)), want_rows);
            if (rows > cur.rows - 1) rows = cur.rows - 1;
            if (rows < 6) rows = @min(cur.rows, 6);

            fb.deinit(gpa);
            fb = FireBuf.init(gpa, @intCast(cols), @intCast(rows), if (has_grid) &grid else null, @truncate(@as(u64, @intFromFloat(last * 1000.0)) + 0x517cc1b7)) catch {
                ok = false;
                break;
            };

            const cap: usize = @as(usize, @intCast(rows)) * (@as(usize, @intCast(cols)) * 48 + @sizeOf([types.max_line * 2]u8) + 32) + 64;
            if (out.len < cap) {
                if (out.len > 0) gpa.free(out);
                out = gpa.alloc(u8, cap) catch {
                    out = &.{};
                    ok = false;
                    break;
                };
            }
            panel_w = spin.sideWidth(side[0..visible_side]);
        }

        fb.step();
        const len = fb.serializeFrame(side[0..visible_side], out, spin.getBlockRows());
        spin.emit(out[0..len]);
        spin.setBlockRows(@intCast(fb.rows));

        if (spin.keyPressed()) break;
        if (settings.spin.frames > 0) {
            frame_no += 1;
            if (frame_no >= settings.spin.frames) break;
        }

        const now = spin.nowSeconds();
        last = now;
        if (now - tick >= 1.0) {
            if (sys_data) |data| {
                const prev_side = side_count;
                tick = now;
                detect.refreshLive(settings, data);
                side_count = spin.buildSide(settings, data, key_color, info, side);
                if (side_count != prev_side or spin.sideWidth(side[0..@min(visible_side, side_count)]) != panel_w) {
                    spin.requestResize();
                }
            } else {
                tick = now;
            }
        }
        spin.sleepSeconds(last + target - spin.nowSeconds());
    }

    if (ok and spin.getBlockRows() > 0) spin.setKeepFrame(true);
    return ok;
}

pub fn renderStaticLogoLines(
    gpa: std.mem.Allocator,
    settings: *const types.Settings,
    logo_id: []const u8,
    logo_src: logo.LogoSource,
    sys_data: ?*const types.Data,
    git_data: ?*const detect_git.GitData,
    target_rows: usize,
    lines: []types.LogoLine,
) usize {
    if (lines.len == 0) return 0;
    var grid = std.mem.zeroes(types.LogoGrid);
    defer logo.freeLogoGrid(&grid);
    const has_grid = loadActiveGrid(gpa, settings, logo_id, logo_src, sys_data, git_data, &grid);
    const gb_opt = if (has_grid) gridBounds(&grid) else null;

    const cols = @min(@as(usize, if (gb_opt) |gb| gb.w else 36), 48);
    const rows = @min(lines.len, @max(target_rows, if (gb_opt) |gb| gb.h else 16));

    var fb = FireBuf.init(gpa, cols, rows, if (has_grid) &grid else null, 0x1337BEEF) catch return 0;
    defer fb.deinit(gpa);

    for (0..fb.rows) |r| {
        const dst = &lines[r].text;
        var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
        fb.writeRow(&w, r, true) catch {};
        dst[w.buffered().len] = 0;
        lines[r].visible_len = fb.cols;
    }
    return fb.rows;
}

test "FireBuf keeps trimmed logo glyphs visible with half-block flames" {
    var grid: types.LogoGrid = undefined;
    try std.testing.expect(logo.allocLogoGrid(4, 12, &grid));
    defer logo.freeLogoGrid(&grid);
    types.copyZ(&grid.palette[0], "34");
    for (0..4) |y| {
        for (0..4) |x| {
            grid.cells.?[y * 12 + x] = .{ .cp = '#', .color_idx = 0 };
        }
    }

    var fb = try FireBuf.init(std.testing.allocator, 12, 10, &grid, 42);
    defer fb.deinit(std.testing.allocator);
    fb.step();

    var out: [16384]u8 = undefined;
    const n = fb.serializeFrame(&.{}, &out, 0);
    const s = out[0..n];
    try std.testing.expect(std.mem.indexOfScalar(u8, s, '#') != null);
    try std.testing.expect(std.mem.indexOf(u8, s, "\x1b[38;2;") != null);
    try std.testing.expect(std.mem.indexOf(u8, s, "▀") != null or std.mem.indexOf(u8, s, "▄") != null);

    var fb_plain = try FireBuf.init(std.testing.allocator, 12, 10, null, 7);
    defer fb_plain.deinit(std.testing.allocator);
    fb_plain.step();
    const n2 = fb_plain.serializeFrame(&.{}, &out, 0);
    try std.testing.expect(n2 > 0);
    try std.testing.expect(std.mem.indexOf(u8, out[0..n2], "\x1b[38;2;") != null);
}
