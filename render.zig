const std = @import("std");
const types = @import("types.zig");
const color = @import("color.zig");
const util = @import("util.zig");

fn formatValue(out: []u8, value: []const u8, value_color: []const u8) void {
    if (out.len == 0) return;
    var i: usize = 0;
    var o: usize = 0;
    while (i < value.len and o + 1 < out.len) {
        if (value[i] == '%' and i + 1 < value.len and value[i + 1] == '{') {
            var j = i + 2;
            var pct: i32 = 0;
            var ok = false;
            while (j < value.len and value[j] >= '0' and value[j] <= '9') : (j += 1) {
                ok = true;
                if (pct < 1_000_000) pct = pct * 10 + @as(i32, value[j] - '0');
            }
            if (ok and j < value.len and value[j] == '}') {
                const col: u8 = if (pct >= 80) 31 else if (pct >= 50) 33 else 32;
                var seq: [64]u8 = undefined;
                const s = std.fmt.bufPrint(&seq, "\x1b[{d}m{d}%\x1b[{s}m", .{ col, pct, value_color }) catch "";
                if (s.len > 0 and s.len <= out.len - o - 1) {
                    @memcpy(out[o .. o + s.len], s);
                    o += s.len;
                }
                i = j + 1;
                continue;
            }
        }
        out[o] = value[i];
        o += 1;
        i += 1;
    }
    out[o] = 0;
}

fn applyTemplate(fmt: ?[]const u8, value: []const u8, out: []u8) void {
    if (out.len == 0) return;
    const f = fmt orelse {
        types.copyZ(out, value);
        return;
    };
    if (f.len == 0) {
        types.copyZ(out, value);
        return;
    }
    var i: usize = 0;
    var o: usize = 0;
    while (i < f.len and o + 1 < out.len) {
        if (f[i] == '{' and i + 1 < f.len and f[i + 1] == '}') {
            const n = @min(value.len, out.len - o - 1);
            if (n > 0) @memcpy(out[o .. o + n], value[0..n]);
            o += n;
            i += 2;
            continue;
        }
        out[o] = f[i];
        o += 1;
        i += 1;
    }
    out[o] = 0;
}

fn utf8CharLen(s: []const u8) usize {
    if (s.len == 0) return 0;
    const b = s[0];
    const expected: usize = if ((b & 0xE0) == 0xC0)
        2
    else if ((b & 0xF0) == 0xE0)
        3
    else if ((b & 0xF8) == 0xF0)
        4
    else
        return 1;
    var i: usize = 1;
    while (i < expected) : (i += 1) {
        if (i >= s.len or (s[i] & 0xC0) != 0x80) return i;
    }
    return expected;
}

fn appendSizedText(dst: []u8, o: *usize, src: []const u8, width: i32, lower: bool) void {
    var i: usize = 0;
    var n: i32 = 0;
    while (i < src.len and (width <= 0 or n < width)) {
        const clen = utf8CharLen(src[i..]);
        if (o.* + clen >= dst.len) break;
        if (clen == 1 and lower) {
            var ch = src[i];
            if (ch >= 'A' and ch <= 'Z') ch += 32;
            dst[o.*] = ch;
        } else {
            @memcpy(dst[o.* .. o.* + clen], src[i .. i + clen]);
        }
        o.* += clen;
        i += clen;
        n += 1;
    }
    if (width > 0) {
        while (n < width and o.* + 1 < dst.len) : (n += 1) {
            dst[o.*] = ' ';
            o.* += 1;
        }
    }
}

fn customTokenValue(name: []const u8, data: *const types.Data, user: []const u8, host: []const u8) []const u8 {
    if (std.mem.eql(u8, name, "user")) return user;
    if (std.mem.eql(u8, name, "host")) return host;
    if (std.mem.eql(u8, name, "os")) return types.cstrSlice(&data.os_pretty);
    if (std.mem.eql(u8, name, "osid") or std.mem.eql(u8, name, "os-id")) return types.cstrSlice(&data.os_id);
    if (std.mem.eql(u8, name, "kernel")) return types.cstrSlice(&data.kernel);
    if (std.mem.eql(u8, name, "init") or std.mem.eql(u8, name, "ini")) return types.cstrSlice(&data.init);
    if (std.mem.eql(u8, name, "wm") or std.mem.eql(u8, name, "dewm")) return types.cstrSlice(&data.dewm);
    if (std.mem.eql(u8, name, "term") or std.mem.eql(u8, name, "terminal")) return types.cstrSlice(&data.term);
    if (std.mem.eql(u8, name, "locale") or std.mem.eql(u8, name, "lang")) return types.cstrSlice(&data.locale);
    if (std.mem.eql(u8, name, "ip") or std.mem.eql(u8, name, "local_ip") or std.mem.eql(u8, name, "local-ip"))
        return types.cstrSlice(&data.local_ip);
    return "";
}

fn buildCustomLine(src: []const u8, data: *const types.Data, user: []const u8, host: []const u8, out: []u8) void {
    if (out.len == 0) return;
    var i: usize = 0;
    var o: usize = 0;
    while (i < src.len and o + 1 < out.len) {
        if (src[i] == '{') {
            var j = i + 1;
            while (j < src.len and src[j] != '}' and j - (i + 1) < 127) : (j += 1) {}
            if (j < src.len and src[j] == '}') {
                const expr = src[i + 1 .. j];
                var it = std.mem.tokenizeScalar(u8, expr, ':');
                var name_buf: [64]u8 = undefined;
                var name: []const u8 = "";
                if (it.next()) |first| {
                    const nl = @min(first.len, name_buf.len);
                    @memcpy(name_buf[0..nl], first[0..nl]);
                    util.strlowerInPlace(name_buf[0..nl]);
                    name = name_buf[0..nl];
                }
                var width: i32 = 0;
                var lower = false;
                while (it.next()) |part| {
                    var low_buf: [32]u8 = undefined;
                    const pl = @min(part.len, low_buf.len);
                    @memcpy(low_buf[0..pl], part[0..pl]);
                    util.strlowerInPlace(low_buf[0..pl]);
                    const low = low_buf[0..pl];
                    if (std.mem.eql(u8, low, "lower")) {
                        lower = true;
                    } else if (std.fmt.parseInt(i32, low, 10)) |v| {
                        if (v > 0 and v < 1000) width = v;
                    } else |_| {}
                }
                const val = customTokenValue(name, data, user, host);
                appendSizedText(out, &o, val, width, lower);
                i = j + 1;
                continue;
            }
        }
        out[o] = src[i];
        o += 1;
        i += 1;
    }
    out[o] = 0;
}

fn formatPerfSuffix(ms_in: f64, out: []u8) []const u8 {
    const ms = if (ms_in < 0.0) 0.0 else ms_in;
    const col: []const u8 = if (ms >= 50.0) "31" else if (ms >= 10.0) "33" else "38;5;244";
    return types.bufPrintZ(out, " \x1b[{s}m[{d:.2}ms]\x1b[0m", .{ col, ms });
}

fn addLine(
    lines: []types.InfoLine,
    count: *usize,
    key_color: []const u8,
    separator: []const u8,
    value_color: []const u8,
    key: []const u8,
    value: []const u8,
    fmt: ?[]const u8,
    show_perf: bool,
    perf_ms: f64,
) void {
    if (count.* >= lines.len) return;
    var templ: [types.max_line * 2]u8 = undefined;
    var value_fmt: [types.max_line * 2]u8 = undefined;
    var perf_buf: [64]u8 = undefined;

    applyTemplate(fmt, value, &templ);
    formatValue(&value_fmt, types.cstrSlice(&templ), value_color);
    const perf: []const u8 = if (show_perf) formatPerfSuffix(perf_ms, &perf_buf) else "";

    var dst = &lines[count.*].text;
    var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
    const truncated = blk: {
        w.print("\x1b[1;{s}m{s}\x1b[0m{s}\x1b[{s}m{s}\x1b[0m{s}", .{
            key_color,
            key,
            separator,
            value_color,
            types.cstrSlice(&value_fmt),
            perf,
        }) catch break :blk true;
        break :blk false;
    };
    const written = w.buffered();
    dst[written.len] = 0;

    if (truncated) {
        const reset = "\x1b[0m";
        if (dst.len > reset.len + 1) {
            var pos = dst.len - reset.len - 1;
            while (pos > 0 and (dst[pos] & 0xC0) == 0x80) : (pos -= 1) {}
            var k = pos;
            while (k > 0 and k + 24 > pos and dst[k - 1] != 0x1b) : (k -= 1) {}
            if (k > 0 and dst[k - 1] == 0x1b) pos = k - 1;
            @memcpy(dst[pos .. pos + reset.len], reset);
            dst[pos + reset.len] = 0;
        }
    }
    count.* += 1;
}

fn addPaletteLines(lines: []types.InfoLine, count: *usize) void {
    const bases = [2]u32{ 40, 100 };
    for (bases) |base| {
        if (count.* >= lines.len) return;
        var dst = &lines[count.*].text;
        var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
        for (0..8) |j| {
            w.print("\x1b[{d}m   \x1b[0m", .{base + @as(u32, @intCast(j))}) catch break;
        }
        dst[w.buffered().len] = 0;
        count.* += 1;
    }
}

fn defaultModuleKey(module: types.Module) []const u8 {
    return switch (module) {
        .os => "os",
        .kernel => "kernel",
        .init => "init",
        .uptime => "uptime",
        .host => "host",
        .shell => "shell",
        .dewm => "wm/de",
        .term => "terminal",
        .cpu => "cpu",
        .gpu => "gpu",
        .memory => "memory",
        .swap => "swap",
        .disk => "disk",
        .packages => "pkgs",
        .display => "display",
        .locale => "locale",
        .local_ip => "local ip",
    };
}

fn moduleValue(module: types.Module, data: *const types.Data) []const u8 {
    return switch (module) {
        .os => types.cstrSlice(&data.os_pretty),
        .kernel => types.cstrSlice(&data.kernel),
        .init => types.cstrSlice(&data.init),
        .uptime => types.cstrSlice(&data.uptime),
        .host => types.cstrSlice(&data.host),
        .shell => types.cstrSlice(&data.shell),
        .dewm => types.cstrSlice(&data.dewm),
        .term => types.cstrSlice(&data.term),
        .cpu => types.cstrSlice(&data.cpu),
        .gpu => types.cstrSlice(&data.gpu),
        .memory => types.cstrSlice(&data.memory),
        .swap => types.cstrSlice(&data.swap),
        .packages => types.cstrSlice(&data.packages),
        .display => types.cstrSlice(&data.display),
        .locale => types.cstrSlice(&data.locale),
        .local_ip => types.cstrSlice(&data.local_ip),
        .disk => types.cstrSlice(&data.disk),
    };
}

pub fn buildInfoLines(
    settings: *const types.Settings,
    key_color_in: []const u8,
    data: *const types.Data,
    lines: []types.InfoLine,
) usize {
    var count: usize = 0;
    var fallback_key_color: [16]u8 = undefined;
    var fallback_value_color: [16]u8 = undefined;
    var key_color_resolved: [32]u8 = undefined;
    var value_color_resolved: [32]u8 = undefined;
    var custom_color_resolved: [32]u8 = undefined;

    const base_key_color = if (key_color_in.len == 0)
        types.bufPrintZ(&fallback_key_color, "{d}", .{settings.key_color})
    else
        key_color_in;

    const key_spec = types.cstrSlice(&settings.key_color_spec);
    const effective_key_color = if (key_spec.len > 0 and color.resolve(key_spec, base_key_color, &key_color_resolved))
        types.cstrSlice(&key_color_resolved)
    else
        base_key_color;

    const val_spec = types.cstrSlice(&settings.value_color_spec);
    const effective_value_color = if (val_spec.len > 0 and color.resolve(val_spec, base_key_color, &value_color_resolved))
        types.cstrSlice(&value_color_resolved)
    else
        types.bufPrintZ(&fallback_value_color, "{d}", .{settings.value_color});

    const cust_spec = types.cstrSlice(&settings.custom_color_spec);
    const effective_custom_color: ?[]const u8 = if (cust_spec.len > 0 and color.resolve(cust_spec, base_key_color, &custom_color_resolved))
        types.cstrSlice(&custom_color_resolved)
    else
        null;

    var id_user: [128]u8 = undefined;
    var id_host: [128]u8 = undefined;
    util.identity(&id_user, &id_host);
    const user_s = types.cstrSlice(&id_user);
    const host_s = types.cstrSlice(&id_host);

    const sep_raw = types.cstrSlice(&settings.separator);
    const entry_separator = if (sep_raw.len > 0) sep_raw else ": ";

    for (0..settings.entry_count) |i| {
        const entry = &settings.entries[i];
        if (!entry.enabled) continue;

        switch (entry.kind) {
            .@"break" => {
                if (count < lines.len) {
                    lines[count].text[0] = 0;
                    count += 1;
                }
                continue;
            },
            .separator => {
                if (count < lines.len) {
                    types.copyZ(&lines[count].text, types.cstrSlice(&entry.text));
                    count += 1;
                }
                continue;
            },
            .custom => {
                if (count < lines.len) {
                    buildCustomLine(types.cstrSlice(&entry.text), data, user_s, host_s, &lines[count].text);
                    if (effective_custom_color) |cc| {
                        var temp: [types.max_line]u8 = undefined;
                        types.copyZ(&temp, types.cstrSlice(&lines[count].text));
                        _ = types.bufPrintZ(&lines[count].text, "\x1b[{s}m{s}\x1b[0m", .{ cc, types.cstrSlice(&temp) });
                    }
                    count += 1;
                }
                continue;
            },
            .colors => {
                if (settings.show_ansi) addPaletteLines(lines, &count);
                continue;
            },
            .module => {},
        }

        const mod_idx: usize = @intCast(@backingInt(entry.module));
        if (mod_idx >= types.Module.count) continue;
        if (!settings.module_enabled[mod_idx]) continue;

        if (entry.module == .display and std.mem.eql(u8, types.cstrSlice(&data.display), "unknown"))
            continue;

        var entry_key_color_resolved: [32]u8 = undefined;
        const ekc_spec = types.cstrSlice(&entry.key_color);
        const entry_key_color = if (entry.key_color_set and ekc_spec.len > 0 and color.resolve(ekc_spec, base_key_color, &entry_key_color_resolved))
            types.cstrSlice(&entry_key_color_resolved)
        else
            effective_key_color;

        const fmt: ?[]const u8 = if (entry.format_set) types.cstrSlice(&entry.format) else null;
        const perf_ms = data.module_time_ms[mod_idx];

        if (entry.module == .disk) {
            for (0..data.disk_count) |d| {
                if (count >= lines.len) break;
                var key_buf: [128]u8 = undefined;
                const base_k = if (entry.key_set) types.cstrSlice(&entry.key) else defaultModuleKey(entry.module);
                const key = types.bufPrintZ(&key_buf, "{s} ({s})", .{ base_k, types.cstrSlice(&data.disk_mounts[d]) });
                addLine(lines, &count, entry_key_color, entry_separator, effective_value_color, key, types.cstrSlice(&data.disk_values[d]), fmt, settings.show_perf and d == 0, perf_ms);
            }
            continue;
        }
        if (entry.module == .gpu) {
            const gpu_key = if (entry.key_set) types.cstrSlice(&entry.key) else defaultModuleKey(entry.module);
            if (data.gpu_count == 0) {
                addLine(lines, &count, entry_key_color, entry_separator, effective_value_color, gpu_key, moduleValue(entry.module, data), fmt, settings.show_perf, perf_ms);
                continue;
            }
            for (0..data.gpu_count) |g| {
                if (count >= lines.len) break;
                addLine(lines, &count, entry_key_color, entry_separator, effective_value_color, gpu_key, types.cstrSlice(&data.gpu_values[g]), fmt, settings.show_perf and g == 0, perf_ms);
            }
            continue;
        }
        if (entry.module == .display and !entry.key_set and types.cstrSlice(&data.display_id).len > 0) {
            var key_buf: [96]u8 = undefined;
            const key = types.bufPrintZ(&key_buf, "{s} ({s})", .{ defaultModuleKey(entry.module), types.cstrSlice(&data.display_id) });
            addLine(lines, &count, entry_key_color, entry_separator, effective_value_color, key, moduleValue(entry.module, data), fmt, settings.show_perf, perf_ms);
            continue;
        }

        const key = if (entry.key_set) types.cstrSlice(&entry.key) else defaultModuleKey(entry.module);
        addLine(lines, &count, entry_key_color, entry_separator, effective_value_color, key, moduleValue(entry.module, data), fmt, settings.show_perf, perf_ms);
    }

    return count;
}

const StdoutBuf = struct {
    buf: [16384]u8 = undefined,
    pos: usize = 0,

    fn flush(self: *StdoutBuf) void {
        if (self.pos > 0) {
            util.writeStdout(self.buf[0..self.pos]);
            self.pos = 0;
        }
    }

    fn writeAll(self: *StdoutBuf, bytes: []const u8) void {
        if (bytes.len >= self.buf.len) {
            self.flush();
            util.writeStdout(bytes);
            return;
        }
        if (self.pos + bytes.len > self.buf.len) self.flush();
        @memcpy(self.buf[self.pos .. self.pos + bytes.len], bytes);
        self.pos += bytes.len;
    }

    fn writeByte(self: *StdoutBuf, b: u8) void {
        if (self.pos >= self.buf.len) self.flush();
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    fn writeSpaces(self: *StdoutBuf, n: usize) void {
        var rem = n;
        const spaces = "                                ";
        while (rem > 0) {
            const chunk = @min(rem, spaces.len);
            self.writeAll(spaces[0..chunk]);
            rem -= chunk;
        }
    }

    fn print(self: *StdoutBuf, comptime fmt: []const u8, args: anytype) void {
        var tmp: [1024]u8 = undefined;
        const s = std.fmt.bufPrint(&tmp, fmt, args) catch return;
        self.writeAll(s);
    }
};

pub fn render(
    settings: *const types.Settings,
    logo_lines: []const types.LogoLine,
    info_lines: []const types.InfoLine,
    key_color_in: []const u8,
) void {
    var out = StdoutBuf{};
    defer out.flush();

    var max_logo: usize = 0;
    for (logo_lines) |l| {
        if (l.visible_len > max_logo) max_logo = l.visible_len;
    }

    var has_colors_entry = false;
    for (0..settings.entry_count) |i| {
        if (settings.entries[i].kind == .colors and settings.entries[i].enabled) {
            has_colors_entry = true;
            break;
        }
    }

    const ansi_rows: usize = if (settings.show_ansi and !has_colors_entry) 3 else 0;
    const header_rows: usize = if (settings.show_header)
        (if (settings.template == .mini) 1 else 2)
    else
        0;

    const base_key = if (key_color_in.len == 0) "36" else key_color_in;
    var header_color_buf: [32]u8 = undefined;
    const hdr_spec = types.cstrSlice(&settings.header_color_spec);
    const effective_header_color = if (hdr_spec.len > 0 and color.resolve(hdr_spec, base_key, &header_color_buf))
        types.cstrSlice(&header_color_buf)
    else
        base_key;

    var border_color_buf: [32]u8 = undefined;
    const brd_spec = types.cstrSlice(&settings.border_color_spec);
    const effective_border_color = if (brd_spec.len > 0 and color.resolve(brd_spec, base_key, &border_color_buf))
        types.cstrSlice(&border_color_buf)
    else
        "38;5;244";

    var id_user: [128]u8 = undefined;
    var id_host: [128]u8 = undefined;
    util.identity(&id_user, &id_host);
    const user_s = types.cstrSlice(&id_user);
    const host_s = types.cstrSlice(&id_host);

    const dash_len = @min(user_s.len + 1 + host_s.len, 255);
    var dash: [256]u8 = undefined;
    @memset(dash[0..dash_len], '-');
    const dash_s = dash[0..dash_len];

    const right_rows = header_rows + info_lines.len + ansi_rows;
    const rows = @max(logo_lines.len, right_rows);
    const logo_top: usize = if (logo_lines.len > 0 and rows > logo_lines.len) (rows - logo_lines.len) / 2 else 0;

    for (0..rows) |i| {
        const has_logo = logo_lines.len > 0 and i >= logo_top and (i - logo_top) < logo_lines.len;
        const logo_row = if (has_logo) i - logo_top else 0;
        const has_info = i >= header_rows and (i - header_rows) < info_lines.len;

        if (has_logo) out.writeAll(types.cstrSlice(&logo_lines[logo_row].text));

        if (settings.show_header and has_logo and i < header_rows and (settings.template != .mini or i == 0)) {
            const pad = if (max_logo > logo_lines[logo_row].visible_len) max_logo - logo_lines[logo_row].visible_len else 0;
            out.writeSpaces(pad + 2);
            if (i == 0) {
                out.print("\x1b[1;{s}m{s}\x1b[0m@{s}", .{ effective_header_color, user_s, host_s });
            } else {
                out.print("\x1b[{s}m{s}\x1b[0m", .{ effective_border_color, dash_s });
            }
        } else if (settings.show_header and !has_logo and i < header_rows and (settings.template != .mini or i == 0)) {
            if (logo_lines.len > 0) out.writeSpaces(max_logo + 2);
            if (i == 0) {
                out.print("\x1b[1;{s}m{s}\x1b[0m@{s}", .{ effective_header_color, user_s, host_s });
            } else {
                out.print("\x1b[{s}m{s}\x1b[0m", .{ effective_border_color, dash_s });
            }
        } else if (has_logo and has_info) {
            const pad = if (max_logo > logo_lines[logo_row].visible_len) max_logo - logo_lines[logo_row].visible_len else 0;
            out.writeSpaces(pad + 2);
            out.writeAll(types.cstrSlice(&info_lines[i - header_rows].text));
        } else if (!has_logo and has_info) {
            if (logo_lines.len > 0) out.writeSpaces(max_logo + 2);
            out.writeAll(types.cstrSlice(&info_lines[i - header_rows].text));
        } else if (settings.show_ansi and !has_colors_entry and i >= header_rows + info_lines.len + 1 and i < header_rows + info_lines.len + 3) {
            if (has_logo) {
                const pad = if (max_logo > logo_lines[logo_row].visible_len) max_logo - logo_lines[logo_row].visible_len else 0;
                out.writeSpaces(pad + 2);
            } else if (logo_lines.len > 0) {
                out.writeSpaces(max_logo + 2);
            }
            const base: u32 = if (i == header_rows + info_lines.len + 1) 40 else 100;
            for (0..8) |j| {
                out.print("\x1b[{d}m   \x1b[0m", .{base + @as(u32, @intCast(j))});
            }
        }
        out.writeByte('\n');
    }
}

test "formatValue colors percentage tokens by threshold" {
    var out: [128]u8 = undefined;
    formatValue(&out, "10GB / 16GB (%{62})", "39");
    try std.testing.expectEqualStrings("10GB / 16GB (\x1b[33m62%\x1b[39m)", types.cstrSlice(&out));

    formatValue(&out, "(%{85})", "39");
    try std.testing.expectEqualStrings("(\x1b[31m85%\x1b[39m)", types.cstrSlice(&out));
}
