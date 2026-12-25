const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");

const os_tag = builtin.os.tag;

fn formatMedia(out: []u8, artist: []const u8, title: []const u8, paused: bool) void {
    if (out.len == 0) return;
    out[0] = 0;
    const t = std.mem.trim(u8, title, " \t\r\n");
    if (t.len == 0) return;
    const a = std.mem.trim(u8, artist, " \t\r\n");
    const suffix: []const u8 = if (paused) " [Paused]" else "";
    if (a.len > 0) {
        _ = types.bufPrintZ(out, "{s} - {s}{s}", .{ a, t, suffix });
    } else {
        _ = types.bufPrintZ(out, "{s}{s}", .{ t, suffix });
    }
}

const MacMedia = if (os_tag == .macos) struct {
    const RTLD_LAZY: c_int = 1;
    const kCFStringEncodingUTF8: u32 = 0x08000100;
    const kCFNumberFloat64Type: c_int = 13;

    const CfStrGetFn = *const fn (*anyopaque, [*]u8, isize, u32) callconv(.c) u8;
    const CfStrCreateFn = *const fn (?*anyopaque, [*:0]const u8, u32) callconv(.c) ?*anyopaque;
    const CfDictGetFn = *const fn (*anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
    const CfNumGetFn = *const fn (*anyopaque, c_int, *anyopaque) callconv(.c) u8;
    const CfReleaseFn = *const fn (*anyopaque) callconv(.c) void;
    const SemSignalFn = *const fn (*anyopaque) callconv(.c) isize;

    const MediaState = struct {
        refcount: std.atomic.Value(u32),
        sem: ?*anyopaque,
        sem_signal: SemSignalFn,
        cf_release: CfReleaseFn,
        cf_dict_get: CfDictGetFn,
        cf_str_create: CfStrCreateFn,
        cf_str_get: CfStrGetFn,
        cf_num_get: CfNumGetFn,
        title: [192]u8,
        artist: [128]u8,
        paused: bool,
        has_data: bool,

        fn release(self: *MediaState) void {
            if (self.refcount.fetchSub(1, .acq_rel) == 1) {
                if (self.sem) |s| self.cf_release(s);
                std.c.free(self);
            }
        }
    };

    const BlockDescriptor = extern struct {
        reserved: c_ulong,
        size: c_ulong,
    };

    const BlockLiteral = extern struct {
        isa: *anyopaque,
        flags: c_int,
        reserved: c_int,
        invoke: *const fn (*anyopaque, ?*anyopaque) callconv(.c) void,
        descriptor: *const BlockDescriptor,
        state: *MediaState,
    };

    const block_desc = BlockDescriptor{
        .reserved = 0,
        .size = @sizeOf(BlockLiteral),
    };

    fn onNowPlaying(block_ptr: *anyopaque, info_opt: ?*anyopaque) callconv(.c) void {
        const blk: *const BlockLiteral = @ptrCast(@alignCast(block_ptr));
        const st = blk.state;
        defer st.release();

        if (info_opt) |info| {
            if (st.cf_str_create(null, "kMRMediaRemoteNowPlayingInfoTitle", kCFStringEncodingUTF8)) |k_title| {
                defer st.cf_release(k_title);
                if (st.cf_dict_get(info, k_title)) |v| {
                    _ = st.cf_str_get(v, &st.title, st.title.len, kCFStringEncodingUTF8);
                }
            }
            if (st.cf_str_create(null, "kMRMediaRemoteNowPlayingInfoArtist", kCFStringEncodingUTF8)) |k_artist| {
                defer st.cf_release(k_artist);
                if (st.cf_dict_get(info, k_artist)) |v| {
                    _ = st.cf_str_get(v, &st.artist, st.artist.len, kCFStringEncodingUTF8);
                }
            }
            if (st.cf_str_create(null, "kMRMediaRemoteNowPlayingInfoPlaybackRate", kCFStringEncodingUTF8)) |k_rate| {
                defer st.cf_release(k_rate);
                if (st.cf_dict_get(info, k_rate)) |v| {
                    var rate: f64 = 1.0;
                    if (st.cf_num_get(v, kCFNumberFloat64Type, &rate) != 0) {
                        st.paused = (rate == 0.0);
                    }
                }
            }
            if (st.title[0] != 0) st.has_data = true;
        }
        if (st.sem) |s| _ = st.sem_signal(s);
    }

    fn detectMediaRemote(cf: *anyopaque, sys: *anyopaque, out: []u8) void {
        const c = struct {
            extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
            extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
        };

        const mr = c.dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) orelse return;
        const get_np_sym = c.dlsym(mr, "MRMediaRemoteGetNowPlayingInfo") orelse return;
        const cf_release_sym = c.dlsym(cf, "CFRelease") orelse return;
        const cf_dict_get_sym = c.dlsym(cf, "CFDictionaryGetValue") orelse return;
        const cf_str_create_sym = c.dlsym(cf, "CFStringCreateWithCString") orelse return;
        const cf_str_get_sym = c.dlsym(cf, "CFStringGetCString") orelse return;
        const cf_num_get_sym = c.dlsym(cf, "CFNumberGetValue") orelse return;
        const sem_create_sym = c.dlsym(sys, "dispatch_semaphore_create") orelse return;
        const sem_signal_sym = c.dlsym(sys, "dispatch_semaphore_signal") orelse return;
        const sem_wait_sym = c.dlsym(sys, "dispatch_semaphore_wait") orelse return;
        const global_q_sym = c.dlsym(sys, "dispatch_get_global_queue") orelse return;
        const dtime_sym = c.dlsym(sys, "dispatch_time") orelse return;
        const stack_blk_isa = c.dlsym(sys, "_NSConcreteStackBlock") orelse return;

        const GetNpFn = *const fn (*anyopaque, *anyopaque) callconv(.c) void;
        const SemCreateFn = *const fn (isize) callconv(.c) ?*anyopaque;
        const SemWaitFn = *const fn (*anyopaque, u64) callconv(.c) isize;
        const GlobalQFn = *const fn (isize, c_ulong) callconv(.c) ?*anyopaque;
        const DTimeFn = *const fn (u64, i64) callconv(.c) u64;

        const getNp: GetNpFn = @ptrCast(@alignCast(get_np_sym));
        const semCreate: SemCreateFn = @ptrCast(@alignCast(sem_create_sym));
        const semWait: SemWaitFn = @ptrCast(@alignCast(sem_wait_sym));
        const globalQ: GlobalQFn = @ptrCast(@alignCast(global_q_sym));
        const dtime: DTimeFn = @ptrCast(@alignCast(dtime_sym));

        const q = globalQ(0, 0) orelse return;
        const sem = semCreate(0) orelse return;
        const raw = std.c.calloc(1, @sizeOf(MediaState)) orelse {
            const rel: CfReleaseFn = @ptrCast(@alignCast(cf_release_sym));
            rel(sem);
            return;
        };
        const st: *MediaState = @ptrCast(@alignCast(raw));
        st.* = .{
            .refcount = std.atomic.Value(u32).init(2),
            .sem = sem,
            .sem_signal = @ptrCast(@alignCast(sem_signal_sym)),
            .cf_release = @ptrCast(@alignCast(cf_release_sym)),
            .cf_dict_get = @ptrCast(@alignCast(cf_dict_get_sym)),
            .cf_str_create = @ptrCast(@alignCast(cf_str_create_sym)),
            .cf_str_get = @ptrCast(@alignCast(cf_str_get_sym)),
            .cf_num_get = @ptrCast(@alignCast(cf_num_get_sym)),
            .title = @splat(0),
            .artist = @splat(0),
            .paused = false,
            .has_data = false,
        };
        defer st.release();

        var blk = BlockLiteral{
            .isa = stack_blk_isa,
            .flags = 0,
            .reserved = 0,
            .invoke = onNowPlaying,
            .descriptor = &block_desc,
            .state = st,
        };
        getNp(q, &blk);

        // Wait up to 80ms inside the entitled child; refcount keeps MediaState alive on timeout.
        if (semWait(sem, dtime(0, 80_000_000)) == 0 and st.has_data) {
            formatMedia(out, types.cstrSlice(&st.artist), types.cstrSlice(&st.title), st.paused);
        }
    }

    pub fn mrDump(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const c = struct {
            extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
            extern "c" fn _exit(status: c_int) noreturn;
        };
        var buf: [256]u8 = @splat(0);
        detect(&buf);
        const s = types.cstrSlice(&buf);
        if (s.len > 0) {
            _ = c.write(1, s.ptr, s.len);
            _ = c.write(1, "\n", 1);
        }
        c._exit(0);
    }

    fn detect(out: []u8) void {
        const c = struct {
            extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
        };
        const sys = c.dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY) orelse return;
        const cf = c.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_LAZY) orelse return;
        detectMediaRemote(cf, sys, out);
    }

    const Handle = struct {
        pid: c_int = -1,
        fd: c_int = -1,
        start_ms: f64 = 0.0,
    };

    const perl_bridge =
        "my $h=DynaLoader::dl_load_file($ARGV[0],0) or exit 1;" ++
        "my $s=DynaLoader::dl_find_symbol($h,'shitfetch_mr_dump') or exit 1;" ++
        "DynaLoader::dl_install_xsub('main::_sfmr',$s,'');_sfmr();";

    fn startAsync() Handle {
        const c = struct {
            extern "c" fn _NSGetExecutablePath(buf: [*]u8, bufsize: *u32) c_int;
            extern "c" fn pipe(fds: *[2]c_int) c_int;
            extern "c" fn fork() c_int;
            extern "c" fn dup2(oldfd: c_int, newfd: c_int) c_int;
            extern "c" fn close(fd: c_int) c_int;
            extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
            extern "c" fn execv(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;
            extern "c" fn _exit(status: c_int) noreturn;
        };

        // Keep exported symbol alive in the executable.
        _ = &mrDump;

        var self_buf: [4096]u8 = @splat(0);
        var self_len: u32 = @intCast(self_buf.len);
        if (c._NSGetExecutablePath(&self_buf, &self_len) != 0) return .{};
        const self_slice = types.cstrSlice(&self_buf);
        if (self_slice.len == 0) return .{};
        const self_z: [*:0]const u8 = self_buf[0..self_slice.len :0];

        var fds: [2]c_int = .{ -1, -1 };
        if (c.pipe(&fds) != 0) return .{};

        const pid = c.fork();
        if (pid < 0) {
            _ = c.close(fds[0]);
            _ = c.close(fds[1]);
            return .{};
        }
        if (pid == 0) {
            _ = c.dup2(fds[1], 1);
            _ = c.close(fds[0]);
            _ = c.close(fds[1]);
            const devnull = c.open("/dev/null", util.O_WRONLY);
            if (devnull >= 0) {
                _ = c.dup2(devnull, 2);
                _ = c.close(devnull);
            }
            const argv = [_:null]?[*:0]const u8{
                "/usr/bin/perl",
                "-MDynaLoader",
                "-e",
                perl_bridge,
                self_z,
            };
            _ = c.execv("/usr/bin/perl", &argv);
            c._exit(1);
        }

        _ = c.close(fds[1]);
        return .{
            .pid = pid,
            .fd = fds[0],
            .start_ms = util.nowMs(),
        };
    }

    fn finishAsync(handle: *Handle, out: []u8) void {
        if (out.len == 0) return;
        out[0] = 0;

        if (handle.pid <= 0 or handle.fd < 0) {
            detect(out);
            return;
        }
        const pid = handle.pid;
        const fd = handle.fd;
        handle.pid = -1;
        handle.fd = -1;

        const c = struct {
            const PollFd = extern struct {
                fd: c_int,
                events: i16,
                revents: i16,
            };
            const POLLIN: i16 = 0x0001;
            const WNOHANG: c_int = 1;
            const SIGKILL: c_int = 9;

            extern "c" fn poll(fds: [*]PollFd, nfds: c_uint, timeout: c_int) c_int;
            extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
            extern "c" fn close(fd: c_int) c_int;
            extern "c" fn waitpid(pid: c_int, status: ?*c_int, options: c_int) c_int;
            extern "c" fn kill(pid: c_int, sig: c_int) c_int;
        };

        const elapsed = util.nowMs() - handle.start_ms;
        const budget: f64 = 150.0 - elapsed;
        const timeout_ms: c_int = @intFromFloat(std.math.clamp(budget, 5.0, 150.0));

        var pfd = [_]c.PollFd{.{ .fd = fd, .events = c.POLLIN, .revents = 0 }};
        const prc = c.poll(&pfd, 1, timeout_ms);
        if (prc > 0 and (pfd[0].revents & c.POLLIN) != 0) {
            const n = c.read(fd, out.ptr, out.len - 1);
            if (n > 0) {
                const raw = std.mem.trim(u8, out[0..@intCast(n)], " \t\r\n");
                types.copyZ(out, raw);
            }
        }
        _ = c.close(fd);

        var st: c_int = 0;
        const w = c.waitpid(pid, &st, c.WNOHANG);
        if (w == 0) {
            _ = c.kill(pid, c.SIGKILL);
            _ = c.waitpid(pid, &st, 0);
        }
    }
} else struct {};

const PosixMpris = if (os_tag == .linux or os_tag == .freebsd or os_tag == .openbsd or os_tag == .netbsd or os_tag == .dragonfly) struct {
    const RTLD_LAZY: c_int = 1;
    const DBUS_BUS_SESSION: c_int = 0;
    const DBUS_TYPE_STRING: c_int = 's';
    const DBUS_TYPE_ARRAY: c_int = 'a';
    const DBUS_TYPE_VARIANT: c_int = 'v';
    const DBUS_TYPE_DICT_ENTRY: c_int = 'e';

    const DBusError = extern struct {
        name: ?[*:0]const u8 = null,
        message: ?[*:0]const u8 = null,
        bits: u32 = 0,
        padding: ?*anyopaque = null,
    };

    const DBusMessageIter = extern struct {
        dummy1: ?*anyopaque = null,
        dummy2: ?*anyopaque = null,
        dummy3: u32 = 0,
        dummy4: c_int = 0,
        dummy5: c_int = 0,
        dummy6: c_int = 0,
        dummy7: c_int = 0,
        dummy8: c_int = 0,
        dummy9: c_int = 0,
        dummy10: c_int = 0,
        dummy11: c_int = 0,
        pad1: c_int = 0,
        pad2: ?*anyopaque = null,
        pad3: ?*anyopaque = null,
    };

    const DbusApi = struct {
        error_init: *const fn (*DBusError) callconv(.c) void,
        error_free: *const fn (*DBusError) callconv(.c) void,
        bus_get: *const fn (c_int, *DBusError) callconv(.c) ?*anyopaque,
        msg_new_call: *const fn ([*:0]const u8, [*:0]const u8, [*:0]const u8, [*:0]const u8) callconv(.c) ?*anyopaque,
        msg_unref: *const fn (*anyopaque) callconv(.c) void,
        msg_append: *const fn (*anyopaque, c_int, ...) callconv(.c) u32,
        send_block: *const fn (*anyopaque, *anyopaque, c_int, *DBusError) callconv(.c) ?*anyopaque,
        iter_init: *const fn (*anyopaque, *DBusMessageIter) callconv(.c) u32,
        iter_type: *const fn (*DBusMessageIter) callconv(.c) c_int,
        iter_recurse: *const fn (*DBusMessageIter, *DBusMessageIter) callconv(.c) void,
        iter_next: *const fn (*DBusMessageIter) callconv(.c) u32,
        iter_get_basic: *const fn (*DBusMessageIter, *anyopaque) callconv(.c) void,
    };

    var g_tried: bool = false;
    var g_api: ?DbusApi = null;

    fn loadApi() ?*const DbusApi {
        if (g_tried) return if (g_api) |*a| a else null;
        g_tried = true;
        const c = struct {
            extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
            extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
        };
        const h = c.dlopen("libdbus-1.so.3", RTLD_LAZY) orelse c.dlopen("libdbus-1.so", RTLD_LAZY) orelse return null;
        g_api = .{
            .error_init = @ptrCast(@alignCast(c.dlsym(h, "dbus_error_init") orelse return null)),
            .error_free = @ptrCast(@alignCast(c.dlsym(h, "dbus_error_free") orelse return null)),
            .bus_get = @ptrCast(@alignCast(c.dlsym(h, "dbus_bus_get") orelse return null)),
            .msg_new_call = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_new_method_call") orelse return null)),
            .msg_unref = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_unref") orelse return null)),
            .msg_append = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_append_args") orelse return null)),
            .send_block = @ptrCast(@alignCast(c.dlsym(h, "dbus_connection_send_with_reply_and_block") orelse return null)),
            .iter_init = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_iter_init") orelse return null)),
            .iter_type = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_iter_get_arg_type") orelse return null)),
            .iter_recurse = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_iter_recurse") orelse return null)),
            .iter_next = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_iter_next") orelse return null)),
            .iter_get_basic = @ptrCast(@alignCast(c.dlsym(h, "dbus_message_iter_get_basic") orelse return null)),
        };
        return &g_api.?;
    }

    fn getProperty(api: *const DbusApi, conn: *anyopaque, dest: [*:0]const u8, prop: [*:0]const u8) ?*anyopaque {
        var err = DBusError{};
        api.error_init(&err);
        defer api.error_free(&err);

        const msg = api.msg_new_call(dest, "/org/mpris/MediaPlayer2", "org.freedesktop.DBus.Properties", "Get") orelse return null;
        defer api.msg_unref(msg);

        var iface: [*:0]const u8 = "org.mpris.MediaPlayer2.Player";
        var p = prop;
        if (api.msg_append(msg, DBUS_TYPE_STRING, &iface, DBUS_TYPE_STRING, &p, @as(c_int, 0)) == 0) return null;

        return api.send_block(conn, msg, 100, &err);
    }

    fn detect(out: []u8) void {
        const c = struct {
            extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
        };
        if (c.getenv("DBUS_SESSION_BUS_ADDRESS") == null) return;
        const api = loadApi() orelse return;

        var err = DBusError{};
        api.error_init(&err);
        defer api.error_free(&err);

        const conn = api.bus_get(DBUS_BUS_SESSION, &err) orelse return;

        const list_msg = api.msg_new_call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames") orelse return;
        defer api.msg_unref(list_msg);

        const list_reply = api.send_block(conn, list_msg, 100, &err) orelse return;
        defer api.msg_unref(list_reply);

        var iter = DBusMessageIter{};
        if (api.iter_init(list_reply, &iter) == 0 or api.iter_type(&iter) != DBUS_TYPE_ARRAY) return;

        var arr_iter = DBusMessageIter{};
        api.iter_recurse(&iter, &arr_iter);
        var player_buf: [256]u8 = @splat(0);

        while (api.iter_type(&arr_iter) == DBUS_TYPE_STRING) {
            var s_ptr: ?[*:0]const u8 = null;
            api.iter_get_basic(&arr_iter, @ptrCast(&s_ptr));
            if (s_ptr) |sp| {
                const name = std.mem.span(sp);
                if (std.mem.startsWith(u8, name, "org.mpris.MediaPlayer2.")) {
                    types.copyZ(&player_buf, name);
                    break;
                }
            }
            if (api.iter_next(&arr_iter) == 0) break;
        }
        if (player_buf[0] == 0) return;
        const dest: [*:0]const u8 = player_buf[0..types.cstrSlice(&player_buf).len :0];

        var paused = false;
        if (getProperty(api, conn, dest, "PlaybackStatus")) |st_reply| {
            defer api.msg_unref(st_reply);
            var st_iter = DBusMessageIter{};
            if (api.iter_init(st_reply, &st_iter) != 0 and api.iter_type(&st_iter) == DBUS_TYPE_VARIANT) {
                var var_iter = DBusMessageIter{};
                api.iter_recurse(&st_iter, &var_iter);
                if (api.iter_type(&var_iter) == DBUS_TYPE_STRING) {
                    var s_ptr: ?[*:0]const u8 = null;
                    api.iter_get_basic(&var_iter, @ptrCast(&s_ptr));
                    if (s_ptr) |sp| {
                        const status = std.mem.span(sp);
                        if (std.mem.eql(u8, status, "Stopped")) return;
                        paused = std.mem.eql(u8, status, "Paused");
                    }
                }
            }
        }

        const meta_reply = getProperty(api, conn, dest, "Metadata") orelse return;
        defer api.msg_unref(meta_reply);

        var m_iter = DBusMessageIter{};
        if (api.iter_init(meta_reply, &m_iter) == 0 or api.iter_type(&m_iter) != DBUS_TYPE_VARIANT) return;
        var mv_iter = DBusMessageIter{};
        api.iter_recurse(&m_iter, &mv_iter);
        if (api.iter_type(&mv_iter) != DBUS_TYPE_ARRAY) return;

        var dict_iter = DBusMessageIter{};
        api.iter_recurse(&mv_iter, &dict_iter);

        var title: [192]u8 = @splat(0);
        var artist: [128]u8 = @splat(0);

        while (api.iter_type(&dict_iter) == DBUS_TYPE_DICT_ENTRY) {
            var e_iter = DBusMessageIter{};
            api.iter_recurse(&dict_iter, &e_iter);
            if (api.iter_type(&e_iter) == DBUS_TYPE_STRING) {
                var k_ptr: ?[*:0]const u8 = null;
                api.iter_get_basic(&e_iter, @ptrCast(&k_ptr));
                if (k_ptr) |kp| {
                    const key = std.mem.span(kp);
                    if (api.iter_next(&e_iter) != 0 and api.iter_type(&e_iter) == DBUS_TYPE_VARIANT) {
                        var v_iter = DBusMessageIter{};
                        api.iter_recurse(&e_iter, &v_iter);
                        if (std.mem.eql(u8, key, "xesam:title") and api.iter_type(&v_iter) == DBUS_TYPE_STRING) {
                            var t_ptr: ?[*:0]const u8 = null;
                            api.iter_get_basic(&v_iter, @ptrCast(&t_ptr));
                            if (t_ptr) |tp| types.copyZ(&title, std.mem.span(tp));
                        } else if (std.mem.eql(u8, key, "xesam:artist") and api.iter_type(&v_iter) == DBUS_TYPE_ARRAY) {
                            var a_iter = DBusMessageIter{};
                            api.iter_recurse(&v_iter, &a_iter);
                            if (api.iter_type(&a_iter) == DBUS_TYPE_STRING) {
                                var a_ptr: ?[*:0]const u8 = null;
                                api.iter_get_basic(&a_iter, @ptrCast(&a_ptr));
                                if (a_ptr) |ap| types.copyZ(&artist, std.mem.span(ap));
                            }
                        }
                    }
                }
            }
            if (api.iter_next(&dict_iter) == 0) break;
        }

        if (title[0] != 0) {
            formatMedia(out, types.cstrSlice(&artist), types.cstrSlice(&title), paused);
        }
    }
} else struct {};

const WinMedia = if (os_tag == .windows) struct {
    const c = struct {
        extern "user32" fn EnumWindows(*const fn (*anyopaque, isize) callconv(.winapi) c_int, isize) callconv(.winapi) c_int;
        extern "user32" fn IsWindowVisible(*anyopaque) callconv(.winapi) c_int;
        extern "user32" fn GetWindowTextA(*anyopaque, [*]u8, c_int) callconv(.winapi) c_int;
    };

    var g_out: ?[]u8 = null;

    fn enumCb(hwnd: *anyopaque, _: isize) callconv(.winapi) c_int {
        const out = g_out orelse return 0;
        if (c.IsWindowVisible(hwnd) == 0) return 1;
        var buf: [256]u8 = @splat(0);
        const n = c.GetWindowTextA(hwnd, &buf, @intCast(buf.len));
        if (n <= 0) return 1;
        const title = buf[0..@intCast(n)];
        const suffixes = [_][]const u8{
            " - VLC media player",
            " - foobar2000",
            " - YouTube Music",
            " - MusicBee",
        };
        for (suffixes) |suf| {
            if (title.len > suf.len and std.mem.endsWith(u8, title, suf)) {
                formatMedia(out, "", title[0 .. title.len - suf.len], false);
                return 0;
            }
        }
        return 1;
    }

    fn detect(out: []u8) void {
        g_out = out;
        defer g_out = null;
        _ = c.EnumWindows(enumCb, 0);
    }
} else struct {};

pub const AsyncMedia = if (os_tag == .macos) MacMedia.Handle else struct {};

pub fn shitfetch_mr_dump(a: ?*anyopaque, b: ?*anyopaque) callconv(.c) void {
    if (comptime os_tag == .macos) {
        MacMedia.mrDump(a, b);
    }
}

pub fn startAsync() AsyncMedia {
    if (comptime os_tag == .macos) {
        return MacMedia.startAsync();
    }
    return .{};
}

pub fn finishAsync(handle: *AsyncMedia, out: []u8) void {
    if (comptime os_tag == .macos) {
        MacMedia.finishAsync(handle, out);
        return;
    }
    detectMedia(out);
}

pub fn detectMedia(out: []u8) void {
    if (out.len == 0) return;
    out[0] = 0;

    if (comptime os_tag == .macos) {
        var h = MacMedia.startAsync();
        MacMedia.finishAsync(&h, out);
    } else if (comptime os_tag == .linux or os_tag == .freebsd or os_tag == .openbsd or os_tag == .netbsd or os_tag == .dragonfly) {
        PosixMpris.detect(out);
    } else if (comptime os_tag == .windows) {
        WinMedia.detect(out);
    }
}

test "formatMedia formats artist, title, and paused state" {
    var buf: [256]u8 = undefined;
    formatMedia(&buf, "Daft Punk", "Veridis Quo", false);
    try std.testing.expectEqualStrings("Daft Punk - Veridis Quo", types.cstrSlice(&buf));

    formatMedia(&buf, "", "Track Only", true);
    try std.testing.expectEqualStrings("Track Only [Paused]", types.cstrSlice(&buf));

    formatMedia(&buf, "Artist", "   ", false);
    try std.testing.expectEqualStrings("", types.cstrSlice(&buf));
}
