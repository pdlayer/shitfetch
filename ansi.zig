const std = @import("std");

fn appendAll(dst: []u8, len: *usize, limit: usize, src: []const u8) bool {
    if (len.* + src.len > limit) return false;
    @memcpy(dst[len.* .. len.* + src.len], src);
    len.* += src.len;
    dst[len.*] = 0;
    return true;
}

fn appendSgr(dst: []u8, len: *usize, limit: usize, code: []const u8) bool {
    if (len.* + 2 + code.len + 1 > limit) return false;
    dst[len.*] = 0x1b;
    len.* += 1;
    dst[len.*] = '[';
    len.* += 1;
    @memcpy(dst[len.* .. len.* + code.len], code);
    len.* += code.len;
    dst[len.*] = 'm';
    len.* += 1;
    dst[len.*] = 0;
    return true;
}

fn utf8SeqLen(s: []const u8) usize {
    if (s.len == 0) return 0;
    const c = s[0];
    const expected: usize = if ((c & 0xE0) == 0xC0)
        2
    else if ((c & 0xF0) == 0xE0)
        3
    else if ((c & 0xF8) == 0xF0)
        4
    else
        return 1;

    var i: usize = 1;
    while (i < expected) : (i += 1) {
        if (i >= s.len or (s[i] & 0xC0) != 0x80) return i;
    }
    return expected;
}

pub const ParseResult = struct {
    written: usize,
    visible_len: usize,
};

/// Expands `$1`..`$9` palette codes and strips newlines while tracking visible glyph count.
/// Writes a NUL-terminated string into `output` with a trailing `\x1b[0m` reset.
pub fn parseLogoLine(input: []const u8, palette: [9][]const u8, output: []u8) ParseResult {
    const reset = "\x1b[0m";
    if (output.len == 0) return .{ .written = 0, .visible_len = 0 };
    output[0] = 0;

    // Reserve room for the trailing reset sequence so it is never truncated.
    const limit: usize = if (output.len - 1 > reset.len) output.len - 1 - reset.len else 0;
    var len: usize = 0;
    var vis: usize = 0;

    _ = appendSgr(output, &len, limit, palette[0]);

    var i: usize = 0;
    while (i < input.len) {
        const ch = input[i];
        if (ch == '\n' or ch == '\r') {
            i += 1;
            continue;
        }

        if (ch == 0x1b) {
            const start = i;
            i += 1;
            if (i < input.len and input[i] == '[') {
                i += 1;
                while (i < input.len and input[i] != '\n') {
                    const b = input[i];
                    i += 1;
                    if (b >= 0x40 and b <= 0x7E) break;
                }
                _ = appendAll(output, &len, limit, input[start..i]);
            }
            continue;
        }

        if (ch == '$' and i + 1 < input.len) {
            const next = input[i + 1];
            if (next == '$') {
                if (appendAll(output, &len, limit, "$")) vis += 1;
                i += 2;
                continue;
            }
            if (next >= '1' and next <= '9') {
                const idx: usize = next - '1';
                _ = appendSgr(output, &len, limit, palette[idx]);
                i += 2;
                continue;
            }
        }

        const seq = utf8SeqLen(input[i..]);
        if (appendAll(output, &len, limit, input[i .. i + seq])) vis += 1;
        i += seq;
    }

    if (len + reset.len <= output.len - 1) {
        @memcpy(output[len .. len + reset.len], reset);
        len += reset.len;
        output[len] = 0;
    }

    return .{ .written = len, .visible_len = vis };
}

test "parseLogoLine expands palette tokens, escapes, and UTF-8" {
    const pal = [9][]const u8{ "36", "31", "32", "33", "34", "35", "37", "90", "97" };
    var buf: [256]u8 = undefined;
    const res = parseLogoLine("A$2B$$C⣾\n", pal, &buf);
    try std.testing.expectEqual(@as(usize, 5), res.visible_len);
    try std.testing.expectEqualStrings("\x1b[36mA\x1b[31mB$C⣾\x1b[0m", buf[0..res.written]);
}

test "parseLogoLine preserves ANSI CSI sequences without counting visible width" {
    const pal = [9][]const u8{ "36", "31", "32", "33", "34", "35", "37", "90", "97" };
    var buf: [256]u8 = undefined;
    const res = parseLogoLine("\x1b[1;33mhi", pal, &buf);
    try std.testing.expectEqual(@as(usize, 2), res.visible_len);
    try std.testing.expectEqualStrings("\x1b[36m\x1b[1;33mhi\x1b[0m", buf[0..res.written]);
}
