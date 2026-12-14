const std = @import("std");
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

const lang_zig = LangDef{ .name = "Zig", .logo_key = "zig", .kind = .programming, .chip_rgb = .{ 247, 164, 29 }, .syntax = slash_only };
const lang_rust = LangDef{ .name = "Rust", .logo_key = "rust", .kind = .programming, .chip_rgb = .{ 222, 165, 132 }, .syntax = c_style_nested };
const lang_c = LangDef{ .name = "C", .logo_key = "c", .kind = .programming, .chip_rgb = .{ 85, 85, 255 }, .syntax = c_style };
const lang_c_hdr = LangDef{ .name = "C Header", .logo_key = "c", .kind = .programming, .chip_rgb = .{ 85, 85, 255 }, .syntax = c_style };
const lang_cpp = LangDef{ .name = "C++", .logo_key = "cpp", .kind = .programming, .chip_rgb = .{ 243, 75, 125 }, .syntax = c_style };
const lang_csharp = LangDef{ .name = "C#", .logo_key = "csharp", .kind = .programming, .chip_rgb = .{ 104, 159, 56 }, .syntax = c_style };
const lang_go = LangDef{ .name = "Go", .logo_key = "go", .kind = .programming, .chip_rgb = .{ 0, 173, 216 }, .syntax = c_style };
const lang_python = LangDef{ .name = "Python", .logo_key = "python", .kind = .programming, .chip_rgb = .{ 53, 114, 165 }, .syntax = hash_only };
const lang_js = LangDef{ .name = "JavaScript", .logo_key = "javascript", .kind = .programming, .chip_rgb = .{ 241, 224, 90 }, .syntax = c_style };
const lang_ts = LangDef{ .name = "TypeScript", .logo_key = "typescript", .kind = .programming, .chip_rgb = .{ 49, 120, 198 }, .syntax = c_style };
const lang_java = LangDef{ .name = "Java", .logo_key = "java", .kind = .programming, .chip_rgb = .{ 176, 114, 25 }, .syntax = c_style };
const lang_kotlin = LangDef{ .name = "Kotlin", .logo_key = "kotlin", .kind = .programming, .chip_rgb = .{ 169, 123, 255 }, .syntax = c_style_nested };
const lang_swift = LangDef{ .name = "Swift", .logo_key = "swift", .kind = .programming, .chip_rgb = .{ 240, 81, 56 }, .syntax = c_style_nested };
const lang_ruby = LangDef{ .name = "Ruby", .logo_key = "ruby", .kind = .programming, .chip_rgb = .{ 204, 52, 45 }, .syntax = hash_only };
const lang_php = LangDef{ .name = "PHP", .logo_key = "php", .kind = .programming, .chip_rgb = .{ 119, 123, 180 }, .syntax = .{ .line = "//", .line2 = "#", .block_start = "/*", .block_end = "*/" } };
const lang_lua = LangDef{ .name = "Lua", .logo_key = "lua", .kind = .programming, .chip_rgb = .{ 80, 130, 220 }, .syntax = lua_style };
const lang_shell = LangDef{ .name = "Shell", .logo_key = "shell", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only };
const lang_bash = LangDef{ .name = "Bash", .logo_key = "bash", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only };
const lang_zsh = LangDef{ .name = "Zsh", .logo_key = "zsh", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only };
const lang_fish = LangDef{ .name = "Fish", .logo_key = "fish", .kind = .programming, .chip_rgb = .{ 137, 224, 81 }, .syntax = hash_only };
const lang_nu = LangDef{ .name = "Nushell", .logo_key = "nushell", .kind = .programming, .chip_rgb = .{ 78, 201, 176 }, .syntax = hash_only };
const lang_ps = LangDef{ .name = "PowerShell", .logo_key = "powershell", .kind = .programming, .chip_rgb = .{ 1, 120, 212 }, .syntax = .{ .line = "#", .block_start = "<#", .block_end = "#>" } };
const lang_nix = LangDef{ .name = "Nix", .logo_key = "nix", .kind = .programming, .chip_rgb = .{ 126, 126, 255 }, .syntax = .{ .line = "#", .block_start = "/*", .block_end = "*/" } };
const lang_haskell = LangDef{ .name = "Haskell", .logo_key = "haskell", .kind = .programming, .chip_rgb = .{ 140, 120, 200 }, .syntax = haskell_style };
const lang_ocaml = LangDef{ .name = "OCaml", .logo_key = "ocaml", .kind = .programming, .chip_rgb = .{ 239, 122, 8 }, .syntax = ocaml_style };
const lang_elixir = LangDef{ .name = "Elixir", .logo_key = "elixir", .kind = .programming, .chip_rgb = .{ 160, 110, 200 }, .syntax = hash_only };
const lang_erlang = LangDef{ .name = "Erlang", .logo_key = "erlang", .kind = .programming, .chip_rgb = .{ 184, 57, 152 }, .syntax = tex_style };
const lang_scala = LangDef{ .name = "Scala", .logo_key = "scala", .kind = .programming, .chip_rgb = .{ 220, 50, 47 }, .syntax = c_style_nested };
const lang_dart = LangDef{ .name = "Dart", .logo_key = "dart", .kind = .programming, .chip_rgb = .{ 0, 180, 171 }, .syntax = c_style };
const lang_odin = LangDef{ .name = "Odin", .logo_key = "odin", .kind = .programming, .chip_rgb = .{ 96, 165, 250 }, .syntax = c_style_nested };
const lang_nim = LangDef{ .name = "Nim", .logo_key = "nim", .kind = .programming, .chip_rgb = .{ 255, 233, 83 }, .syntax = .{ .line = "#", .block_start = "#[", .block_end = "]#", .nested_block = true } };
const lang_crystal = LangDef{ .name = "Crystal", .logo_key = "crystal", .kind = .programming, .chip_rgb = .{ 200, 200, 220 }, .syntax = hash_only };
const lang_asm = LangDef{ .name = "Assembly", .logo_key = "assembly", .kind = .programming, .chip_rgb = .{ 160, 160, 190 }, .syntax = semi_no_str };
const lang_html = LangDef{ .name = "HTML", .logo_key = "html", .kind = .markup, .chip_rgb = .{ 227, 76, 38 }, .syntax = xml_style };
const lang_css = LangDef{ .name = "CSS", .logo_key = "css", .kind = .markup, .chip_rgb = .{ 102, 51, 153 }, .syntax = .{ .block_start = "/*", .block_end = "*/" } };
const lang_sass = LangDef{ .name = "Sass", .logo_key = "sass", .kind = .markup, .chip_rgb = .{ 205, 103, 153 }, .syntax = c_style };
const lang_sql = LangDef{ .name = "SQL", .logo_key = "sql", .kind = .data, .chip_rgb = .{ 227, 140, 0 }, .syntax = sql_style };
const lang_docker = LangDef{ .name = "Dockerfile", .logo_key = "dockerfile", .kind = .data, .chip_rgb = .{ 56, 152, 236 }, .syntax = hash_only };
const lang_make = LangDef{ .name = "Makefile", .logo_key = "makefile", .kind = .data, .chip_rgb = .{ 100, 160, 90 }, .syntax = hash_only };
const lang_cmake = LangDef{ .name = "CMake", .logo_key = "cmake", .kind = .data, .chip_rgb = .{ 218, 52, 52 }, .syntax = .{ .line = "#", .block_start = "#[[", .block_end = "]]" } };
const lang_yaml = LangDef{ .name = "YAML", .logo_key = "yaml", .kind = .data, .chip_rgb = .{ 203, 23, 30 }, .syntax = hash_only };
const lang_json = LangDef{ .name = "JSON", .logo_key = "json", .kind = .data, .chip_rgb = .{ 160, 160, 160 }, .syntax = no_comments };
const lang_jsonc = LangDef{ .name = "JSONC", .logo_key = "json", .kind = .data, .chip_rgb = .{ 160, 160, 160 }, .syntax = c_style };
const lang_toml = LangDef{ .name = "TOML", .logo_key = "toml", .kind = .data, .chip_rgb = .{ 156, 66, 33 }, .syntax = hash_only };
const lang_md = LangDef{ .name = "Markdown", .logo_key = "markdown", .kind = .prose, .chip_rgb = .{ 130, 160, 210 }, .syntax = xml_style };
const lang_xml = LangDef{ .name = "XML", .logo_key = "xml", .kind = .data, .chip_rgb = .{ 0, 128, 128 }, .syntax = xml_style };
const lang_r = LangDef{ .name = "R", .logo_key = "r", .kind = .programming, .chip_rgb = .{ 39, 109, 195 }, .syntax = hash_only };
const lang_julia = LangDef{ .name = "Julia", .logo_key = "julia", .kind = .programming, .chip_rgb = .{ 162, 112, 186 }, .syntax = .{ .line = "#", .block_start = "#=", .block_end = "=#", .nested_block = true } };
const lang_perl = LangDef{ .name = "Perl", .logo_key = "perl", .kind = .programming, .chip_rgb = .{ 70, 150, 200 }, .syntax = hash_only };
const lang_fortran = LangDef{ .name = "Fortran", .logo_key = "fortran", .kind = .programming, .chip_rgb = .{ 115, 79, 150 }, .syntax = .{ .line = "!" } };
const lang_clojure = LangDef{ .name = "Clojure", .logo_key = "clojure", .kind = .programming, .chip_rgb = .{ 219, 88, 85 }, .syntax = lisp_style };
const lang_lisp = LangDef{ .name = "Lisp", .logo_key = "lisp", .kind = .programming, .chip_rgb = .{ 160, 140, 200 }, .syntax = lisp_style };
const lang_sol = LangDef{ .name = "Solidity", .logo_key = "solidity", .kind = .programming, .chip_rgb = .{ 170, 103, 70 }, .syntax = c_style };
const lang_verilog = LangDef{ .name = "Verilog", .logo_key = "verilog", .kind = .programming, .chip_rgb = .{ 178, 183, 248 }, .syntax = c_style };
const lang_vhdl = LangDef{ .name = "VHDL", .logo_key = "vhdl", .kind = .programming, .chip_rgb = .{ 173, 178, 253 }, .syntax = .{ .line = "--" } };
const lang_svelte = LangDef{ .name = "Svelte", .logo_key = "svelte", .kind = .markup, .chip_rgb = .{ 255, 62, 0 }, .syntax = xml_style };
const lang_vue = LangDef{ .name = "Vue", .logo_key = "vue", .kind = .markup, .chip_rgb = .{ 65, 184, 131 }, .syntax = xml_style };
const lang_graphql = LangDef{ .name = "GraphQL", .logo_key = "graphql", .kind = .data, .chip_rgb = .{ 225, 0, 152 }, .syntax = hash_only };
const lang_proto = LangDef{ .name = "Protobuf", .logo_key = "protobuf", .kind = .data, .chip_rgb = .{ 120, 170, 220 }, .syntax = c_style };
const lang_hcl = LangDef{ .name = "HCL", .logo_key = "hcl", .kind = .data, .chip_rgb = .{ 132, 79, 186 }, .syntax = .{ .line = "#", .line2 = "//", .block_start = "/*", .block_end = "*/" } };
const lang_fsharp = LangDef{ .name = "F#", .logo_key = "fsharp", .kind = .programming, .chip_rgb = .{ 184, 69, 252 }, .syntax = .{ .line = "//", .block_start = "(*", .block_end = "*)", .nested_block = true } };
const lang_d = LangDef{ .name = "D", .logo_key = "d", .kind = .programming, .chip_rgb = .{ 186, 89, 94 }, .syntax = .{ .line = "//", .block_start = "/*", .block_end = "*/" } };
const lang_pascal = LangDef{ .name = "Pascal", .logo_key = "pascal", .kind = .programming, .chip_rgb = .{ 227, 241, 113 }, .syntax = .{ .line = "//", .block_start = "{", .block_end = "}" } };
const lang_ada = LangDef{ .name = "Ada", .logo_key = "ada", .kind = .programming, .chip_rgb = .{ 2, 248, 140 }, .syntax = .{ .line = "--" } };
const lang_groovy = LangDef{ .name = "Groovy", .logo_key = "groovy", .kind = .programming, .chip_rgb = .{ 66, 152, 184 }, .syntax = c_style };
const lang_objc = LangDef{ .name = "Objective-C", .logo_key = "objective_c", .kind = .programming, .chip_rgb = .{ 67, 142, 255 }, .syntax = c_style };
const lang_glsl = LangDef{ .name = "GLSL", .logo_key = "glsl", .kind = .programming, .chip_rgb = .{ 86, 134, 165 }, .syntax = c_style };
const lang_cuda = LangDef{ .name = "CUDA", .logo_key = "cuda", .kind = .programming, .chip_rgb = .{ 118, 185, 0 }, .syntax = c_style };
const lang_tex = LangDef{ .name = "TeX", .logo_key = "tex", .kind = .markup, .chip_rgb = .{ 61, 97, 23 }, .syntax = tex_style };
const lang_elm = LangDef{ .name = "Elm", .logo_key = "elm", .kind = .programming, .chip_rgb = .{ 96, 181, 204 }, .syntax = haskell_style };
const lang_purs = LangDef{ .name = "PureScript", .logo_key = "purescript", .kind = .programming, .chip_rgb = .{ 120, 140, 210 }, .syntax = haskell_style };
const lang_racket = LangDef{ .name = "Racket", .logo_key = "racket", .kind = .programming, .chip_rgb = .{ 159, 29, 32 }, .syntax = lisp_style };
const lang_scheme = LangDef{ .name = "Scheme", .logo_key = "scheme", .kind = .programming, .chip_rgb = .{ 30, 74, 236 }, .syntax = lisp_style };
const lang_wasm = LangDef{ .name = "WebAssembly", .logo_key = "webassembly", .kind = .programming, .chip_rgb = .{ 101, 79, 240 }, .syntax = .{ .line = ";;", .block_start = "(;", .block_end = ";)", .nested_block = true } };
const lang_tcl = LangDef{ .name = "Tcl", .logo_key = "tcl", .kind = .programming, .chip_rgb = .{ 228, 204, 152 }, .syntax = hash_only };
const lang_prolog = LangDef{ .name = "Prolog", .logo_key = "prolog", .kind = .programming, .chip_rgb = .{ 116, 40, 60 }, .syntax = .{ .line = "%", .block_start = "/*", .block_end = "*/" } };
const lang_coffee = LangDef{ .name = "CoffeeScript", .logo_key = "coffeescript", .kind = .programming, .chip_rgb = .{ 120, 140, 180 }, .syntax = .{ .line = "#", .block_start = "###", .block_end = "###" } };
const lang_text = LangDef{ .name = "Plain Text", .logo_key = "text", .kind = .prose, .chip_rgb = .{ 140, 140, 140 }, .syntax = no_comments };

pub fn detectLanguageByName(filename: []const u8) ?*const LangDef {
    if (std.mem.eql(u8, filename, "Makefile") or
        std.mem.eql(u8, filename, "GNUmakefile") or
        std.mem.eql(u8, filename, "BSDmakefile")) return &lang_make;
    if (std.mem.eql(u8, filename, "Dockerfile") or std.mem.eql(u8, filename, "Containerfile")) return &lang_docker;
    if (std.mem.eql(u8, filename, "CMakeLists.txt")) return &lang_cmake;
    if (std.mem.eql(u8, filename, "Gemfile") or std.mem.eql(u8, filename, "Rakefile") or std.mem.eql(u8, filename, "Vagrantfile")) return &lang_ruby;
    if (std.mem.eql(u8, filename, "Justfile") or std.mem.eql(u8, filename, "justfile")) return &lang_make;
    if (std.mem.eql(u8, filename, "meson.build")) return &lang_python;
    if (std.mem.eql(u8, filename, "BUILD") or std.mem.eql(u8, filename, "WORKSPACE")) return &lang_python;

    const dot = std.mem.lastIndexOfScalar(u8, filename, '.') orelse return null;
    if (dot + 1 >= filename.len) return null;
    const ext_raw = filename[dot + 1 ..];
    if (ext_raw.len > 16) return null;
    var ext_buf: [16]u8 = undefined;
    for (ext_raw, 0..) |ch, i| {
        ext_buf[i] = if (ch >= 'A' and ch <= 'Z') ch + 32 else ch;
    }
    const ext = ext_buf[0..ext_raw.len];

    const MapEntry = struct { []const u8, *const LangDef };
    const map = [_]MapEntry{
        .{ "zig", &lang_zig },
        .{ "zon", &lang_zig },
        .{ "rs", &lang_rust },
        .{ "c", &lang_c },
        .{ "h", &lang_c_hdr },
        .{ "cpp", &lang_cpp },
        .{ "cc", &lang_cpp },
        .{ "cxx", &lang_cpp },
        .{ "hpp", &lang_cpp },
        .{ "hh", &lang_cpp },
        .{ "hxx", &lang_cpp },
        .{ "cs", &lang_csharp },
        .{ "go", &lang_go },
        .{ "py", &lang_python },
        .{ "pyi", &lang_python },
        .{ "js", &lang_js },
        .{ "mjs", &lang_js },
        .{ "cjs", &lang_js },
        .{ "jsx", &lang_js },
        .{ "ts", &lang_ts },
        .{ "mts", &lang_ts },
        .{ "cts", &lang_ts },
        .{ "tsx", &lang_ts },
        .{ "java", &lang_java },
        .{ "kt", &lang_kotlin },
        .{ "kts", &lang_kotlin },
        .{ "swift", &lang_swift },
        .{ "rb", &lang_ruby },
        .{ "php", &lang_php },
        .{ "lua", &lang_lua },
        .{ "sh", &lang_shell },
        .{ "bash", &lang_bash },
        .{ "zsh", &lang_zsh },
        .{ "fish", &lang_fish },
        .{ "nu", &lang_nu },
        .{ "ps1", &lang_ps },
        .{ "psm1", &lang_ps },
        .{ "nix", &lang_nix },
        .{ "hs", &lang_haskell },
        .{ "ml", &lang_ocaml },
        .{ "mli", &lang_ocaml },
        .{ "ex", &lang_elixir },
        .{ "exs", &lang_elixir },
        .{ "erl", &lang_erlang },
        .{ "hrl", &lang_erlang },
        .{ "scala", &lang_scala },
        .{ "sc", &lang_scala },
        .{ "dart", &lang_dart },
        .{ "odin", &lang_odin },
        .{ "nim", &lang_nim },
        .{ "cr", &lang_crystal },
        .{ "s", &lang_asm },
        .{ "asm", &lang_asm },
        .{ "html", &lang_html },
        .{ "htm", &lang_html },
        .{ "css", &lang_css },
        .{ "scss", &lang_sass },
        .{ "sass", &lang_sass },
        .{ "sql", &lang_sql },
        .{ "yaml", &lang_yaml },
        .{ "yml", &lang_yaml },
        .{ "json", &lang_json },
        .{ "jsonc", &lang_jsonc },
        .{ "toml", &lang_toml },
        .{ "md", &lang_md },
        .{ "markdown", &lang_md },
        .{ "xml", &lang_xml },
        .{ "svg", &lang_xml },
        .{ "r", &lang_r },
        .{ "jl", &lang_julia },
        .{ "pl", &lang_perl },
        .{ "pm", &lang_perl },
        .{ "f90", &lang_fortran },
        .{ "f95", &lang_fortran },
        .{ "f03", &lang_fortran },
        .{ "f", &lang_fortran },
        .{ "clj", &lang_clojure },
        .{ "cljs", &lang_clojure },
        .{ "cljc", &lang_clojure },
        .{ "lisp", &lang_lisp },
        .{ "el", &lang_lisp },
        .{ "sol", &lang_sol },
        .{ "v", &lang_verilog },
        .{ "sv", &lang_verilog },
        .{ "vhd", &lang_vhdl },
        .{ "vhdl", &lang_vhdl },
        .{ "svelte", &lang_svelte },
        .{ "vue", &lang_vue },
        .{ "graphql", &lang_graphql },
        .{ "gql", &lang_graphql },
        .{ "proto", &lang_proto },
        .{ "tf", &lang_hcl },
        .{ "hcl", &lang_hcl },
        .{ "fs", &lang_fsharp },
        .{ "fsx", &lang_fsharp },
        .{ "d", &lang_d },
        .{ "pas", &lang_pascal },
        .{ "adb", &lang_ada },
        .{ "ads", &lang_ada },
        .{ "groovy", &lang_groovy },
        .{ "gradle", &lang_groovy },
        .{ "m", &lang_objc },
        .{ "mm", &lang_objc },
        .{ "glsl", &lang_glsl },
        .{ "vert", &lang_glsl },
        .{ "frag", &lang_glsl },
        .{ "cu", &lang_cuda },
        .{ "cuh", &lang_cuda },
        .{ "tex", &lang_tex },
        .{ "elm", &lang_elm },
        .{ "purs", &lang_purs },
        .{ "rkt", &lang_racket },
        .{ "scm", &lang_scheme },
        .{ "wat", &lang_wasm },
        .{ "wast", &lang_wasm },
        .{ "tcl", &lang_tcl },
        .{ "pro", &lang_prolog },
        .{ "coffee", &lang_coffee },
        .{ "txt", &lang_text },
        .{ "cmake", &lang_cmake },
        .{ "mk", &lang_make },
    };
    for (map) |m| {
        if (std.mem.eql(u8, ext, m[0])) return m[1];
    }
    return null;
}

// ---------------- Line Counter (Code / Comments / Blanks) ----------------

pub const LineCounts = struct {
    code: usize = 0,
    comments: usize = 0,
    blanks: usize = 0,
};

pub fn countLines(data: []const u8, syntax: CommentSyntax) LineCounts {
    var counts = LineCounts{};
    if (data.len == 0) return counts;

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

// ---------------- .gitignore Matcher ----------------

const IgnoreRule = struct {
    pattern: []u8,
    base_dir: []const u8, // relative dir where this .gitignore lives ("" for root)
    negated: bool,
    dir_only: bool,
    anchored: bool,
};

const IgnoreList = struct {
    gpa: std.mem.Allocator,
    rules: std.ArrayList(IgnoreRule) = .empty,
    dir_slices: std.ArrayList([]u8) = .empty,

    fn init(gpa: std.mem.Allocator) IgnoreList {
        return .{ .gpa = gpa };
    }

    fn deinit(self: *IgnoreList) void {
        for (self.rules.items) |r| self.gpa.free(r.pattern);
        self.rules.deinit(self.gpa);
        for (self.dir_slices.items) |d| self.gpa.free(d);
        self.dir_slices.deinit(self.gpa);
    }

    fn addFile(self: *IgnoreList, file_path: []const u8, base_dir: []const u8) void {
        const raw = git_store.readFileAlloc(self.gpa, file_path, 1024 * 1024) orelse return;
        defer self.gpa.free(raw);

        const base_copy = self.gpa.dupe(u8, base_dir) catch return;
        self.dir_slices.append(self.gpa, base_copy) catch {
            self.gpa.free(base_copy);
            return;
        };

        var lines = std.mem.splitScalar(u8, raw, '\n');
        while (lines.next()) |ln| {
            var line = std.mem.trimEnd(u8, ln, "\r");
            // Trim trailing unescaped spaces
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

            const pat = self.gpa.dupe(u8, line) catch continue;
            self.rules.append(self.gpa, .{
                .pattern = pat,
                .base_dir = base_copy,
                .negated = negated,
                .dir_only = dir_only,
                .anchored = anchored,
            }) catch self.gpa.free(pat);
        }
    }

    fn isIgnored(self: *const IgnoreList, rel_path: []const u8, name: []const u8, is_dir: bool) bool {
        var ignored = false;
        for (self.rules.items) |rule| {
            if (rule.dir_only and !is_dir) continue;
            const sub = if (rule.base_dir.len == 0)
                rel_path
            else if (std.mem.startsWith(u8, rel_path, rule.base_dir) and
                rel_path.len > rule.base_dir.len and rel_path[rule.base_dir.len] == '/')
                rel_path[rule.base_dir.len + 1 ..]
            else
                continue;

            const matched = if (rule.anchored)
                globMatch(rule.pattern, sub)
            else
                globMatch(rule.pattern, name);

            if (matched) ignored = !rule.negated;
        }
        return ignored;
    }
};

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
            // Try matching rest of pattern at current position; if it fails, advance ti.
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

// ---------------- Scan & Display Aggregation ----------------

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

    pub fn deinit(self: *ScanResult, gpa: std.mem.Allocator) void {
        gpa.free(self.display_langs);
        for (self.rel_paths) |p| gpa.free(p);
        gpa.free(self.rel_paths);
    }
};

fn isDefaultSkippedDir(name: []const u8) bool {
    const dirs = [_][]const u8{
        ".git",      "node_modules", ".zig-cache", "zig-out",
        "target",    "__pycache__",  ".venv",      "venv",
        ".next",     ".nuxt",        "dist",
    };
    for (dirs) |d| {
        if (std.mem.eql(u8, name, d)) return true;
    }
    return false;
}

fn scanDirRecursive(
    gpa: std.mem.Allocator,
    abs_root: []const u8,
    rel_dir: []const u8,
    ignores: *IgnoreList,
    lang_map: *std.StringHashMap(LangStat),
    rel_paths: *std.ArrayList([]u8),
    total_files: *usize,
    total_size: *u64,
    has_git: bool,
) void {
    const dir_path = if (rel_dir.len == 0)
        gpa.dupe(u8, abs_root) catch return
    else
        git_store.joinPath(gpa, abs_root, rel_dir) catch return;
    defer gpa.free(dir_path);

    const gi_path = git_store.joinPath(gpa, dir_path, ".gitignore") catch null;
    if (gi_path) |gp| {
        defer gpa.free(gp);
        const st = git_store.statPath(gp);
        if (st.is_file) ignores.addFile(gp, rel_dir);
    }

    const entries = git_store.listDir(gpa, dir_path);
    defer git_store.freeDirEntries(gpa, entries);

    for (entries) |e| {
        if (std.mem.eql(u8, e.name, ".git")) continue;
        const rel = if (rel_dir.len == 0)
            gpa.dupe(u8, e.name) catch continue
        else
            std.fmt.allocPrint(gpa, "{s}/{s}", .{ rel_dir, e.name }) catch continue;

        if (ignores.isIgnored(rel, e.name, e.is_dir)) {
            gpa.free(rel);
            continue;
        }
        if (!has_git and e.is_dir and isDefaultSkippedDir(e.name)) {
            gpa.free(rel);
            continue;
        }

        if (e.is_dir) {
            scanDirRecursive(gpa, abs_root, rel, ignores, lang_map, rel_paths, total_files, total_size, has_git);
            gpa.free(rel);
            continue;
        }

        if (!e.is_file) {
            gpa.free(rel);
            continue;
        }

        const full = git_store.joinPath(gpa, abs_root, rel) catch {
            gpa.free(rel);
            continue;
        };
        defer gpa.free(full);

        const st = git_store.statPath(full);
        total_files.* += 1;
        total_size.* += st.size;
        rel_paths.append(gpa, rel) catch {
            gpa.free(rel);
            continue;
        };

        const def = detectLanguageByName(e.name) orelse continue;
        if (st.size > 8 * 1024 * 1024) continue;

        const content = git_store.readFileAlloc(gpa, full, 8 * 1024 * 1024) orelse continue;
        defer gpa.free(content);
        if (git_store.isBinaryBytes(content)) continue;

        const lc = countLines(content, def.syntax);
        const gop = lang_map.getOrPut(def.name) catch continue;
        if (!gop.found_existing) {
            const chip = if (lang_ascii.find(def.logo_key)) |le| le.chip_rgb else def.chip_rgb;
            gop.value_ptr.* = .{
                .name = def.name,
                .logo_key = def.logo_key,
                .kind = def.kind,
                .chip_rgb = chip,
                .code = 0,
                .comments = 0,
                .blanks = 0,
                .files = 0,
                .bytes = 0,
            };
        }
        gop.value_ptr.code += lc.code;
        gop.value_ptr.comments += lc.comments;
        gop.value_ptr.blanks += lc.blanks;
        gop.value_ptr.files += 1;
        gop.value_ptr.bytes += st.size;
    }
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
    var ignores = IgnoreList.init(gpa);
    defer ignores.deinit();

    if (common_git_dir) |cd| {
        const exc = try git_store.joinPath(gpa, cd, "info/exclude");
        defer gpa.free(exc);
        ignores.addFile(exc, "");
    }

    var lang_map = std.StringHashMap(LangStat).init(gpa);
    defer lang_map.deinit();

    var rel_paths: std.ArrayList([]u8) = .empty;
    errdefer {
        for (rel_paths.items) |p| gpa.free(p);
        rel_paths.deinit(gpa);
    }

    var total_files: usize = 0;
    var total_size: u64 = 0;
    scanDirRecursive(gpa, abs_root, "", &ignores, &lang_map, &rel_paths, &total_files, &total_size, common_git_dir != null);

    var total_code: usize = 0;
    var total_comments: usize = 0;
    var total_blanks: usize = 0;

    var raw_list: std.ArrayList(LangStat) = .empty;
    defer raw_list.deinit(gpa);
    {
        var it = lang_map.valueIterator();
        while (it.next()) |v| {
            total_code += v.code;
            total_comments += v.comments;
            total_blanks += v.blanks;
            if (v.code + v.comments + v.blanks > 0) {
                try raw_list.append(gpa, v.*);
            }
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

    return .{
        .display_langs = try merged.toOwnedSlice(gpa),
        .primary_lang_key = primary_key,
        .total_code = total_code,
        .total_comments = total_comments,
        .total_blanks = total_blanks,
        .total_files = total_files,
        .total_size = total_size,
        .rel_paths = try rel_paths.toOwnedSlice(gpa),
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
