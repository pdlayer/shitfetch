const std = @import("std");
const types = @import("types.zig");

const kaomojis = [_][]const u8{
    " uwu",
    " >w<",
    " :3",
    " ^w^",
    " nya~",
};

pub fn kaomoji(seed: usize) []const u8 {
    return kaomojis[seed % kaomojis.len];
}

fn isAsciiVowel(ch: u8) bool {
    return switch (ch) {
        'a', 'e', 'i', 'o', 'u', 'A', 'E', 'I', 'O', 'U' => true,
        else => false,
    };
}

fn isLowerVowel(ch: u8) bool {
    return switch (ch) {
        'a', 'e', 'i', 'o', 'u' => true,
        else => false,
    };
}

fn isUrlPrefix(s: []const u8) bool {
    return std.mem.startsWith(u8, s, "http://") or
        std.mem.startsWith(u8, s, "https://") or
        std.mem.startsWith(u8, s, "ssh://") or
        std.mem.startsWith(u8, s, "git@");
}

pub fn transform(src: []const u8, dst: []u8) []const u8 {
    if (dst.len == 0) return "";
    const limit = dst.len - 1;
    var i: usize = 0;
    var o: usize = 0;

    while (i < src.len and o < limit) {
        const ch = src[i];
        if (ch == 0x1b) {
            var end = i + 1;
            if (end < src.len and src[end] == '[') {
                end += 1;
                while (end < src.len) {
                    const b = src[end];
                    end += 1;
                    if (b >= 0x40 and b <= 0x7E) break;
                }
            } else if (end < src.len) {
                end += 1;
            }
            const seq_len = end - i;
            if (o + seq_len > limit) break;
            @memcpy(dst[o .. o + seq_len], src[i..end]);
            o += seq_len;
            i = end;
            continue;
        }

        if (isUrlPrefix(src[i..])) {
            while (i < src.len and o < limit) {
                const b = src[i];
                if (b == ' ' or b == '\t' or b == '\n' or b == '\r' or b == 0x1b or b == ')' or b == ',') break;
                dst[o] = b;
                o += 1;
                i += 1;
            }
            continue;
        }

        if (ch >= 0x80) {
            dst[o] = ch;
            o += 1;
            i += 1;
            continue;
        }

        if (i + 2 < src.len and (ch == 'o' or ch == 'O') and (src[i + 1] == 'v' or src[i + 1] == 'V') and (src[i + 2] == 'e' or src[i + 2] == 'E')) {
            if (o + 2 > limit) break;
            dst[o] = if (ch == 'O') 'U' else 'u';
            dst[o + 1] = if (src[i + 1] == 'V') 'V' else 'v';
            o += 2;
            i += 3;
            continue;
        }

        if ((ch == 'n' or ch == 'N') and i + 1 < src.len and isAsciiVowel(src[i + 1])) {
            if (o + 3 > limit) break;
            dst[o] = ch;
            dst[o + 1] = if (ch == 'N' and !isLowerVowel(src[i + 1])) 'Y' else 'y';
            dst[o + 2] = src[i + 1];
            o += 3;
            i += 2;
            continue;
        }

        if (ch == 'r' or ch == 'l') {
            dst[o] = 'w';
        } else if (ch == 'R' or ch == 'L') {
            dst[o] = 'W';
        } else {
            dst[o] = ch;
        }
        o += 1;
        i += 1;
    }

    dst[o] = 0;
    return dst[0..o];
}

pub fn transformInPlace(buf: []u8) void {
    var tmp: [1024]u8 = undefined;
    const res = transform(types.cstrSlice(buf), &tmp);
    types.copyZ(buf, res);
}

pub fn applyToInfoLines(lines: []types.InfoLine) void {
    for (lines, 0..) |*line, idx| {
        transformInPlace(&line.text);
        if (idx % 6 != 0) continue;
        const s = types.cstrSlice(&line.text);
        if (s.len == 0) continue;
        if (std.mem.indexOf(u8, s, "█") != null) continue;
        if (std.mem.indexOf(u8, s, "\x1b[40m") != null or std.mem.indexOf(u8, s, "\x1b[100m") != null) continue;
        const k = kaomoji(idx / 6);
        var suf_buf: [64]u8 = undefined;
        const suf = std.fmt.bufPrint(&suf_buf, "\x1b[38;5;213m{s}\x1b[0m", .{k}) catch continue;
        if (s.len + suf.len < line.text.len) {
            @memcpy(line.text[s.len .. s.len + suf.len], suf);
            line.text[s.len + suf.len] = 0;
        }
    }
}

test "transform preserves ANSI escapes and URLs while uwu-ifying ASCII" {
    var dst: [256]u8 = undefined;
    try std.testing.expectEqualStrings(
        "\x1b[1;36mkewnyew\x1b[0m: \x1b[39mWinyux 7.2\x1b[0m",
        transform("\x1b[1;36mkernel\x1b[0m: \x1b[39mLinux 7.2\x1b[0m", &dst),
    );
    try std.testing.expectEqualStrings(
        "wepo: https://github.com/pdlayer/shitfetch",
        transform("repo: https://github.com/pdlayer/shitfetch", &dst),
    );
    try std.testing.expectEqualStrings("nyo", transform("no", &dst));
    try std.testing.expectEqualStrings("NYONYE", transform("NONE", &dst));
    try std.testing.expectEqualStrings("wuv", transform("love", &dst));
}
