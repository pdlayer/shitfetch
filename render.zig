const std = @import("std");
const types = @import("types.zig");
const color = @import("color.zig");
const util = @import("util.zig");
const detect_git = @import("detect_git.zig");
const git_scan = @import("git_scan.zig");
const git_store = @import("git_store.zig");
const uwu = @import("uwu.zig");
const image = @import("image.zig");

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
    if (std.mem.eql(u8, name, "battery") or std.mem.eql(u8, name, "bat"))
        return types.cstrSlice(&data.battery);
    if (std.mem.eql(u8, name, "media") or std.mem.eql(u8, name, "player") or std.mem.eql(u8, name, "song") or std.mem.eql(u8, name, "music"))
        return types.cstrSlice(&data.media);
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
        .battery => "battery",
        .media => "media",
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
        .battery => types.cstrSlice(&data.battery),
        .media => types.cstrSlice(&data.media),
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
        if ((entry.module == .battery and data.battery[0] == 0) or
            (entry.module == .media and data.media[0] == 0))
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

    if (settings.uwu) uwu.applyToInfoLines(lines[0..count]);
    return count;
}

fn gitModuleKey(m: types.GitModule) []const u8 {
    return switch (m) {
        .project => "project",
        .version => "version",
        .created => "created",
        .updated => "updated",
        .languages => "languages",
        .deps => "deps",
        .build => "build",
        .ci => "ci",
        .docker => "docker",
        .python => "python",
        .authors => "authors",
        .pending => "pending",
        .contributors => "contributors",
        .repo => "repo",
        .commits => "commits",
        .loc => "loc",
        .size => "size",
        .license => "license",
        .activity => "activity",
    };
}

fn plural(n: anytype, singular: []const u8, plur: []const u8) []const u8 {
    return if (n == 1) singular else plur;
}

fn formatRelativeAge(ts: i64, now_ts: i64, capped: bool, out: []u8) []const u8 {
    const diff = if (now_ts > ts) now_ts - ts else 0;
    const mins = @divFloor(diff, 60);
    const hours = @divFloor(diff, 3600);
    const days = @divFloor(diff, 86400);
    const prefix: []const u8 = if (capped) "> " else "";

    if (days >= 365) {
        const y = @divFloor(days, 365);
        return types.bufPrintZ(out, "{s}{d} {s} ago", .{ prefix, y, plural(y, "year", "years") });
    } else if (days >= 30) {
        const m = @divFloor(days, 30);
        return types.bufPrintZ(out, "{s}{d} {s} ago", .{ prefix, m, plural(m, "month", "months") });
    } else if (days > 0) {
        return types.bufPrintZ(out, "{s}{d} {s} ago", .{ prefix, days, plural(days, "day", "days") });
    } else if (hours > 0) {
        return types.bufPrintZ(out, "{s}{d} {s} ago", .{ prefix, hours, plural(hours, "hour", "hours") });
    } else if (mins > 0) {
        return types.bufPrintZ(out, "{s}{d} {s} ago", .{ prefix, mins, plural(mins, "min", "mins") });
    }
    return types.bufPrintZ(out, "{s}just now", .{prefix});
}

fn formatHumanBytes(bytes: u64, files: usize, out: []u8) []const u8 {
    const f: f64 = @floatFromInt(bytes);
    const fl = plural(files, "file", "files");
    if (bytes >= 1024 * 1024 * 1024) {
        return types.bufPrintZ(out, "{d:.1} GiB ({d} {s})", .{ f / (1024.0 * 1024.0 * 1024.0), files, fl });
    } else if (bytes >= 1024 * 1024) {
        return types.bufPrintZ(out, "{d:.1} MiB ({d} {s})", .{ f / (1024.0 * 1024.0), files, fl });
    } else if (bytes >= 1024) {
        return types.bufPrintZ(out, "{d:.1} KiB ({d} {s})", .{ f / 1024.0, files, fl });
    }
    return types.bufPrintZ(out, "{d} B ({d} {s})", .{ bytes, files, fl });
}

fn addRawContinuationLine(lines: []types.InfoLine, count: *usize, pad_len: usize, body: []const u8) void {
    if (count.* >= lines.len) return;
    var dst = &lines[count.*].text;
    var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
    var i: usize = 0;
    while (i < pad_len) : (i += 1) w.writeByte(' ') catch break;
    w.writeAll(body) catch {};
    dst[w.buffered().len] = 0;
    count.* += 1;
}

fn buildDisplayLanguages(langs: []const git_scan.LangStat, max_langs_in: u32, out: *[20]git_scan.LangStat) usize {
    if (langs.len == 0 or max_langs_in == 0) return 0;
    const max_langs: usize = @min(@as(usize, max_langs_in), out.len);
    if (langs.len <= max_langs) {
        @memcpy(out[0..langs.len], langs);
        return langs.len;
    }
    if (max_langs == 1) {
        out[0] = langs[0];
        return 1;
    }
    const head = max_langs - 1;
    @memcpy(out[0..head], langs[0..head]);
    var other = git_scan.LangStat{
        .name = "Other",
        .logo_key = "git",
        .kind = .data,
        .chip_rgb = .{ 128, 128, 128 },
        .code = 0,
        .comments = 0,
        .blanks = 0,
        .files = 0,
        .bytes = 0,
        .percentage = 0.0,
    };
    for (langs[head..]) |l| {
        other.code += l.code;
        other.comments += l.comments;
        other.blanks += l.blanks;
        other.files += l.files;
        other.bytes += l.bytes;
        other.percentage += l.percentage;
    }
    out[head] = other;
    return max_langs;
}

fn addLanguageBarLines(
    settings: *const types.Settings,
    lines: []types.InfoLine,
    count: *usize,
    key_color: []const u8,
    separator: []const u8,
    value_color: []const u8,
    data: *const detect_git.GitData,
    perf_ms: f64,
) void {
    const langs = data.scan.display_langs;
    if (langs.len == 0) return;

    var shown_buf: [20]git_scan.LangStat = undefined;
    const shown_len = buildDisplayLanguages(langs, settings.git.max_languages, &shown_buf);
    const shown = shown_buf[0..shown_len];
    const bar_w: usize = @intCast(settings.git.bar_width);

    var cells: [20]usize = @splat(0);
    var rem: [20]f64 = @splat(0.0);
    var used_cells: usize = 0;
    for (shown, 0..) |lang, i| {
        const exact = (lang.percentage / 100.0) * @as(f64, @floatFromInt(bar_w));
        const base: usize = @intFromFloat(@floor(exact));
        cells[i] = base;
        rem[i] = exact - @as(f64, @floatFromInt(base));
        used_cells += base;
    }
    while (used_cells < bar_w and shown.len > 0) {
        var best_i: usize = 0;
        var best_r: f64 = -1.0;
        for (0..shown.len) |i| {
            if (rem[i] > best_r) {
                best_r = rem[i];
                best_i = i;
            }
        }
        cells[best_i] += 1;
        rem[best_i] = -1.0;
        used_cells += 1;
    }

    var bar_buf: [1024]u8 = undefined;
    var bw: std.Io.Writer = .fixed(bar_buf[0 .. bar_buf.len - 1]);
    var filled: usize = 0;
    for (shown, 0..) |lang, i| {
        const seg_w = @min(cells[i], bar_w -| filled);
        if (seg_w == 0) continue;

        bw.print("\x1b[38;2;{d};{d};{d}m", .{ lang.chip_rgb[0], lang.chip_rgb[1], lang.chip_rgb[2] }) catch break;
        for (0..seg_w) |_| bw.writeAll("█") catch break;
        filled += seg_w;
        if (filled >= bar_w) break;
    }
    if (filled < bar_w) {
        bw.writeAll("\x1b[90m") catch {};
        while (filled < bar_w) : (filled += 1) bw.writeAll("█") catch break;
    }
    bw.writeAll("\x1b[0m") catch {};
    const bar_slice = bw.buffered();

    addLine(lines, count, key_color, separator, value_color, "languages", bar_slice, null, settings.show_perf, perf_ms);

    const pad_len = "languages".len + separator.len;
    const max_wrap: usize = 58;
    var line_buf: [1024]u8 = undefined;
    var lw: std.Io.Writer = .fixed(line_buf[0 .. line_buf.len - 1]);
    var vis_len: usize = 0;

    for (shown) |lang| {
        var vis_seg_buf: [64]u8 = undefined;
        const vis_seg = std.fmt.bufPrint(&vis_seg_buf, "● {s} ({d:.1}%)", .{ lang.name, lang.percentage }) catch continue;
        const seg_vis_len = vis_seg.len - 2; // '●' is 3 UTF-8 bytes, 1 display cell
        const need_comma = vis_len > 0;
        const add_vis = seg_vis_len + (if (need_comma) @as(usize, 2) else 0);

        if (vis_len > 0 and vis_len + add_vis > max_wrap) {
            lw.writeAll("\x1b[0m") catch {};
            addRawContinuationLine(lines, count, pad_len, lw.buffered());
            lw = .fixed(line_buf[0 .. line_buf.len - 1]);
            vis_len = 0;
        }
        if (vis_len > 0) {
            lw.writeAll(", ") catch {};
            vis_len += 2;
        }
        lw.print("\x1b[38;2;{d};{d};{d}m●\x1b[{s}m {s} ({d:.1}%)", .{
            lang.chip_rgb[0],
            lang.chip_rgb[1],
            lang.chip_rgb[2],
            value_color,
            lang.name,
            lang.percentage,
        }) catch {};
        vis_len += seg_vis_len;
    }
    if (vis_len > 0) {
        lw.writeAll("\x1b[0m") catch {};
        addRawContinuationLine(lines, count, pad_len, lw.buffered());
    }
}

fn addWrappedItemsLine(
    lines: []types.InfoLine,
    count: *usize,
    key_color: []const u8,
    separator: []const u8,
    value_color: []const u8,
    key: []const u8,
    items: []const []const u8,
    show_perf: bool,
    perf_ms: f64,
) void {
    if (items.len == 0) return;
    const max_wrap: usize = 56;
    const pad_len = key.len + separator.len;

    var buf: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(buf[0 .. buf.len - 1]);
    var first_line = true;
    var vis_len: usize = 0;

    for (items) |item| {
        const add_vis = item.len + (if (vis_len > 0) @as(usize, 2) else 0);
        if (vis_len > 0 and vis_len + add_vis > max_wrap) {
            if (first_line) {
                addLine(lines, count, key_color, separator, value_color, key, w.buffered(), null, show_perf, perf_ms);
                first_line = false;
            } else {
                var colored: [1024]u8 = undefined;
                const s = types.bufPrintZ(&colored, "\x1b[{s}m{s}\x1b[0m", .{ value_color, w.buffered() });
                addRawContinuationLine(lines, count, pad_len, s);
            }
            w = .fixed(buf[0 .. buf.len - 1]);
            vis_len = 0;
        }
        if (vis_len > 0) {
            w.writeAll(", ") catch {};
            vis_len += 2;
        }
        w.writeAll(item) catch {};
        vis_len += item.len;
    }
    if (vis_len > 0) {
        if (first_line) {
            addLine(lines, count, key_color, separator, value_color, key, w.buffered(), null, show_perf, perf_ms);
        } else {
            var colored: [1024]u8 = undefined;
            const s = types.bufPrintZ(&colored, "\x1b[{s}m{s}\x1b[0m", .{ value_color, w.buffered() });
            addRawContinuationLine(lines, count, pad_len, s);
        }
    }
}

pub fn buildGitInfoLines(
    settings: *const types.Settings,
    key_color_in: []const u8,
    data: *const detect_git.GitData,
    lines: []types.InfoLine,
) usize {
    var count: usize = 0;
    var fallback_key_color: [16]u8 = undefined;
    var fallback_value_color: [16]u8 = undefined;
    var key_color_resolved: [32]u8 = undefined;
    var value_color_resolved: [32]u8 = undefined;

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

    const sep_raw = types.cstrSlice(&settings.separator);
    const entry_separator = if (sep_raw.len > 0) sep_raw else ": ";
    const now_ts = git_store.nowUnixSeconds();

    for (0..settings.git.module_count) |i| {
        const mod = settings.git.module_order[i];
        const mod_idx: usize = @intCast(@backingInt(mod));
        if (!settings.git.module_enabled[mod_idx]) continue;

        const key = gitModuleKey(mod);
        const perf_ms = data.module_time_ms[mod_idx];
        var val_buf: [512]u8 = undefined;

        switch (mod) {
            .project => {
                const v = if (data.repo) |*r|
                    types.bufPrintZ(&val_buf, "{s} ({d} {s}, {d} {s})", .{
                        data.repo_name,
                        r.branches_count,
                        plural(r.branches_count, "branch", "branches"),
                        r.tags_count,
                        plural(r.tags_count, "tag", "tags"),
                    })
                else
                    types.bufPrintZ(&val_buf, "{s}", .{data.repo_name});
                addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
            },
            .version => {
                if (data.repo) |*r| {
                    if (r.version) |ver| {
                        addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, ver, null, settings.show_perf, perf_ms);
                    }
                }
            },
            .created => {
                if (data.repo) |*r| {
                    if (r.created_at) |ts| {
                        const v = formatRelativeAge(ts, now_ts, r.commits_capped, &val_buf);
                        addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
                    }
                }
            },
            .updated => {
                if (data.repo) |*r| {
                    if (r.last_change) |ts| {
                        const v = formatRelativeAge(ts, now_ts, false, &val_buf);
                        addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
                    }
                }
            },
            .languages => {
                addLanguageBarLines(settings, lines, &count, effective_key_color, entry_separator, effective_value_color, data, perf_ms);
            },
            .deps => {
                if (data.features.deps.len > 0) {
                    var slice_buf: [100][]const u8 = undefined;
                    const n = @min(data.features.deps.len, slice_buf.len);
                    for (0..n) |k| slice_buf[k] = data.features.deps[k];
                    addWrappedItemsLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, slice_buf[0..n], settings.show_perf, perf_ms);
                }
            },
            .build => {
                if (data.features.build_tools.len > 0) {
                    var w: std.Io.Writer = .fixed(val_buf[0 .. val_buf.len - 1]);
                    for (data.features.build_tools, 0..) |bt, k| {
                        if (k > 0) w.writeAll(", ") catch break;
                        w.writeAll(bt) catch break;
                    }
                    addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, w.buffered(), null, settings.show_perf, perf_ms);
                }
            },
            .ci => {
                if (data.features.ci_cd.len > 0) {
                    var w: std.Io.Writer = .fixed(val_buf[0 .. val_buf.len - 1]);
                    for (data.features.ci_cd, 0..) |ci, k| {
                        if (k > 0) w.writeAll(", ") catch break;
                        w.writeAll(ci) catch break;
                    }
                    addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, w.buffered(), null, settings.show_perf, perf_ms);
                }
            },
            .docker => {
                if (data.features.containerized) {
                    addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, "\x1b[32mYes\x1b[0m", null, settings.show_perf, perf_ms);
                }
            },
            .python => {
                if (data.features.python_env) |py| {
                    const v = types.bufPrintZ(&val_buf, "\x1b[32m{s}\x1b[0m", .{py});
                    addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
                }
            },
            .authors => {
                if (data.repo) |*r| {
                    if (r.authors.len > 0) {
                        var w: std.Io.Writer = .fixed(val_buf[0 .. val_buf.len - 1]);
                        for (r.authors, 0..) |a, k| {
                            if (k > 0) w.writeAll(", ") catch break;
                            w.print("{s} ({d:.1}%)", .{ a.name, a.percentage }) catch break;
                        }
                        addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, w.buffered(), null, settings.show_perf, perf_ms);
                    }
                }
            },
            .pending => {
                if (data.is_git) {
                    const add_col: []const u8 = if (data.pending.added > 0) "32" else "90";
                    const rem_col: []const u8 = if (data.pending.removed > 0) "31" else "90";
                    const v = types.bufPrintZ(&val_buf, "\x1b[{s}m+{d}\x1b[0m \x1b[{s}m-{d}\x1b[0m", .{
                        add_col, data.pending.added, rem_col, data.pending.removed,
                    });
                    addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
                }
            },
            .contributors => {
                if (data.repo) |*r| {
                    if (r.contributors_count > 0) {
                        const v = types.bufPrintZ(&val_buf, "{d}", .{r.contributors_count});
                        addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
                    }
                }
            },
            .repo => {
                if (data.repo) |*r| {
                    if (r.repo_url) |url| {
                        addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, url, null, settings.show_perf, perf_ms);
                    }
                }
            },
            .commits => {
                if (data.repo) |*r| {
                    const suffix: []const u8 = if (r.commits_capped) "+" else "";
                    const v = types.bufPrintZ(&val_buf, "{d}{s}", .{ r.commits_count, suffix });
                    addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
                }
            },
            .loc => {
                const v = if (settings.git.loc_breakdown)
                    types.bufPrintZ(&val_buf, "{d} ({d} {s}, {d} {s})", .{
                        data.scan.total_code,
                        data.scan.total_comments,
                        plural(data.scan.total_comments, "comment", "comments"),
                        data.scan.total_blanks,
                        plural(data.scan.total_blanks, "blank", "blanks"),
                    })
                else
                    types.bufPrintZ(&val_buf, "{d}", .{data.scan.total_code});
                addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
            },
            .size => {
                const v = formatHumanBytes(data.scan.total_size, data.scan.total_files, &val_buf);
                addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, v, null, settings.show_perf, perf_ms);
            },
            .license => {
                if (data.features.license) |lic| {
                    addLine(lines, &count, effective_key_color, entry_separator, effective_value_color, key, lic, null, settings.show_perf, perf_ms);
                }
            },
            .activity => {
                addActivityHeatmapLines(settings, lines, &count, effective_key_color, entry_separator, effective_value_color, data, perf_ms);
            },
        }
    }
    if (settings.uwu) uwu.applyToInfoLines(lines[0..count]);
    return count;
}

const StdoutBuf = struct {
    buf: [16384]u8 = undefined,
    pos: usize = 0,
    capture: ?*std.ArrayList(u8) = null,
    cap_gpa: ?std.mem.Allocator = null,

    fn flush(self: *StdoutBuf) void {
        if (self.pos > 0) {
            util.writeStdout(self.buf[0..self.pos]);
            self.pos = 0;
        }
    }

    fn writeAll(self: *StdoutBuf, bytes: []const u8) void {
        if (self.capture) |cap| {
            cap.appendSlice(self.cap_gpa.?, bytes) catch {};
        }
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
        if (self.capture) |cap| {
            cap.append(self.cap_gpa.?, b) catch {};
        }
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
) bool {
    return renderEx(settings, logo_lines, info_lines, key_color_in, null);
}

pub fn renderEx(
    settings: *const types.Settings,
    logo_lines: []const types.LogoLine,
    info_lines: []const types.InfoLine,
    key_color_in: []const u8,
    proto_img: ?image.ProtoImage,
) bool {
    var id_user: [128]u8 = undefined;
    var id_host: [128]u8 = undefined;
    util.identity(&id_user, &id_host);
    return renderWithHeaderEx(settings, logo_lines, info_lines, key_color_in, .{
        .left = types.cstrSlice(&id_user),
        .right = types.cstrSlice(&id_host),
    }, proto_img);
}

pub fn renderWithHeader(
    settings: *const types.Settings,
    logo_lines: []const types.LogoLine,
    info_lines: []const types.InfoLine,
    key_color_in: []const u8,
    header: types.HeaderPair,
) bool {
    return renderWithHeaderEx(settings, logo_lines, info_lines, key_color_in, header, null);
}

pub fn renderWithHeaderEx(
    settings: *const types.Settings,
    logo_lines: []const types.LogoLine,
    info_lines: []const types.InfoLine,
    key_color_in: []const u8,
    header: types.HeaderPair,
    proto_img: ?image.ProtoImage,
) bool {
    var out = StdoutBuf{};
    defer out.flush();

    var cap: std.ArrayList(u8) = .empty;
    defer cap.deinit(std.heap.c_allocator);
    if (settings.save_path[0] != 0) {
        out.capture = &cap;
        out.cap_gpa = std.heap.c_allocator;
    }

    var max_logo: usize = 0;
    for (logo_lines) |l| {
        if (l.visible_len > max_logo) max_logo = l.visible_len;
    }

    var has_colors_entry = false;
    if (!settings.git.enabled) {
        for (0..settings.entry_count) |i| {
            if (settings.entries[i].kind == .colors and settings.entries[i].enabled) {
                has_colors_entry = true;
                break;
            }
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

    var left_buf: [128]u8 = undefined;
    var right_buf: [128]u8 = undefined;
    const hdr_left = if (settings.uwu) uwu.transform(header.left, &left_buf) else header.left;
    const hdr_right = if (settings.uwu) uwu.transform(header.right, &right_buf) else header.right;
    const hdr_kao = if (settings.uwu) uwu.kaomoji(hdr_left.len) else "";

    const raw_dash_len = (if (hdr_right.len > 0) hdr_left.len + 1 + hdr_right.len else hdr_left.len) + hdr_kao.len;
    const dash_len = @min(raw_dash_len, 255);
    var dash: [256]u8 = undefined;
    @memset(dash[0..dash_len], '-');
    const dash_s = dash[0..dash_len];

    const right_rows = header_rows + info_lines.len + ansi_rows;
    const rows = @max(logo_lines.len, right_rows);
    const logo_top: usize = if (logo_lines.len > 0 and rows > logo_lines.len) (rows - logo_lines.len) / 2 else 0;

    if (proto_img != null and rows > 0) {
        var r_i: usize = 0;
        while (r_i < rows) : (r_i += 1) util.writeStdout("\n");
        var up_buf: [32]u8 = undefined;
        const up = std.fmt.bufPrint(&up_buf, "\x1b[{d}A", .{rows}) catch "";
        if (up.len > 0) util.writeStdout(up);
    }

    for (0..rows) |i| {
        const has_logo = logo_lines.len > 0 and i >= logo_top and (i - logo_top) < logo_lines.len;
        const logo_row = if (has_logo) i - logo_top else 0;
        const has_info = i >= header_rows and (i - header_rows) < info_lines.len;

        if (proto_img) |pimg| {
            if (has_logo and i == logo_top) {
                out.flush();
                util.writeStdout(pimg.seq);
            }
        }
        if (has_logo) out.writeAll(types.cstrSlice(&logo_lines[logo_row].text));

        if (settings.show_header and has_logo and i < header_rows and (settings.template != .mini or i == 0)) {
            const pad = if (max_logo > logo_lines[logo_row].visible_len) max_logo - logo_lines[logo_row].visible_len else 0;
            out.writeSpaces(pad + 2);
            if (i == 0) {
                if (hdr_right.len > 0) {
                    out.print("\x1b[1;{s}m{s}\x1b[0m@{s}", .{ effective_header_color, hdr_left, hdr_right });
                } else {
                    out.print("\x1b[1;{s}m{s}\x1b[0m", .{ effective_header_color, hdr_left });
                }
                if (hdr_kao.len > 0) out.print("\x1b[38;5;213m{s}\x1b[0m", .{hdr_kao});
            } else {
                out.print("\x1b[{s}m{s}\x1b[0m", .{ effective_border_color, dash_s });
            }
        } else if (settings.show_header and !has_logo and i < header_rows and (settings.template != .mini or i == 0)) {
            if (logo_lines.len > 0) out.writeSpaces(max_logo + 2);
            if (i == 0) {
                if (hdr_right.len > 0) {
                    out.print("\x1b[1;{s}m{s}\x1b[0m@{s}", .{ effective_header_color, hdr_left, hdr_right });
                } else {
                    out.print("\x1b[1;{s}m{s}\x1b[0m", .{ effective_header_color, hdr_left });
                }
                if (hdr_kao.len > 0) out.print("\x1b[38;5;213m{s}\x1b[0m", .{hdr_kao});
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
    out.flush();
    if (settings.save_path[0] != 0) {
        var save_err: [256]u8 = @splat(0);
        if (!image.saveAnsiCard(std.heap.c_allocator, cap.items, types.cstrSlice(&settings.save_path), &save_err)) {
            var ebuf: [320]u8 = undefined;
            if (std.fmt.bufPrint(&ebuf, "shitfetch: save: {s}\n", .{types.cstrSlice(&save_err)})) |emsg| {
                util.writeStderr(emsg);
            } else |_| {}
            return false;
        }
    }
    return true;
}

test "formatValue colors percentage tokens by threshold" {
    var out: [128]u8 = undefined;
    formatValue(&out, "10GB / 16GB (%{62})", "39");
    try std.testing.expectEqualStrings("10GB / 16GB (\x1b[33m62%\x1b[39m)", types.cstrSlice(&out));

    formatValue(&out, "(%{85})", "39");
    try std.testing.expectEqualStrings("(\x1b[31m85%\x1b[39m)", types.cstrSlice(&out));
}

fn contribLevel(count: u32, max_day: u32) u3 {
    if (count == 0) return 0;
    if (max_day <= 4) return @intCast(@min(count, 4));
    const r = @sqrt(@as(f32, @floatFromInt(count)) / @as(f32, @floatFromInt(max_day)));
    if (r <= 0.25) return 1;
    if (r <= 0.50) return 2;
    if (r <= 0.75) return 3;
    return 4;
}

fn addActivityHeatmapLines(
    settings: *const types.Settings,
    lines: []types.InfoLine,
    count: *usize,
    key_color: []const u8,
    separator: []const u8,
    value_color: []const u8,
    data: *const detect_git.GitData,
    perf_ms: f64,
) void {
    const repo = if (data.repo) |*r| r else return;
    if (repo.contrib_len == 0) return;

    const total_weeks: usize = (repo.contrib_len + 6) / 7;
    const show_weeks: usize = @min(total_weeks, 20);
    const start_week: usize = total_weeks - show_weeks;

    var max_day: u32 = 0;
    const scan_start = start_week * 7;
    if (scan_start < repo.contrib_len) {
        for (repo.contrib_days[scan_start..repo.contrib_len]) |c| {
            if (c > max_day) max_day = c;
        }
    }

    const level_rgb = [5][3]u8{
        .{ 42, 48, 58 },
        .{ 14, 68, 41 },
        .{ 0, 109, 50 },
        .{ 38, 166, 65 },
        .{ 57, 211, 83 },
    };

    const pad_len = "activity".len + separator.len;
    const suffix: []const u8 = if (repo.commits_capped) "+" else "";

    for (0..7) |d| {
        var row_buf: [512]u8 = undefined;
        var rw: std.Io.Writer = .fixed(row_buf[0 .. row_buf.len - 1]);
        var last_fg: u8 = 0xFF;

        var w = start_week;
        while (w < total_weeks) : (w += 1) {
            const idx = w * 7 + d;
            if (idx >= repo.contrib_len) {
                rw.writeAll("  ") catch break;
                continue;
            }
            const lvl = contribLevel(repo.contrib_days[idx], max_day);
            if (last_fg != lvl) {
                const rgb = level_rgb[lvl];
                rw.print("\x1b[38;2;{d};{d};{d}m", .{ rgb[0], rgb[1], rgb[2] }) catch break;
                last_fg = lvl;
            }
            rw.writeAll("■ ") catch break;
        }
        rw.writeAll("\x1b[0m") catch {};

        if (d == 0) {
            rw.print("\x1b[38;5;244m({d}{s}/yr)\x1b[0m", .{ repo.contrib_year_total, suffix }) catch {};
            addLine(lines, count, key_color, separator, value_color, "activity", rw.buffered(), null, settings.show_perf, perf_ms);
        } else {
            addRawContinuationLine(lines, count, pad_len, rw.buffered());
        }
    }
}

test "formatRelativeAge and formatHumanBytes handle singular and plural grammar" {
    var out: [128]u8 = undefined;
    try std.testing.expectEqualStrings("1 year ago", formatRelativeAge(0, 365 * 86400, false, &out));
    try std.testing.expectEqualStrings("2 years ago", formatRelativeAge(0, 730 * 86400, false, &out));
    try std.testing.expectEqualStrings("1 month ago", formatRelativeAge(0, 30 * 86400, false, &out));
    try std.testing.expectEqualStrings("1 day ago", formatRelativeAge(0, 86400, false, &out));
    try std.testing.expectEqualStrings("1 hour ago", formatRelativeAge(0, 3600, false, &out));
    try std.testing.expectEqualStrings("1 min ago", formatRelativeAge(0, 60, false, &out));

    try std.testing.expectEqualStrings("512 B (1 file)", formatHumanBytes(512, 1, &out));
    try std.testing.expectEqualStrings("2.0 KiB (2 files)", formatHumanBytes(2048, 2, &out));
}

test "buildDisplayLanguages folds tail into Other so percentages sum to 100" {
    const mk = struct {
        fn lang(name: []const u8, pct: f64) git_scan.LangStat {
            return .{
                .name = name,
                .logo_key = "git",
                .kind = .programming,
                .chip_rgb = .{ 100, 100, 100 },
                .code = 10,
                .comments = 0,
                .blanks = 0,
                .files = 1,
                .bytes = 100,
                .percentage = pct,
            };
        }
    };
    const input = [_]git_scan.LangStat{
        mk.lang("Zig", 97.0),
        mk.lang("Bash", 0.5),
        mk.lang("Makefile", 0.5),
        mk.lang("Nix", 0.2),
        mk.lang("Zsh", 0.1),
        mk.lang("Fish", 0.1),
        mk.lang("Other", 1.6),
    };
    var out: [20]git_scan.LangStat = undefined;
    const n = buildDisplayLanguages(&input, 5, &out);
    try std.testing.expectEqual(@as(usize, 5), n);
    try std.testing.expectEqualStrings("Other", out[4].name);
    var sum: f64 = 0.0;
    for (out[0..n]) |l| sum += l.percentage;
    try std.testing.expectApproxEqAbs(@as(f64, 100.0), sum, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f64, 1.8), out[4].percentage, 1e-6);
}

test "contribLevel computes accurate intensity buckets" {
    try std.testing.expectEqual(@as(u3, 0), contribLevel(0, 10));
    try std.testing.expectEqual(@as(u3, 1), contribLevel(1, 3));
    try std.testing.expectEqual(@as(u3, 3), contribLevel(3, 3));
    // With sqrt scaling (max=16): 1->0.25 (1), 4->0.50 (2), 9->0.75 (3), 16->1.0 (4)
    try std.testing.expectEqual(@as(u3, 1), contribLevel(1, 16));
    try std.testing.expectEqual(@as(u3, 2), contribLevel(4, 16));
    try std.testing.expectEqual(@as(u3, 3), contribLevel(9, 16));
    try std.testing.expectEqual(@as(u3, 4), contribLevel(16, 16));
}
