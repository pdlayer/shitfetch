const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const color = @import("color.zig");
const util = @import("util.zig");

const max_config_size = 1024 * 1024;
const max_json_depth = 64;

const c = struct {
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn ferror(stream: *std.c.FILE) c_int;
    extern "c" fn strerror(errnum: c_int) [*:0]const u8;
};

const JsonMember = struct {
    key: []const u8,
    value: *JsonValue,
};

const JsonValue = union(enum) {
    null_val,
    boolean: bool,
    number: []const u8,
    string: []const u8,
    array: []const *JsonValue,
    object: []const JsonMember,

    fn objectGet(self: *const JsonValue, key: []const u8) ?*const JsonValue {
        switch (self.*) {
            .object => |members| {
                for (members) |m| {
                    if (std.mem.eql(u8, m.key, key)) return m.value;
                }
                return null;
            },
            else => return null,
        }
    }
};

fn configError(err: []u8, path: []const u8, comptime fmt: []const u8, args: anytype) void {
    if (err.len == 0) return;
    var msg_buf: [256]u8 = undefined;
    const msg = types.bufPrintZ(&msg_buf, fmt, args);
    if (path.len > 0) {
        _ = types.bufPrintZ(err, "{s}: {s}", .{ path, msg });
    } else {
        types.copyZ(err, msg);
    }
}

const Parser = struct {
    gpa: std.mem.Allocator,
    path: []const u8,
    src: []const u8,
    pos: usize = 0,
    line: usize = 1,
    col: usize = 1,
    depth: usize = 0,
    err: []u8,

    fn setError(self: *Parser, comptime fmt: []const u8, args: anytype) void {
        if (self.err.len == 0 or self.err[0] != 0) return;
        var msg_buf: [256]u8 = undefined;
        const msg = types.bufPrintZ(&msg_buf, fmt, args);
        _ = types.bufPrintZ(self.err, "{s}:{d}:{d}: {s}", .{ self.path, self.line, self.col, msg });
    }

    fn peek(self: *const Parser) u8 {
        if (self.pos >= self.src.len) return 0;
        return self.src[self.pos];
    }

    fn next(self: *Parser) u8 {
        if (self.pos >= self.src.len) return 0;
        const ch = self.src[self.pos];
        self.pos += 1;
        if (ch == '\n') {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        return ch;
    }

    fn skipWsComments(self: *Parser) bool {
        while (true) {
            while (self.pos < self.src.len and util.isAsciiSpace(self.peek())) {
                _ = self.next();
            }
            if (self.peek() != '/' or self.pos + 1 >= self.src.len) return true;

            if (self.src[self.pos + 1] == '/') {
                while (self.pos < self.src.len and self.peek() != '\n') _ = self.next();
                continue;
            }
            if (self.src[self.pos + 1] == '*') {
                _ = self.next();
                _ = self.next();
                var closed = false;
                while (self.pos < self.src.len) {
                    if (self.peek() == '*' and self.pos + 1 < self.src.len and self.src[self.pos + 1] == '/') {
                        _ = self.next();
                        _ = self.next();
                        closed = true;
                        break;
                    }
                    _ = self.next();
                }
                if (!closed) {
                    self.setError("unterminated block comment", .{});
                    return false;
                }
                continue;
            }
            return true;
        }
    }

    fn parseHex4(self: *Parser) ?u32 {
        var val: u32 = 0;
        for (0..4) |_| {
            const ch = self.peek();
            const d: u32 = if (ch >= '0' and ch <= '9')
                ch - '0'
            else if (ch >= 'a' and ch <= 'f')
                ch - 'a' + 10
            else if (ch >= 'A' and ch <= 'F')
                ch - 'A' + 10
            else {
                self.setError("invalid unicode escape", .{});
                return null;
            };
            val = val * 16 + d;
            _ = self.next();
        }
        return val;
    }

    fn parseUnicodeEscape(self: *Parser, out: *std.ArrayList(u8)) bool {
        var cp = self.parseHex4() orelse return false;
        if (cp == 0) {
            self.setError("NUL byte escape '\\u0000' is not allowed", .{});
            return false;
        }
        if (cp >= 0xD800 and cp <= 0xDBFF) {
            if (self.peek() != '\\' or self.pos + 1 >= self.src.len or self.src[self.pos + 1] != 'u') {
                self.setError("high surrogate must be followed by another unicode escape", .{});
                return false;
            }
            _ = self.next();
            _ = self.next();
            const low = self.parseHex4() orelse return false;
            if (low < 0xDC00 or low > 0xDFFF) {
                self.setError("invalid low surrogate", .{});
                return false;
            }
            cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
        } else if (cp >= 0xDC00 and cp <= 0xDFFF) {
            self.setError("low surrogate without high surrogate", .{});
            return false;
        }
        var utf8_buf: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(@intCast(cp), &utf8_buf) catch {
            self.setError("out of memory", .{});
            return false;
        };
        out.appendSlice(self.gpa, utf8_buf[0..len]) catch {
            self.setError("out of memory", .{});
            return false;
        };
        return true;
    }

    fn parseStringRaw(self: *Parser) ?[]const u8 {
        if (self.next() != '"') {
            self.setError("expected string", .{});
            return null;
        }
        var buf: std.ArrayList(u8) = .empty;
        while (true) {
            if (self.pos >= self.src.len) {
                self.setError("unterminated string", .{});
                return null;
            }
            const ch = self.next();
            if (ch == '"') {
                return buf.toOwnedSlice(self.gpa) catch {
                    self.setError("out of memory", .{});
                    return null;
                };
            }
            if (ch < 0x20) {
                self.setError("control character in string", .{});
                return null;
            }
            if (ch == '\\') {
                if (self.pos >= self.src.len) {
                    self.setError("unterminated escape", .{});
                    return null;
                }
                const esc = self.next();
                const mapped: ?u8 = switch (esc) {
                    '"', '\\', '/' => esc,
                    'b' => 0x08,
                    'f' => 0x0c,
                    'n' => '\n',
                    'r' => '\r',
                    't' => '\t',
                    'u' => blk: {
                        if (!self.parseUnicodeEscape(&buf)) return null;
                        break :blk null;
                    },
                    else => {
                        self.setError("invalid escape sequence", .{});
                        return null;
                    },
                };
                if (mapped) |b| {
                    buf.append(self.gpa, b) catch {
                        self.setError("out of memory", .{});
                        return null;
                    };
                }
                continue;
            }
            buf.append(self.gpa, ch) catch {
                self.setError("out of memory", .{});
                return null;
            };
        }
    }

    fn parseLiteral(self: *Parser, lit: []const u8) bool {
        for (lit) |ch| {
            if (self.peek() != ch) {
                self.setError("expected {s}", .{lit});
                return false;
            }
            _ = self.next();
        }
        return true;
    }

    fn allocVal(self: *Parser, val: JsonValue) ?*JsonValue {
        const ptr = self.gpa.create(JsonValue) catch {
            self.setError("out of memory", .{});
            return null;
        };
        ptr.* = val;
        return ptr;
    }

    fn parseNumber(self: *Parser) ?*JsonValue {
        const start = self.pos;
        if (self.peek() == '-') _ = self.next();
        if (self.peek() == '0') {
            _ = self.next();
        } else if (self.peek() >= '1' and self.peek() <= '9') {
            while (self.peek() >= '0' and self.peek() <= '9') _ = self.next();
        } else {
            self.setError("invalid number", .{});
            return null;
        }
        if (self.peek() == '.') {
            _ = self.next();
            if (self.peek() < '0' or self.peek() > '9') {
                self.setError("invalid number", .{});
                return null;
            }
            while (self.peek() >= '0' and self.peek() <= '9') _ = self.next();
        }
        if (self.peek() == 'e' or self.peek() == 'E') {
            _ = self.next();
            if (self.peek() == '+' or self.peek() == '-') _ = self.next();
            if (self.peek() < '0' or self.peek() > '9') {
                self.setError("invalid number", .{});
                return null;
            }
            while (self.peek() >= '0' and self.peek() <= '9') _ = self.next();
        }
        const dup = self.gpa.dupe(u8, self.src[start..self.pos]) catch {
            self.setError("out of memory", .{});
            return null;
        };
        return self.allocVal(.{ .number = dup });
    }

    fn parseObject(self: *Parser) ?*JsonValue {
        if (self.depth >= max_json_depth) {
            self.setError("JSON nesting too deep", .{});
            return null;
        }
        if (self.next() != '{') {
            self.setError("expected object", .{});
            return null;
        }
        self.depth += 1;
        defer self.depth -= 1;

        var members: std.ArrayList(JsonMember) = .empty;
        if (!self.skipWsComments()) return null;
        if (self.peek() == '}') {
            _ = self.next();
            return self.allocVal(.{ .object = &.{} });
        }

        while (true) {
            if (self.peek() != '"') {
                self.setError("expected object key", .{});
                return null;
            }
            const key = self.parseStringRaw() orelse return null;
            for (members.items) |m| {
                if (std.mem.eql(u8, m.key, key)) {
                    self.setError("duplicate key '{s}'", .{key});
                    return null;
                }
            }
            if (!self.skipWsComments()) return null;
            if (self.next() != ':') {
                self.setError("expected ':' after object key", .{});
                return null;
            }
            if (!self.skipWsComments()) return null;
            const val = self.parseValue() orelse return null;
            members.append(self.gpa, .{ .key = key, .value = val }) catch {
                self.setError("out of memory", .{});
                return null;
            };
            if (!self.skipWsComments()) return null;
            if (self.peek() == ',') {
                _ = self.next();
                if (!self.skipWsComments()) return null;
                if (self.peek() == '}') {
                    _ = self.next();
                    break;
                }
                continue;
            }
            if (self.peek() == '}') {
                _ = self.next();
                break;
            }
            self.setError("expected ',' or '}}'", .{});
            return null;
        }
        const slice = members.toOwnedSlice(self.gpa) catch {
            self.setError("out of memory", .{});
            return null;
        };
        return self.allocVal(.{ .object = slice });
    }

    fn parseArray(self: *Parser) ?*JsonValue {
        if (self.depth >= max_json_depth) {
            self.setError("JSON nesting too deep", .{});
            return null;
        }
        if (self.next() != '[') {
            self.setError("expected array", .{});
            return null;
        }
        self.depth += 1;
        defer self.depth -= 1;

        var items: std.ArrayList(*JsonValue) = .empty;
        if (!self.skipWsComments()) return null;
        if (self.peek() == ']') {
            _ = self.next();
            return self.allocVal(.{ .array = &.{} });
        }

        while (true) {
            const val = self.parseValue() orelse return null;
            items.append(self.gpa, val) catch {
                self.setError("out of memory", .{});
                return null;
            };
            if (!self.skipWsComments()) return null;
            if (self.peek() == ',') {
                _ = self.next();
                if (!self.skipWsComments()) return null;
                if (self.peek() == ']') {
                    _ = self.next();
                    break;
                }
                continue;
            }
            if (self.peek() == ']') {
                _ = self.next();
                break;
            }
            self.setError("expected ',' or ']'", .{});
            return null;
        }
        const slice = items.toOwnedSlice(self.gpa) catch {
            self.setError("out of memory", .{});
            return null;
        };
        return self.allocVal(.{ .array = slice });
    }

    fn parseValue(self: *Parser) ?*JsonValue {
        if (!self.skipWsComments()) return null;
        const ch = self.peek();
        if (ch == '"') {
            const s = self.parseStringRaw() orelse return null;
            return self.allocVal(.{ .string = s });
        }
        if (ch == '{') return self.parseObject();
        if (ch == '[') return self.parseArray();
        if (ch == 't') {
            if (!self.parseLiteral("true")) return null;
            return self.allocVal(.{ .boolean = true });
        }
        if (ch == 'f') {
            if (!self.parseLiteral("false")) return null;
            return self.allocVal(.{ .boolean = false });
        }
        if (ch == 'n') {
            if (!self.parseLiteral("null")) return null;
            return self.allocVal(.null_val);
        }
        if (ch == '-' or (ch >= '0' and ch <= '9')) return self.parseNumber();
        self.setError("expected value", .{});
        return null;
    }
};

fn jsonParse(gpa: std.mem.Allocator, path: []const u8, src: []const u8, err: []u8) ?*JsonValue {
    var parser = Parser{
        .gpa = gpa,
        .path = path,
        .src = src,
        .err = err,
    };
    if (src.len >= 3 and src[0] == 0xEF and src[1] == 0xBB and src[2] == 0xBF) {
        parser.pos = 3;
    }
    const root = parser.parseValue() orelse return null;
    if (!parser.skipWsComments()) return null;
    if (parser.pos < parser.src.len) {
        parser.setError("unexpected trailing content", .{});
        return null;
    }
    return root;
}

fn validateKeys(val: *const JsonValue, allowed: []const []const u8, ctx: []const u8, path: []const u8, err: []u8) bool {
    const members = switch (val.*) {
        .object => |m| m,
        else => return false,
    };
    for (members) |m| {
        var ok = false;
        for (allowed) |a| {
            if (std.mem.eql(u8, m.key, a)) {
                ok = true;
                break;
            }
        }
        if (!ok) {
            configError(err, path, "unknown {s} key '{s}'", .{ ctx, m.key });
            return false;
        }
    }
    return true;
}

fn copyStringField(dst: []u8, src: []const u8, field: []const u8, path: []const u8, err: []u8) bool {
    if (src.len >= dst.len) {
        configError(err, path, "'{s}' is too long", .{field});
        return false;
    }
    types.copyZ(dst, src);
    return true;
}

fn expectString(val: *const JsonValue, field: []const u8, path: []const u8, err: []u8) ?[]const u8 {
    return switch (val.*) {
        .string => |s| s,
        else => {
            configError(err, path, "'{s}' must be a string", .{field});
            return null;
        },
    };
}

fn expectBool(val: *const JsonValue, field: []const u8, path: []const u8, err: []u8) ?bool {
    return switch (val.*) {
        .boolean => |b| b,
        else => {
            configError(err, path, "'{s}' must be a boolean", .{field});
            return null;
        },
    };
}

fn expectNumber(val: *const JsonValue, field: []const u8, path: []const u8, err: []u8) ?f64 {
    const num_s = switch (val.*) {
        .number => |s| s,
        else => {
            configError(err, path, "'{s}' must be a number", .{field});
            return null;
        },
    };
    const v = std.fmt.parseFloat(f64, num_s) catch {
        configError(err, path, "'{s}' is not a valid number", .{field});
        return null;
    };
    if (!std.math.isFinite(v)) {
        configError(err, path, "'{s}' is not a valid number", .{field});
        return null;
    }
    return v;
}

fn copyColorField(dst: []u8, src: []const u8, field: []const u8, allow_empty: bool, path: []const u8, err: []u8) bool {
    var tmp: [32]u8 = undefined;
    const valid = if (src.len == 0) allow_empty else color.resolve(src, "36", &tmp);
    if (!valid) {
        configError(err, path, "'{s}' has invalid color '{s}'", .{ field, src });
        return false;
    }
    return copyStringField(dst, src, field, path, err);
}

pub fn moduleFromName(name: []const u8) ?types.Module {
    if (std.mem.eql(u8, name, "os")) return .os;
    if (std.mem.eql(u8, name, "kernel")) return .kernel;
    if (std.mem.eql(u8, name, "init")) return .init;
    if (std.mem.eql(u8, name, "uptime")) return .uptime;
    if (std.mem.eql(u8, name, "host")) return .host;
    if (std.mem.eql(u8, name, "shell")) return .shell;
    if (std.mem.eql(u8, name, "wm") or std.mem.eql(u8, name, "dewm") or std.mem.eql(u8, name, "wm/de")) return .dewm;
    if (std.mem.eql(u8, name, "term") or std.mem.eql(u8, name, "terminal")) return .term;
    if (std.mem.eql(u8, name, "cpu")) return .cpu;
    if (std.mem.eql(u8, name, "gpu")) return .gpu;
    if (std.mem.eql(u8, name, "memory")) return .memory;
    if (std.mem.eql(u8, name, "swap")) return .swap;
    if (std.mem.eql(u8, name, "disk")) return .disk;
    if (std.mem.eql(u8, name, "packages") or std.mem.eql(u8, name, "pkgs")) return .packages;
    if (std.mem.eql(u8, name, "display")) return .display;
    if (std.mem.eql(u8, name, "locale") or std.mem.eql(u8, name, "lang")) return .locale;
    if (std.mem.eql(u8, name, "local_ip") or std.mem.eql(u8, name, "local-ip") or std.mem.eql(u8, name, "ip")) return .local_ip;
    if (std.mem.eql(u8, name, "battery") or std.mem.eql(u8, name, "bat")) return .battery;
    if (std.mem.eql(u8, name, "media") or std.mem.eql(u8, name, "player") or std.mem.eql(u8, name, "song") or std.mem.eql(u8, name, "music")) return .media;
    return null;
}

fn enableModule(settings: *types.Settings, module: types.Module, path: []const u8, err: []u8) bool {
    settings.module_enabled[@intCast(@backingInt(module))] = true;
    for (0..settings.module_count) |i| {
        if (settings.module_order[i] == module) return true;
    }
    if (settings.module_count >= types.max_modules) {
        configError(err, path, "too many modules", .{});
        return false;
    }
    settings.module_order[settings.module_count] = module;
    settings.module_count += 1;
    return true;
}

fn clearModules(settings: *types.Settings) void {
    settings.module_enabled = @splat(false);
    settings.module_count = 0;
}

fn appendModuleEntry(settings: *types.Settings, module: types.Module, path: []const u8, err: []u8) bool {
    if (settings.entry_count >= types.max_module_entries) {
        configError(err, path, "too many entries", .{});
        return false;
    }
    const idx = settings.entry_count;
    settings.entry_count += 1;
    settings.entries[idx] = std.mem.zeroes(types.ModuleEntry);
    settings.entries[idx].kind = .module;
    settings.entries[idx].module = module;
    settings.entries[idx].enabled = true;
    return true;
}

fn appendColorsEntry(settings: *types.Settings, enabled: bool, path: []const u8, err: []u8) bool {
    if (settings.entry_count >= types.max_module_entries) {
        configError(err, path, "too many entries", .{});
        return false;
    }
    const idx = settings.entry_count;
    settings.entry_count += 1;
    settings.entries[idx] = std.mem.zeroes(types.ModuleEntry);
    settings.entries[idx].kind = .colors;
    settings.entries[idx].enabled = enabled;
    return true;
}

pub fn applyModulesCsv(gpa: std.mem.Allocator, settings: *types.Settings, csv: []const u8, err: []u8) bool {
    const next = gpa.create(types.Settings) catch {
        configError(err, "", "out of memory", .{});
        return false;
    };
    defer gpa.destroy(next);
    next.* = settings.*;
    clearModules(next);
    next.entry_count = 0;

    var seen: [types.Module.count]bool = @splat(false);
    var seen_colors = false;

    var it = std.mem.splitScalar(u8, csv, ',');
    while (it.next()) |raw_part| {
        const part = std.mem.trim(u8, raw_part, " \t\r\n");
        if (part.len == 0) {
            configError(err, "", "empty modules entry", .{});
            return false;
        }
        if (std.mem.eql(u8, part, "colors")) {
            if (seen_colors) {
                configError(err, "", "duplicate modules entry 'colors'", .{});
                return false;
            }
            seen_colors = true;
            if (!appendColorsEntry(next, true, "", err)) return false;
            continue;
        }
        const mod = moduleFromName(part) orelse {
            configError(err, "", "unknown module '{s}'", .{part});
            return false;
        };
        const midx: usize = @intCast(@backingInt(mod));
        if (seen[midx]) {
            configError(err, "", "duplicate module '{s}'", .{part});
            return false;
        }
        seen[midx] = true;
        if (!enableModule(next, mod, "", err) or !appendModuleEntry(next, mod, "", err)) return false;
    }

    if (next.entry_count == 0) {
        configError(err, "", "modules list is empty", .{});
        return false;
    }
    settings.* = next.*;
    return true;
}

fn applyModules(settings: *types.Settings, val: *const JsonValue, emit_entries: bool, path: []const u8, err: []u8) bool {
    const items = switch (val.*) {
        .array => |a| a,
        else => {
            configError(err, path, "'modules' must be an array", .{});
            return false;
        },
    };
    var seen: [types.Module.count]bool = @splat(false);
    var seen_colors = false;
    clearModules(settings);
    if (emit_entries) settings.entry_count = 0;

    for (items) |item| {
        const name = switch (item.*) {
            .string => |s| s,
            else => {
                configError(err, path, "'modules' entries must be strings", .{});
                return false;
            },
        };
        if (std.mem.eql(u8, name, "colors")) {
            if (seen_colors) {
                configError(err, path, "duplicate modules entry 'colors'", .{});
                return false;
            }
            seen_colors = true;
            if (emit_entries and !appendColorsEntry(settings, true, path, err)) return false;
            continue;
        }
        const mod = moduleFromName(name) orelse {
            configError(err, path, "unknown module '{s}'", .{name});
            return false;
        };
        const midx: usize = @intCast(@backingInt(mod));
        if (seen[midx]) {
            configError(err, path, "duplicate module '{s}'", .{name});
            return false;
        }
        seen[midx] = true;
        if (!enableModule(settings, mod, path, err)) return false;
        if (emit_entries and !appendModuleEntry(settings, mod, path, err)) return false;
    }
    return true;
}

fn applyColors(settings: *types.Settings, val: *const JsonValue, path: []const u8, err: []u8) bool {
    if (val.* != .object) {
        configError(err, path, "'colors' must be an object", .{});
        return false;
    }
    const allowed = [_][]const u8{ "key", "value", "header", "border", "custom", "logo" };
    if (!validateKeys(val, &allowed, "colors", path, err)) return false;

    const specs = [_]struct { key: []const u8, field: []const u8, dst: *[32]u8, allow_empty: bool }{
        .{ .key = "key", .field = "colors.key", .dst = &settings.key_color_spec, .allow_empty = false },
        .{ .key = "value", .field = "colors.value", .dst = &settings.value_color_spec, .allow_empty = true },
        .{ .key = "header", .field = "colors.header", .dst = &settings.header_color_spec, .allow_empty = true },
        .{ .key = "border", .field = "colors.border", .dst = &settings.border_color_spec, .allow_empty = true },
        .{ .key = "custom", .field = "colors.custom", .dst = &settings.custom_color_spec, .allow_empty = true },
        .{ .key = "logo", .field = "colors.logo", .dst = &settings.logo_color_spec, .allow_empty = true },
    };
    for (specs) |sp| {
        if (val.objectGet(sp.key)) |f| {
            const s = expectString(f, sp.field, path, err) orelse return false;
            if (!copyColorField(sp.dst, s, sp.field, sp.allow_empty, path, err)) return false;
        }
    }
    return true;
}

fn applyDisk(settings: *types.Settings, val: *const JsonValue, path: []const u8, err: []u8) bool {
    if (val.* != .object) {
        configError(err, path, "'disk' must be an object", .{});
        return false;
    }
    const allowed = [_][]const u8{ "all", "showFs", "mounts" };
    if (!validateKeys(val, &allowed, "disk", path, err)) return false;

    if (val.objectGet("all")) |f| {
        settings.disk_all = expectBool(f, "disk.all", path, err) orelse return false;
    }
    if (val.objectGet("showFs")) |f| {
        settings.disk_show_fs = expectBool(f, "disk.showFs", path, err) orelse return false;
    }
    if (val.objectGet("mounts")) |f| {
        const items = switch (f.*) {
            .array => |a| a,
            else => {
                configError(err, path, "'disk.mounts' must be an array", .{});
                return false;
            },
        };
        if (items.len > types.max_disk_filters) {
            configError(err, path, "too many disk mounts", .{});
            return false;
        }
        settings.disk_mount_filter_count = 0;
        for (items) |item| {
            const mnt = expectString(item, "disk.mounts[]", path, err) orelse return false;
            if (!copyStringField(&settings.disk_mount_filter[settings.disk_mount_filter_count], mnt, "disk.mounts[]", path, err))
                return false;
            settings.disk_mount_filter_count += 1;
        }
    }
    return true;
}

fn checkRange(val: *const JsonValue, field: []const u8, lo: f64, hi: f64, whole: bool, path: []const u8, err: []u8) ?f64 {
    const n = expectNumber(val, field, path, err) orelse return null;
    if (n < lo or n > hi) {
        configError(err, path, "'{s}' must be between {d} and {d}", .{ field, lo, hi });
        return null;
    }
    if (whole and n != @trunc(n)) {
        configError(err, path, "'{s}' must be a whole number", .{field});
        return null;
    }
    return n;
}

fn applySpin(settings: *types.Settings, val: *const JsonValue, path: []const u8, err: []u8) bool {
    if (val.* != .object) {
        configError(err, path, "'spin' must be an object", .{});
        return false;
    }
    const allowed = [_][]const u8{
        "enabled", "axis", "light", "shade", "speed", "size", "depth", "height", "frames", "fps", "chars",
    };
    if (!validateKeys(val, &allowed, "spin", path, err)) return false;

    if (val.objectGet("enabled")) |f| {
        settings.spin.enabled = expectBool(f, "spin.enabled", path, err) orelse return false;
    }
    if (val.objectGet("axis")) |f| {
        const s = expectString(f, "spin.axis", path, err) orelse return false;
        settings.spin.axis = types.SpinAxis.parse(s) orelse {
            configError(err, path, "unknown spin axis '{s}'", .{s});
            return false;
        };
    }
    if (val.objectGet("light")) |f| {
        const s = expectString(f, "spin.light", path, err) orelse return false;
        settings.spin.light = types.SpinLight.parse(s) orelse {
            configError(err, path, "unknown spin light '{s}'", .{s});
            return false;
        };
    }
    if (val.objectGet("shade")) |f| {
        const s = expectString(f, "spin.shade", path, err) orelse return false;
        settings.spin.shade = types.SpinShade.parse(s) orelse {
            configError(err, path, "unknown spin shade '{s}'", .{s});
            return false;
        };
    }
    if (val.objectGet("chars")) |f| {
        const s = expectString(f, "spin.chars", path, err) orelse return false;
        if (s.len == 0) {
            configError(err, path, "'spin.chars' must not be empty", .{});
            return false;
        }
        if (!copyStringField(&settings.spin.ramp, s, "spin.chars", path, err)) return false;
    }
    if (val.objectGet("speed")) |f| {
        settings.spin.speed = @floatCast(checkRange(f, "spin.speed", 0.05, 20.0, false, path, err) orelse return false);
    }
    if (val.objectGet("size")) |f| {
        settings.spin.size = @floatCast(checkRange(f, "spin.size", 0.5, 5.0, false, path, err) orelse return false);
    }
    if (val.objectGet("depth")) |f| {
        settings.spin.depth = @floatCast(checkRange(f, "spin.depth", 0.0, 10.0, false, path, err) orelse return false);
    }
    if (val.objectGet("height")) |f| {
        settings.spin.height = @intFromFloat(checkRange(f, "spin.height", 0.0, 200.0, true, path, err) orelse return false);
    }
    if (val.objectGet("frames")) |f| {
        settings.spin.frames = @intFromFloat(checkRange(f, "spin.frames", 0.0, 1e9, true, path, err) orelse return false);
    }
    if (val.objectGet("fps")) |f| {
        settings.spin.fps = @intFromFloat(checkRange(f, "spin.fps", 1.0, 120.0, true, path, err) orelse return false);
    }
    return true;
}

pub fn gitModuleFromName(raw: []const u8) ?types.GitModule {
    var buf: [32]u8 = undefined;
    if (raw.len == 0 or raw.len > buf.len) return null;
    for (raw, 0..) |ch, i| {
        buf[i] = if (ch >= 'A' and ch <= 'Z') ch + 32 else ch;
    }
    const low = buf[0..raw.len];
    const map = [_]struct { []const u8, types.GitModule }{
        .{ "project", .project },
        .{ "version", .version },
        .{ "created", .created },
        .{ "updated", .updated },
        .{ "last-change", .updated },
        .{ "last_change", .updated },
        .{ "languages", .languages },
        .{ "langs", .languages },
        .{ "deps", .deps },
        .{ "frameworks", .deps },
        .{ "build", .build },
        .{ "pkg-manager", .build },
        .{ "pkg_manager", .build },
        .{ "ci", .ci },
        .{ "ci-cd", .ci },
        .{ "ci_cd", .ci },
        .{ "docker", .docker },
        .{ "python", .python },
        .{ "python-env", .python },
        .{ "python_env", .python },
        .{ "authors", .authors },
        .{ "pending", .pending },
        .{ "contributors", .contributors },
        .{ "repo", .repo },
        .{ "commits", .commits },
        .{ "loc", .loc },
        .{ "size", .size },
        .{ "license", .license },
        .{ "activity", .activity },
        .{ "heatmap", .activity },
        .{ "graph", .activity },
        .{ "contributions", .activity },
    };
    for (map) |m| {
        if (std.mem.eql(u8, low, m[0])) return m[1];
    }
    return null;
}

pub fn applyGitModulesCsv(settings: *types.Settings, csv: []const u8, err: []u8) bool {
    var seen: [types.GitModule.count]bool = @splat(false);
    settings.git.module_count = 0;
    settings.git.module_enabled = @splat(false);
    settings.git.modules_custom = true;

    var it = std.mem.splitScalar(u8, csv, ',');
    while (it.next()) |raw| {
        const tok = std.mem.trim(u8, raw, " \t\r\n");
        if (tok.len == 0) continue;
        const mod = gitModuleFromName(tok) orelse {
            configError(err, "", "unknown git module '{s}'", .{tok});
            return false;
        };
        const midx: usize = @intCast(@backingInt(mod));
        if (seen[midx]) {
            configError(err, "", "duplicate git module '{s}'", .{tok});
            return false;
        }
        seen[midx] = true;
        if (settings.git.module_count >= types.max_modules) {
            configError(err, "", "too many git modules", .{});
            return false;
        }
        settings.git.module_order[settings.git.module_count] = mod;
        settings.git.module_count += 1;
        settings.git.module_enabled[midx] = true;
    }
    if (settings.git.module_count == 0) {
        configError(err, "", "no git modules specified", .{});
        return false;
    }
    return true;
}

fn applyGitConfig(settings: *types.Settings, val: *const JsonValue, path: []const u8, err: []u8) bool {
    if (val.* != .object) {
        configError(err, path, "'git' must be an object", .{});
        return false;
    }
    const allowed = [_][]const u8{
        "modules", "maxCommits", "maxAuthors", "maxLanguages", "maxDeps", "barWidth", "locBreakdown",
    };
    if (!validateKeys(val, &allowed, "git", path, err)) return false;

    if (val.objectGet("modules")) |f| {
        const items = switch (f.*) {
            .array => |a| a,
            else => {
                configError(err, path, "'git.modules' must be an array", .{});
                return false;
            },
        };
        var seen: [types.GitModule.count]bool = @splat(false);
        settings.git.module_count = 0;
        settings.git.module_enabled = @splat(false);
        settings.git.modules_custom = true;
        for (items) |item| {
            const name = expectString(item, "git.modules[]", path, err) orelse return false;
            const mod = gitModuleFromName(name) orelse {
                configError(err, path, "unknown git module '{s}'", .{name});
                return false;
            };
            const midx: usize = @intCast(@backingInt(mod));
            if (seen[midx]) {
                configError(err, path, "duplicate git module '{s}'", .{name});
                return false;
            }
            seen[midx] = true;
            if (settings.git.module_count >= types.max_modules) {
                configError(err, path, "too many git modules", .{});
                return false;
            }
            settings.git.module_order[settings.git.module_count] = mod;
            settings.git.module_count += 1;
            settings.git.module_enabled[midx] = true;
        }
    }
    if (val.objectGet("maxCommits")) |f| {
        settings.git.max_commits = @intFromFloat(checkRange(f, "git.maxCommits", 1.0, 1_000_000.0, true, path, err) orelse return false);
    }
    if (val.objectGet("maxAuthors")) |f| {
        settings.git.max_authors = @intFromFloat(checkRange(f, "git.maxAuthors", 1.0, 50.0, true, path, err) orelse return false);
    }
    if (val.objectGet("maxLanguages")) |f| {
        settings.git.max_languages = @intFromFloat(checkRange(f, "git.maxLanguages", 1.0, 20.0, true, path, err) orelse return false);
    }
    if (val.objectGet("maxDeps")) |f| {
        settings.git.max_deps = @intFromFloat(checkRange(f, "git.maxDeps", 1.0, 100.0, true, path, err) orelse return false);
    }
    if (val.objectGet("barWidth")) |f| {
        settings.git.bar_width = @intFromFloat(checkRange(f, "git.barWidth", 5.0, 80.0, true, path, err) orelse return false);
    }
    if (val.objectGet("locBreakdown")) |f| {
        settings.git.loc_breakdown = expectBool(f, "git.locBreakdown", path, err) orelse return false;
        settings.git.loc_breakdown_set = true;
    }
    return true;
}

fn appendEntryFromObject(settings: *types.Settings, entry: *const JsonValue, path: []const u8, err: []u8) bool {
    if (entry.* != .object) {
        configError(err, path, "'entries' items must be objects", .{});
        return false;
    }
    const allowed = [_][]const u8{
        "module", "break", "separator", "custom", "colors", "enabled", "key", "keyColor", "format",
    };
    if (!validateKeys(entry, &allowed, "entry", path, err)) return false;

    var sel_count: usize = 0;
    if (entry.objectGet("module") != null) sel_count += 1;
    if (entry.objectGet("break") != null) sel_count += 1;
    if (entry.objectGet("separator") != null) sel_count += 1;
    if (entry.objectGet("custom") != null) sel_count += 1;
    if (entry.objectGet("colors") != null) sel_count += 1;
    if (sel_count != 1) {
        configError(err, path, "each entry must set exactly one of module, break, separator, custom, or colors", .{});
        return false;
    }

    var enabled = true;
    if (entry.objectGet("enabled")) |f| {
        enabled = expectBool(f, "entry.enabled", path, err) orelse return false;
    }
    if (settings.entry_count >= types.max_module_entries) {
        configError(err, path, "too many entries", .{});
        return false;
    }

    const idx = settings.entry_count;
    settings.entry_count += 1;
    settings.entries[idx] = std.mem.zeroes(types.ModuleEntry);
    settings.entries[idx].enabled = enabled;

    if (entry.objectGet("module")) |f| {
        const s = expectString(f, "entry.module", path, err) orelse return false;
        const mod = moduleFromName(s) orelse {
            configError(err, path, "unknown module '{s}'", .{s});
            return false;
        };
        settings.entries[idx].kind = .module;
        settings.entries[idx].module = mod;
        if (enabled and !enableModule(settings, mod, path, err)) return false;

        if (entry.objectGet("key")) |kf| {
            const ks = expectString(kf, "entry.key", path, err) orelse return false;
            if (!copyStringField(&settings.entries[idx].key, ks, "entry.key", path, err)) return false;
            settings.entries[idx].key_set = true;
        }
        if (entry.objectGet("keyColor")) |kcf| {
            const kcs = expectString(kcf, "entry.keyColor", path, err) orelse return false;
            if (!copyColorField(&settings.entries[idx].key_color, kcs, "entry.keyColor", false, path, err)) return false;
            settings.entries[idx].key_color_set = true;
        }
        if (entry.objectGet("format")) |ff| {
            const fs = expectString(ff, "entry.format", path, err) orelse return false;
            if (!copyStringField(&settings.entries[idx].format, fs, "entry.format", path, err)) return false;
            settings.entries[idx].format_set = true;
        }
        return true;
    }

    if (entry.objectGet("key") != null or entry.objectGet("keyColor") != null or entry.objectGet("format") != null) {
        configError(err, path, "entry key, keyColor, and format are only valid for module entries", .{});
        return false;
    }

    if (entry.objectGet("break")) |f| {
        const b = expectBool(f, "entry.break", path, err) orelse return false;
        if (!b) {
            configError(err, path, "'entry.break' must be true", .{});
            return false;
        }
        settings.entries[idx].kind = .@"break";
        return true;
    }
    if (entry.objectGet("separator")) |f| {
        const s = expectString(f, "entry.separator", path, err) orelse return false;
        if (!copyStringField(&settings.entries[idx].text, s, "entry.separator", path, err)) return false;
        settings.entries[idx].kind = .separator;
        return true;
    }
    if (entry.objectGet("custom")) |f| {
        const s = expectString(f, "entry.custom", path, err) orelse return false;
        if (!copyStringField(&settings.entries[idx].text, s, "entry.custom", path, err)) return false;
        settings.entries[idx].kind = .custom;
        return true;
    }
    if (entry.objectGet("colors")) |f| {
        const b = expectBool(f, "entry.colors", path, err) orelse return false;
        if (!b) {
            configError(err, path, "'entry.colors' must be true", .{});
            return false;
        }
        settings.entries[idx].kind = .colors;
        return true;
    }

    configError(err, path, "invalid entry", .{});
    return false;
}

fn applyEntries(settings: *types.Settings, val: *const JsonValue, modules_present: bool, path: []const u8, err: []u8) bool {
    const items = switch (val.*) {
        .array => |a| a,
        else => {
            configError(err, path, "'entries' must be an array", .{});
            return false;
        },
    };
    if (!modules_present) clearModules(settings);
    settings.entry_count = 0;
    for (items) |item| {
        if (!appendEntryFromObject(settings, item, path, err)) return false;
    }
    return true;
}

pub fn loadConfigFromSlice(
    gpa: std.mem.Allocator,
    settings: *types.Settings,
    path: []const u8,
    src: []const u8,
    err: []u8,
) bool {
    if (err.len > 0) err[0] = 0;

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();

    const root = jsonParse(arena.allocator(), path, src, err) orelse return false;
    if (root.* != .object) {
        configError(err, path, "root value must be an object", .{});
        return false;
    }
    const top_allowed = [_][]const u8{
        "template", "logo",   "obj",     "header",  "ansi", "perf", "separator",
        "asciiDir", "colors", "modules", "entries", "disk", "spin", "git",
        "uwu",      "fire",   "qr",
    };
    if (!validateKeys(root, &top_allowed, "top-level", path, err)) return false;

    const next = arena.allocator().create(types.Settings) catch {
        configError(err, path, "out of memory", .{});
        return false;
    };
    next.* = settings.*;

    if (root.objectGet("template")) |f| {
        const tname = expectString(f, "template", path, err) orelse return false;
        if (std.mem.eql(u8, tname, "default")) {
            types.applyTemplate(next, .default);
            types.applyGitTemplate(next, .default);
        } else if (std.mem.eql(u8, tname, "mini")) {
            types.applyTemplate(next, .mini);
            types.applyGitTemplate(next, .mini);
        } else {
            configError(err, path, "unknown template '{s}'", .{tname});
            return false;
        }
    }
    if (root.objectGet("logo")) |f| {
        const s = expectString(f, "logo", path, err) orelse return false;
        if (!copyStringField(&next.logo, s, "logo", path, err)) return false;
        next.show_logo = !std.mem.eql(u8, s, "none");
    }
    if (root.objectGet("obj")) |f| {
        const s = expectString(f, "obj", path, err) orelse return false;
        if (!copyStringField(&next.spin.obj_path, s, "obj", path, err)) return false;
    }
    if (root.objectGet("header")) |f| {
        next.show_header = expectBool(f, "header", path, err) orelse return false;
    }
    if (root.objectGet("ansi")) |f| {
        next.show_ansi = expectBool(f, "ansi", path, err) orelse return false;
    }
    if (root.objectGet("perf")) |f| {
        next.show_perf = expectBool(f, "perf", path, err) orelse return false;
    }
    if (root.objectGet("separator")) |f| {
        const s = expectString(f, "separator", path, err) orelse return false;
        if (!copyStringField(&next.separator, s, "separator", path, err)) return false;
    }
    if (root.objectGet("asciiDir")) |f| {
        const s = expectString(f, "asciiDir", path, err) orelse return false;
        if (!copyStringField(&next.ascii_dir, s, "asciiDir", path, err)) return false;
    }
    if (root.objectGet("colors")) |f| {
        if (!applyColors(next, f, path, err)) return false;
    }
    if (root.objectGet("disk")) |f| {
        if (!applyDisk(next, f, path, err)) return false;
    }
    if (root.objectGet("spin")) |f| {
        if (!applySpin(next, f, path, err)) return false;
    }
    if (root.objectGet("git")) |f| {
        if (!applyGitConfig(next, f, path, err)) return false;
    }
    if (root.objectGet("uwu")) |f| {
        next.uwu = expectBool(f, "uwu", path, err) orelse return false;
    }
    if (root.objectGet("fire")) |f| {
        next.fire = expectBool(f, "fire", path, err) orelse return false;
    }
    if (root.objectGet("qr")) |f| {
        switch (f.*) {
            .boolean => |b| next.qr_enabled = b,
            .string => |s| {
                if (s.len > 0) {
                    next.qr_enabled = true;
                    if (!copyStringField(&next.qr_text, s, "qr", path, err)) return false;
                } else {
                    next.qr_enabled = false;
                }
            },
            else => {
                configError(err, path, "'qr' must be a boolean or string", .{});
                return false;
            },
        }
    }

    const modules_present = root.objectGet("modules") != null;
    const entries_present = root.objectGet("entries") != null;
    if (root.objectGet("modules")) |f| {
        if (!applyModules(next, f, !entries_present, path, err)) return false;
    }
    if (root.objectGet("entries")) |f| {
        if (!applyEntries(next, f, modules_present, path, err)) return false;
    }

    settings.* = next.*;
    return true;
}

pub fn loadConfig(gpa: std.mem.Allocator, settings: *types.Settings, path: []const u8, err: []u8) bool {
    if (err.len > 0) err[0] = 0;
    var zpath_buf: [types.max_path]u8 = undefined;
    if (path.len == 0 or path.len >= zpath_buf.len) {
        configError(err, path, "invalid arguments", .{});
        return false;
    }
    @memcpy(zpath_buf[0..path.len], path);
    zpath_buf[path.len] = 0;
    const zpath: [*:0]const u8 = zpath_buf[0..path.len :0];

    if (builtin.os.tag == .linux) {
        var stx: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zpath, 0, .{ .TYPE = true }, &stx)) == .SUCCESS) {
            if ((stx.mode & 0o170000) == 0o040000) {
                configError(err, path, "is a directory", .{});
                return false;
            }
        }
    }

    const fp = c.fopen(zpath, "rb") orelse {
        const msg = std.mem.span(c.strerror(std.c._errno().*));
        configError(err, path, "{s}", .{msg});
        return false;
    };
    defer _ = c.fclose(fp);

    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(gpa);
    var chunk: [4096]u8 = undefined;
    while (true) {
        const got = c.fread(&chunk, 1, chunk.len, fp);
        if (got > 0) {
            if (buf.items.len + got > max_config_size) {
                configError(err, path, "file is too large", .{});
                return false;
            }
            buf.appendSlice(gpa, chunk[0..got]) catch {
                configError(err, path, "out of memory", .{});
                return false;
            };
        }
        if (got < chunk.len) {
            if (c.ferror(fp) != 0) {
                configError(err, path, "could not read file", .{});
                return false;
            }
            break;
        }
    }
    return loadConfigFromSlice(gpa, settings, path, buf.items, err);
}

pub fn defaultConfigPath(buf: []u8) bool {
    if (buf.len == 0) return false;
    buf[0] = 0;
    if (c.getenv("XDG_CONFIG_HOME")) |p| {
        const xdg = std.mem.span(p);
        if (xdg.len > 0) {
            const s = types.bufPrintZ(buf, "{s}/shitfetch/config.jsonc", .{xdg});
            return s.len > 0 and xdg.len + "/shitfetch/config.jsonc".len < buf.len;
        }
    }
    if (builtin.os.tag == .windows) {
        if (c.getenv("APPDATA")) |p| {
            const home = std.mem.span(p);
            if (home.len > 0) {
                const s = types.bufPrintZ(buf, "{s}\\shitfetch\\config.jsonc", .{home});
                return s.len > 0 and home.len + "\\shitfetch\\config.jsonc".len < buf.len;
            }
        }
        if (c.getenv("USERPROFILE")) |p| {
            const home = std.mem.span(p);
            if (home.len > 0) {
                const s = types.bufPrintZ(buf, "{s}\\.config\\shitfetch\\config.jsonc", .{home});
                return s.len > 0 and home.len + "\\.config\\shitfetch\\config.jsonc".len < buf.len;
            }
        }
    }
    if (c.getenv("HOME")) |p| {
        const home = std.mem.span(p);
        if (home.len > 0) {
            const s = types.bufPrintZ(buf, "{s}/.config/shitfetch/config.jsonc", .{home});
            return s.len > 0 and home.len + "/.config/shitfetch/config.jsonc".len < buf.len;
        }
    }
    return false;
}

test "loadConfigFromSlice parses JSONC comments, colors, entries, and rejects bad templates" {
    var settings: types.Settings = undefined;
    types.initSettings(&settings, "/usr/local/share/shitfetch/ascii");
    var err_buf: [256]u8 = @splat(0);

    const jsonc =
        \\// line comment
        \\{
        \\  /* block comment */
        \\  "template": "mini",
        \\  "logo": "arch",
        \\  "colors": { "key": "cyan", "value": "default" },
        \\  "entries": [
        \\    { "module": "os", "key": "OS" },
        \\    { "break": true },
        \\    { "custom": "{user}@{host}" }
        \\  ]
        \\}
    ;
    try std.testing.expect(loadConfigFromSlice(std.testing.allocator, &settings, "test.jsonc", jsonc, &err_buf));
    try std.testing.expectEqual(types.Template.mini, settings.template);
    try std.testing.expectEqualStrings("arch", types.cstrSlice(&settings.logo));
    try std.testing.expectEqual(@as(usize, 3), settings.entry_count);

    try std.testing.expect(!loadConfigFromSlice(std.testing.allocator, &settings, "bad.jsonc", "{ \"template\": \"nope\" }", &err_buf));
    try std.testing.expectEqualStrings("bad.jsonc: unknown template 'nope'", types.cstrSlice(&err_buf));
}

test "loadConfigFromSlice parses git section and applyGitModulesCsv validates modules" {
    var settings: types.Settings = undefined;
    types.initSettings(&settings, "/usr/local/share/shitfetch/ascii");
    var err_buf: [256]u8 = @splat(0);

    const jsonc =
        \\{
        \\  "git": {
        \\    "modules": ["project", "languages", "loc"],
        \\    "maxCommits": 2000,
        \\    "maxAuthors": 4,
        \\    "maxLanguages": 6,
        \\    "maxDeps": 12,
        \\    "barWidth": 24,
        \\    "locBreakdown": false
        \\  }
        \\}
    ;
    try std.testing.expect(loadConfigFromSlice(std.testing.allocator, &settings, "git.jsonc", jsonc, &err_buf));
    try std.testing.expectEqual(@as(usize, 3), settings.git.module_count);
    try std.testing.expectEqual(@as(u32, 2000), settings.git.max_commits);
    try std.testing.expectEqual(@as(u32, 24), settings.git.bar_width);
    try std.testing.expect(!settings.git.loc_breakdown);

    try std.testing.expect(applyGitModulesCsv(&settings, "project,commits,loc", &err_buf));
    try std.testing.expectEqual(@as(usize, 3), settings.git.module_count);
    try std.testing.expect(!applyGitModulesCsv(&settings, "project,bogus", &err_buf));
}

test "loadConfigFromSlice parses uwu, fire, and qr options" {
    var settings: types.Settings = undefined;
    types.initSettings(&settings, "/usr/local/share/shitfetch/ascii");
    var err_buf: [256]u8 = @splat(0);

    const jsonc =
        \\{
        \\  "uwu": true,
        \\  "fire": true,
        \\  "qr": "https://ziglang.org"
        \\}
    ;
    try std.testing.expect(loadConfigFromSlice(std.testing.allocator, &settings, "fun.jsonc", jsonc, &err_buf));
    try std.testing.expect(settings.uwu);
    try std.testing.expect(settings.fire);
    try std.testing.expect(settings.qr_enabled);
    try std.testing.expectEqualStrings("https://ziglang.org", types.cstrSlice(&settings.qr_text));
}
