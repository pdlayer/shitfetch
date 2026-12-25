const std = @import("std");

pub const version = "0.1.0";
pub const max_line = 512;
pub const max_path = 4096;
pub const max_modules = 32;
pub const max_info_lines = 64;
pub const max_logo_lines = 256;
pub const max_logo_cols = 256;
pub const max_disks = 32;
pub const max_gpus = 8;
pub const max_disk_filters = 16;
pub const max_module_entries = 96;
pub const spin_ramp_default = ".,-~:;=!*#$@";

pub const EntryKind = enum(c_int) {
    module = 0,
    @"break" = 1,
    separator = 2,
    custom = 3,
    colors = 4,
};

pub const Module = enum(c_int) {
    os = 0,
    kernel = 1,
    init = 2,
    uptime = 3,
    host = 4,
    shell = 5,
    dewm = 6,
    term = 7,
    cpu = 8,
    gpu = 9,
    memory = 10,
    swap = 11,
    disk = 12,
    packages = 13,
    display = 14,
    locale = 15,
    local_ip = 16,
    battery = 17,
    media = 18,

    pub const count = 19;
};

pub const GitModule = enum(c_int) {
    project = 0,
    version = 1,
    created = 2,
    updated = 3,
    languages = 4,
    deps = 5,
    build = 6,
    ci = 7,
    docker = 8,
    python = 9,
    authors = 10,
    pending = 11,
    contributors = 12,
    repo = 13,
    commits = 14,
    loc = 15,
    size = 16,
    license = 17,
    activity = 18,

    pub const count = 19;
};

pub const HeaderPair = struct {
    left: []const u8,
    right: []const u8,
};

pub const Template = enum(c_int) {
    default = 0,
    mini = 1,
};

pub const SpinAxis = enum(c_int) {
    x = 1,
    y = 2,
    xy = 3,
    z = 4,

    pub fn parse(value: []const u8) ?SpinAxis {
        if (std.mem.eql(u8, value, "x")) return .x;
        if (std.mem.eql(u8, value, "y")) return .y;
        if (std.mem.eql(u8, value, "xy") or std.mem.eql(u8, value, "yx") or std.mem.eql(u8, value, "both")) return .xy;
        if (std.mem.eql(u8, value, "z") or std.mem.eql(u8, value, "cw") or std.mem.eql(u8, value, "clockwise")) return .z;
        return null;
    }
};

pub const SpinLight = enum(c_int) {
    top_left = 0,
    top = 1,
    top_right = 2,
    left = 3,
    front = 4,
    right = 5,
    bottom_left = 6,
    bottom = 7,
    bottom_right = 8,

    pub fn parse(value: []const u8) ?SpinLight {
        const names = [_]struct { []const u8, SpinLight }{
            .{ "top-left", .top_left },
            .{ "top", .top },
            .{ "top-right", .top_right },
            .{ "left", .left },
            .{ "front", .front },
            .{ "right", .right },
            .{ "bottom-left", .bottom_left },
            .{ "bottom", .bottom },
            .{ "bottom-right", .bottom_right },
        };
        for (names) |pair| {
            if (std.mem.eql(u8, value, pair[0])) return pair[1];
        }
        return null;
    }
};

pub const SpinShade = enum(c_int) {
    auto = 0,
    ascii = 1,
    braille = 2,
    blocks = 3,

    pub fn parse(value: []const u8) ?SpinShade {
        if (std.mem.eql(u8, value, "auto")) return .auto;
        if (std.mem.eql(u8, value, "ascii")) return .ascii;
        if (std.mem.eql(u8, value, "braille")) return .braille;
        if (std.mem.eql(u8, value, "blocks")) return .blocks;
        return null;
    }
};

pub const ImageProtocol = enum(c_int) {
    auto = 0,
    kitty = 1,
    iterm2 = 2,
    halfblock = 3,

    pub fn parse(value: []const u8) ?ImageProtocol {
        if (std.mem.eql(u8, value, "auto")) return .auto;
        if (std.mem.eql(u8, value, "kitty")) return .kitty;
        if (std.mem.eql(u8, value, "iterm2") or std.mem.eql(u8, value, "iterm")) return .iterm2;
        if (std.mem.eql(u8, value, "halfblock") or std.mem.eql(u8, value, "halfblocks") or std.mem.eql(u8, value, "blocks")) return .halfblock;
        return null;
    }
};

pub const SpinSettings = extern struct {
    enabled: bool,
    axis: SpinAxis,
    light: SpinLight,
    shade: SpinShade,
    speed: f32,
    size: f32,
    depth: f32,
    height: c_int,
    frames: c_long,
    fps: c_int,
    ramp: [64]u8,
    obj_path: [max_path]u8,
};

pub const ModuleEntry = extern struct {
    kind: EntryKind,
    module: Module,
    enabled: bool,
    key_set: bool,
    key: [64]u8,
    key_color_set: bool,
    key_color: [32]u8,
    format_set: bool,
    format: [128]u8,
    text: [256]u8,
};

pub const GitSettings = extern struct {
    enabled: bool,
    path: [max_path]u8,
    max_commits: u32,
    max_authors: u32,
    max_languages: u32,
    max_deps: u32,
    bar_width: u32,
    loc_breakdown: bool,
    loc_breakdown_set: bool,
    module_order: [max_modules]GitModule,
    module_count: usize,
    module_enabled: [GitModule.count]bool,
    modules_custom: bool,
};

pub const Settings = extern struct {
    template: Template,
    show_logo: bool,
    show_header: bool,
    show_perf: bool,
    logo: [64]u8,
    show_ansi: bool,
    key_color: c_int,
    value_color: c_int,
    key_color_spec: [32]u8,
    value_color_spec: [32]u8,
    header_color_spec: [32]u8,
    border_color_spec: [32]u8,
    custom_color_spec: [32]u8,
    logo_color_spec: [32]u8,
    separator: [16]u8,
    module_order: [max_modules]Module,
    module_count: usize,
    module_enabled: [Module.count]bool,
    entries: [max_module_entries]ModuleEntry,
    entry_count: usize,
    disk_all: bool,
    disk_show_fs: bool,
    disk_mount_filter: [max_disk_filters][max_path]u8,
    disk_mount_filter_count: usize,
    ascii_dir: [max_path]u8,
    spin: SpinSettings,
    git: GitSettings,
    uwu: bool,
    fire: bool,
    qr_enabled: bool,
    qr_text: [272]u8,
    image_path: [max_path]u8,
    image_protocol: ImageProtocol,
    save_path: [max_path]u8,
};

pub const InfoLine = extern struct {
    text: [1024]u8,
};

pub const LogoLine = extern struct {
    text: [max_line * 4]u8,
    visible_len: usize,
};

pub const LogoCell = extern struct {
    cp: c_uint,
    color_idx: u8,
};

pub const LogoGrid = extern struct {
    cells: ?[*]LogoCell,
    rows: usize,
    cols: usize,
    palette: [9][32]u8,
};

pub const Data = extern struct {
    os_pretty: [128]u8,
    os_id: [64]u8,
    kernel: [128]u8,
    init: [128]u8,
    uptime: [128]u8,
    host: [128]u8,
    shell: [128]u8,
    dewm: [128]u8,
    term: [128]u8,
    cpu: [256]u8,
    gpu: [256]u8,
    gpu_count: usize,
    gpu_ids: [max_gpus][32]u8,
    gpu_values: [max_gpus][256]u8,
    memory: [128]u8,
    swap: [128]u8,
    disk: [128]u8,
    disk_count: usize,
    disk_mounts: [max_disks][64]u8,
    disk_values: [max_disks][128]u8,
    packages: [256]u8,
    display_id: [64]u8,
    display: [128]u8,
    locale: [128]u8,
    local_ip: [64]u8,
    battery: [128]u8,
    media: [256]u8,
    module_time_ms: [Module.count]f64,
};

/// Returns the NUL-terminated prefix of a fixed-size C byte buffer.
pub fn cstrSlice(buf: []const u8) []const u8 {
    return std.mem.sliceTo(buf, 0);
}

/// Copies `src` into fixed-size NUL-terminated buffer `dst`, truncating safely.
/// Handles overlapping `dst` and `src` slices.
pub fn copyZ(dst: []u8, src: []const u8) void {
    if (dst.len == 0) return;
    const n = @min(src.len, dst.len - 1);
    if (n > 0) {
        const d0 = @intFromPtr(dst.ptr);
        const s0 = @intFromPtr(src.ptr);
        if (d0 + n <= s0 or s0 + n <= d0) {
            @memcpy(dst[0..n], src[0..n]);
        } else if (d0 < s0) {
            std.mem.copyForwards(u8, dst[0..n], src[0..n]);
        } else if (d0 > s0) {
            std.mem.copyBackwards(u8, dst[0..n], src[0..n]);
        }
    }
    dst[n] = 0;
}

/// Formats into fixed-size NUL-terminated buffer `dst`, truncating safely like snprintf.
pub fn bufPrintZ(dst: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
    if (dst.len == 0) return "";
    var w: std.Io.Writer = .fixed(dst[0 .. dst.len - 1]);
    w.print(fmt, args) catch {};
    const written = w.buffered();
    dst[written.len] = 0;
    return written;
}

pub const default_module_order = [_]Module{
    .os,       .host,     .kernel,  .init,  .uptime,
    .packages, .shell,    .display, .dewm,  .term,
    .cpu,      .gpu,      .memory,  .swap,  .disk,
    .locale,   .local_ip, .battery, .media,
};

pub const mini_module_order = [_]Module{
    .os,   .host,     .kernel, .init,
    .dewm, .packages, .shell,  .memory,
};

pub fn applyTemplate(settings: *Settings, template: Template) void {
    const order: []const Module = if (template == .mini) &mini_module_order else &default_module_order;
    settings.template = template;
    settings.show_header = true;
    settings.show_ansi = (template != .mini);
    settings.entry_count = 0;
    settings.module_count = order.len;
    settings.module_enabled = @splat(false);
    for (order, 0..) |m, i| {
        settings.module_order[i] = m;
        settings.module_enabled[@intCast(@backingInt(m))] = true;
        if (settings.entry_count < max_module_entries) {
            const idx = settings.entry_count;
            settings.entry_count += 1;
            settings.entries[idx] = std.mem.zeroes(ModuleEntry);
            settings.entries[idx].kind = .module;
            settings.entries[idx].module = m;
            settings.entries[idx].enabled = true;
        }
    }
}

pub const default_git_module_order = [_]GitModule{
    .project, .version, .created,      .languages, .deps,
    .build,   .ci,      .docker,       .python,    .authors,
    .pending, .updated, .contributors, .repo,      .commits,
    .loc,     .size,    .license,      .activity,
};

pub const mini_git_module_order = [_]GitModule{
    .project, .languages, .pending, .commits, .loc, .repo,
};

pub fn applyGitTemplate(settings: *Settings, template: Template) void {
    const order: []const GitModule = if (template == .mini) &mini_git_module_order else &default_git_module_order;
    settings.template = template;
    settings.show_header = true;
    settings.show_ansi = (template != .mini);
    if (!settings.git.loc_breakdown_set) {
        settings.git.loc_breakdown = (template != .mini);
    }
    if (!settings.git.modules_custom) {
        settings.git.module_count = order.len;
        settings.git.module_enabled = @splat(false);
        for (order, 0..) |m, i| {
            settings.git.module_order[i] = m;
            settings.git.module_enabled[@intCast(@backingInt(m))] = true;
        }
    }
}

pub fn initSettings(settings: *Settings, ascii_dir: []const u8) void {
    settings.* = std.mem.zeroes(Settings);
    settings.template = .default;
    settings.show_logo = true;
    settings.show_header = true;
    copyZ(&settings.logo, "auto");
    settings.show_ansi = true;
    settings.key_color = 36;
    settings.value_color = 39;
    copyZ(&settings.key_color_spec, "logo");
    copyZ(&settings.separator, ": ");
    settings.disk_all = true;
    settings.disk_show_fs = true;
    copyZ(&settings.ascii_dir, ascii_dir);
    settings.spin.enabled = false;
    settings.spin.axis = .xy;
    settings.spin.light = .top_left;
    settings.spin.shade = .auto;
    settings.spin.speed = 1.0;
    settings.spin.size = 1.0;
    settings.spin.depth = 0.0;
    settings.spin.height = 0;
    settings.spin.frames = 0;
    settings.spin.fps = 30;
    copyZ(&settings.spin.ramp, spin_ramp_default);
    settings.git.enabled = false;
    copyZ(&settings.git.path, ".");
    settings.git.max_commits = 5000;
    settings.git.max_authors = 3;
    settings.git.max_languages = 5;
    settings.git.max_deps = 10;
    settings.git.bar_width = 30;
    settings.git.loc_breakdown = true;
    settings.git.loc_breakdown_set = false;
    settings.git.modules_custom = false;
    settings.uwu = false;
    settings.fire = false;
    settings.qr_enabled = false;
    settings.qr_text = @splat(0);
    applyTemplate(settings, .default);
    applyGitTemplate(settings, .default);
}

test "copyZ handles identical and overlapping slices" {
    var buf: [32]u8 = @splat(0);
    copyZ(&buf, "  hello world  ");
    const trimmed = std.mem.trim(u8, cstrSlice(&buf), " ");
    copyZ(&buf, trimmed);
    try std.testing.expectEqualStrings("hello world", cstrSlice(&buf));

    copyZ(&buf, cstrSlice(&buf));
    try std.testing.expectEqualStrings("hello world", cstrSlice(&buf));

    copyZ(buf[2..], cstrSlice(buf[0..5]));
    try std.testing.expectEqualStrings("hello", cstrSlice(buf[2..]));
}
