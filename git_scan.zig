const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const git_store = @import("git_store.zig");
const lang_ascii = @import("lang_ascii.zig");

pub const LangKind = enum {
    programming,
    markup,
    data,
    prose,
};

pub const CommentSyntax = struct {
    line: ?[]const u8 = null,
    line2: ?[]const u8 = null,
    block_start: ?[]const u8 = null,
    block_end: ?[]const u8 = null,
    nested_block: bool = false,
    strings: bool = true,
};

pub const LangDef = struct {
    name: []const u8,
    logo_key: []const u8,
    kind: LangKind,
    chip_rgb: [3]u8,
    syntax: CommentSyntax,
};

const c_style = CommentSyntax{ .line = "//", .block_start = "/*", .block_end = "*/" };
const c_style_nested = CommentSyntax{ .line = "//", .block_start = "/*", .block_end = "*/", .nested_block = true };
const hash_only = CommentSyntax{ .line = "#" };
const slash_only = CommentSyntax{ .line = "//" };
const no_comments = CommentSyntax{ .strings = false };
const xml_style = CommentSyntax{ .block_start = "<!--", .block_end = "-->", .strings = false };
const sql_style = CommentSyntax{ .line = "--", .block_start = "/*", .block_end = "*/" };
const lua_style = CommentSyntax{ .line = "--", .block_start = "--[[", .block_end = "]]" };
const haskell_style = CommentSyntax{ .line = "--", .block_start = "{-", .block_end = "-}", .nested_block = true };
const ocaml_style = CommentSyntax{ .block_start = "(*", .block_end = "*)", .nested_block = true };
const lisp_style = CommentSyntax{ .line = ";" };
const semi_no_str = CommentSyntax{ .line = ";", .strings = false };
const tex_style = CommentSyntax{ .line = "%", .strings = false };

pub const all_langs = [_]LangDef{
    .{ .name = "Zig", .logo_key = "zig", .kind = .programming, .chip_rgb = .{ 247, 164, 29 }, .syntax = slash_only },
    .{ .name = "Rust", .logo_key = "rust", .kind = .programming, .chip_rgb = .{ 222, 165, 132 }, .syntax = c_style_nested },
    .{ .name = "C", .logo_key = "c", .kind = .programming, .chip_rgb = .{ 85, 85, 255 }, .syntax = c_style },
    .{ .name = "C Header", .logo_key = "c", .kind = .programming, .chip_rgb = .{ 85, 85, 255 }, .syntax = c_style },
    .{ .name = "C++", .logo_key = "cpp", .kind = .programming, .chip_rgb = .{ 243, 75, 125 }, .syntax = c_style },
    .{ .name = "C#", .logo_key = "csharp", .kind = .programming, .chip_rgb = .{ 104, 159, 56 }, .syntax = c_style },
    .{ .name = "Go", .logo_key = "go", .kind = .programming, .chip_rgb = .{ 0, 173, 216 }, .syntax = c_style },
    .{ .name = "Python", .logo_key = "python", .kind = .programming, .chip_rgb = .{ 53, 114, 165 }, .syntax = hash_only },
    .{ .name = "JavaScript", .logo_key = "javascript", .kind = .programming, .chip_rgb = .{ 241, 224, 90 }, .syntax = c_style },
    .{ .name = "TypeScript", .logo_key = "typescript", .kind = .programming, .chip_rgb = .{ 49, 120, 198 }, .syntax = c_style },
    .{ .name = "Java", .logo_key = "java", .kind = .programming, .chip_rgb = .{ 176, 114, 25 }, .syntax = c_style },
    .{ .name = "Kotlin", .logo_key = "kotlin", .kind = .programming, .chip_rgb = .{ 169, 123, 255 }, .syntax = c_style_nested },
    .{ .name = "Swift", .logo_key = "swift", .kind = .programming, .chip_rgb = .{ 240, 81, 56 }, .syntax = c_style_nested },
    .{ .name = "Ruby", .logo_key = "ruby", .kind = .programming, .chip_rgb = .{ 204, 52, 45 }, .syntax = hash_only },
    .{ .name = "PHP", .logo_key = "php", .kind = .programming, .chip_rgb = .{ 119, 123, 180 }, .syntax = .{ .line = "//", .line2 = "#", .block_start = "/*", .block_end = "*/" } },
    .{ .name = "Lua", .logo_key = "lua", .kind = .programming, .chip_rgb = .{ 80, 130, 220 }, .syntax = lua_style },
    .{ .name = "Shell", .logo_key = "shell", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only },
    .{ .name = "Bash", .logo_key = "bash", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only },
    .{ .name = "Zsh", .logo_key = "zsh", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only },
    .{ .name = "Fish", .logo_key = "fish", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only },
    .{ .name = "Nushell", .logo_key = "nushell", .kind = .programming, .chip_rgb = .{ 78, 201, 176 }, .syntax = hash_only },
    .{ .name = "PowerShell", .logo_key = "powershell", .kind = .programming, .chip_rgb = .{ 1, 120, 212 }, .syntax = .{ .line = "#", .block_start = "<#", .block_end = "#>" } },
    .{ .name = "Nix", .logo_key = "nix", .kind = .programming, .chip_rgb = .{ 126, 126, 255 }, .syntax = .{ .line = "#", .block_start = "/*", .block_end = "*/" } },
    .{ .name = "Haskell", .logo_key = "haskell", .kind = .programming, .chip_rgb = .{ 140, 120, 200 }, .syntax = haskell_style },
    .{ .name = "OCaml", .logo_key = "ocaml", .kind = .programming, .chip_rgb = .{ 239, 122, 8 }, .syntax = ocaml_style },
    .{ .name = "Elixir", .logo_key = "elixir", .kind = .programming, .chip_rgb = .{ 160, 110, 200 }, .syntax = hash_only },
    .{ .name = "Erlang", .logo_key = "erlang", .kind = .programming, .chip_rgb = .{ 184, 57, 152 }, .syntax = tex_style },
    .{ .name = "Scala", .logo_key = "scala", .kind = .programming, .chip_rgb = .{ 220, 50, 47 }, .syntax = c_style_nested },
    .{ .name = "Dart", .logo_key = "dart", .kind = .programming, .chip_rgb = .{ 0, 180, 171 }, .syntax = c_style },
    .{ .name = "Odin", .logo_key = "odin", .kind = .programming, .chip_rgb = .{ 96, 165, 250 }, .syntax = c_style_nested },
    .{ .name = "Nim", .logo_key = "nim", .kind = .programming, .chip_rgb = .{ 255, 233, 83 }, .syntax = .{ .line = "#", .block_start = "#[", .block_end = "]#", .nested_block = true } },
    .{ .name = "Crystal", .logo_key = "crystal", .kind = .programming, .chip_rgb = .{ 200, 200, 220 }, .syntax = hash_only },
    .{ .name = "Assembly", .logo_key = "assembly", .kind = .programming, .chip_rgb = .{ 160, 160, 190 }, .syntax = semi_no_str },
    .{ .name = "HTML", .logo_key = "html", .kind = .markup, .chip_rgb = .{ 227, 76, 38 }, .syntax = xml_style },
    .{ .name = "CSS", .logo_key = "css", .kind = .markup, .chip_rgb = .{ 102, 51, 153 }, .syntax = .{ .block_start = "/*", .block_end = "*/" } },
    .{ .name = "Sass", .logo_key = "sass", .kind = .markup, .chip_rgb = .{ 205, 103, 153 }, .syntax = c_style },
    .{ .name = "SQL", .logo_key = "sql", .kind = .data, .chip_rgb = .{ 227, 140, 0 }, .syntax = sql_style },
    .{ .name = "Dockerfile", .logo_key = "dockerfile", .kind = .data, .chip_rgb = .{ 56, 152, 236 }, .syntax = hash_only },
    .{ .name = "Makefile", .logo_key = "makefile", .kind = .data, .chip_rgb = .{ 100, 160, 90 }, .syntax = hash_only },
    .{ .name = "CMake", .logo_key = "cmake", .kind = .data, .chip_rgb = .{ 218, 52, 52 }, .syntax = .{ .line = "#", .block_start = "#[[", .block_end = "]]" } },
    .{ .name = "YAML", .logo_key = "yaml", .kind = .data, .chip_rgb = .{ 203, 23, 30 }, .syntax = hash_only },
    .{ .name = "JSON", .logo_key = "json", .kind = .data, .chip_rgb = .{ 160, 160, 160 }, .syntax = no_comments },
    .{ .name = "JSONC", .logo_key = "json", .kind = .data, .chip_rgb = .{ 160, 160, 160 }, .syntax = c_style },
    .{ .name = "TOML", .logo_key = "toml", .kind = .data, .chip_rgb = .{ 156, 66, 33 }, .syntax = hash_only },
    .{ .name = "Markdown", .logo_key = "markdown", .kind = .prose, .chip_rgb = .{ 130, 160, 210 }, .syntax = xml_style },
    .{ .name = "XML", .logo_key = "xml", .kind = .data, .chip_rgb = .{ 0, 128, 128 }, .syntax = xml_style },
    .{ .name = "R", .logo_key = "r", .kind = .programming, .chip_rgb = .{ 39, 109, 195 }, .syntax = hash_only },
    .{ .name = "Julia", .logo_key = "julia", .kind = .programming, .chip_rgb = .{ 162, 112, 186 }, .syntax = .{ .line = "#", .block_start = "#=", .block_end = "=#", .nested_block = true } },
    .{ .name = "Perl", .logo_key = "perl", .kind = .programming, .chip_rgb = .{ 70, 150, 200 }, .syntax = hash_only },
    .{ .name = "Fortran", .logo_key = "fortran", .kind = .programming, .chip_rgb = .{ 115, 79, 150 }, .syntax = .{ .line = "!" } },
    .{ .name = "Clojure", .logo_key = "clojure", .kind = .programming, .chip_rgb = .{ 219, 88, 85 }, .syntax = lisp_style },
    .{ .name = "Lisp", .logo_key = "lisp", .kind = .programming, .chip_rgb = .{ 160, 140, 200 }, .syntax = lisp_style },
    .{ .name = "Solidity", .logo_key = "solidity", .kind = .programming, .chip_rgb = .{ 170, 103, 70 }, .syntax = c_style },
    .{ .name = "Verilog", .logo_key = "verilog", .kind = .programming, .chip_rgb = .{ 178, 183, 248 }, .syntax = c_style },
    .{ .name = "VHDL", .logo_key = "vhdl", .kind = .programming, .chip_rgb = .{ 173, 178, 253 }, .syntax = .{ .line = "--" } },
    .{ .name = "Svelte", .logo_key = "svelte", .kind = .markup, .chip_rgb = .{ 255, 62, 0 }, .syntax = xml_style },
    .{ .name = "Vue", .logo_key = "vue", .kind = .markup, .chip_rgb = .{ 65, 184, 131 }, .syntax = xml_style },
    .{ .name = "GraphQL", .logo_key = "graphql", .kind = .data, .chip_rgb = .{ 225, 0, 152 }, .syntax = hash_only },
    .{ .name = "Protobuf", .logo_key = "protobuf", .kind = .data, .chip_rgb = .{ 120, 170, 220 }, .syntax = c_style },
    .{ .name = "HCL", .logo_key = "hcl", .kind = .data, .chip_rgb = .{ 132, 79, 186 }, .syntax = .{ .line = "#", .line2 = "//", .block_start = "/*", .block_end = "*/" } },
    .{ .name = "F#", .logo_key = "fsharp", .kind = .programming, .chip_rgb = .{ 184, 69, 252 }, .syntax = .{ .line = "//", .block_start = "(*", .block_end = "*)", .nested_block = true } },
    .{ .name = "D", .logo_key = "d", .kind = .programming, .chip_rgb = .{ 186, 89, 94 }, .syntax = .{ .line = "//", .block_start = "/*", .block_end = "*/" } },
    .{ .name = "Pascal", .logo_key = "pascal", .kind = .programming, .chip_rgb = .{ 227, 241, 113 }, .syntax = .{ .line = "//", .block_start = "{", .block_end = "}" } },
    .{ .name = "Ada", .logo_key = "ada", .kind = .programming, .chip_rgb = .{ 2, 248, 140 }, .syntax = .{ .line = "--" } },
    .{ .name = "Groovy", .logo_key = "groovy", .kind = .programming, .chip_rgb = .{ 66, 152, 184 }, .syntax = c_style },
    .{ .name = "Objective-C", .logo_key = "objective_c", .kind = .programming, .chip_rgb = .{ 67, 142, 255 }, .syntax = c_style },
    .{ .name = "GLSL", .logo_key = "glsl", .kind = .programming, .chip_rgb = .{ 86, 134, 165 }, .syntax = c_style },
    .{ .name = "CUDA", .logo_key = "cuda", .kind = .programming, .chip_rgb = .{ 118, 185, 0 }, .syntax = c_style },
    .{ .name = "TeX", .logo_key = "tex", .kind = .markup, .chip_rgb = .{ 61, 97, 23 }, .syntax = tex_style },
    .{ .name = "Elm", .logo_key = "elm", .kind = .programming, .chip_rgb = .{ 96, 181, 204 }, .syntax = haskell_style },
    .{ .name = "PureScript", .logo_key = "purescript", .kind = .programming, .chip_rgb = .{ 120, 140, 210 }, .syntax = haskell_style },
    .{ .name = "Racket", .logo_key = "racket", .kind = .programming, .chip_rgb = .{ 159, 29, 32 }, .syntax = lisp_style },
    .{ .name = "Scheme", .logo_key = "scheme", .kind = .programming, .chip_rgb = .{ 30, 74, 236 }, .syntax = lisp_style },
    .{ .name = "WebAssembly", .logo_key = "webassembly", .kind = .programming, .chip_rgb = .{ 101, 79, 240 }, .syntax = .{ .line = ";;", .block_start = "(;", .block_end = ";)", .nested_block = true } },
    .{ .name = "Tcl", .logo_key = "tcl", .kind = .programming, .chip_rgb = .{ 228, 204, 152 }, .syntax = hash_only },
    .{ .name = "Prolog", .logo_key = "prolog", .kind = .programming, .chip_rgb = .{ 116, 40, 60 }, .syntax = .{ .line = "%", .block_start = "/*", .block_end = "*/" } },
    .{ .name = "CoffeeScript", .logo_key = "coffeescript", .kind = .programming, .chip_rgb = .{ 120, 140, 180 }, .syntax = .{ .line = "#", .block_start = "###", .block_end = "###" } },
    .{ .name = "Plain Text", .logo_key = "text", .kind = .prose, .chip_rgb = .{ 140, 140, 140 }, .syntax = no_comments },
};

const ext_map = std.StaticStringMap(usize).initComptime(.{
    .{ "zig", 0 },      .{ "zon", 0 },
    .{ "rs", 1 },       .{ "c", 2 },
    .{ "h", 3 },        .{ "cpp", 4 },
    .{ "cc", 4 },       .{ "cxx", 4 },
    .{ "hpp", 4 },      .{ "hh", 4 },
    .{ "hxx", 4 },      .{ "cs", 5 },
    .{ "go", 6 },       .{ "py", 7 },
    .{ "pyi", 7 },      .{ "js", 8 },
    .{ "mjs", 8 },      .{ "cjs", 8 },
    .{ "jsx", 8 },      .{ "ts", 9 },
    .{ "mts", 9 },      .{ "cts", 9 },
    .{ "tsx", 9 },      .{ "java", 10 },
    .{ "kt", 11 },      .{ "kts", 11 },
    .{ "swift", 12 },   .{ "rb", 13 },
    .{ "php", 14 },     .{ "lua", 15 },
    .{ "sh", 16 },      .{ "bash", 17 },
    .{ "zsh", 18 },     .{ "fish", 19 },
    .{ "nu", 20 },      .{ "ps1", 21 },
    .{ "psm1", 21 },    .{ "nix", 22 },
    .{ "hs", 23 },      .{ "ml", 24 },
    .{ "mli", 24 },     .{ "ex", 25 },
    .{ "exs", 25 },     .{ "erl", 26 },
    .{ "hrl", 26 },     .{ "scala", 27 },
    .{ "sc", 27 },      .{ "dart", 28 },
    .{ "odin", 29 },    .{ "nim", 30 },
    .{ "cr", 31 },      .{ "s", 32 },
    .{ "asm", 32 },     .{ "html", 33 },
    .{ "htm", 33 },     .{ "css", 34 },
    .{ "scss", 35 },    .{ "sass", 35 },
    .{ "sql", 36 },     .{ "mk", 38 },
    .{ "cmake", 39 },   .{ "yaml", 40 },
    .{ "yml", 40 },     .{ "json", 41 },
    .{ "jsonc", 42 },   .{ "toml", 43 },
    .{ "md", 44 },      .{ "markdown", 44 },
    .{ "xml", 45 },     .{ "svg", 45 },
    .{ "r", 46 },       .{ "jl", 47 },
    .{ "pl", 48 },      .{ "pm", 48 },
    .{ "f90", 49 },     .{ "f95", 49 },
    .{ "f03", 49 },     .{ "f", 49 },
    .{ "clj", 50 },     .{ "cljs", 50 },
    .{ "cljc", 50 },    .{ "lisp", 51 },
    .{ "el", 51 },      .{ "sol", 52 },
    .{ "v", 53 },       .{ "sv", 53 },
    .{ "vhd", 54 },     .{ "vhdl", 54 },
    .{ "svelte", 55 },  .{ "vue", 56 },
    .{ "graphql", 57 }, .{ "gql", 57 },
    .{ "proto", 58 },   .{ "tf", 59 },
    .{ "hcl", 59 },     .{ "fs", 60 },
    .{ "fsx", 60 },     .{ "d", 61 },
    .{ "pas", 62 },     .{ "adb", 63 },
    .{ "ads", 63 },     .{ "groovy", 64 },
    .{ "gradle", 64 },  .{ "m", 65 },
    .{ "mm", 65 },      .{ "glsl", 66 },
    .{ "vert", 66 },    .{ "frag", 66 },
    .{ "cu", 67 },      .{ "cuh", 67 },
    .{ "tex", 68 },     .{ "elm", 69 },
    .{ "purs", 70 },    .{ "rkt", 71 },
    .{ "scm", 72 },     .{ "wat", 73 },
    .{ "wast", 73 },    .{ "tcl", 74 },
    .{ "pro", 75 },     .{ "coffee", 76 },
    .{ "txt", 77 },
});

pub fn detectLangIndexByName(filename: []const u8) ?usize {
    if (std.mem.eql(u8, filename, "Makefile") or
        std.mem.eql(u8, filename, "GNUmakefile") or
        std.mem.eql(u8, filename, "BSDmakefile") or
        std.mem.eql(u8, filename, "Justfile") or
        std.mem.eql(u8, filename, "justfile")) return 38;
    if (std.mem.eql(u8, filename, "Dockerfile") or std.mem.eql(u8, filename, "Containerfile")) return 37;
    if (std.mem.eql(u8, filename, "CMakeLists.txt")) return 39;
    if (std.mem.eql(u8, filename, "Gemfile") or std.mem.eql(u8, filename, "Rakefile") or std.mem.eql(u8, filename, "Vagrantfile")) return 13;
    if (std.mem.eql(u8, filename, "meson.build") or std.mem.eql(u8, filename, "BUILD") or std.mem.eql(u8, filename, "WORKSPACE")) return 7;

    const dot = std.mem.lastIndexOfScalar(u8, filename, '.') orelse return null;
    if (dot + 1 >= filename.len) return null;
    const ext_raw = filename[dot + 1 ..];
    if (ext_raw.len > 16) return null;
    var ext_buf: [16]u8 = undefined;
    for (ext_raw, 0..) |ch, i| {
        ext_buf[i] = if (ch >= 'A' and ch <= 'Z') ch + 32 else ch;
    }
    return ext_map.get(ext_buf[0..ext_raw.len]);
}

pub const LineCounts = struct {
    code: usize = 0,
    comments: usize = 0,
    blanks: usize = 0,
};

const Vec32 = @Vector(32, u8);

fn splat32(b: u8) Vec32 {
    return @splat(b);
}

fn findNextLineSpecialC(data: []const u8, start: usize, nested: bool) usize {
    var i = start;
    const v_nl = splat32('\n');
    const v_slash = splat32('/');
    const v_star = splat32('*');
    const v_dq = splat32('"');
    const v_sq = splat32('\'');
    while (i + 32 <= data.len) : (i += 32) {
        const chunk: Vec32 = data[i..][0..32].*;
        var mask = (chunk == v_nl) | (chunk == v_slash) | (chunk == v_dq) | (chunk == v_sq);
        if (nested) mask |= (chunk == v_star);
        if (@reduce(.Or, mask)) {
            const bits: u32 = @bitCast(mask);
            return i + @ctz(bits);
        }
    }
    while (i < data.len) : (i += 1) {
        const ch = data[i];
        if (ch == '\n' or ch == '/' or ch == '"' or ch == '\'' or (nested and ch == '*')) return i;
    }
    return data.len;
}

fn findNextBlockEndC(data: []const u8, start: usize, nested: bool) usize {
    var i = start;
    const v_nl = splat32('\n');
    const v_star = splat32('*');
    const v_slash = splat32('/');
    while (i + 32 <= data.len) : (i += 32) {
        const chunk: Vec32 = data[i..][0..32].*;
        var mask = (chunk == v_nl) | (chunk == v_star);
        if (nested) mask |= (chunk == v_slash);
        if (@reduce(.Or, mask)) {
            const bits: u32 = @bitCast(mask);
            return i + @ctz(bits);
        }
    }
    while (i < data.len) : (i += 1) {
        const ch = data[i];
        if (ch == '\n' or ch == '*' or (nested and ch == '/')) return i;
    }
    return data.len;
}

fn findNextStringSpecial(data: []const u8, start: usize, quote: u8) usize {
    var i = start;
    const v_nl = splat32('\n');
    const v_bs = splat32('\\');
    const v_q = splat32(quote);
    while (i + 32 <= data.len) : (i += 32) {
        const chunk: Vec32 = data[i..][0..32].*;
        const mask = (chunk == v_nl) | (chunk == v_bs) | (chunk == v_q);
        if (@reduce(.Or, mask)) {
            const bits: u32 = @bitCast(mask);
            return i + @ctz(bits);
        }
    }
    while (i < data.len) : (i += 1) {
        const ch = data[i];
        if (ch == '\n' or ch == '\\' or ch == quote) return i;
    }
    return data.len;
}

fn countNewlinesSimd(slice: []const u8) usize {
    var count: usize = 0;
    var i: usize = 0;
    const v_nl = splat32('\n');
    while (i + 32 <= slice.len) : (i += 32) {
        const chunk: Vec32 = slice[i..][0..32].*;
        const bits: u32 = @bitCast(chunk == v_nl);
        count += @popCount(bits);
    }
    while (i < slice.len) : (i += 1) {
        if (slice[i] == '\n') count += 1;
    }
    return count;
}

fn countLinesCStyleFast(data: []const u8, nested: bool) LineCounts {
    var counts = LineCounts{};
    var block_depth: usize = 0;
    var in_string: u8 = 0;
    var has_code = false;
    var has_comment = false;
    var i: usize = 0;

    while (i < data.len) {
        if (block_depth > 0) {
            has_comment = true;
            if (!nested) {
                const close_pos = std.mem.indexOfPos(u8, data, i, "*/");
                const end = close_pos orelse data.len;
                const nl_count = countNewlinesSimd(data[i..end]);
                if (nl_count > 0) {
                    if (has_code) {
                        counts.code += 1;
                        counts.comments += nl_count - 1;
                    } else {
                        counts.comments += nl_count;
                    }
                    has_code = false;
                    has_comment = true;
                }
                if (close_pos) |cp| {
                    block_depth = 0;
                    i = cp + 2;
                } else {
                    i = data.len;
                    break;
                }
                continue;
            }
            i = findNextBlockEndC(data, i, nested);
            if (i >= data.len) break;
            const ch = data[i];
            if (ch == '\n') {
                if (has_code) counts.code += 1 else counts.comments += 1;
                has_code = false;
                has_comment = false;
                i += 1;
            } else if (nested and ch == '/' and i + 1 < data.len and data[i + 1] == '*') {
                block_depth += 1;
                i += 2;
            } else if (ch == '*' and i + 1 < data.len and data[i + 1] == '/') {
                block_depth -= 1;
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }

        if (in_string != 0) {
            has_code = true;
            i = findNextStringSpecial(data, i, in_string);
            if (i >= data.len) break;
            const ch = data[i];
            if (ch == '\n') {
                counts.code += 1;
                has_code = false;
                has_comment = false;
                i += 1;
            } else if (ch == '\\') {
                if (i + 1 < data.len and data[i + 1] == '\n') {
                    i += 1;
                } else {
                    i = @min(i + 2, data.len);
                }
            } else {
                in_string = 0;
                i += 1;
            }
            continue;
        }

        if (!has_code) {
            while (i < data.len and (data[i] == ' ' or data[i] == '\t' or data[i] == '\r')) : (i += 1) {}
            if (i >= data.len) break;
        } else {
            i = findNextLineSpecialC(data, i, false);
            if (i >= data.len) break;
        }

        const ch = data[i];
        if (ch == '\n') {
            if (has_code) counts.code += 1 else if (has_comment) counts.comments += 1 else counts.blanks += 1;
            has_code = false;
            has_comment = false;
            i += 1;
        } else if (ch == '/') {
            if (i + 1 < data.len and data[i + 1] == '/') {
                has_comment = true;
                i = std.mem.indexOfScalarPos(u8, data, i + 2, '\n') orelse data.len;
            } else if (i + 1 < data.len and data[i + 1] == '*') {
                has_comment = true;
                block_depth = 1;
                i += 2;
            } else {
                has_code = true;
                i += 1;
            }
        } else if (ch == '"' or ch == '\'') {
            has_code = true;
            in_string = ch;
            i += 1;
        } else {
            has_code = true;
            i += 1;
        }
    }

    if (has_code) {
        counts.code += 1;
    } else if (has_comment) {
        counts.comments += 1;
    }
    return counts;
}

fn countLinesSingleLineFast(data: []const u8, line_prefix: []const u8) LineCounts {
    var counts = LineCounts{};
    var i: usize = 0;
    while (i < data.len) {
        while (i < data.len and (data[i] == ' ' or data[i] == '\t' or data[i] == '\r')) : (i += 1) {}
        if (i >= data.len) break;
        if (data[i] == '\n') {
            counts.blanks += 1;
            i += 1;
            continue;
        }
        if (std.mem.startsWith(u8, data[i..], line_prefix)) {
            counts.comments += 1;
        } else {
            counts.code += 1;
        }
        if (std.mem.indexOfScalarPos(u8, data, i, '\n')) |nl| {
            i = nl + 1;
        } else {
            break;
        }
    }
    return counts;
}

pub fn countLines(data: []const u8, syntax: CommentSyntax) LineCounts {
    if (data.len == 0) return .{};

    if (syntax.line != null and std.mem.eql(u8, syntax.line.?, "//") and
        syntax.line2 == null and
        syntax.block_start != null and std.mem.eql(u8, syntax.block_start.?, "/*") and
        syntax.block_end != null and std.mem.eql(u8, syntax.block_end.?, "*/") and
        syntax.strings)
    {
        return countLinesCStyleFast(data, syntax.nested_block);
    }

    if (syntax.line != null and syntax.line2 == null and syntax.block_start == null) {
        return countLinesSingleLineFast(data, syntax.line.?);
    }

    var counts = LineCounts{};
    var block_depth: usize = 0;
    var pos: usize = 0;

    while (pos < data.len) {
        const nl = std.mem.indexOfScalarPos(u8, data, pos, '\n') orelse data.len;
        var line = data[pos..nl];
        pos = if (nl < data.len) nl + 1 else data.len;
        if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];

        var has_code = false;
        var has_comment = false;
        var i: usize = 0;
        var in_string: u8 = 0;

        while (i < line.len) {
            const ch = line[i];
            if (block_depth > 0) {
                has_comment = true;
                if (syntax.nested_block) {
                    if (syntax.block_start) |bs| {
                        if (std.mem.startsWith(u8, line[i..], bs)) {
                            block_depth += 1;
                            i += bs.len;
                            continue;
                        }
                    }
                }
                if (syntax.block_end) |be| {
                    if (std.mem.startsWith(u8, line[i..], be)) {
                        block_depth -= 1;
                        i += be.len;
                        continue;
                    }
                }
                i += 1;
                continue;
            }

            if (in_string != 0) {
                has_code = true;
                if (ch == '\\' and i + 1 < line.len) {
                    i += 2;
                    continue;
                }
                if (ch == in_string) in_string = 0;
                i += 1;
                continue;
            }

            if (ch == ' ' or ch == '\t') {
                i += 1;
                continue;
            }

            if (syntax.block_start) |bs| {
                if (std.mem.startsWith(u8, line[i..], bs)) {
                    has_comment = true;
                    block_depth += 1;
                    i += bs.len;
                    continue;
                }
            }
            if (syntax.line) |lc| {
                if (std.mem.startsWith(u8, line[i..], lc)) {
                    has_comment = true;
                    break;
                }
            }
            if (syntax.line2) |lc2| {
                if (std.mem.startsWith(u8, line[i..], lc2)) {
                    has_comment = true;
                    break;
                }
            }

            if (syntax.strings and (ch == '"' or ch == '\'')) {
                in_string = ch;
            }
            has_code = true;
            i += 1;
        }

        if (has_code) {
            counts.code += 1;
        } else if (has_comment) {
            counts.comments += 1;
        } else {
            counts.blanks += 1;
        }
    }
    return counts;
}

const SpinLock = struct {
    state: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),

    fn lock(self: *SpinLock) void {
        while (self.state.swap(1, .acquire) != 0) {
            std.atomic.spinLoopHint();
        }
    }

    fn unlock(self: *SpinLock) void {
        self.state.store(0, .release);
    }
};

const IgnoreRule = struct {
    pattern: []const u8,
    negated: bool,
    dir_only: bool,
    anchored: bool,
};

const IgnoreLayer = struct {
    parent: ?*const IgnoreLayer,
    base_dir: []const u8,
    rules: []const IgnoreRule,
};

const IgnorePool = struct {
    arena: std.heap.ArenaAllocator,
    lock: SpinLock = .{},

    fn init(gpa: std.mem.Allocator) IgnorePool {
        return .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    }

    fn deinit(self: *IgnorePool) void {
        self.arena.deinit();
    }

    fn addRaw(self: *IgnorePool, parent: ?*const IgnoreLayer, base_dir: []const u8, raw: []const u8) ?*const IgnoreLayer {
        self.lock.lock();
        defer self.lock.unlock();

        const alloc = self.arena.allocator();
        const base_copy = alloc.dupe(u8, base_dir) catch return parent;
        var rules: std.ArrayList(IgnoreRule) = .empty;

        var lines = std.mem.splitScalar(u8, raw, '\n');
        while (lines.next()) |ln| {
            var line = std.mem.trimEnd(u8, ln, "\r");
            while (line.len > 0 and line[line.len - 1] == ' ') {
                if (line.len >= 2 and line[line.len - 2] == '\\') break;
                line = line[0 .. line.len - 1];
            }
            if (line.len == 0 or line[0] == '#') continue;

            var negated = false;
            if (line[0] == '!') {
                negated = true;
                line = line[1..];
            }
            if (line.len == 0) continue;

            var dir_only = false;
            if (line[line.len - 1] == '/') {
                dir_only = true;
                line = line[0 .. line.len - 1];
            }
            if (line.len == 0) continue;

            var anchored = false;
            if (line[0] == '/') {
                anchored = true;
                line = line[1..];
            } else if (std.mem.indexOfScalar(u8, line, '/') != null) {
                anchored = true;
            }
            if (line.len == 0) continue;

            const pat = alloc.dupe(u8, line) catch continue;
            rules.append(alloc, .{
                .pattern = pat,
                .negated = negated,
                .dir_only = dir_only,
                .anchored = anchored,
            }) catch {};
        }

        if (rules.items.len == 0) return parent;
        const layer = alloc.create(IgnoreLayer) catch return parent;
        layer.* = .{
            .parent = parent,
            .base_dir = base_copy,
            .rules = rules.toOwnedSlice(alloc) catch return parent,
        };
        return layer;
    }
};

fn isIgnored(top: ?*const IgnoreLayer, rel_path: []const u8, name: []const u8, is_dir: bool) bool {
    var chain: [32]*const IgnoreLayer = undefined;
    var count: usize = 0;
    var cur = top;
    while (cur) |l| {
        if (count < chain.len) {
            chain[count] = l;
            count += 1;
        }
        cur = l.parent;
    }
    var ignored = false;
    var idx = count;
    while (idx > 0) {
        idx -= 1;
        const layer = chain[idx];
        const sub = if (layer.base_dir.len == 0)
            rel_path
        else if (std.mem.startsWith(u8, rel_path, layer.base_dir) and
            rel_path.len > layer.base_dir.len and rel_path[layer.base_dir.len] == '/')
            rel_path[layer.base_dir.len + 1 ..]
        else
            continue;

        for (layer.rules) |rule| {
            if (rule.dir_only and !is_dir) continue;
            const matched = if (rule.anchored)
                globMatch(rule.pattern, sub)
            else
                globMatch(rule.pattern, name);
            if (matched) ignored = !rule.negated;
        }
    }
    return ignored;
}

pub fn globMatch(pat: []const u8, text: []const u8) bool {
    var pi: usize = 0;
    var ti: usize = 0;
    var star_pi: ?usize = null;
    var star_ti: usize = 0;
    var star_double = false;

    while (ti < text.len) {
        if (pi + 1 < pat.len and pat[pi] == '*' and pat[pi + 1] == '*') {
            while (pi < pat.len and pat[pi] == '*') : (pi += 1) {}
            if (pi < pat.len and pat[pi] == '/') pi += 1;
            if (pi == pat.len) return true;
            var k = ti;
            while (k <= text.len) : (k += 1) {
                if (globMatch(pat[pi..], text[k..])) return true;
                while (k < text.len and text[k] != '/') : (k += 1) {}
            }
            return false;
        }
        if (pi < pat.len and pat[pi] == '*') {
            star_pi = pi + 1;
            star_ti = ti;
            star_double = false;
            pi += 1;
            continue;
        }
        if (pi < pat.len and pat[pi] == '?' and text[ti] != '/') {
            pi += 1;
            ti += 1;
            continue;
        }
        if (pi < pat.len and pat[pi] == text[ti]) {
            pi += 1;
            ti += 1;
            continue;
        }
        if (star_pi) |sp| {
            if (!star_double and text[star_ti] == '/') return false;
            star_ti += 1;
            ti = star_ti;
            pi = sp;
            continue;
        }
        return false;
    }

    while (pi < pat.len and pat[pi] == '*') : (pi += 1) {}
    return pi == pat.len;
}

pub const LangStat = struct {
    name: []const u8,
    logo_key: []const u8,
    kind: LangKind,
    chip_rgb: [3]u8,
    code: usize,
    comments: usize,
    blanks: usize,
    files: usize,
    bytes: u64,
    percentage: f64 = 0.0,
};

pub const ScanResult = struct {
    display_langs: []LangStat,
    primary_lang_key: []const u8,
    total_code: usize,
    total_comments: usize,
    total_blanks: usize,
    total_files: usize,
    total_size: u64,
    rel_paths: [][]u8,
    seen_slots: []u8,
    dirty_paths: [][]u8,
    untracked_added: usize,

    pub fn deinit(self: *ScanResult, gpa: std.mem.Allocator) void {
        gpa.free(self.display_langs);
        for (self.rel_paths) |p| gpa.free(p);
        gpa.free(self.rel_paths);
        if (self.seen_slots.len > 0) gpa.free(self.seen_slots);
        for (self.dirty_paths) |p| gpa.free(p);
        gpa.free(self.dirty_paths);
    }
};

const LangAccum = struct {
    code: usize = 0,
    comments: usize = 0,
    blanks: usize = 0,
    files: usize = 0,
    bytes: u64 = 0,
};

const DirTask = struct {
    rel_dir: []u8,
    depth: u8,
    layer: ?*const IgnoreLayer,
};

const WorkQueue = struct {
    gpa: std.mem.Allocator,
    lock: SpinLock = .{},
    tasks: std.ArrayList(DirTask) = .empty,
    tasks_count: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
    in_flight: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),

    fn deinit(self: *WorkQueue) void {
        for (self.tasks.items) |t| self.gpa.free(t.rel_dir);
        self.tasks.deinit(self.gpa);
    }

    fn push(self: *WorkQueue, task: DirTask) void {
        _ = self.in_flight.fetchAdd(1, .acq_rel);
        self.lock.lock();
        defer self.lock.unlock();
        self.tasks.append(self.gpa, task) catch {
            self.gpa.free(task.rel_dir);
            _ = self.in_flight.fetchSub(1, .acq_rel);
            return;
        };
        _ = self.tasks_count.fetchAdd(1, .release);
    }

    fn finishOne(self: *WorkQueue) void {
        _ = self.in_flight.fetchSub(1, .acq_rel);
    }

    fn pop(self: *WorkQueue) ?DirTask {
        var spins: usize = 0;
        while (true) {
            if (self.tasks_count.load(.acquire) > 0) {
                self.lock.lock();
                if (self.tasks.items.len > 0) {
                    const task = self.tasks.pop().?;
                    _ = self.tasks_count.fetchSub(1, .release);
                    self.lock.unlock();
                    return task;
                }
                self.lock.unlock();
            }
            if (self.in_flight.load(.acquire) == 0) return null;
            spins += 1;
            if (spins < 32) {
                std.atomic.spinLoopHint();
            } else {
                std.Thread.yield() catch {};
                spins = 0;
            }
        }
    }
};

fn joinRelBuf(buf: []u8, dir: []const u8, name: []const u8) ?[]const u8 {
    if (dir.len == 0) return name;
    const total = dir.len + 1 + name.len;
    if (total > buf.len) return null;
    @memcpy(buf[0..dir.len], dir);
    buf[dir.len] = '/';
    @memcpy(buf[dir.len + 1 .. total], name);
    return buf[0..total];
}

const WorkerState = struct {
    gpa: std.mem.Allocator,
    abs_root: []const u8,
    root_fd: i32,
    has_git: bool,
    need_rel_paths: bool,
    fast_index: ?*const git_store.ParsedIndex,
    seen_slots: []u8,
    ignore_pool: *IgnorePool,
    work_queue: ?*WorkQueue,
    acc: [all_langs.len]LangAccum = @splat(.{}),
    total_files: usize = 0,
    total_size: u64 = 0,
    rel_paths: std.ArrayList([]u8) = .empty,
    dirty_paths: std.ArrayList([]u8) = .empty,
    untracked_added: usize = 0,
    file_buf: std.ArrayList(u8) = .empty,
    dents_stack: std.ArrayList(u8) = .empty,

    fn deinit(self: *WorkerState) void {
        for (self.rel_paths.items) |p| self.gpa.free(p);
        self.rel_paths.deinit(self.gpa);
        for (self.dirty_paths.items) |p| self.gpa.free(p);
        self.dirty_paths.deinit(self.gpa);
        self.file_buf.deinit(self.gpa);
        self.dents_stack.deinit(self.gpa);
    }

    fn recordFileResult(
        self: *WorkerState,
        rel_slice: []const u8,
        lang_idx: ?usize,
        idx_entry: ?git_store.IndexEntry,
        need_untracked_lines: bool,
        file_size: u64,
        mtime_sec: i64,
        got_content: bool,
    ) void {
        self.total_files += 1;
        self.total_size += file_size;

        if (got_content and !git_store.isBinaryBytes(self.file_buf.items)) {
            if (lang_idx) |li| {
                const lc = countLines(self.file_buf.items, all_langs[li].syntax);
                self.acc[li].code += lc.code;
                self.acc[li].comments += lc.comments;
                self.acc[li].blanks += lc.blanks;
                self.acc[li].files += 1;
                self.acc[li].bytes += file_size;
            }
            if (need_untracked_lines) {
                self.untracked_added += git_store.countRawLines(self.file_buf.items);
            }
        }

        if (idx_entry) |ent| {
            const mtime32: u32 = @truncate(@as(u64, @bitCast(mtime_sec)));
            const size32: u32 = @truncate(file_size);
            if (ent.size != size32 or ent.mtime_sec != mtime32) {
                if (self.gpa.dupe(u8, rel_slice)) |dup| {
                    self.dirty_paths.append(self.gpa, dup) catch self.gpa.free(dup);
                } else |_| {}
                return;
            }
        }

        if (self.need_rel_paths) {
            if (self.gpa.dupe(u8, rel_slice)) |dup| {
                self.rel_paths.append(self.gpa, dup) catch self.gpa.free(dup);
            } else |_| {}
        }
    }

    fn readFdIntoFileBuf(self: *WorkerState, fd: i32, known_size: ?u64) bool {
        self.file_buf.clearRetainingCapacity();
        if (known_size) |sz| {
            if (sz > 8 * 1024 * 1024) return false;
            const len: usize = @intCast(sz);
            if (len == 0) return true;
            self.file_buf.ensureTotalCapacity(self.gpa, len) catch return false;
            self.file_buf.items.len = len;
            var off: usize = 0;
            while (off < len) {
                const rc = std.os.linux.read(fd, self.file_buf.items.ptr + off, len - off);
                switch (std.os.linux.errno(rc)) {
                    .SUCCESS => {
                        if (rc == 0) break;
                        off += rc;
                    },
                    .INTR => continue,
                    else => {
                        self.file_buf.items.len = 0;
                        return false;
                    },
                }
            }
            self.file_buf.items.len = off;
            return true;
        } else {
            var total: usize = 0;
            while (total < 8 * 1024 * 1024) {
                self.file_buf.ensureTotalCapacity(self.gpa, total + 65536) catch return false;
                const cap = self.file_buf.capacity;
                const rc = std.os.linux.read(fd, self.file_buf.items.ptr + total, cap - total);
                switch (std.os.linux.errno(rc)) {
                    .SUCCESS => {
                        if (rc == 0) break;
                        total += rc;
                    },
                    .INTR => continue,
                    else => {
                        self.file_buf.items.len = 0;
                        return false;
                    },
                }
            }
            self.file_buf.items.len = total;
            return true;
        }
    }

    fn scanDirLinux(self: *WorkerState, dir_fd: i32, rel_dir: []const u8, depth: u8, parent_layer: ?*const IgnoreLayer) void {
        if (builtin.os.tag != .linux) return;

        const mark = self.dents_stack.items.len;
        defer self.dents_stack.items.len = mark;

        while (true) {
            self.dents_stack.ensureUnusedCapacity(self.gpa, 32768) catch return;
            const cur_len = self.dents_stack.items.len;
            const avail: c_uint = @intCast(@min(self.dents_stack.capacity - cur_len, 65536));
            const rc = std.os.linux.getdents64(dir_fd, self.dents_stack.items.ptr + cur_len, avail);
            switch (std.os.linux.errno(rc)) {
                .SUCCESS => {
                    if (rc == 0) break;
                    self.dents_stack.items.len = cur_len + rc;
                },
                .INTR => continue,
                else => return,
            }
        }

        const end_mark = self.dents_stack.items.len;
        var layer = parent_layer;

        {
            var p = mark;
            while (p + @sizeOf(std.os.linux.dirent64) <= end_mark) {
                const d: *align(1) const std.os.linux.dirent64 = @ptrCast(self.dents_stack.items.ptr + p);
                if (d.reclen == 0) break;
                const name_ptr: [*:0]const u8 = @ptrCast(self.dents_stack.items.ptr + p + @offsetOf(std.os.linux.dirent64, "name"));
                const name = std.mem.span(name_ptr);
                p += d.reclen;
                if (std.mem.eql(u8, name, ".gitignore")) {
                    const gfd_rc = std.os.linux.openat(dir_fd, ".gitignore", .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
                    if (std.os.linux.errno(gfd_rc) == .SUCCESS) {
                        const gfd: i32 = @intCast(gfd_rc);
                        defer _ = std.os.linux.close(gfd);
                        if (self.readFdIntoFileBuf(gfd, null)) {
                            layer = self.ignore_pool.addRaw(layer, rel_dir, self.file_buf.items);
                        }
                    }
                    break;
                }
            }
        }

        var rel_buf: [types.max_path]u8 = undefined;
        var p = mark;
        while (p + @sizeOf(std.os.linux.dirent64) <= end_mark) {
            const d: *align(1) const std.os.linux.dirent64 = @ptrCast(self.dents_stack.items.ptr + p);
            if (d.reclen == 0) break;
            const name_ptr: [*:0]const u8 = @ptrCast(self.dents_stack.items.ptr + p + @offsetOf(std.os.linux.dirent64, "name"));
            const name = std.mem.span(name_ptr);
            const dtype = d.type;
            p += d.reclen;

            if (dtype == 10) continue;
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..") or std.mem.eql(u8, name, ".git")) continue;

            var is_dir = (dtype == 4);
            var is_file = (dtype == 8);
            if (!is_dir and !is_file) {
                if (dtype != 0) continue;
                var stx: std.os.linux.Statx = undefined;
                if (std.os.linux.errno(std.os.linux.statx(dir_fd, name_ptr, std.os.linux.AT.SYMLINK_NOFOLLOW, .{ .TYPE = true }, &stx)) != .SUCCESS) continue;
                const fmt = stx.mode & 0o170000;
                is_dir = fmt == 0o040000;
                is_file = fmt == 0o100000;
                if (!is_dir and !is_file) continue;
            }

            const rel_slice = joinRelBuf(&rel_buf, rel_dir, name) orelse continue;

            if (isIgnored(layer, rel_slice, name, is_dir)) continue;
            if (!self.has_git and is_dir and isDefaultSkippedDir(name)) continue;

            if (is_dir) {
                if (self.work_queue) |wq| {
                    if (depth < 5 and (depth == 0 or wq.tasks_count.load(.monotonic) < 128)) {
                        if (self.gpa.dupe(u8, rel_slice)) |dup| {
                            wq.push(.{ .rel_dir = dup, .depth = depth + 1, .layer = layer });
                            continue;
                        } else |_| {}
                    }
                }
                const cfd_rc = std.os.linux.openat(dir_fd, name_ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
                if (std.os.linux.errno(cfd_rc) != .SUCCESS) continue;
                const cfd: i32 = @intCast(cfd_rc);
                self.scanDirLinux(cfd, rel_slice, depth + 1, layer);
                _ = std.os.linux.close(cfd);
                continue;
            }

            const lang_idx = detectLangIndexByName(name);
            const idx_entry: ?git_store.IndexEntry = if (self.fast_index) |fidx| blk: {
                if (fidx.entries.get(rel_slice)) |ent| {
                    if (ent.slot < self.seen_slots.len) self.seen_slots[ent.slot] = 1;
                    break :blk ent;
                }
                break :blk null;
            } else null;

            const need_untracked_lines = (self.fast_index != null and idx_entry == null);
            const need_content = (lang_idx != null) or need_untracked_lines;

            var file_size: u64 = 0;
            var mtime_sec: i64 = 0;
            var got_content = false;

            if (need_content) {
                const ffd_rc = std.os.linux.openat(dir_fd, name_ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
                if (std.os.linux.errno(ffd_rc) == .SUCCESS) {
                    const ffd: i32 = @intCast(ffd_rc);
                    defer _ = std.os.linux.close(ffd);
                    if (self.fast_index != null) {
                        var stx: std.os.linux.Statx = undefined;
                        if (std.os.linux.errno(std.os.linux.statx(
                            ffd,
                            "",
                            std.os.linux.AT.EMPTY_PATH,
                            .{ .SIZE = true, .MTIME = true },
                            &stx,
                        )) == .SUCCESS) {
                            file_size = stx.size;
                            mtime_sec = stx.mtime.sec;
                            got_content = self.readFdIntoFileBuf(ffd, stx.size);
                        }
                    } else {
                        got_content = self.readFdIntoFileBuf(ffd, null);
                        file_size = self.file_buf.items.len;
                    }
                } else {
                    continue;
                }
            } else {
                var stx: std.os.linux.Statx = undefined;
                if (std.os.linux.errno(std.os.linux.statx(
                    dir_fd,
                    name_ptr,
                    std.os.linux.AT.SYMLINK_NOFOLLOW,
                    if (self.fast_index != null) .{ .SIZE = true, .MTIME = true } else .{ .SIZE = true },
                    &stx,
                )) != .SUCCESS) continue;
                file_size = stx.size;
                mtime_sec = stx.mtime.sec;
            }

            self.recordFileResult(rel_slice, lang_idx, idx_entry, need_untracked_lines, file_size, mtime_sec, got_content);
        }
    }

    fn scanDirPortable(self: *WorkerState, rel_dir: []const u8, depth: u8, parent_layer: ?*const IgnoreLayer) void {
        const dir_path = if (rel_dir.len == 0)
            self.gpa.dupe(u8, self.abs_root) catch return
        else
            git_store.joinPath(self.gpa, self.abs_root, rel_dir) catch return;
        defer self.gpa.free(dir_path);

        var layer = parent_layer;
        if (git_store.joinPath(self.gpa, dir_path, ".gitignore") catch null) |gp| {
            defer self.gpa.free(gp);
            if (git_store.lstatPath(gp).is_file) {
                if (git_store.readFileAlloc(self.gpa, gp, 1024 * 1024)) |raw| {
                    defer self.gpa.free(raw);
                    layer = self.ignore_pool.addRaw(layer, rel_dir, raw);
                }
            }
        }

        const entries = git_store.listDir(self.gpa, dir_path);
        defer git_store.freeDirEntries(self.gpa, entries);

        var rel_buf: [types.max_path]u8 = undefined;
        for (entries) |e| {
            if (std.mem.eql(u8, e.name, ".git")) continue;
            const rel_slice: []const u8 = if (rel_dir.len == 0)
                e.name
            else blk: {
                const formatted = std.fmt.bufPrint(&rel_buf, "{s}/{s}", .{ rel_dir, e.name }) catch continue;
                break :blk formatted;
            };

            if (isIgnored(layer, rel_slice, e.name, e.is_dir)) continue;
            if (!self.has_git and e.is_dir and isDefaultSkippedDir(e.name)) continue;

            if (e.is_dir) {
                if (self.work_queue) |wq| {
                    if (depth < 3) {
                        if (self.gpa.dupe(u8, rel_slice)) |dup| {
                            wq.push(.{ .rel_dir = dup, .depth = depth + 1, .layer = layer });
                            continue;
                        } else |_| {}
                    }
                }
                self.scanDirPortable(rel_slice, depth + 1, layer);
                continue;
            }
            if (!e.is_file) continue;

            const full = git_store.joinPath(self.gpa, self.abs_root, rel_slice) catch continue;
            defer self.gpa.free(full);

            const lang_idx = detectLangIndexByName(e.name);
            const idx_entry: ?git_store.IndexEntry = if (self.fast_index) |fidx| blk: {
                if (fidx.entries.get(rel_slice)) |ent| {
                    if (ent.slot < self.seen_slots.len) self.seen_slots[ent.slot] = 1;
                    break :blk ent;
                }
                break :blk null;
            } else null;

            const need_untracked_lines = (self.fast_index != null and idx_entry == null);
            const need_content = (lang_idx != null) or need_untracked_lines;

            var file_size: u64 = 0;
            var mtime_sec: i64 = 0;
            var got_content = false;

            if (need_content) {
                if (git_store.readFileIntoBuf(self.gpa, full, &self.file_buf, 8 * 1024 * 1024)) |fres| {
                    file_size = fres.size;
                    mtime_sec = fres.mtime_sec;
                    got_content = true;
                } else {
                    const st = git_store.lstatPath(full);
                    if (!st.exists or !st.is_file) continue;
                    file_size = st.size;
                    mtime_sec = st.mtime_sec;
                }
            } else {
                const st = git_store.lstatPath(full);
                if (!st.exists or !st.is_file) continue;
                file_size = st.size;
                mtime_sec = st.mtime_sec;
            }

            self.recordFileResult(rel_slice, lang_idx, idx_entry, need_untracked_lines, file_size, mtime_sec, got_content);
        }
    }

    fn runTask(self: *WorkerState, task: DirTask) void {
        if (builtin.os.tag == .linux) {
            var zbuf: [types.max_path]u8 = undefined;
            if (task.rel_dir.len >= zbuf.len) return;
            @memcpy(zbuf[0..task.rel_dir.len], task.rel_dir);
            zbuf[task.rel_dir.len] = 0;
            const cfd_rc = std.os.linux.openat(
                self.root_fd,
                zbuf[0..task.rel_dir.len :0],
                .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true },
                0,
            );
            if (std.os.linux.errno(cfd_rc) != .SUCCESS) return;
            const cfd: i32 = @intCast(cfd_rc);
            defer _ = std.os.linux.close(cfd);
            self.scanDirLinux(cfd, task.rel_dir, task.depth, task.layer);
        } else {
            self.scanDirPortable(task.rel_dir, task.depth, task.layer);
        }
    }
};

fn isDefaultSkippedDir(name: []const u8) bool {
    const dirs = [_][]const u8{
        ".git",   "node_modules", ".zig-cache", "zig-out",
        "target", "__pycache__",  ".venv",      "venv",
        ".next",  ".nuxt",        "dist",
    };
    for (dirs) |d| {
        if (std.mem.eql(u8, name, d)) return true;
    }
    return false;
}

fn canonicalDisplayName(name: []const u8) []const u8 {
    if (std.mem.eql(u8, name, "C Header")) return "C";
    if (std.mem.eql(u8, name, "Plain Text") or
        std.mem.eql(u8, name, "JSON") or
        std.mem.eql(u8, name, "JSONC") or
        std.mem.eql(u8, name, "Markdown") or
        std.mem.eql(u8, name, "YAML") or
        std.mem.eql(u8, name, "TOML") or
        std.mem.eql(u8, name, "XML")) return "Other";
    return name;
}

pub fn scanRepo(gpa: std.mem.Allocator, abs_root: []const u8, common_git_dir: ?[]const u8) !ScanResult {
    return scanRepoEx(gpa, abs_root, common_git_dir, null, true);
}

pub fn scanRepoEx(
    gpa: std.mem.Allocator,
    abs_root: []const u8,
    common_git_dir: ?[]const u8,
    fast_index: ?*const git_store.ParsedIndex,
    need_rel_paths: bool,
) !ScanResult {
    const seen_slots: []u8 = if (fast_index) |fi| blk: {
        const s = try gpa.alloc(u8, fi.paths.len);
        @memset(s, 0);
        break :blk s;
    } else &.{};
    errdefer if (seen_slots.len > 0) gpa.free(seen_slots);

    var ignore_pool = IgnorePool.init(gpa);
    defer ignore_pool.deinit();

    var root_layer: ?*const IgnoreLayer = null;
    if (common_git_dir) |cd| {
        const exc = try git_store.joinPath(gpa, cd, "info/exclude");
        defer gpa.free(exc);
        if (git_store.readFileAlloc(gpa, exc, 1024 * 1024)) |raw| {
            defer gpa.free(raw);
            root_layer = ignore_pool.addRaw(root_layer, "", raw);
        }
    }

    var root_fd: i32 = -1;
    if (builtin.os.tag == .linux) {
        var zbuf: [types.max_path]u8 = undefined;
        if (abs_root.len < zbuf.len) {
            @memcpy(zbuf[0..abs_root.len], abs_root);
            zbuf[abs_root.len] = 0;
            const rc = std.os.linux.openat(
                std.os.linux.AT.FDCWD,
                zbuf[0..abs_root.len :0],
                .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true },
                0,
            );
            if (std.os.linux.errno(rc) == .SUCCESS) root_fd = @intCast(rc);
        }
    }
    defer if (builtin.os.tag == .linux and root_fd >= 0) {
        _ = std.os.linux.close(root_fd);
    };

    var work_queue = WorkQueue{ .gpa = gpa };
    defer work_queue.deinit();

    var root_worker = WorkerState{
        .gpa = gpa,
        .abs_root = abs_root,
        .root_fd = root_fd,
        .has_git = common_git_dir != null,
        .need_rel_paths = need_rel_paths,
        .fast_index = fast_index,
        .seen_slots = seen_slots,
        .ignore_pool = &ignore_pool,
        .work_queue = &work_queue,
    };
    defer root_worker.deinit();

    if (builtin.os.tag == .linux and root_fd >= 0) {
        root_worker.scanDirLinux(root_fd, "", 0, root_layer);
    } else {
        root_worker.scanDirPortable("", 0, root_layer);
    }

    const q_len = work_queue.tasks.items.len;
    const cpu_cnt = std.Thread.getCpuCount() catch 1;
    const n_workers = if (q_len >= 4 and cpu_cnt > 1) @min(cpu_cnt, 16) else 1;

    if (n_workers > 1) {
        const workers = try gpa.alloc(WorkerState, n_workers);
        defer gpa.free(workers);
        for (0..n_workers) |wi| {
            workers[wi] = .{
                .gpa = gpa,
                .abs_root = abs_root,
                .root_fd = root_fd,
                .has_git = common_git_dir != null,
                .need_rel_paths = need_rel_paths,
                .fast_index = fast_index,
                .seen_slots = seen_slots,
                .ignore_pool = &ignore_pool,
                .work_queue = &work_queue,
            };
        }

        const workerFn = struct {
            fn run(w: *WorkerState) void {
                while (w.work_queue.?.pop()) |task| {
                    defer w.gpa.free(task.rel_dir);
                    defer w.work_queue.?.finishOne();
                    w.runTask(task);
                }
            }
        }.run;

        const threads = try gpa.alloc(std.Thread, n_workers);
        defer gpa.free(threads);
        var spawned: usize = 0;
        for (0..n_workers) |wi| {
            threads[wi] = std.Thread.spawn(.{}, workerFn, .{&workers[wi]}) catch {
                workerFn(&workers[wi]);
                continue;
            };
            spawned += 1;
        }
        for (threads[0..spawned]) |t| t.join();

        for (workers[0..n_workers]) |*w| {
            for (0..all_langs.len) |li| {
                root_worker.acc[li].code += w.acc[li].code;
                root_worker.acc[li].comments += w.acc[li].comments;
                root_worker.acc[li].blanks += w.acc[li].blanks;
                root_worker.acc[li].files += w.acc[li].files;
                root_worker.acc[li].bytes += w.acc[li].bytes;
            }
            root_worker.total_files += w.total_files;
            root_worker.total_size += w.total_size;
            root_worker.untracked_added += w.untracked_added;
            if (w.rel_paths.items.len > 0) {
                try root_worker.rel_paths.appendSlice(gpa, w.rel_paths.items);
                w.rel_paths.items.len = 0;
            }
            if (w.dirty_paths.items.len > 0) {
                try root_worker.dirty_paths.appendSlice(gpa, w.dirty_paths.items);
                w.dirty_paths.items.len = 0;
            }
            w.deinit();
        }
    } else {
        while (work_queue.pop()) |task| {
            defer gpa.free(task.rel_dir);
            defer work_queue.finishOne();
            root_worker.runTask(task);
        }
    }

    var total_code: usize = 0;
    var total_comments: usize = 0;
    var total_blanks: usize = 0;

    var raw_list: std.ArrayList(LangStat) = .empty;
    defer raw_list.deinit(gpa);
    for (all_langs, 0..) |def, li| {
        const a = root_worker.acc[li];
        total_code += a.code;
        total_comments += a.comments;
        total_blanks += a.blanks;
        if (a.code + a.comments + a.blanks > 0) {
            const chip = if (lang_ascii.find(def.logo_key)) |le| le.chip_rgb else def.chip_rgb;
            try raw_list.append(gpa, .{
                .name = def.name,
                .logo_key = def.logo_key,
                .kind = def.kind,
                .chip_rgb = chip,
                .code = a.code,
                .comments = a.comments,
                .blanks = a.blanks,
                .files = a.files,
                .bytes = a.bytes,
            });
        }
    }

    var merged: std.ArrayList(LangStat) = .empty;
    errdefer merged.deinit(gpa);

    for (raw_list.items) |item| {
        if (item.kind == .prose and !std.mem.eql(u8, canonicalDisplayName(item.name), "Other")) continue;
        const cname = canonicalDisplayName(item.name);
        var found = false;
        for (merged.items) |*m| {
            if (std.mem.eql(u8, m.name, cname)) {
                m.code += item.code;
                m.comments += item.comments;
                m.blanks += item.blanks;
                m.files += item.files;
                m.bytes += item.bytes;
                found = true;
                break;
            }
        }
        if (!found) {
            var copy = item;
            copy.name = cname;
            if (std.mem.eql(u8, cname, "Other")) {
                copy.logo_key = "git";
                copy.chip_rgb = .{ 128, 128, 128 };
            } else if (std.mem.eql(u8, cname, "C")) {
                copy.logo_key = "c";
            }
            try merged.append(gpa, copy);
        }
    }

    if (merged.items.len == 0) {
        for (raw_list.items) |item| try merged.append(gpa, item);
    }

    std.mem.sort(LangStat, merged.items, {}, struct {
        fn less(_: void, a: LangStat, b: LangStat) bool {
            const a_other = std.mem.eql(u8, a.name, "Other");
            const b_other = std.mem.eql(u8, b.name, "Other");
            if (a_other != b_other) return !a_other;
            if (a.code != b.code) return a.code > b.code;
            return (a.code + a.comments + a.blanks) > (b.code + b.comments + b.blanks);
        }
    }.less);

    var sum_code: usize = 0;
    for (merged.items) |m| sum_code += m.code;
    if (sum_code > 0) {
        for (merged.items) |*m| {
            m.percentage = (@as(f64, @floatFromInt(m.code)) / @as(f64, @floatFromInt(sum_code))) * 100.0;
        }
    } else {
        var sum_all: usize = 0;
        for (merged.items) |m| sum_all += m.code + m.comments + m.blanks;
        if (sum_all > 0) {
            for (merged.items) |*m| {
                const t = m.code + m.comments + m.blanks;
                m.percentage = (@as(f64, @floatFromInt(t)) / @as(f64, @floatFromInt(sum_all))) * 100.0;
            }
        }
    }

    var primary_key: []const u8 = "git";
    for (merged.items) |m| {
        if (!std.mem.eql(u8, m.name, "Other")) {
            primary_key = m.logo_key;
            break;
        }
    }

    const rel_slice = try root_worker.rel_paths.toOwnedSlice(gpa);
    errdefer {
        for (rel_slice) |p| gpa.free(p);
        gpa.free(rel_slice);
    }
    const dirty_slice = try root_worker.dirty_paths.toOwnedSlice(gpa);

    return .{
        .display_langs = try merged.toOwnedSlice(gpa),
        .primary_lang_key = primary_key,
        .total_code = total_code,
        .total_comments = total_comments,
        .total_blanks = total_blanks,
        .total_files = root_worker.total_files,
        .total_size = root_worker.total_size,
        .rel_paths = rel_slice,
        .seen_slots = seen_slots,
        .dirty_paths = dirty_slice,
        .untracked_added = root_worker.untracked_added,
    };
}

test "countLines separates code, comments, and blanks" {
    const src =
        \\// header comment
        \\
        \\const x = 1; // inline comment
        \\/* block
        \\   comment */
        \\const y = "/* not comment */";
        \\
    ;
    const lc = countLines(src, c_style);
    try std.testing.expectEqual(@as(usize, 2), lc.code);
    try std.testing.expectEqual(@as(usize, 3), lc.comments);
    try std.testing.expectEqual(@as(usize, 1), lc.blanks);
}

test "countLines handles nested block comments and escaped strings in SIMD path" {
    const src =
        \\/* outer /* inner */ still comment */
        \\let s = "quote \" /* not comment */"; // tail
        \\fn main() {}
    ;
    const lc = countLines(src, c_style_nested);
    try std.testing.expectEqual(@as(usize, 2), lc.code);
    try std.testing.expectEqual(@as(usize, 1), lc.comments);
    try std.testing.expectEqual(@as(usize, 0), lc.blanks);
}

test "globMatch handles gitignore patterns" {
    try std.testing.expect(globMatch("*.zig", "main.zig"));
    try std.testing.expect(!globMatch("*.zig", "src/main.zig"));
    try std.testing.expect(globMatch("**/*.zig", "src/main.zig"));
    try std.testing.expect(globMatch("**/*.zig", "main.zig"));
    try std.testing.expect(globMatch("zig-out", "zig-out"));
}

test "countLines treats /// and //! as comments and multiline strings as code" {
    const src =
        "//! module doc\n" ++
        "/// fn doc\n" ++
        "const s =\n" ++
        "    \\\\// not a comment\n" ++
        ";\n";
    const lc = countLines(src, slash_only);
    try std.testing.expectEqual(@as(usize, 3), lc.code);
    try std.testing.expectEqual(@as(usize, 2), lc.comments);
    try std.testing.expectEqual(@as(usize, 0), lc.blanks);
}

test "countLinesCStyleFast handles multi-line block comments and unterminated blocks" {
    const src =
        "int a = 1; /* start\n" ++
        "   middle line\n" ++
        "   end */ int b = 2;\n" ++
        "/* unterminated\n" ++
        "   still comment";
    const lc = countLines(src, c_style);
    try std.testing.expectEqual(@as(usize, 2), lc.code);
    try std.testing.expectEqual(@as(usize, 3), lc.comments);
    try std.testing.expectEqual(@as(usize, 0), lc.blanks);
}
