const std = @import("std");
const build_options = @import("build_options");
const types = @import("types.zig");
const config = @import("config.zig");
const util = @import("util.zig");
const logo = @import("logo.zig");
const render_mod = @import("render.zig");
const detect = @import("detect.zig");
const detect_git = @import("detect_git.zig");
const spin = @import("spin.zig");
const qr = @import("qr.zig");
const fire = @import("fire.zig");
const detect_media = @import("detect_media.zig");
const hw = @import("hw.zig");
const image = @import("image.zig");

export fn shitfetch_mr_dump(a: ?*anyopaque, b: ?*anyopaque) callconv(.c) void {
    if (comptime @import("builtin").os.tag == .macos) {
        detect_media.shitfetch_mr_dump(a, b);
    }
}

const help_str =
    \\shitfetch - fast, minimal system fetch
    \\
    \\usage:
    \\  shitfetch [options]
    \\
    \\options:
    \\  -h, --help        show help
    \\  -v, --version     show version
    \\  -g, --git [PATH]  show git/repository info (defaults to .)
    \\      --cpu         show detailed CPU architecture info
    \\      --gpu         show detailed GPU hardware info
    \\  -l, --logo NAME   set logo name (or none)
    \\      --image PATH  render an image as the logo (Kitty, iTerm2, or half-blocks)
    \\      --image-protocol MODE  image mode (auto, kitty, iterm2, halfblock)
    \\      --save PATH   export output as a PNG terminal card
    \\      --obj PATH    render a Wavefront .obj 3D mesh as the logo
    \\  -t, --template    set template (default or mini)
    \\      --modules CSV set module order, e.g. os,kernel,shell,local-ip
    \\  -c, --config PATH load config file
    \\      --no-config   skip automatic config loading
    \\      --perf        show per-module execution time in milliseconds
    \\      --fire        animate PSX DOOM fire burning the logo
    \\      --qr[=TEXT]   render a QR code as the logo (defaults to repo URL or host)
    \\      --uwu         uwu-ify the info text
    \\
    \\spin options:
    \\      --spin[=AXIS] animate the logo as spinning 2.5D relief (x, y, xy or z)
    \\      --spin-speed N    radians per second (0.05-20, default 1)
    \\      --spin-size N     projection scale (0.5-5, default 1)
    \\      --spin-depth N    relief thickness (0.1-10, 0 = auto)
    \\      --spin-height N   relief rows (6-200, 0 = auto)
    \\      --spin-frames N   stop after N frames (0 = until a key is pressed)
    \\      --spin-fps N      frames per second (1-120, default 30)
    \\      --spin-light DIR  light direction (top-left, top, front, right, ...)
    \\      --spin-shade MODE relief glyphs (auto, ascii, braille, blocks)
    \\      --spin-chars STR  shading ramp from darkest to brightest
    \\
;

fn writeOut(s: []const u8) void {
    util.writeStdout(s);
}

fn writeErr(s: []const u8) void {
    util.writeStderr(s);
}

fn printErr(comptime fmt: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt, args) catch return;
    writeErr(s);
}

const SpinFlags = struct {
    enabled: bool = false,
    axis: bool = false,
    light: bool = false,
    shade: bool = false,
    speed: bool = false,
    size: bool = false,
    depth: bool = false,
    height: bool = false,
    frames: bool = false,
    fps: bool = false,
    ramp: bool = false,
};

const FlagMatch = union(enum) {
    none,
    missing,
    value: []const u8,
};

fn flagValue(args: []const []const u8, idx: *usize, name: []const u8) FlagMatch {
    const arg = args[idx.*];
    if (std.mem.eql(u8, arg, name)) {
        if (idx.* + 1 >= args.len) return .missing;
        idx.* += 1;
        return .{ .value = args[idx.*] };
    }
    if (arg.len > name.len and std.mem.startsWith(u8, arg, name) and arg[name.len] == '=') {
        return .{ .value = arg[name.len + 1 ..] };
    }
    return .none;
}

fn parseFloat(s: []const u8) ?f32 {
    if (s.len == 0) return null;
    const v = std.fmt.parseFloat(f64, s) catch return null;
    if (!std.math.isFinite(v)) return null;
    return @floatCast(v);
}

fn parseLong(s: []const u8) ?c_long {
    if (s.len == 0) return null;
    return std.fmt.parseInt(c_long, s, 10) catch null;
}

const SpinParseResult = enum { not_spin, ok, err };

fn parseSpinArg(args: []const []const u8, idx: *usize, spin_cli: *types.SpinSettings, set: *SpinFlags) SpinParseResult {
    const flag = args[idx.*];
    if (std.mem.eql(u8, flag, "--spin")) {
        spin_cli.enabled = true;
        set.enabled = true;
        return .ok;
    }
    if (std.mem.startsWith(u8, flag, "--spin=")) {
        const axis = types.SpinAxis.parse(flag[7..]) orelse {
            printErr("shitfetch: unknown spin axis: {s}\n", .{flag[7..]});
            return .err;
        };
        spin_cli.axis = axis;
        spin_cli.enabled = true;
        set.enabled = true;
        set.axis = true;
        return .ok;
    }
    if (!std.mem.startsWith(u8, flag, "--spin-")) return .not_spin;

    switch (flagValue(args, idx, "--spin-light")) {
        .none => {},
        .missing => {
            printErr("shitfetch: unknown spin light: (missing)\n", .{});
            return .err;
        },
        .value => |v| {
            spin_cli.light = types.SpinLight.parse(v) orelse {
                printErr("shitfetch: unknown spin light: {s}\n", .{v});
                return .err;
            };
            set.light = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-shade")) {
        .none => {},
        .missing => {
            printErr("shitfetch: unknown spin shade: (missing)\n", .{});
            return .err;
        },
        .value => |v| {
            spin_cli.shade = types.SpinShade.parse(v) orelse {
                printErr("shitfetch: unknown spin shade: {s}\n", .{v});
                return .err;
            };
            set.shade = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-chars")) {
        .none => {},
        .missing => {
            writeErr("shitfetch: --spin-chars needs a non-empty ramp\n");
            return .err;
        },
        .value => |v| {
            if (v.len == 0) {
                writeErr("shitfetch: --spin-chars needs a non-empty ramp\n");
                return .err;
            }
            types.copyZ(&spin_cli.ramp, v);
            set.ramp = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-speed")) {
        .none => {},
        .missing => {
            printErr("shitfetch: invalid value for {s}\n", .{flag});
            return .err;
        },
        .value => |v| {
            spin_cli.speed = parseFloat(v) orelse {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            };
            set.speed = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-size")) {
        .none => {},
        .missing => {
            printErr("shitfetch: invalid value for {s}\n", .{flag});
            return .err;
        },
        .value => |v| {
            spin_cli.size = parseFloat(v) orelse {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            };
            set.size = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-depth")) {
        .none => {},
        .missing => {
            printErr("shitfetch: invalid value for {s}\n", .{flag});
            return .err;
        },
        .value => |v| {
            spin_cli.depth = parseFloat(v) orelse {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            };
            set.depth = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-height")) {
        .none => {},
        .missing => {
            printErr("shitfetch: invalid value for {s}\n", .{flag});
            return .err;
        },
        .value => |v| {
            const n = parseLong(v) orelse {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            };
            if (n < std.math.minInt(c_int) or n > std.math.maxInt(c_int)) {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            }
            spin_cli.height = @intCast(n);
            set.height = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-frames")) {
        .none => {},
        .missing => {
            printErr("shitfetch: invalid value for {s}\n", .{flag});
            return .err;
        },
        .value => |v| {
            spin_cli.frames = parseLong(v) orelse {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            };
            set.frames = true;
            return .ok;
        },
    }
    switch (flagValue(args, idx, "--spin-fps")) {
        .none => {},
        .missing => {
            printErr("shitfetch: invalid value for {s}\n", .{flag});
            return .err;
        },
        .value => |v| {
            const n = parseLong(v) orelse {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            };
            if (n < std.math.minInt(c_int) or n > std.math.maxInt(c_int)) {
                printErr("shitfetch: invalid value for {s}\n", .{flag});
                return .err;
            }
            spin_cli.fps = @intCast(n);
            set.fps = true;
            return .ok;
        },
    }
    return .not_spin;
}

pub fn main(init: std.process.Init) u8 {
    const gpa = init.gpa;

    const args_slice = init.minimal.args.toSlice(init.arena.allocator()) catch {
        writeErr("shitfetch: out of memory\n");
        return 1;
    };

    var args_list = gpa.alloc([]const u8, args_slice.len) catch {
        writeErr("shitfetch: out of memory\n");
        return 1;
    };
    defer gpa.free(args_list);
    for (args_slice, 0..) |a, i| args_list[i] = a;

    const settings = gpa.create(types.Settings) catch {
        writeErr("shitfetch: out of memory\n");
        return 1;
    };
    defer gpa.destroy(settings);
    types.initSettings(settings, build_options.ascii_dir);

    var spin_cli = settings.spin;
    var spin_set = SpinFlags{};

    var requested_template: types.Template = .default;
    var template_set = false;
    var requested_logo: [64]u8 = @splat(0);
    var logo_set = false;
    var requested_obj: ?[]const u8 = null;
    var requested_image: ?[]const u8 = null;
    var requested_image_proto: ?types.ImageProtocol = null;
    var requested_save: ?[]const u8 = null;
    var requested_modules: ?[]const u8 = null;
    var config_path: ?[]const u8 = null;
    var explicit_config = false;
    var load_config = true;
    var perf_set = false;
    var uwu_set = false;
    var fire_set = false;
    var qr_set = false;
    var qr_text: ?[]const u8 = null;
    var git_mode = false;
    var git_path: ?[]const u8 = null;
    var cpu_mode = false;
    var gpu_mode = false;

    var i: usize = 1;
    while (i < args_list.len) : (i += 1) {
        const arg = args_list[i];
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            writeOut(help_str);
            return 0;
        }
        if (std.mem.eql(u8, arg, "-v") or std.mem.eql(u8, arg, "--version")) {
            var vbuf: [64]u8 = undefined;
            const vs = std.fmt.bufPrint(&vbuf, "shitfetch {s}\n", .{build_options.version}) catch "";
            writeOut(vs);
            return 0;
        }
        if (std.mem.eql(u8, arg, "-g") or std.mem.eql(u8, arg, "--git")) {
            git_mode = true;
            if (i + 1 < args_list.len and args_list[i + 1].len > 0 and args_list[i + 1][0] != '-') {
                i += 1;
                git_path = args_list[i];
            }
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--git=")) {
            git_mode = true;
            const val = arg[6..];
            if (val.len > 0) git_path = val;
            continue;
        }
        if (std.mem.eql(u8, arg, "-l") or std.mem.eql(u8, arg, "--logo")) {
            if (i + 1 >= args_list.len) {
                printErr("shitfetch: missing value for {s}\n", .{arg});
                return 1;
            }
            i += 1;
            types.copyZ(&requested_logo, args_list[i]);
            logo_set = true;
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--logo=")) {
            types.copyZ(&requested_logo, arg[7..]);
            logo_set = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--obj")) {
            if (i + 1 >= args_list.len or args_list[i + 1].len == 0) {
                writeErr("shitfetch: missing value for --obj\n");
                return 1;
            }
            i += 1;
            requested_obj = args_list[i];
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--obj=")) {
            if (arg.len == 6) {
                writeErr("shitfetch: missing value for --obj\n");
                return 1;
            }
            requested_obj = arg[6..];
            continue;
        }
        if (std.mem.eql(u8, arg, "--image")) {
            if (i + 1 >= args_list.len or args_list[i + 1].len == 0) {
                writeErr("shitfetch: missing value for --image\n");
                return 1;
            }
            i += 1;
            requested_image = args_list[i];
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--image=")) {
            if (arg.len == 8) {
                writeErr("shitfetch: missing value for --image\n");
                return 1;
            }
            requested_image = arg[8..];
            continue;
        }
        if (std.mem.eql(u8, arg, "--image-protocol")) {
            if (i + 1 >= args_list.len or args_list[i + 1].len == 0) {
                writeErr("shitfetch: missing value for --image-protocol\n");
                return 1;
            }
            i += 1;
            requested_image_proto = types.ImageProtocol.parse(args_list[i]) orelse {
                printErr("shitfetch: unknown image protocol: {s}\n", .{args_list[i]});
                return 1;
            };
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--image-protocol=")) {
            const val = arg[17..];
            requested_image_proto = types.ImageProtocol.parse(val) orelse {
                printErr("shitfetch: unknown image protocol: {s}\n", .{val});
                return 1;
            };
            continue;
        }
        if (std.mem.eql(u8, arg, "--save")) {
            if (i + 1 >= args_list.len or args_list[i + 1].len == 0) {
                writeErr("shitfetch: missing value for --save\n");
                return 1;
            }
            i += 1;
            requested_save = args_list[i];
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--save=")) {
            if (arg.len == 7) {
                writeErr("shitfetch: missing value for --save\n");
                return 1;
            }
            requested_save = arg[7..];
            continue;
        }
        if (std.mem.eql(u8, arg, "-t") or std.mem.eql(u8, arg, "--template")) {
            if (i + 1 >= args_list.len) {
                printErr("shitfetch: missing value for {s}\n", .{arg});
                return 1;
            }
            i += 1;
            const val = args_list[i];
            if (std.mem.eql(u8, val, "default")) {
                requested_template = .default;
                template_set = true;
            } else if (std.mem.eql(u8, val, "mini")) {
                requested_template = .mini;
                template_set = true;
            } else {
                printErr("shitfetch: unknown template: {s}\n", .{val});
                return 1;
            }
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--template=")) {
            const val = arg[11..];
            if (std.mem.eql(u8, val, "default")) {
                requested_template = .default;
                template_set = true;
            } else if (std.mem.eql(u8, val, "mini")) {
                requested_template = .mini;
                template_set = true;
            } else {
                printErr("shitfetch: unknown template: {s}\n", .{val});
                return 1;
            }
            continue;
        }
        if (std.mem.eql(u8, arg, "--modules")) {
            if (i + 1 >= args_list.len) {
                printErr("shitfetch: missing value for {s}\n", .{arg});
                return 1;
            }
            i += 1;
            requested_modules = args_list[i];
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--modules=")) {
            requested_modules = arg[10..];
            continue;
        }
        if (std.mem.eql(u8, arg, "-c") or std.mem.eql(u8, arg, "--config")) {
            if (i + 1 >= args_list.len) {
                printErr("shitfetch: missing value for {s}\n", .{arg});
                return 1;
            }
            i += 1;
            config_path = args_list[i];
            explicit_config = true;
            load_config = true;
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--config=")) {
            config_path = arg[9..];
            explicit_config = true;
            load_config = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--no-config")) {
            config_path = null;
            explicit_config = false;
            load_config = false;
            continue;
        }
        if (std.mem.eql(u8, arg, "--perf")) {
            perf_set = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--uwu")) {
            uwu_set = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--fire")) {
            fire_set = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--cpu")) {
            cpu_mode = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--gpu")) {
            gpu_mode = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--qr")) {
            qr_set = true;
            if (i + 1 < args_list.len and args_list[i + 1].len > 0 and args_list[i + 1][0] != '-') {
                i += 1;
                qr_text = args_list[i];
            }
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--qr=")) {
            qr_set = true;
            const val = arg[5..];
            if (val.len > 0) qr_text = val;
            continue;
        }
        if (std.mem.startsWith(u8, arg, "--spin")) {
            switch (parseSpinArg(args_list, &i, &spin_cli, &spin_set)) {
                .err => return 1,
                .ok => continue,
                .not_spin => {},
            }
        }

        printErr("shitfetch: unknown option: {s}\n", .{arg});
        writeErr(help_str);
        return 1;
    }

    var default_cfg_buf: [types.max_path]u8 = @splat(0);
    var config_err: [512]u8 = @splat(0);
    if (load_config) {
        if (!explicit_config and config.defaultConfigPath(&default_cfg_buf) and
            util.fileExists(types.cstrSlice(&default_cfg_buf)))
        {
            config_path = types.cstrSlice(&default_cfg_buf);
        }
        if (config_path) |cp| {
            if (!config.loadConfig(gpa, settings, cp, &config_err)) {
                printErr("shitfetch: config: {s}\n", .{types.cstrSlice(&config_err)});
                return 1;
            }
        }
    }

    if (git_mode) settings.git.enabled = true;
    if (git_path) |gp| types.copyZ(&settings.git.path, gp);
    if (template_set) {
        types.applyTemplate(settings, requested_template);
        types.applyGitTemplate(settings, requested_template);
    }
    if (requested_modules) |csv| {
        const ok = if (settings.git.enabled)
            config.applyGitModulesCsv(settings, csv, &config_err)
        else
            config.applyModulesCsv(gpa, settings, csv, &config_err);
        if (!ok) {
            printErr("shitfetch: modules: {s}\n", .{types.cstrSlice(&config_err)});
            return 1;
        }
    }
    if (logo_set) {
        const l = types.cstrSlice(&requested_logo);
        types.copyZ(&settings.logo, l);
        settings.show_logo = !std.mem.eql(u8, l, "none");
    }
    if (perf_set) settings.show_perf = true;
    if (uwu_set) settings.uwu = true;
    if (fire_set) settings.fire = true;
    if (qr_set) settings.qr_enabled = true;
    if (qr_text) |qt| types.copyZ(&settings.qr_text, qt);
    if (spin_set.enabled) settings.spin.enabled = spin_cli.enabled;
    if (spin_set.axis) settings.spin.axis = spin_cli.axis;
    if (spin_set.light) settings.spin.light = spin_cli.light;
    if (spin_set.shade) settings.spin.shade = spin_cli.shade;
    if (spin_set.speed) settings.spin.speed = spin_cli.speed;
    if (spin_set.size) settings.spin.size = spin_cli.size;
    if (spin_set.depth) settings.spin.depth = spin_cli.depth;
    if (spin_set.height) settings.spin.height = spin_cli.height;
    if (spin_set.frames) settings.spin.frames = spin_cli.frames;
    if (spin_set.fps) settings.spin.fps = spin_cli.fps;
    if (spin_set.ramp) types.copyZ(&settings.spin.ramp, types.cstrSlice(&spin_cli.ramp));
    if (requested_obj) |op| types.copyZ(&settings.spin.obj_path, op);
    if (requested_image) |ip| types.copyZ(&settings.image_path, ip);
    if (requested_image_proto) |pp| settings.image_protocol = pp;
    if (requested_save) |sp| types.copyZ(&settings.save_path, sp);
    spin.clampSpin(&settings.spin);

    if (cpu_mode) {
        hw.runCpu(gpa, settings);
        return 0;
    }
    if (gpu_mode) {
        hw.runGpu(gpa, settings);
        return 0;
    }

    if (settings.git.enabled) {
        const git_data = detect_git.collectGitData(gpa, settings) catch {
            writeErr("shitfetch: failed to inspect repository\n");
            return 1;
        };
        defer git_data.deinit();

        var key_color_buf: [32]u8 = @splat(0);
        logo.logoMainColorEx(gpa, settings, git_data.primaryLangKey(), &key_color_buf, .lang);
        const key_color = types.cstrSlice(&key_color_buf);

        var qr_payload_buf: [512]u8 = undefined;
        var qr_matrix = qr.Matrix{};
        if (settings.qr_enabled and settings.show_logo) {
            const payload = qr.resolvePayload(settings, null, git_data, &qr_payload_buf);
            if (!qr.encode(payload, &qr_matrix)) {
                writeErr("shitfetch: qr: text too long (max 271 bytes)\n");
                return 1;
            }
        }

        if (settings.fire and settings.show_logo) {
            if (fire.runGit(gpa, settings, git_data, key_color)) return 0;
        } else if (settings.spin.enabled and settings.show_logo) {
            if (spin.spinRunGit(gpa, settings, git_data, key_color) and (settings.spin.obj_path[0] != 0 or settings.qr_enabled)) {
                return 0;
            }
        }

        const info_lines = gpa.alloc(types.InfoLine, types.max_info_lines) catch {
            writeErr("shitfetch: out of memory\n");
            return 1;
        };
        defer gpa.free(info_lines);
        const logo_lines = gpa.alloc(types.LogoLine, types.max_logo_lines) catch {
            writeErr("shitfetch: out of memory\n");
            return 1;
        };
        defer gpa.free(logo_lines);

        var info_count = render_mod.buildGitInfoLines(settings, key_color, git_data, info_lines);
        var logo_count: usize = 0;
        var effective_key: []const u8 = key_color;
        var img_accent: [32]u8 = @splat(0);
        var proto_img: ?image.ProtoImage = null;
        defer if (proto_img) |p| gpa.free(p.seq);

        if (settings.show_logo and settings.image_path[0] != 0) {
            var img_err: [256]u8 = @splat(0);
            const total_rows = info_count +
                (if (settings.show_header) (if (settings.template == .mini) @as(usize, 1) else 2) else 0) +
                (if (settings.show_ansi) @as(usize, 3) else 0);
            const req_proto: types.ImageProtocol = if (settings.save_path[0] != 0 and settings.image_protocol == .auto) .halfblock else settings.image_protocol;
            logo_count = image.loadImageLogo(gpa, types.cstrSlice(&settings.image_path), req_proto, total_rows, logo_lines, &img_accent, &proto_img, &img_err);
            if (logo_count == 0) {
                if (img_err[0] != 0) printErr("shitfetch: image: {s}\n", .{types.cstrSlice(&img_err)});
                return 1;
            }
            if (std.mem.eql(u8, types.cstrSlice(&settings.key_color_spec), "logo") and img_accent[0] != 0) {
                effective_key = types.cstrSlice(&img_accent);
                info_count = render_mod.buildGitInfoLines(settings, effective_key, git_data, info_lines);
            }
        } else if (settings.show_logo and settings.fire) {
            const total_rows = info_count +
                (if (settings.show_header) (if (settings.template == .mini) @as(usize, 1) else 2) else 0) +
                (if (settings.show_ansi) @as(usize, 3) else 0);
            logo_count = fire.renderStaticLogoLines(gpa, settings, git_data.primaryLangKey(), .lang, null, git_data, total_rows, logo_lines);
        } else if (settings.show_logo and settings.qr_enabled) {
            logo_count = qr.renderLogoLines(&qr_matrix, key_color, logo_lines);
        } else if (settings.show_logo and settings.spin.obj_path[0] != 0) {
            var obj_err: [256]u8 = @splat(0);
            const total_rows = info_count +
                (if (settings.show_header) (if (settings.template == .mini) @as(usize, 1) else 2) else 0) +
                (if (settings.show_ansi) @as(usize, 3) else 0);
            logo_count = spin.loadObjLogoEx(gpa, settings, git_data.primaryLangKey(), total_rows, logo_lines, &obj_err, .lang);
            if (logo_count == 0) {
                if (obj_err[0] != 0) printErr("shitfetch: obj: {s}\n", .{types.cstrSlice(&obj_err)});
                return 1;
            }
        } else {
            logo_count = logo.loadLogoEx(gpa, settings, git_data.primaryLangKey(), logo_lines, .lang);
        }

        render_mod.renderWithHeaderEx(settings, logo_lines[0..logo_count], info_lines[0..info_count], effective_key, .{
            .left = git_data.repoName(),
            .right = git_data.branchName(),
        }, proto_img);
        return 0;
    }

    const data = gpa.create(types.Data) catch {
        writeErr("shitfetch: out of memory\n");
        return 1;
    };
    defer gpa.destroy(data);

    detect.collectData(gpa, settings, data);

    var key_color_buf: [32]u8 = @splat(0);
    logo.logoMainColor(gpa, settings, types.cstrSlice(&data.os_id), &key_color_buf);
    const key_color = types.cstrSlice(&key_color_buf);

    var qr_payload_buf: [512]u8 = undefined;
    var qr_matrix = qr.Matrix{};
    if (settings.qr_enabled and settings.show_logo) {
        const payload = qr.resolvePayload(settings, data, null, &qr_payload_buf);
        if (!qr.encode(payload, &qr_matrix)) {
            writeErr("shitfetch: qr: text too long (max 271 bytes)\n");
            return 1;
        }
    }

    if (settings.fire and settings.show_logo) {
        if (fire.run(gpa, settings, data, key_color)) return 0;
    } else if (settings.spin.enabled and settings.show_logo) {
        if (spin.spinRun(gpa, settings, data, key_color) and (settings.spin.obj_path[0] != 0 or settings.qr_enabled)) {
            return 0;
        }
    }

    const info_lines = gpa.alloc(types.InfoLine, types.max_info_lines) catch {
        writeErr("shitfetch: out of memory\n");
        return 1;
    };
    defer gpa.free(info_lines);
    const logo_lines = gpa.alloc(types.LogoLine, types.max_logo_lines) catch {
        writeErr("shitfetch: out of memory\n");
        return 1;
    };
    defer gpa.free(logo_lines);

    var info_count = render_mod.buildInfoLines(settings, key_color, data, info_lines);
    var logo_count: usize = 0;
    var effective_key: []const u8 = key_color;
    var img_accent: [32]u8 = @splat(0);
    var proto_img: ?image.ProtoImage = null;
    defer if (proto_img) |p| gpa.free(p.seq);

    if (settings.show_logo and settings.image_path[0] != 0) {
        var img_err: [256]u8 = @splat(0);
        const total_rows = info_count +
            (if (settings.show_header) (if (settings.template == .mini) @as(usize, 1) else 2) else 0) +
            (if (settings.show_ansi) @as(usize, 3) else 0);
        const req_proto: types.ImageProtocol = if (settings.save_path[0] != 0 and settings.image_protocol == .auto) .halfblock else settings.image_protocol;
        logo_count = image.loadImageLogo(gpa, types.cstrSlice(&settings.image_path), req_proto, total_rows, logo_lines, &img_accent, &proto_img, &img_err);
        if (logo_count == 0) {
            if (img_err[0] != 0) printErr("shitfetch: image: {s}\n", .{types.cstrSlice(&img_err)});
            return 1;
        }
        if (std.mem.eql(u8, types.cstrSlice(&settings.key_color_spec), "logo") and img_accent[0] != 0) {
            effective_key = types.cstrSlice(&img_accent);
            info_count = render_mod.buildInfoLines(settings, effective_key, data, info_lines);
        }
    } else if (settings.show_logo and settings.fire) {
        const total_rows = info_count +
            (if (settings.show_header) (if (settings.template == .mini) @as(usize, 1) else 2) else 0) +
            (if (settings.show_ansi) @as(usize, 3) else 0);
        logo_count = fire.renderStaticLogoLines(gpa, settings, types.cstrSlice(&data.os_id), .system, data, null, total_rows, logo_lines);
    } else if (settings.show_logo and settings.qr_enabled) {
        logo_count = qr.renderLogoLines(&qr_matrix, key_color, logo_lines);
    } else if (settings.show_logo and settings.spin.obj_path[0] != 0) {
        var obj_err: [256]u8 = @splat(0);
        const total_rows = info_count +
            (if (settings.show_header) (if (settings.template == .mini) @as(usize, 1) else 2) else 0) +
            (if (settings.show_ansi) @as(usize, 3) else 0);
        logo_count = spin.loadObjLogo(gpa, settings, types.cstrSlice(&data.os_id), total_rows, logo_lines, &obj_err);
        if (logo_count == 0) {
            if (obj_err[0] != 0) printErr("shitfetch: obj: {s}\n", .{types.cstrSlice(&obj_err)});
            return 1;
        }
    } else {
        logo_count = logo.loadLogo(gpa, settings, types.cstrSlice(&data.os_id), logo_lines);
    }

    render_mod.renderEx(settings, logo_lines[0..logo_count], info_lines[0..info_count], effective_key, proto_img);
    return 0;
}

test {
    _ = @import("types.zig");
    _ = @import("ansi.zig");
    _ = @import("color.zig");
    _ = @import("util.zig");
    _ = @import("ascii.zig");
    _ = @import("mini_ascii.zig");
    _ = @import("lang_ascii.zig");
    _ = @import("logo.zig");
    _ = @import("detect_rpm.zig");
    _ = @import("render.zig");
    _ = @import("config.zig");
    _ = @import("detect_disk.zig");
    _ = @import("detect_gpu.zig");
    _ = @import("detect_display.zig");
    _ = @import("detect_pkgs.zig");
    _ = @import("detect.zig");
    _ = @import("detect_bsd.zig");
    _ = @import("detect_battery.zig");
    _ = @import("detect_media.zig");
    _ = @import("hw.zig");
    _ = @import("image.zig");
    _ = @import("git_store.zig");
    _ = @import("git_scan.zig");
    _ = @import("git_detect.zig");
    _ = @import("detect_git.zig");
    _ = @import("obj.zig");
    _ = @import("spin.zig");
    _ = @import("uwu.zig");
    _ = @import("qr.zig");
    _ = @import("fire.zig");
}
