const std = @import("std");
const types = @import("types.zig");
const util = @import("util.zig");
const logo = @import("logo.zig");
const detect_git = @import("detect_git.zig");

pub const max_bytes: usize = 271;
pub const max_size: usize = 57;

pub const Matrix = struct {
    size: usize = 0,
    version: u8 = 0,
    modules: [max_size * max_size]bool = @splat(false),

    pub fn get(self: *const Matrix, x: usize, y: usize) bool {
        if (x >= self.size or y >= self.size) return false;
        return self.modules[y * self.size + x];
    }

    pub fn set(self: *Matrix, x: usize, y: usize, v: bool) void {
        if (x >= self.size or y >= self.size) return;
        self.modules[y * self.size + x] = v;
    }
};

const VersionSpec = struct {
    version: u8,
    size: usize,
    data_cw: usize,
    ec_per_blk: usize,
    g1_blks: usize,
    g1_cw: usize,
    g2_blks: usize,
    g2_cw: usize,
    max_payload: usize,
    align_centers: []const usize,
};

const ac_v1 = [_]usize{};
const ac_v2 = [_]usize{ 6, 18 };
const ac_v3 = [_]usize{ 6, 22 };
const ac_v4 = [_]usize{ 6, 26 };
const ac_v5 = [_]usize{ 6, 30 };
const ac_v6 = [_]usize{ 6, 34 };
const ac_v7 = [_]usize{ 6, 22, 38 };
const ac_v8 = [_]usize{ 6, 24, 42 };
const ac_v9 = [_]usize{ 6, 26, 46 };
const ac_v10 = [_]usize{ 6, 28, 50 };

const specs = [_]VersionSpec{
    .{ .version = 1, .size = 21, .data_cw = 19, .ec_per_blk = 7, .g1_blks = 1, .g1_cw = 19, .g2_blks = 0, .g2_cw = 0, .max_payload = 17, .align_centers = &ac_v1 },
    .{ .version = 2, .size = 25, .data_cw = 34, .ec_per_blk = 10, .g1_blks = 1, .g1_cw = 34, .g2_blks = 0, .g2_cw = 0, .max_payload = 32, .align_centers = &ac_v2 },
    .{ .version = 3, .size = 29, .data_cw = 55, .ec_per_blk = 15, .g1_blks = 1, .g1_cw = 55, .g2_blks = 0, .g2_cw = 0, .max_payload = 53, .align_centers = &ac_v3 },
    .{ .version = 4, .size = 33, .data_cw = 80, .ec_per_blk = 20, .g1_blks = 1, .g1_cw = 80, .g2_blks = 0, .g2_cw = 0, .max_payload = 78, .align_centers = &ac_v4 },
    .{ .version = 5, .size = 37, .data_cw = 108, .ec_per_blk = 26, .g1_blks = 1, .g1_cw = 108, .g2_blks = 0, .g2_cw = 0, .max_payload = 106, .align_centers = &ac_v5 },
    .{ .version = 6, .size = 41, .data_cw = 136, .ec_per_blk = 18, .g1_blks = 2, .g1_cw = 68, .g2_blks = 0, .g2_cw = 0, .max_payload = 134, .align_centers = &ac_v6 },
    .{ .version = 7, .size = 45, .data_cw = 156, .ec_per_blk = 20, .g1_blks = 2, .g1_cw = 78, .g2_blks = 0, .g2_cw = 0, .max_payload = 154, .align_centers = &ac_v7 },
    .{ .version = 8, .size = 49, .data_cw = 194, .ec_per_blk = 24, .g1_blks = 2, .g1_cw = 97, .g2_blks = 0, .g2_cw = 0, .max_payload = 192, .align_centers = &ac_v8 },
    .{ .version = 9, .size = 53, .data_cw = 232, .ec_per_blk = 30, .g1_blks = 2, .g1_cw = 116, .g2_blks = 0, .g2_cw = 0, .max_payload = 230, .align_centers = &ac_v9 },
    .{ .version = 10, .size = 57, .data_cw = 274, .ec_per_blk = 18, .g1_blks = 2, .g1_cw = 68, .g2_blks = 2, .g2_cw = 69, .max_payload = 271, .align_centers = &ac_v10 },
};

fn gfMul(a_in: u8, b_in: u8) u8 {
    var a: u16 = a_in;
    var b: u8 = b_in;
    var res: u8 = 0;
    for (0..8) |_| {
        if ((b & 1) != 0) res ^= @truncate(a);
        const hi = (a & 0x80) != 0;
        a <<= 1;
        if (hi) a ^= 0x11D;
        b >>= 1;
    }
    return res;
}

fn rsGenerator(ec_len: usize, out: *[32]u8) void {
    @memset(out, 0);
    out[ec_len - 1] = 1;
    var root: u8 = 1;
    for (0..ec_len) |_| {
        var j: usize = 0;
        while (j < ec_len) : (j += 1) {
            out[j] = gfMul(out[j], root);
            if (j + 1 < ec_len) out[j] ^= out[j + 1];
        }
        root = gfMul(root, 0x02);
    }
}

fn rsRemainder(data: []const u8, gen: []const u8, out: []u8) void {
    @memset(out, 0);
    for (data) |b| {
        const factor = b ^ out[0];
        var j: usize = 0;
        while (j + 1 < out.len) : (j += 1) {
            out[j] = out[j + 1] ^ gfMul(gen[j], factor);
        }
        out[out.len - 1] = gfMul(gen[out.len - 1], factor);
    }
}

fn formatBits(mask: u3) u15 {
    const data: u32 = (@as(u32, 0b01) << 3) | @as(u32, mask);
    var rem: u32 = data << 10;
    var i: i32 = 4;
    while (i >= 0) : (i -= 1) {
        const shift: u5 = @intCast(i);
        if ((rem & (@as(u32, 1) << (shift + 10))) != 0) {
            rem ^= (@as(u32, 0x537) << shift);
        }
    }
    return @intCast(((data << 10) | rem) ^ 0x5412);
}

fn versionBits(version: u8) u18 {
    var rem: u32 = @as(u32, version) << 12;
    var i: i32 = 5;
    while (i >= 0) : (i -= 1) {
        const shift: u5 = @intCast(i);
        if ((rem & (@as(u32, 1) << (shift + 12))) != 0) {
            rem ^= (@as(u32, 0x1F25) << shift);
        }
    }
    return @intCast((@as(u32, version) << 12) | rem);
}

fn drawFinder(mods: *[max_size * max_size]bool, is_func: *[max_size * max_size]bool, size: usize, fx: usize, fy: usize) void {
    var dy: isize = -1;
    while (dy <= 7) : (dy += 1) {
        const yy = @as(isize, @intCast(fy)) + dy;
        if (yy < 0 or yy >= @as(isize, @intCast(size))) continue;
        var dx: isize = -1;
        while (dx <= 7) : (dx += 1) {
            const xx = @as(isize, @intCast(fx)) + dx;
            if (xx < 0 or xx >= @as(isize, @intCast(size))) continue;
            const adx = @abs(dx - 3);
            const ady = @abs(dy - 3);
            const dist = @max(adx, ady);
            const dark = (dist == 0 or dist == 1 or dist == 3) and dx >= 0 and dx <= 6 and dy >= 0 and dy <= 6;
            const idx = @as(usize, @intCast(yy)) * size + @as(usize, @intCast(xx));
            mods[idx] = dark;
            is_func[idx] = true;
        }
    }
}

fn drawAlignment(mods: *[max_size * max_size]bool, is_func: *[max_size * max_size]bool, size: usize, cx: usize, cy: usize) void {
    var dy: isize = -2;
    while (dy <= 2) : (dy += 1) {
        var dx: isize = -2;
        while (dx <= 2) : (dx += 1) {
            const xx: usize = @intCast(@as(isize, @intCast(cx)) + dx);
            const yy: usize = @intCast(@as(isize, @intCast(cy)) + dy);
            const dist = @max(@abs(dx), @abs(dy));
            const idx = yy * size + xx;
            mods[idx] = (dist == 0 or dist == 2);
            is_func[idx] = true;
        }
    }
}

fn placeFormat(mods: *[max_size * max_size]bool, size: usize, mask: u3) void {
    const bits = formatBits(mask);
    for (0..15) |i| {
        const bit = ((bits >> @intCast(14 - i)) & 1) != 0;
        if (i < 6) {
            mods[8 * size + i] = bit;
        } else if (i == 6) {
            mods[8 * size + 7] = bit;
        } else if (i == 7) {
            mods[8 * size + 8] = bit;
        } else if (i == 8) {
            mods[7 * size + 8] = bit;
        } else {
            mods[(14 - i) * size + 8] = bit;
        }

        if (i < 7) {
            mods[(size - 1 - i) * size + 8] = bit;
        } else {
            mods[8 * size + (size - 15 + i)] = bit;
        }
    }
}

fn maskCond(mask: u3, x: usize, y: usize) bool {
    return switch (mask) {
        0 => (x + y) % 2 == 0,
        1 => y % 2 == 0,
        2 => x % 3 == 0,
        3 => (x + y) % 3 == 0,
        4 => ((y / 2) + (x / 3)) % 2 == 0,
        5 => ((x * y) % 2) + ((x * y) % 3) == 0,
        6 => (((x * y) % 2) + ((x * y) % 3)) % 2 == 0,
        7 => (((x + y) % 2) + ((x * y) % 3)) % 2 == 0,
    };
}

fn finderRunPenalty(mods: []const bool, size: usize, idx_row: usize, horiz: bool) u32 {
    var pen: u32 = 0;
    var run_history: [7]usize = @splat(0);
    var color_cur = false;
    var run_len: usize = 0;

    for (0..size) |i| {
        const v = if (horiz) mods[idx_row * size + i] else mods[i * size + idx_row];
        if (v == color_cur) {
            run_len += 1;
        } else {
            if (!color_cur and run_len >= 1) {
                // Previous was dark run? No: v != color_cur, so if color_cur was false (light),
                // we just ended a light run and are starting dark.
            }
            // Shift history: [0]=oldest .. [6]=newest
            for (0..6) |k| run_history[k] = run_history[k + 1];
            run_history[6] = run_len;
            if (!color_cur) {
                // Ended a light run -> check pattern [light>=4, 1, 1, 3, 1, 1, light>=4]
                // Wait: pattern is 1D 1L 3D 1L 1D surrounded by >=4L on either side.
                if (run_history[1] > 0 and
                    run_history[2] == run_history[1] and
                    run_history[3] == 3 * run_history[1] and
                    run_history[4] == run_history[1] and
                    run_history[5] == run_history[1] and
                    (run_history[0] >= 4 * run_history[1] or run_history[6] >= 4 * run_history[1]))
                {
                    pen += 40;
                }
            }
            color_cur = v;
            run_len = 1;
        }
    }
    if (!color_cur) {
        for (0..6) |k| run_history[k] = run_history[k + 1];
        run_history[6] = run_len;
        if (run_history[1] > 0 and
            run_history[2] == run_history[1] and
            run_history[3] == 3 * run_history[1] and
            run_history[4] == run_history[1] and
            run_history[5] == run_history[1] and
            (run_history[0] >= 4 * run_history[1] or run_history[6] >= 4 * run_history[1]))
        {
            pen += 40;
        }
    }
    return pen;
}

fn penaltyScore(mods: []const bool, size: usize) u32 {
    var pen: u32 = 0;

    // Rule 1: runs of 5+ same-colored modules in rows and columns
    for (0..size) |y| {
        var run: u32 = 1;
        var prev = mods[y * size];
        for (1..size) |x| {
            const cur = mods[y * size + x];
            if (cur == prev) {
                run += 1;
            } else {
                if (run >= 5) pen += 3 + (run - 5);
                prev = cur;
                run = 1;
            }
        }
        if (run >= 5) pen += 3 + (run - 5);
    }
    for (0..size) |x| {
        var run: u32 = 1;
        var prev = mods[x];
        for (1..size) |y| {
            const cur = mods[y * size + x];
            if (cur == prev) {
                run += 1;
            } else {
                if (run >= 5) pen += 3 + (run - 5);
                prev = cur;
                run = 1;
            }
        }
        if (run >= 5) pen += 3 + (run - 5);
    }

    // Rule 2: 2x2 blocks of same color
    for (0..size - 1) |y| {
        for (0..size - 1) |x| {
            const c0 = mods[y * size + x];
            if (c0 == mods[y * size + x + 1] and
                c0 == mods[(y + 1) * size + x] and
                c0 == mods[(y + 1) * size + x + 1])
            {
                pen += 3;
            }
        }
    }

    // Rule 3: finder-like 1:1:3:1:1 patterns
    for (0..size) |i| {
        pen += finderRunPenalty(mods, size, i, true);
        pen += finderRunPenalty(mods, size, i, false);
    }

    // Rule 4: dark module balance
    var dark: usize = 0;
    const total = size * size;
    for (mods[0..total]) |m| {
        if (m) dark += 1;
    }
    const pct = (dark * 100) / total;
    const prev5 = (pct / 5) * 5;
    const next5 = prev5 + 5;
    const d1 = if (prev5 >= 50) prev5 - 50 else 50 - prev5;
    const d2 = if (next5 >= 50) next5 - 50 else 50 - next5;
    pen += @intCast(@min(d1 / 5, d2 / 5) * 10);

    return pen;
}

const BitWriter = struct {
    buf: [300]u8 = @splat(0),
    bit_len: usize = 0,

    fn pushBits(self: *BitWriter, val: usize, count: usize) void {
        var i: usize = count;
        while (i > 0) {
            i -= 1;
            const bit = (val >> @intCast(i)) & 1;
            if (bit != 0) {
                self.buf[self.bit_len >> 3] |= @as(u8, 1) << @intCast(7 - (self.bit_len & 7));
            }
            self.bit_len += 1;
        }
    }
};

pub fn encode(text: []const u8, out: *Matrix) bool {
    if (text.len > max_bytes) return false;
    var spec_opt: ?VersionSpec = null;
    for (specs) |s| {
        if (text.len <= s.max_payload) {
            spec_opt = s;
            break;
        }
    }
    const spec = spec_opt orelse return false;

    var bw = BitWriter{};
    bw.pushBits(0b0100, 4);
    bw.pushBits(text.len, if (spec.version >= 10) 16 else 8);
    for (text) |ch| bw.pushBits(ch, 8);

    const data_bits = spec.data_cw * 8;
    const term_len = @min(@as(usize, 4), data_bits - bw.bit_len);
    bw.pushBits(0, term_len);
    if ((bw.bit_len & 7) != 0) {
        bw.pushBits(0, 8 - (bw.bit_len & 7));
    }
    var pad_idx: usize = 0;
    while (bw.bit_len < data_bits) : (pad_idx += 1) {
        bw.pushBits(if ((pad_idx & 1) == 0) 0xEC else 0x11, 8);
    }

    var gen: [32]u8 = undefined;
    rsGenerator(spec.ec_per_blk, &gen);

    const total_blks = spec.g1_blks + spec.g2_blks;
    var blk_ec: [4][32]u8 = undefined;
    var blk_off: [4]usize = undefined;
    var blk_len: [4]usize = undefined;
    var off: usize = 0;
    for (0..total_blks) |b| {
        const clen = if (b < spec.g1_blks) spec.g1_cw else spec.g2_cw;
        blk_off[b] = off;
        blk_len[b] = clen;
        rsRemainder(bw.buf[off .. off + clen], gen[0..spec.ec_per_blk], blk_ec[b][0..spec.ec_per_blk]);
        off += clen;
    }

    var codewords: [360]u8 = undefined;
    var cw_len: usize = 0;
    const max_cw = @max(spec.g1_cw, spec.g2_cw);
    for (0..max_cw) |j| {
        for (0..total_blks) |b| {
            if (j < blk_len[b]) {
                codewords[cw_len] = bw.buf[blk_off[b] + j];
                cw_len += 1;
            }
        }
    }
    for (0..spec.ec_per_blk) |j| {
        for (0..total_blks) |b| {
            codewords[cw_len] = blk_ec[b][j];
            cw_len += 1;
        }
    }

    const size = spec.size;
    var base: [max_size * max_size]bool = @splat(false);
    var is_func: [max_size * max_size]bool = @splat(false);

    drawFinder(&base, &is_func, size, 0, 0);
    drawFinder(&base, &is_func, size, size - 7, 0);
    drawFinder(&base, &is_func, size, 0, size - 7);

    for (8..size - 8) |i| {
        const dark = (i & 1) == 0;
        base[6 * size + i] = dark;
        is_func[6 * size + i] = true;
        base[i * size + 6] = dark;
        is_func[i * size + 6] = true;
    }

    const ac = spec.align_centers;
    for (ac, 0..) |cy, iy| {
        for (ac, 0..) |cx, ix| {
            if ((ix == 0 and iy == 0) or
                (ix == 0 and iy == ac.len - 1) or
                (ix == ac.len - 1 and iy == 0)) continue;
            drawAlignment(&base, &is_func, size, cx, cy);
        }
    }

    // Dark module
    base[(size - 8) * size + 8] = true;
    is_func[(size - 8) * size + 8] = true;

    // Reserve format areas
    for (0..9) |i| {
        is_func[8 * size + i] = true;
        is_func[i * size + 8] = true;
    }
    for (0..8) |i| {
        is_func[8 * size + (size - 8 + i)] = true;
        is_func[(size - 1 - i) * size + 8] = true;
    }

    // Version info for v7..10
    if (spec.version >= 7) {
        const vbits = versionBits(spec.version);
        for (0..18) |i| {
            const bit = ((vbits >> @intCast(i)) & 1) != 0;
            const a = size - 11 + (i % 3);
            const b = i / 3;
            base[a * size + b] = bit;
            is_func[a * size + b] = true;
            base[b * size + a] = bit;
            is_func[b * size + a] = true;
        }
    }

    // Place data + EC bits in 2-column zig-zag
    var bit_idx: usize = 0;
    const total_bits = cw_len * 8;
    var col: isize = @intCast(size - 1);
    var upward = true;
    while (col > 0) {
        if (col == 6) col -= 1;
        for (0..size) |step| {
            const y = if (upward) size - 1 - step else step;
            for (0..2) |dx| {
                const x: usize = @intCast(col - @as(isize, @intCast(dx)));
                const idx = y * size + x;
                if (is_func[idx]) continue;
                if (bit_idx < total_bits) {
                    const byte = codewords[bit_idx >> 3];
                    const bit = ((byte >> @intCast(7 - (bit_idx & 7))) & 1) != 0;
                    base[idx] = bit;
                    bit_idx += 1;
                }
            }
        }
        col -= 2;
        upward = !upward;
    }

    var best_pen: u32 = std.math.maxInt(u32);
    var cand: [max_size * max_size]bool = undefined;
    out.size = size;
    out.version = spec.version;

    for (0..8) |m_idx| {
        const mask: u3 = @intCast(m_idx);
        @memcpy(cand[0 .. size * size], base[0 .. size * size]);
        for (0..size) |y| {
            for (0..size) |x| {
                const idx = y * size + x;
                if (!is_func[idx] and maskCond(mask, x, y)) {
                    cand[idx] = !cand[idx];
                }
            }
        }
        placeFormat(&cand, size, mask);
        const pen = penaltyScore(cand[0 .. size * size], size);
        if (pen < best_pen) {
            best_pen = pen;
            @memcpy(out.modules[0 .. size * size], cand[0 .. size * size]);
        }
    }

    return true;
}

pub fn resolvePayload(
    settings: *const types.Settings,
    sys_data: ?*const types.Data,
    git_data: ?*const detect_git.GitData,
    out: []u8,
) []const u8 {
    const explicit = types.cstrSlice(&settings.qr_text);
    if (explicit.len > 0) {
        types.copyZ(out, explicit);
        return types.cstrSlice(out);
    }
    if (git_data) |gd| {
        if (gd.repo) |*r| {
            if (r.repo_url) |url| {
                types.copyZ(out, url);
                return types.cstrSlice(out);
            }
        }
        types.copyZ(out, gd.repoName());
        return types.cstrSlice(out);
    }
    if (sys_data) |sd| {
        var user_buf: [128]u8 = undefined;
        var host_buf: [128]u8 = undefined;
        util.identity(&user_buf, &host_buf);
        const user_s = types.cstrSlice(&user_buf);
        const host_s = types.cstrSlice(&host_buf);
        const os_s = types.cstrSlice(&sd.os_pretty);
        if (os_s.len > 0) {
            return types.bufPrintZ(out, "{s}@{s} ({s})", .{ user_s, host_s, os_s });
        }
        return types.bufPrintZ(out, "{s}@{s}", .{ user_s, host_s });
    }
    types.copyZ(out, "shitfetch");
    return types.cstrSlice(out);
}

const braille_bit = [8]u3{ 0, 3, 1, 4, 2, 5, 6, 7 };

pub fn renderLogoLines(m: *const Matrix, color_spec: []const u8, lines: []types.LogoLine) usize {
    if (m.size == 0 or lines.len == 0) return 0;
    const fg = if (color_spec.len > 0) color_spec else "39";

    if (m.size <= 41) {
        const cols = m.size;
        const rows = (m.size + 1) / 2;
        const out_rows = @min(rows, lines.len);
        for (0..out_rows) |r| {
            const dst = &lines[r].text;
            var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
            w.print("\x1b[{s}m", .{fg}) catch break;
            for (0..cols) |x| {
                const top = m.get(x, r * 2);
                const bot = (r * 2 + 1 < m.size) and m.get(x, r * 2 + 1);
                const cp: u21 = if (top and bot)
                    0x28FF
                else if (top)
                    0x281B
                else if (bot)
                    0x28E4
                else
                    ' ';
                if (cp == ' ') {
                    w.writeByte(' ') catch break;
                } else {
                    var utf8: [4]u8 = undefined;
                    const ulen = std.unicode.utf8Encode(cp, &utf8) catch 0;
                    if (ulen > 0) w.writeAll(utf8[0..ulen]) catch break else w.writeByte(' ') catch break;
                }
            }
            w.writeAll("\x1b[0m") catch {};
            dst[w.buffered().len] = 0;
            lines[r].visible_len = cols;
        }
        return out_rows;
    }

    const cols = (m.size + 1) / 2;
    const rows = (m.size + 3) / 4;
    const out_rows = @min(rows, lines.len);
    for (0..out_rows) |r| {
        const dst = &lines[r].text;
        var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
        w.print("\x1b[{s}m", .{fg}) catch break;
        for (0..cols) |cx| {
            var mask: u8 = 0;
            for (0..4) |sy| {
                const qy = r * 4 + sy;
                if (qy >= m.size) continue;
                for (0..2) |sx| {
                    const qx = cx * 2 + sx;
                    if (qx >= m.size) continue;
                    if (m.get(qx, qy)) {
                        mask |= @as(u8, 1) << braille_bit[sy * 2 + sx];
                    }
                }
            }
            if (mask == 0) {
                w.writeByte(' ') catch break;
            } else {
                var utf8: [4]u8 = undefined;
                const ulen = std.unicode.utf8Encode(0x2800 + @as(u21, mask), &utf8) catch 0;
                if (ulen > 0) w.writeAll(utf8[0..ulen]) catch break else w.writeByte(' ') catch break;
            }
        }
        w.writeAll("\x1b[0m") catch {};
        dst[w.buffered().len] = 0;
        lines[r].visible_len = cols;
    }
    return out_rows;
}

pub fn fillBrailleLogoGrid(m: *const Matrix, palette: *const [9][32]u8, out: *types.LogoGrid) bool {
    if (m.size == 0) return false;
    if (m.size <= 41) {
        const rows = (m.size + 1) / 2;
        const cols = m.size;
        if (!logo.allocLogoGrid(rows, cols, out)) return false;
        out.palette = palette.*;
        const cells = out.cells orelse return false;
        for (0..rows) |r| {
            for (0..cols) |x| {
                const top = m.get(x, r * 2);
                const bot = (r * 2 + 1 < m.size) and m.get(x, r * 2 + 1);
                if (top and bot) {
                    cells[r * cols + x] = .{ .cp = 0x28FF, .color_idx = 0 };
                } else if (top) {
                    cells[r * cols + x] = .{ .cp = 0x281B, .color_idx = 0 };
                } else if (bot) {
                    cells[r * cols + x] = .{ .cp = 0x28E4, .color_idx = 0 };
                }
            }
        }
        return true;
    }

    const rows = (m.size + 3) / 4;
    const cols = (m.size + 1) / 2;
    if (!logo.allocLogoGrid(rows, cols, out)) return false;
    out.palette = palette.*;
    const cells = out.cells orelse return false;
    for (0..rows) |r| {
        for (0..cols) |c| {
            var mask: u8 = 0;
            for (0..4) |sy| {
                const qy = r * 4 + sy;
                if (qy >= m.size) continue;
                for (0..2) |sx| {
                    const qx = c * 2 + sx;
                    if (qx >= m.size) continue;
                    if (m.get(qx, qy)) {
                        mask |= @as(u8, 1) << braille_bit[sy * 2 + sx];
                    }
                }
            }
            if (mask != 0) {
                cells[r * cols + c] = .{ .cp = 0x2800 + @as(c_uint, mask), .color_idx = 0 };
            }
        }
    }
    return true;
}

pub fn fillLogoGrid(m: *const Matrix, palette: *const [9][32]u8, out: *types.LogoGrid) bool {
    if (m.size == 0) return false;
    if (!logo.allocLogoGrid(m.size, m.size * 2, out)) return false;
    out.palette = palette.*;
    const cells = out.cells orelse return false;
    for (0..m.size) |y| {
        for (0..m.size) |x| {
            if (!m.get(x, y)) continue;
            cells[y * out.cols + x * 2] = .{ .cp = 0x2588, .color_idx = 0 };
            cells[y * out.cols + x * 2 + 1] = .{ .cp = 0x2588, .color_idx = 0 };
        }
    }
    return true;
}

test "BCH format and version bits match ISO 18004 test vectors" {
    try std.testing.expectEqual(@as(u15, 0x77C4), formatBits(0));
    try std.testing.expectEqual(@as(u18, 0x07C94), versionBits(7));
    try std.testing.expectEqual(@as(u18, 0x0A4D3), versionBits(10));
}

test "Reed-Solomon remainder vanishes at all generator roots" {
    const cases = [_]struct { ec_len: usize, data: []const u8 }{
        .{ .ec_len = 7, .data = "hello world 1234567" },
        .{ .ec_len = 18, .data = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123" },
        .{ .ec_len = 18, .data = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef01234" },
    };
    for (cases) |tc| {
        var gen: [32]u8 = undefined;
        var ec: [32]u8 = undefined;
        rsGenerator(tc.ec_len, &gen);
        rsRemainder(tc.data, gen[0..tc.ec_len], ec[0..tc.ec_len]);

        var root: u8 = 1;
        for (0..tc.ec_len) |_| {
            var acc: u8 = 0;
            for (tc.data) |b| acc = gfMul(acc, root) ^ b;
            for (ec[0..tc.ec_len]) |b| acc = gfMul(acc, root) ^ b;
            try std.testing.expectEqual(@as(u8, 0), acc);
            root = gfMul(root, 0x02);
        }
    }
}

test "encode produces valid QR matrix, half-block lines, and 3D grid without leaks" {
    var m = Matrix{};
    try std.testing.expect(encode("https://github.com/pdlayer/shitfetch", &m));
    try std.testing.expectEqual(@as(u8, 3), m.version);
    try std.testing.expectEqual(@as(usize, 29), m.size);
    try std.testing.expect(m.get(0, 0));
    try std.testing.expect(!m.get(1, 1));
    try std.testing.expect(m.get(3, 3));
    try std.testing.expect(m.get(8, m.size - 8));
    try std.testing.expect(m.get(8, 6));
    try std.testing.expect(!m.get(9, 6));

    var lines: [64]types.LogoLine = undefined;
    const n = renderLogoLines(&m, "36", &lines);
    try std.testing.expectEqual(@as(usize, 15), n);
    try std.testing.expectEqual(@as(usize, 29), lines[0].visible_len);
    const line0 = types.cstrSlice(&lines[0].text);
    try std.testing.expect(std.mem.indexOf(u8, line0, "⣿") != null or std.mem.indexOf(u8, line0, "⠛") != null);
    try std.testing.expect(std.mem.indexOf(u8, line0, "█") == null);
    try std.testing.expect(std.mem.indexOf(u8, line0, "▀") == null);
    try std.testing.expect(std.mem.indexOf(u8, line0, "▄") == null);

    var pal: [9][32]u8 = @splat(@splat(0));
    types.copyZ(&pal[0], "36");
    var grid = std.mem.zeroes(types.LogoGrid);
    defer logo.freeLogoGrid(&grid);
    try std.testing.expect(fillLogoGrid(&m, &pal, &grid));
    try std.testing.expectEqual(@as(usize, 29), grid.rows);
    try std.testing.expectEqual(@as(usize, 58), grid.cols);

    var bgrid = std.mem.zeroes(types.LogoGrid);
    defer logo.freeLogoGrid(&bgrid);
    try std.testing.expect(fillBrailleLogoGrid(&m, &pal, &bgrid));
    try std.testing.expectEqual(@as(usize, 15), bgrid.rows);
    try std.testing.expectEqual(@as(usize, 29), bgrid.cols);

    var too_long: [max_bytes + 1]u8 = @splat('a');
    try std.testing.expect(!encode(&too_long, &m));
}
