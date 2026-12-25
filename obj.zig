const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");

pub const max_colors: usize = 254;
const target_extent: f32 = 12.0;
const max_face_verts: usize = 64;
const tex_max_dim: i32 = 256;
const cache_magic: u32 = 0x434F4653;
const cache_ver: u32 = 2;

const max_obj_bytes: usize = 64 * 1024 * 1024;
const max_mtl_bytes: usize = 8 * 1024 * 1024;
const max_png_bytes: usize = 32 * 1024 * 1024;
const max_cache_bytes: usize = 256 * 1024 * 1024;
const max_png_dim: u32 = 16384;
const max_verts: usize = 2_000_000;
const max_uvs: usize = 2_000_000;
const max_norms: usize = 2_000_000;
const max_tris: usize = 2_000_000;
const max_mtls: usize = 1024;
const max_textures: usize = 64;
const max_mtllibs: usize = 32;

pub const Tex = extern struct {
    rgba: ?[*]u8,
    width: c_int,
    height: c_int,
};

pub const Tri = extern struct {
    v: [3][3]f32,
    n: [3][3]f32,
    uv: [3][2]f32,
    has_uv: bool,
    color_idx: u8,
};

pub const Mesh = extern struct {
    tris: ?[*]Tri,
    tri_count: usize,
    radius: f32,
    ext_x: f32,
    ext_y: f32,
    ext_z: f32,
    cull_sign: f32,
    palette: [max_colors][32]u8,
    palette_has_mtl: [max_colors]bool,
    mat_tex: [max_colors]c_int,
    textures: ?[*]Tex,
    texture_count: usize,
    has_textures: bool,
    color_count: usize,
    mmap_base: ?*anyopaque,
    mmap_len: usize,
};

const CacheHdr = extern struct {
    magic: u32,
    version: u32,
    src_mtime: i64,
    src_size: u64,
    radius: f32,
    ext_x: f32,
    ext_y: f32,
    ext_z: f32,
    cull_sign: f32,
    tri_count: u32,
    texture_count: u32,
    color_count: u32,
    has_textures: u32,
    palette: [max_colors][32]u8,
    palette_has_mtl: [max_colors]u8,
    mat_tex: [max_colors]i32,
};

const c = if (builtin.os.tag == .windows) struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    extern "c" fn strerror(errnum: c_int) [*:0]const u8;
    extern "c" fn malloc(size: usize) ?*anyopaque;
    extern "c" fn realloc(ptr: ?*anyopaque, size: usize) ?*anyopaque;
    extern "c" fn calloc(nmemb: usize, size: usize) ?*anyopaque;
    extern "c" fn free(ptr: ?*anyopaque) void;
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;
} else struct {
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn mkdir(path: [*:0]const u8, mode: u32) c_int;
    extern "c" fn unlink(path: [*:0]const u8) c_int;
    extern "c" fn getpid() i32;
    extern "c" fn mmap(addr: ?*anyopaque, length: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) ?*anyopaque;
    extern "c" fn munmap(addr: *anyopaque, length: usize) c_int;
    extern "c" fn dlopen(filename: [*:0]const u8, flags: c_int) ?*anyopaque;
    extern "c" fn dlsym(handle: *anyopaque, symbol: [*:0]const u8) ?*anyopaque;
    extern "c" fn dlclose(handle: *anyopaque) c_int;
    extern "c" fn strerror(errnum: c_int) [*:0]const u8;
    extern "c" fn malloc(size: usize) ?*anyopaque;
    extern "c" fn realloc(ptr: ?*anyopaque, size: usize) ?*anyopaque;
    extern "c" fn calloc(nmemb: usize, size: usize) ?*anyopaque;
    extern "c" fn free(ptr: ?*anyopaque) void;
    const PROT_READ: c_int = 1;
    const MAP_PRIVATE: c_int = 2;
    const RTLD_LAZY: c_int = 1;
};

const Vec2 = struct { u: f32, v: f32 };
const Vec3 = struct { x: f32, y: f32, z: f32 };

const MtlEntry = struct {
    name: [64]u8 = @splat(0),
    has_kd: bool = false,
    kd: [3]f32 = .{ 0, 0, 0 },
    has_ke: bool = false,
    ke: [3]f32 = .{ 0, 0, 0 },
    has_ka: bool = false,
    ka: [3]f32 = .{ 0, 0, 0 },
    map_kd: [1024]u8 = @splat(0),
    mtl_dir: [4096]u8 = @splat(0),
};

fn normalize3(v: *[3]f32) void {
    const x: f64 = v[0];
    const y: f64 = v[1];
    const z: f64 = v[2];
    const len = @sqrt(x * x + y * y + z * z);
    if (!std.math.isFinite(len) or len <= 1e-12) {
        v.* = .{ 0.0, 0.0, -1.0 };
        return;
    }
    v[0] = @floatCast(x / len);
    v[1] = @floatCast(y / len);
    v[2] = @floatCast(z / len);
}

fn skipWs(s: []const u8) []const u8 {
    var i: usize = 0;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t' or s[i] == '\r' or s[i] == '\n')) : (i += 1) {}
    return s[i..];
}

fn parseF32(rest: *[]const u8) ?f32 {
    var s = rest.*;
    var i: usize = 0;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t')) : (i += 1) {}
    var neg = false;
    if (i < s.len and s[i] == '-') {
        neg = true;
        i += 1;
    } else if (i < s.len and s[i] == '+') {
        i += 1;
    }
    var val: f64 = 0.0;
    var any = false;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {
        val = val * 10.0 + @as(f64, @floatFromInt(s[i] - '0'));
        any = true;
    }
    if (i < s.len and s[i] == '.') {
        i += 1;
        var scale: f64 = 0.1;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {
            if (scale >= 1e-9) {
                val += @as(f64, @floatFromInt(s[i] - '0')) * scale;
                scale *= 0.1;
            }
            any = true;
        }
    }
    if (!any) return null;
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        i += 1;
        var eneg = false;
        if (i < s.len and s[i] == '-') {
            eneg = true;
            i += 1;
        } else if (i < s.len and s[i] == '+') {
            i += 1;
        }
        var expv: i32 = 0;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {
            if (expv < 300) expv = expv * 10 + @as(i32, s[i] - '0');
        }
        if (expv != 0) {
            const p: f64 = @floatFromInt(if (eneg) -expv else expv);
            val *= std.math.pow(f64, 10.0, p);
        }
    }
    if (neg) val = -val;
    if (!std.math.isFinite(val) or @abs(val) > 1e30) return null;
    const f: f32 = @floatCast(val);
    if (!std.math.isFinite(f)) return null;
    rest.* = s[i..];
    return f;
}

fn parseIntFast(rest: *[]const u8) ?i64 {
    const s = rest.*;
    var i: usize = 0;
    var neg = false;
    if (i < s.len and s[i] == '-') {
        neg = true;
        i += 1;
    } else if (i < s.len and s[i] == '+') {
        i += 1;
    }
    var val: u64 = 0;
    var any = false;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {
        if (val > 100_000_000) return null;
        val = val * 10 + (s[i] - '0');
        any = true;
    }
    if (!any) return null;
    rest.* = s[i..];
    return if (neg) -@as(i64, @intCast(val)) else @as(i64, @intCast(val));
}

fn parseRgb(s_in: []const u8) ?[3]f32 {
    var s = s_in;
    const r = parseF32(&s) orelse return null;
    const g = parseF32(&s) orelse return .{ r, r, r };
    const b = parseF32(&s) orelse g;
    return .{ r, g, b };
}

fn toU8(v_in: f32) u8 {
    if (std.math.isNan(v_in) or v_in <= 0.0) return 0;
    if (v_in >= 1.0) return 255;
    const v: i32 = @intFromFloat(v_in * 255.0 + 0.5);
    return @intCast(std.math.clamp(v, 0, 255));
}

fn extractName(s_in: []const u8, out: []u8) []const u8 {
    var s = skipWs(s_in);
    var len: usize = 0;
    while (len < s.len and s[len] != '\r' and s[len] != '\n' and s[len] != '#') : (len += 1) {}
    while (len > 0 and (s[len - 1] == ' ' or s[len - 1] == '\t')) : (len -= 1) {}
    if (len >= 2 and ((s[0] == '"' and s[len - 1] == '"') or (s[0] == '\'' and s[len - 1] == '\''))) {
        s = s[1..];
        len -= 2;
    }
    types.copyZ(out, s[0..len]);
    return types.cstrSlice(out);
}

fn pathBasename(p: []const u8) []const u8 {
    var sep = std.mem.lastIndexOfScalar(u8, p, '/');
    if (std.mem.lastIndexOfScalar(u8, p, '\\')) |w| {
        if (sep == null or w > sep.?) sep = w;
    }
    return if (sep) |idx| p[idx + 1 ..] else p;
}

fn pathDirname(p: []const u8, out: []u8) []const u8 {
    const base = pathBasename(p);
    const len = p.len - base.len;
    types.copyZ(out, p[0..len]);
    return types.cstrSlice(out);
}

fn isAbsPath(p: []const u8) bool {
    if (p.len > 0 and (p[0] == '/' or p[0] == '\\')) return true;
    if (p.len >= 3 and std.ascii.isAlphabetic(p[0]) and p[1] == ':' and (p[2] == '/' or p[2] == '\\')) return true;
    return false;
}

fn readWholeFile(gpa: std.mem.Allocator, path: []const u8, max_bytes: usize) ?[]u8 {
    if (path.len == 0 or path.len >= types.max_path) return null;
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];

    if (builtin.os.tag == .windows) {
        const fp = c.fopen(zpath, "rb") orelse return null;
        defer _ = c.fclose(fp);
        if (c.fseek(fp, 0, c.SEEK_END) != 0) return null;
        const sz = c.ftell(fp);
        if (sz <= 0 or @as(usize, @intCast(sz)) > max_bytes) return null;
        if (c.fseek(fp, 0, c.SEEK_SET) != 0) return null;
        const len: usize = @intCast(sz);
        const buf = gpa.alloc(u8, len) catch return null;
        const n = c.fread(buf.ptr, 1, len, fp);
        if (n < len) {
            return gpa.realloc(buf, n) catch buf[0..n];
        }
        return buf;
    } else {
        var len: usize = 0;
        if (builtin.os.tag == .linux) {
            var stx: std.os.linux.Statx = undefined;
            if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zpath, 0, .{ .TYPE = true, .SIZE = true }, &stx)) != .SUCCESS)
                return null;
            if ((stx.mode & 0o170000) != 0o100000 or stx.size == 0 or stx.size > max_bytes) return null;
            len = @intCast(stx.size);
        } else {
            var st: std.c.Stat = undefined;
            if (util.posix.stat(zpath, &st) != 0) return null;
            const ftype = @as(u32, @intCast(st.mode)) & 0o170000;
            if (ftype != 0o100000 or st.size <= 0 or @as(u64, @intCast(st.size)) > max_bytes) return null;
            len = @intCast(st.size);
        }
        const fd = c.open(zpath, util.O_RDONLY | util.O_CLOEXEC);
        if (fd < 0) return null;
        defer _ = c.close(fd);
        const buf = gpa.alloc(u8, len) catch return null;
        var off: usize = 0;
        while (off < len) {
            const n = c.read(fd, buf[off..].ptr, len - off);
            if (n < 0) {
                if (std.c._errno().* == @backingInt(std.posix.E.INTR)) continue;
                gpa.free(buf);
                return null;
            }
            if (n == 0) break;
            off += @intCast(n);
        }
        if (off < len) return gpa.realloc(buf, off) catch buf[0..off];
        return buf;
    }
}

fn fnv1a64(s: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    for (s) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

fn objCachePath(obj_path: []const u8, dir_buf: []u8, file_buf: []u8) ?struct { dir: []const u8, file: []const u8 } {
    if (builtin.os.tag == .windows) return null;
    const h = fnv1a64(obj_path);
    const dir = if (c.getenv("XDG_CACHE_HOME")) |p| blk: {
        const s = std.mem.span(p);
        break :blk if (s.len > 0) types.bufPrintZ(dir_buf, "{s}/shitfetch", .{s}) else "";
    } else if (c.getenv("HOME")) |p| blk: {
        const s = std.mem.span(p);
        break :blk if (s.len > 0) types.bufPrintZ(dir_buf, "{s}/.cache/shitfetch", .{s}) else "";
    } else return null;
    if (dir.len == 0) return null;
    const file = types.bufPrintZ(file_buf, "{s}/obj_{x:0>16}.bin", .{ dir, h });
    if (file.len == 0) return null;
    return .{ .dir = dir, .file = file };
}

fn loadFromCache(obj_path: []const u8, src_mtime: i64, src_size: u64, out: *Mesh) bool {
    if (builtin.os.tag != .linux) return false;
    var dir_buf: [4096]u8 = undefined;
    var file_buf: [4096]u8 = undefined;
    const paths = objCachePath(obj_path, &dir_buf, &file_buf) orelse return false;
    const zfile: [*:0]const u8 = file_buf[0..paths.file.len :0];

    var stx: std.os.linux.Statx = undefined;
    if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zfile, 0, .{ .TYPE = true, .SIZE = true }, &stx)) != .SUCCESS)
        return false;
    if ((stx.mode & 0o170000) != 0o100000 or stx.size < @sizeOf(CacheHdr) or stx.size > max_cache_bytes) return false;

    const fd = c.open(zfile, util.O_RDONLY | util.O_CLOEXEC);
    if (fd < 0) return false;
    const len: usize = @intCast(stx.size);
    const raw = c.mmap(null, len, c.PROT_READ, c.MAP_PRIVATE, fd, 0);
    _ = c.close(fd);
    const map_failed: *anyopaque = @ptrFromInt(std.math.maxInt(usize));
    if (raw == null or raw.? == map_failed) return false;

    const buf: [*]u8 = @ptrCast(raw.?);
    var hdr: CacheHdr = undefined;
    @memcpy(std.mem.asBytes(&hdr), buf[0..@sizeOf(CacheHdr)]);
    var off: usize = @sizeOf(CacheHdr);

    if (hdr.magic != cache_magic or hdr.version != cache_ver or
        hdr.src_mtime != src_mtime or hdr.src_size != src_size or
        hdr.tri_count == 0 or hdr.tri_count > max_tris or
        hdr.texture_count > max_textures or hdr.color_count > max_colors or
        !std.math.isFinite(hdr.radius) or hdr.radius <= 0.0 or
        !std.math.isFinite(hdr.ext_x) or hdr.ext_x < 0.0 or
        !std.math.isFinite(hdr.ext_y) or hdr.ext_y < 0.0 or
        !std.math.isFinite(hdr.ext_z) or hdr.ext_z < 0.0 or
        !std.math.isFinite(hdr.cull_sign))
    {
        _ = c.munmap(raw.?, len);
        return false;
    }

    const tri_bytes: usize = @as(usize, hdr.tri_count) * @sizeOf(Tri);
    if (tri_bytes > len - off) {
        _ = c.munmap(raw.?, len);
        return false;
    }

    out.mmap_base = raw.?;
    out.mmap_len = len;
    out.tris = @ptrCast(@alignCast(buf + off));
    off += tri_bytes;
    out.tri_count = hdr.tri_count;
    out.radius = hdr.radius;
    out.ext_x = hdr.ext_x;
    out.ext_y = hdr.ext_y;
    out.ext_z = hdr.ext_z;
    out.cull_sign = hdr.cull_sign;
    out.color_count = if (hdr.color_count > 0) hdr.color_count else 1;
    out.has_textures = hdr.has_textures != 0 and hdr.texture_count > 0;
    out.palette = hdr.palette;
    for (0..max_colors) |i| {
        out.palette[i][31] = 0;
        out.palette_has_mtl[i] = hdr.palette_has_mtl[i] != 0;
        out.mat_tex[i] = if (hdr.mat_tex[i] >= 0 and @as(u32, @intCast(hdr.mat_tex[i])) < hdr.texture_count)
            hdr.mat_tex[i]
        else
            -1;
    }

    if (hdr.texture_count > 0) {
        const tmem = c.calloc(hdr.texture_count, @sizeOf(Tex)) orelse {
            freeMesh(out);
            return false;
        };
        out.textures = @ptrCast(@alignCast(tmem));
        out.texture_count = hdr.texture_count;
        for (0..hdr.texture_count) |i| {
            if (8 > len - off) {
                freeMesh(out);
                return false;
            }
            var dims: [2]i32 = undefined;
            @memcpy(std.mem.asBytes(&dims), buf[off .. off + 8]);
            off += 8;
            if (dims[0] <= 0 or dims[1] <= 0 or dims[0] > 4096 or dims[1] > 4096) {
                freeMesh(out);
                return false;
            }
            const px_bytes: usize = @as(usize, @intCast(dims[0])) * @as(usize, @intCast(dims[1])) * 4;
            if (px_bytes > len - off) {
                freeMesh(out);
                return false;
            }
            out.textures.?[i] = .{ .rgba = buf + off, .width = dims[0], .height = dims[1] };
            off += px_bytes;
        }
    }
    return true;
}

fn writeAllFd(fd: c_int, data: []const u8) bool {
    if (builtin.os.tag == .windows) return false;
    var off: usize = 0;
    while (off < data.len) {
        const n = c.write(fd, data[off..].ptr, data.len - off);
        if (n <= 0) return false;
        off += @intCast(n);
    }
    return true;
}

fn saveToCache(obj_path: []const u8, src_mtime: i64, src_size: u64, mesh: *const Mesh) void {
    if (builtin.os.tag != .linux) return;
    var dir_buf: [4096]u8 = undefined;
    var file_buf: [4096]u8 = undefined;
    const paths = objCachePath(obj_path, &dir_buf, &file_buf) orelse return;
    var tmp_buf: [4096]u8 = undefined;
    const tmp = types.bufPrintZ(&tmp_buf, "{s}.tmp.{d}", .{ paths.file, c.getpid() });
    if (tmp.len == 0) return;

    var parent_buf: [4096]u8 = undefined;
    const parent = pathDirname(paths.dir, &parent_buf);
    if (parent.len > 0) _ = c.mkdir(parent_buf[0..parent.len :0], 0o755);
    _ = c.mkdir(dir_buf[0..paths.dir.len :0], 0o755);

    const ztmp: [*:0]const u8 = tmp_buf[0..tmp.len :0];
    const fd = c.open(ztmp, util.O_WRONLY | util.O_CREAT | util.O_TRUNC | util.O_CLOEXEC, @as(u32, 0o644));
    if (fd < 0) return;

    var hdr = std.mem.zeroes(CacheHdr);
    hdr.magic = cache_magic;
    hdr.version = cache_ver;
    hdr.src_mtime = src_mtime;
    hdr.src_size = src_size;
    hdr.radius = mesh.radius;
    hdr.ext_x = mesh.ext_x;
    hdr.ext_y = mesh.ext_y;
    hdr.ext_z = mesh.ext_z;
    hdr.cull_sign = mesh.cull_sign;
    hdr.tri_count = @intCast(mesh.tri_count);
    hdr.texture_count = @intCast(mesh.texture_count);
    hdr.color_count = @intCast(mesh.color_count);
    hdr.has_textures = if (mesh.has_textures) 1 else 0;
    hdr.palette = mesh.palette;
    for (0..max_colors) |i| {
        hdr.palette_has_mtl[i] = if (mesh.palette_has_mtl[i]) 1 else 0;
        hdr.mat_tex[i] = mesh.mat_tex[i];
    }

    var ok = writeAllFd(fd, std.mem.asBytes(&hdr));
    if (ok and mesh.tris != null and mesh.tri_count > 0) {
        const tb: [*]const u8 = @ptrCast(mesh.tris.?);
        ok = writeAllFd(fd, tb[0 .. mesh.tri_count * @sizeOf(Tri)]);
    }
    if (ok and mesh.textures != null) {
        for (0..mesh.texture_count) |i| {
            const t = mesh.textures.?[i];
            const dims = [2]i32{ t.width, t.height };
            if (!writeAllFd(fd, std.mem.asBytes(&dims))) {
                ok = false;
                break;
            }
            const px_bytes: usize = @as(usize, @intCast(t.width)) * @as(usize, @intCast(t.height)) * 4;
            if (!writeAllFd(fd, t.rgba.?[0..px_bytes])) {
                ok = false;
                break;
            }
        }
    }
    _ = c.close(fd);
    if (ok) {
        if (util.posix.rename(ztmp, file_buf[0..paths.file.len :0]) != 0) _ = c.unlink(ztmp);
    } else {
        _ = c.unlink(ztmp);
    }
}

// --- Optional lazy dlopen libpng for PNG textures on POSIX ---

const PngImage = extern struct {
    @"opaque": ?*anyopaque,
    version: u32,
    width: u32,
    height: u32,
    format: u32,
    flags: u32,
    colormap_entries: u32,
    warning_or_error: u32,
    message: [64]u8,
};

const PngBeginFn = *const fn (*PngImage, *const anyopaque, usize) callconv(.c) c_int;
const PngFinishFn = *const fn (*PngImage, ?*const anyopaque, *anyopaque, i32, ?*anyopaque) callconv(.c) c_int;
const PngFreeFn = *const fn (*PngImage) callconv(.c) void;

var g_png_tried: bool = false;
var g_png_begin: ?PngBeginFn = null;
var g_png_finish: ?PngFinishFn = null;
var g_png_free: ?PngFreeFn = null;

fn ensureLibpng() bool {
    if (builtin.os.tag == .windows) return false;
    if (!g_png_tried) {
        g_png_tried = true;
        const libs: []const [*:0]const u8 = if (comptime builtin.os.tag == .macos)
            &.{
                "libpng16.16.dylib",
                "libpng16.dylib",
                "libpng.dylib",
                "/opt/homebrew/lib/libpng16.16.dylib",
                "/opt/homebrew/lib/libpng16.dylib",
                "/usr/local/lib/libpng16.16.dylib",
                "/usr/local/lib/libpng16.dylib",
                "/opt/local/lib/libpng16.16.dylib",
                "/opt/local/lib/libpng16.dylib",
            }
        else
            &.{ "libpng16.so.16", "libpng16.so", "libpng.so" };
        for (libs) |lib| {
            const h = c.dlopen(lib, c.RTLD_LAZY) orelse continue;
            const s1 = c.dlsym(h, "png_image_begin_read_from_memory");
            const s2 = c.dlsym(h, "png_image_finish_read");
            const s3 = c.dlsym(h, "png_image_free");
            if (s1 != null and s2 != null and s3 != null) {
                g_png_begin = @ptrCast(@alignCast(s1.?));
                g_png_finish = @ptrCast(@alignCast(s2.?));
                g_png_free = @ptrCast(@alignCast(s3.?));
                break;
            }
            _ = c.dlclose(h);
        }
    }
    return g_png_begin != null and g_png_finish != null and g_png_free != null;
}

fn downsampleTexture(tex: *Tex) void {
    if (tex.width <= tex_max_dim and tex.height <= tex_max_dim) return;
    var nw: i32 = 1;
    var nh: i32 = 1;
    if (tex.width >= tex.height) {
        nw = tex_max_dim;
        nh = @max(1, @as(i32, @intCast(@divTrunc(@as(i64, tex.height) * tex_max_dim, tex.width))));
    } else {
        nh = tex_max_dim;
        nw = @max(1, @as(i32, @intCast(@divTrunc(@as(i64, tex.width) * tex_max_dim, tex.height))));
    }
    const dst_raw = c.malloc(@as(usize, @intCast(nw)) * @as(usize, @intCast(nh)) * 4) orelse return;
    const dst: [*]u8 = @ptrCast(dst_raw);
    const src = tex.rgba.?;
    var y: i32 = 0;
    while (y < nh) : (y += 1) {
        const sy: usize = @intCast(@divTrunc(@as(i64, y) * tex.height, nh));
        var x: i32 = 0;
        while (x < nw) : (x += 1) {
            const sx: usize = @intCast(@divTrunc(@as(i64, x) * tex.width, nw));
            const so = (sy * @as(usize, @intCast(tex.width)) + sx) * 4;
            const do = (@as(usize, @intCast(y)) * @as(usize, @intCast(nw)) + @as(usize, @intCast(x))) * 4;
            @memcpy(dst[do .. do + 4], src[so .. so + 4]);
        }
    }
    c.free(src);
    tex.rgba = dst;
    tex.width = nw;
    tex.height = nh;
}

fn tryLoadPng(gpa: std.mem.Allocator, path: []const u8, out: *Tex) bool {
    if (!ensureLibpng()) return false;
    const file_buf = readWholeFile(gpa, path, max_png_bytes) orelse return false;
    defer gpa.free(file_buf);

    var img = std.mem.zeroes(PngImage);
    img.version = 1; // PNG_IMAGE_VERSION
    if (g_png_begin.?(&img, file_buf.ptr, file_buf.len) == 0) return false;
    if (img.width == 0 or img.height == 0 or img.width > max_png_dim or img.height > max_png_dim) {
        g_png_free.?(&img);
        return false;
    }
    img.format = 3; // PNG_FORMAT_RGBA
    const buf_raw = c.malloc(@as(usize, img.width) * @as(usize, img.height) * 4) orelse {
        g_png_free.?(&img);
        return false;
    };
    if (g_png_finish.?(&img, null, buf_raw, 0, null) == 0) {
        c.free(buf_raw);
        g_png_free.?(&img);
        return false;
    }
    out.* = .{
        .rgba = @ptrCast(buf_raw),
        .width = @intCast(img.width),
        .height = @intCast(img.height),
    };
    downsampleTexture(out);
    return true;
}

pub const RgbaImage = struct {
    rgba: []u8,
    width: u32,
    height: u32,
};

pub fn loadPngRgba(gpa: std.mem.Allocator, path: []const u8) ?RgbaImage {
    if (!ensureLibpng()) return null;
    const file_buf = readWholeFile(gpa, path, max_png_bytes) orelse return null;
    defer gpa.free(file_buf);

    var img = std.mem.zeroes(PngImage);
    img.version = 1; // PNG_IMAGE_VERSION
    if (g_png_begin.?(&img, file_buf.ptr, file_buf.len) == 0) return null;
    if (img.width == 0 or img.height == 0 or img.width > max_png_dim or img.height > max_png_dim) {
        g_png_free.?(&img);
        return null;
    }
    img.format = 3; // PNG_FORMAT_RGBA
    const byte_len = std.math.mul(usize, std.math.mul(usize, img.width, img.height) catch {
        g_png_free.?(&img);
        return null;
    }, 4) catch {
        g_png_free.?(&img);
        return null;
    };
    const buf = gpa.alloc(u8, byte_len) catch {
        g_png_free.?(&img);
        return null;
    };
    if (g_png_finish.?(&img, null, buf.ptr, 0, null) == 0) {
        gpa.free(buf);
        g_png_free.?(&img);
        return null;
    }
    return .{
        .rgba = buf,
        .width = img.width,
        .height = img.height,
    };
}

fn loadTextureForMtl(gpa: std.mem.Allocator, mesh: *Mesh, obj_dir: []const u8, mtl_dir: []const u8, map_kd: []const u8) c_int {
    if (map_kd.len == 0 or mesh.texture_count >= max_textures) return -1;
    const base = pathBasename(map_kd);
    var tex = std.mem.zeroes(Tex);
    var loaded = false;
    var cand: [4096]u8 = undefined;

    if (isAbsPath(map_kd)) {
        loaded = tryLoadPng(gpa, map_kd, &tex);
    } else {
        if (!loaded and mtl_dir.len > 0) loaded = tryLoadPng(gpa, types.bufPrintZ(&cand, "{s}{s}", .{ mtl_dir, map_kd }), &tex);
        if (!loaded and obj_dir.len > 0) loaded = tryLoadPng(gpa, types.bufPrintZ(&cand, "{s}{s}", .{ obj_dir, map_kd }), &tex);
        if (!loaded and mtl_dir.len > 0 and base.ptr != map_kd.ptr) loaded = tryLoadPng(gpa, types.bufPrintZ(&cand, "{s}{s}", .{ mtl_dir, base }), &tex);
        if (!loaded and obj_dir.len > 0) loaded = tryLoadPng(gpa, types.bufPrintZ(&cand, "{s}{s}", .{ obj_dir, base }), &tex);
        if (!loaded and obj_dir.len > 0) loaded = tryLoadPng(gpa, types.bufPrintZ(&cand, "{s}../{s}", .{ obj_dir, map_kd }), &tex);
        if (!loaded and obj_dir.len > 0 and base.ptr != map_kd.ptr) loaded = tryLoadPng(gpa, types.bufPrintZ(&cand, "{s}../{s}", .{ obj_dir, base }), &tex);
        if (!loaded and obj_dir.len > 0) loaded = tryLoadPng(gpa, types.bufPrintZ(&cand, "{s}../textures/{s}", .{ obj_dir, base }), &tex);
        if (!loaded) loaded = tryLoadPng(gpa, map_kd, &tex);
    }
    if (!loaded) return -1;

    const p = c.realloc(mesh.textures, (mesh.texture_count + 1) * @sizeOf(Tex)) orelse {
        c.free(tex.rgba);
        return -1;
    };
    mesh.textures = @ptrCast(@alignCast(p));
    mesh.textures.?[mesh.texture_count] = tex;
    mesh.has_textures = true;
    const idx: c_int = @intCast(mesh.texture_count);
    mesh.texture_count += 1;
    return idx;
}

fn mtlFindOrAdd(gpa: std.mem.Allocator, mtls: *std.ArrayList(MtlEntry), name: []const u8) ?*MtlEntry {
    for (mtls.items) |*e| {
        if (std.mem.eql(u8, types.cstrSlice(&e.name), name)) return e;
    }
    if (mtls.items.len >= max_mtls) return null;
    mtls.append(gpa, .{}) catch return null;
    const e = &mtls.items[mtls.items.len - 1];
    types.copyZ(&e.name, name);
    return e;
}

fn loadMtlFile(gpa: std.mem.Allocator, obj_path: []const u8, mtl_rel: []const u8, mtls: *std.ArrayList(MtlEntry)) void {
    if (mtl_rel.len == 0) return;
    var obj_dir_buf: [4096]u8 = undefined;
    const obj_dir = pathDirname(obj_path, &obj_dir_buf);
    const base = pathBasename(mtl_rel);
    var full_buf: [4096]u8 = undefined;
    var used_buf: [4096]u8 = @splat(0);
    var buf: ?[]u8 = null;

    if (!isAbsPath(mtl_rel)) {
        if (obj_dir.len > 0) {
            const p = types.bufPrintZ(&full_buf, "{s}{s}", .{ obj_dir, mtl_rel });
            buf = readWholeFile(gpa, p, max_mtl_bytes);
            if (buf != null) types.copyZ(&used_buf, p);
        }
        if (buf == null and obj_dir.len > 0 and base.ptr != mtl_rel.ptr) {
            const p = types.bufPrintZ(&full_buf, "{s}{s}", .{ obj_dir, base });
            buf = readWholeFile(gpa, p, max_mtl_bytes);
            if (buf != null) types.copyZ(&used_buf, p);
        }
    }
    if (buf == null) {
        buf = readWholeFile(gpa, mtl_rel, max_mtl_bytes);
        if (buf != null) types.copyZ(&used_buf, mtl_rel);
    }
    const content = buf orelse return;
    defer gpa.free(content);

    var mtl_dir_buf: [4096]u8 = undefined;
    const mtl_dir = pathDirname(types.cstrSlice(&used_buf), &mtl_dir_buf);
    var cur_idx: ?usize = null;

    var lines_it = std.mem.splitScalar(u8, content, '\n');
    while (lines_it.next()) |raw_line| {
        const line = skipWs(raw_line);
        if (line.len == 0 or line[0] == '#') continue;
        if (line.len > 6 and std.mem.startsWith(u8, line, "newmtl") and (line[6] == ' ' or line[6] == '\t')) {
            var nbuf: [64]u8 = undefined;
            const n = extractName(line[6..], &nbuf);
            if (n.len > 0) {
                if (mtlFindOrAdd(gpa, mtls, n)) |e| {
                    types.copyZ(&e.mtl_dir, mtl_dir);
                    cur_idx = (@intFromPtr(e) - @intFromPtr(mtls.items.ptr)) / @sizeOf(MtlEntry);
                } else cur_idx = null;
            } else cur_idx = null;
            continue;
        }
        const ci = cur_idx orelse continue;
        var cur = &mtls.items[ci];
        if (line.len > 2 and line[0] == 'K' and line[1] == 'd' and (line[2] == ' ' or line[2] == '\t')) {
            if (parseRgb(line[3..])) |rgb| {
                cur.kd = rgb;
                cur.has_kd = true;
            }
        } else if (line.len > 2 and line[0] == 'K' and line[1] == 'e' and (line[2] == ' ' or line[2] == '\t')) {
            if (parseRgb(line[3..])) |rgb| {
                cur.ke = rgb;
                cur.has_ke = true;
            }
        } else if (line.len > 2 and line[0] == 'K' and line[1] == 'a' and (line[2] == ' ' or line[2] == '\t')) {
            if (parseRgb(line[3..])) |rgb| {
                cur.ka = rgb;
                cur.has_ka = true;
            }
        } else if (line.len > 6 and std.mem.startsWith(u8, line, "map_Kd") and (line[6] == ' ' or line[6] == '\t')) {
            _ = extractName(line[6..], &cur.map_kd);
        }
    }
}

const FaceVert = struct {
    v: usize,
    has_vt: bool,
    vt: usize,
    has_vn: bool,
    vn: usize,
};

fn resolveIndex(idx: i64, count: usize) ?usize {
    if (idx > 0) {
        const u: usize = @intCast(idx);
        return if (u <= count) u - 1 else null;
    } else if (idx < 0) {
        const rel = @as(i64, @intCast(count)) + idx;
        return if (rel >= 0 and @as(usize, @intCast(rel)) < count) @intCast(rel) else null;
    }
    return null;
}

fn parseFaceToken(rest: *[]const u8, v_count: usize, vt_count: usize, vn_count: usize) ?FaceVert {
    var s = rest.*;
    var i: usize = 0;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t' or s[i] == '\r')) : (i += 1) {}
    if (i >= s.len or s[i] == '#') return null;
    s = s[i..];

    const vi = parseIntFast(&s) orelse return null;
    if (vi == 0) return null;

    var got_vt = false;
    var ti: i64 = 0;
    var got_vn = false;
    var ni: i64 = 0;

    if (s.len > 0 and s[0] == '/') {
        s = s[1..];
        if (s.len > 0 and s[0] != '/' and s[0] != ' ' and s[0] != '\t' and s[0] != '\r') {
            if (parseIntFast(&s)) |v| {
                if (v != 0) {
                    ti = v;
                    got_vt = true;
                }
            }
        }
        if (s.len > 0 and s[0] == '/') {
            s = s[1..];
            if (s.len > 0 and s[0] != ' ' and s[0] != '\t' and s[0] != '\r') {
                if (parseIntFast(&s)) |v| {
                    if (v != 0) {
                        ni = v;
                        got_vn = true;
                    }
                }
            }
        }
    }

    var skip: usize = 0;
    while (skip < s.len and s[skip] != ' ' and s[skip] != '\t' and s[skip] != '\r') : (skip += 1) {}
    rest.* = s[skip..];

    const v_idx = resolveIndex(vi, v_count) orelse return null;
    const vt_opt = if (got_vt and vt_count > 0) resolveIndex(ti, vt_count) else null;
    const vn_opt = if (got_vn and vn_count > 0) resolveIndex(ni, vn_count) else null;

    return .{
        .v = v_idx,
        .has_vt = vt_opt != null,
        .vt = vt_opt orelse 0,
        .has_vn = vn_opt != null,
        .vn = vn_opt orelse 0,
    };
}

fn paletteSlotForName(names: *[max_colors][64]u8, count: *usize, name: []const u8) u8 {
    if (name.len == 0) return 0;
    for (0..count.*) |i| {
        if (std.mem.eql(u8, types.cstrSlice(&names[i]), name)) return @intCast(i);
    }
    if (count.* < max_colors) {
        types.copyZ(&names[count.*], name);
        const idx: u8 = @intCast(count.*);
        count.* += 1;
        return idx;
    }
    return @intCast(count.* % max_colors);
}

pub fn loadObj(gpa: std.mem.Allocator, path: []const u8, out: *Mesh, err: []u8) bool {
    out.* = std.mem.zeroes(Mesh);
    out.mat_tex = @splat(-1);

    if (path.len == 0) {
        types.copyZ(err, "empty obj path");
        return false;
    }

    var have_stat = false;
    var src_mtime: i64 = 0;
    var src_size: u64 = 0;

    if (builtin.os.tag == .linux and path.len < types.max_path) {
        var zbuf: [types.max_path]u8 = undefined;
        @memcpy(zbuf[0..path.len], path);
        zbuf[path.len] = 0;
        var stx: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, zbuf[0..path.len :0], 0, .{
            .TYPE = true,
            .SIZE = true,
            .MTIME = true,
        }, &stx)) == .SUCCESS) {
            if ((stx.mode & 0o170000) != 0o100000) {
                types.copyZ(err, "obj path is not a regular file");
                return false;
            }
            if (stx.size == 0) {
                types.copyZ(err, "obj file is empty");
                return false;
            }
            if (stx.size > max_obj_bytes) {
                types.copyZ(err, "obj file exceeds 64 MiB safety limit");
                return false;
            }
            have_stat = true;
            src_mtime = stx.mtime.sec;
            src_size = stx.size;
            if (loadFromCache(path, src_mtime, src_size, out)) return true;
        }
    }

    const file_buf = readWholeFile(gpa, path, max_obj_bytes) orelse {
        const msg = std.mem.span(c.strerror(std.c._errno().*));
        _ = types.bufPrintZ(err, "cannot open '{s}': {s}", .{ path, msg });
        return false;
    };
    defer gpa.free(file_buf);

    var obj_dir_buf: [4096]u8 = undefined;
    const obj_dir = pathDirname(path, &obj_dir_buf);

    var verts: std.ArrayList(Vec3) = .empty;
    defer verts.deinit(gpa);
    var uvs: std.ArrayList(Vec2) = .empty;
    defer uvs.deinit(gpa);
    var norms: std.ArrayList(Vec3) = .empty;
    defer norms.deinit(gpa);
    var tris: std.ArrayList(Tri) = .empty;
    defer tris.deinit(gpa);
    var mtls: std.ArrayList(MtlEntry) = .empty;
    defer mtls.deinit(gpa);

    const group_names = gpa.create([max_colors][64]u8) catch {
        types.copyZ(err, "out of memory while reading obj");
        return false;
    };
    defer gpa.destroy(group_names);
    group_names.* = std.mem.zeroes([max_colors][64]u8);

    var group_count: usize = 0;
    var mtllib_count: usize = 0;
    var seen_usemtl = false;
    var cur_color: u8 = 0;

    var lines_it = std.mem.splitScalar(u8, file_buf, '\n');
    while (lines_it.next()) |raw_line| {
        const line = skipWs(raw_line);
        if (line.len == 0 or line[0] == '#') continue;

        if (line.len > 2 and line[0] == 'v' and (line[1] == ' ' or line[1] == '\t')) {
            var s = line[2..];
            const x = parseF32(&s) orelse continue;
            const y = parseF32(&s) orelse continue;
            const z = parseF32(&s) orelse continue;
            if (verts.items.len >= max_verts) {
                types.copyZ(err, "out of memory while reading obj");
                return false;
            }
            verts.append(gpa, .{ .x = x, .y = y, .z = -z }) catch {
                types.copyZ(err, "out of memory while reading obj");
                return false;
            };
        } else if (line.len > 3 and line[0] == 'v' and line[1] == 't' and (line[2] == ' ' or line[2] == '\t')) {
            var s = line[3..];
            const u = parseF32(&s) orelse continue;
            const v = parseF32(&s) orelse 0.0;
            if (uvs.items.len >= max_uvs) {
                types.copyZ(err, "out of memory while reading obj");
                return false;
            }
            uvs.append(gpa, .{ .u = u, .v = v }) catch {
                types.copyZ(err, "out of memory while reading obj");
                return false;
            };
        } else if (line.len > 3 and line[0] == 'v' and line[1] == 'n' and (line[2] == ' ' or line[2] == '\t')) {
            var s = line[3..];
            const nx = parseF32(&s) orelse continue;
            const ny = parseF32(&s) orelse continue;
            const nz = parseF32(&s) orelse continue;
            if (norms.items.len >= max_norms) {
                types.copyZ(err, "out of memory while reading obj");
                return false;
            }
            norms.append(gpa, .{ .x = nx, .y = ny, .z = -nz }) catch {
                types.copyZ(err, "out of memory while reading obj");
                return false;
            };
        } else if (line.len > 2 and line[0] == 'f' and (line[1] == ' ' or line[1] == '\t')) {
            var s = line[2..];
            var fverts: [max_face_verts]FaceVert = undefined;
            var nverts: usize = 0;
            while (nverts < max_face_verts) {
                fverts[nverts] = parseFaceToken(&s, verts.items.len, uvs.items.len, norms.items.len) orelse break;
                nverts += 1;
            }
            if (nverts < 3) continue;

            var k: usize = 1;
            while (k + 1 < nverts) : (k += 1) {
                const fv = [3]FaceVert{ fverts[0], fverts[k], fverts[k + 1] };
                var tri = std.mem.zeroes(Tri);
                for (0..3) |j| {
                    const p = verts.items[fv[j].v];
                    tri.v[j] = .{ p.x, p.y, p.z };
                }
                tri.has_uv = fv[0].has_vt and fv[1].has_vt and fv[2].has_vt;
                if (tri.has_uv) {
                    for (0..3) |j| {
                        const uv = uvs.items[fv[j].vt];
                        tri.uv[j] = .{ uv.u, uv.v };
                    }
                }
                var face_n = [3]f32{ 0, 0, -1 };
                if (!(fv[0].has_vn and fv[1].has_vn and fv[2].has_vn)) {
                    const e1 = [3]f32{ tri.v[1][0] - tri.v[0][0], tri.v[1][1] - tri.v[0][1], tri.v[1][2] - tri.v[0][2] };
                    const e2 = [3]f32{ tri.v[2][0] - tri.v[0][0], tri.v[2][1] - tri.v[0][1], tri.v[2][2] - tri.v[0][2] };
                    face_n = .{
                        e2[1] * e1[2] - e2[2] * e1[1],
                        e2[2] * e1[0] - e2[0] * e1[2],
                        e2[0] * e1[1] - e2[1] * e1[0],
                    };
                    normalize3(&face_n);
                }
                for (0..3) |j| {
                    if (fv[j].has_vn) {
                        const nm = norms.items[fv[j].vn];
                        tri.n[j] = .{ nm.x, nm.y, nm.z };
                        normalize3(&tri.n[j]);
                    } else {
                        tri.n[j] = face_n;
                    }
                }
                tri.color_idx = cur_color;
                if (tris.items.len >= max_tris) {
                    types.copyZ(err, "out of memory while reading obj");
                    return false;
                }
                tris.append(gpa, tri) catch {
                    types.copyZ(err, "out of memory while reading obj");
                    return false;
                };
            }
        } else if (line.len > 6 and std.mem.startsWith(u8, line, "mtllib") and (line[6] == ' ' or line[6] == '\t')) {
            if (mtllib_count < max_mtllibs) {
                mtllib_count += 1;
                var mbuf: [1024]u8 = undefined;
                const mname = extractName(line[6..], &mbuf);
                if (mname.len > 0) loadMtlFile(gpa, path, mname, &mtls);
            }
        } else if (line.len > 6 and std.mem.startsWith(u8, line, "usemtl") and (line[6] == ' ' or line[6] == '\t')) {
            if (!seen_usemtl) {
                seen_usemtl = true;
                group_count = 0;
            }
            var nbuf: [64]u8 = undefined;
            cur_color = paletteSlotForName(group_names, &group_count, extractName(line[6..], &nbuf));
        } else if (!seen_usemtl and line.len > 1 and (line[0] == 'g' or line[0] == 'o') and (line[1] == ' ' or line[1] == '\t')) {
            var nbuf: [64]u8 = undefined;
            const n = extractName(line[1..], &nbuf);
            if (n.len > 0) cur_color = paletteSlotForName(group_names, &group_count, n);
        }
    }

    if (tris.items.len == 0) {
        types.copyZ(err, "obj file contains no valid faces");
        return false;
    }

    out.color_count = if (group_count > 0) group_count else 1;
    if (seen_usemtl and mtls.items.len == 0 and path.len > 4 and path.len + 1 < 4096) {
        var guess: [4096]u8 = undefined;
        const g = types.bufPrintZ(&guess, "{s}.mtl", .{path[0 .. path.len - 4]});
        loadMtlFile(gpa, path, g, &mtls);
    }

    if (seen_usemtl and mtls.items.len > 0) {
        for (0..group_count) |i| {
            const gname = types.cstrSlice(&group_names[i]);
            for (mtls.items) |*me| {
                if (!std.mem.eql(u8, types.cstrSlice(&me.name), gname)) continue;
                const rgb: ?[3]f32 = if (me.has_kd and (me.kd[0] > 0 or me.kd[1] > 0 or me.kd[2] > 0))
                    me.kd
                else if (me.has_ke and (me.ke[0] > 0 or me.ke[1] > 0 or me.ke[2] > 0))
                    me.ke
                else if (me.has_kd)
                    me.kd
                else if (me.has_ka)
                    me.ka
                else
                    null;
                if (rgb) |r| {
                    _ = types.bufPrintZ(&out.palette[i], "38;2;{d};{d};{d}", .{ toU8(r[0]), toU8(r[1]), toU8(r[2]) });
                    out.palette_has_mtl[i] = true;
                }
                const mkd = types.cstrSlice(&me.map_kd);
                if (mkd.len > 0) {
                    out.mat_tex[i] = loadTextureForMtl(gpa, out, obj_dir, types.cstrSlice(&me.mtl_dir), mkd);
                }
                break;
            }
        }
    }

    var min_x: f64 = 0;
    var max_x: f64 = 0;
    var min_y: f64 = 0;
    var max_y: f64 = 0;
    var min_z: f64 = 0;
    var max_z: f64 = 0;
    var have_bounds = false;
    for (tris.items) |t| {
        for (0..3) |j| {
            const x: f64 = t.v[j][0];
            const y: f64 = t.v[j][1];
            const z: f64 = t.v[j][2];
            if (!have_bounds) {
                min_x = x;
                max_x = x;
                min_y = y;
                max_y = y;
                min_z = z;
                max_z = z;
                have_bounds = true;
            } else {
                if (x < min_x) min_x = x;
                if (x > max_x) max_x = x;
                if (y < min_y) min_y = y;
                if (y > max_y) max_y = y;
                if (z < min_z) min_z = z;
                if (z > max_z) max_z = z;
            }
        }
    }

    const mid_x = 0.5 * (min_x + max_x);
    const mid_y = 0.5 * (min_y + max_y);
    const mid_z = 0.5 * (min_z + max_z);
    const max_span = @max(max_x - min_x, @max(max_y - min_y, max_z - min_z));
    const scale: f64 = if (std.math.isFinite(max_span) and max_span > 1e-6)
        (@as(f64, target_extent) * 2.0) / max_span
    else
        1.0;

    var signed_vol: f64 = 0.0;
    for (tris.items) |*t| {
        for (0..3) |j| {
            var x: f32 = @floatCast((@as(f64, t.v[j][0]) - mid_x) * scale);
            var y: f32 = @floatCast((@as(f64, t.v[j][1]) - mid_y) * scale);
            var z: f32 = @floatCast((@as(f64, t.v[j][2]) - mid_z) * scale);
            if (!std.math.isFinite(x)) x = 0.0;
            if (!std.math.isFinite(y)) y = 0.0;
            if (!std.math.isFinite(z)) z = 0.0;
            t.v[j] = .{ x, y, z };
            const r = @sqrt(x * x + y * y + z * z);
            if (r > out.radius) out.radius = r;
            if (@abs(x) > out.ext_x) out.ext_x = @abs(x);
            if (@abs(y) > out.ext_y) out.ext_y = @abs(y);
            if (@abs(z) > out.ext_z) out.ext_z = @abs(z);
        }
        const a = t.v[0];
        const b = t.v[1];
        const cv = t.v[2];
        const cx = @as(f64, b[1]) * cv[2] - @as(f64, b[2]) * cv[1];
        const cy = @as(f64, b[2]) * cv[0] - @as(f64, b[0]) * cv[2];
        const cz = @as(f64, b[0]) * cv[1] - @as(f64, b[1]) * cv[0];
        signed_vol += @as(f64, a[0]) * cx + @as(f64, a[1]) * cy + @as(f64, a[2]) * cz;
    }

    if (!std.math.isFinite(out.radius) or out.radius <= 1e-6) out.radius = 1.0;
    if (std.math.isFinite(signed_vol) and @abs(signed_vol) > 1.0) {
        out.cull_sign = if (signed_vol > 0.0) 1.0 else -1.0;
    }

    // Move triangles into C-allocated buffer for ABI compatibility with sfobj_free.
    const tri_mem = c.malloc(tris.items.len * @sizeOf(Tri)) orelse {
        freeMesh(out);
        types.copyZ(err, "out of memory while reading obj");
        return false;
    };
    const tri_ptr: [*]Tri = @ptrCast(@alignCast(tri_mem));
    @memcpy(tri_ptr[0..tris.items.len], tris.items);
    out.tris = tri_ptr;
    out.tri_count = tris.items.len;

    if (have_stat) saveToCache(path, src_mtime, src_size, out);
    return true;
}

pub fn freeMesh(mesh: *Mesh) void {
    if (builtin.os.tag != .windows) {
        if (mesh.mmap_base) |base| {
            c.free(mesh.textures);
            _ = c.munmap(base, mesh.mmap_len);
            mesh.* = std.mem.zeroes(Mesh);
            return;
        }
    }
    c.free(mesh.tris);
    if (mesh.textures) |texs| {
        for (0..mesh.texture_count) |i| c.free(texs[i].rgba);
        c.free(texs);
    }
    mesh.* = std.mem.zeroes(Mesh);
}

test "parseF32 and parseFaceToken handle OBJ syntax" {
    var s: []const u8 = "  -1.5e2 rest";
    const f = parseF32(&s).?;
    try std.testing.expectApproxEqAbs(@as(f32, -150.0), f, 1e-4);

    var fs: []const u8 = " 1/2/3 -1//2 ";
    const fv1 = parseFaceToken(&fs, 4, 4, 4).?;
    try std.testing.expectEqual(@as(usize, 0), fv1.v);
    try std.testing.expectEqual(@as(usize, 1), fv1.vt);
    try std.testing.expectEqual(@as(usize, 2), fv1.vn);

    const fv2 = parseFaceToken(&fs, 4, 4, 4).?;
    try std.testing.expectEqual(@as(usize, 3), fv2.v);
    try std.testing.expect(!fv2.has_vt);
    try std.testing.expectEqual(@as(usize, 1), fv2.vn);
}
