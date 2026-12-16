const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const util = @import("util.zig");

const rpm_ndb_magic: u32 = 0x506d7052;
const rpm_ndb_slot_magic: u32 = 0x746f6c53;
const rpm_ndb_page_size: usize = 4096;
const rpm_ndb_header_size: usize = 32;
const rpm_ndb_slot_size: usize = 16;
const rpm_ndb_slot_start: usize = 2;
const rpm_ndb_offset_slotnpages: usize = 12;
const rpm_ndb_max_slot_pages: u32 = 4096;

const rpm_bdb_hash_magic: u32 = 0x00061561;
const rpm_bdb_meta_size: usize = 512;
const rpm_bdb_offset_magic: usize = 12;
const rpm_bdb_offset_type: usize = 25;
const rpm_bdb_offset_nelem: usize = 88;
const rpm_bdb_type_hashmeta: u8 = 8;
const rpm_bdb_max_nelem: u32 = 2_000_000;

const rpm_sqlite_header_size: usize = 100;
const rpm_sqlite_min_page_size: u32 = 512;
const rpm_sqlite_max_page_size: u32 = 65536;
const rpm_sqlite_min_usable_size: u32 = 480;
const rpm_sqlite_interior_table: u8 = 0x05;
const rpm_sqlite_leaf_table: u8 = 0x0d;
const rpm_sqlite_master_columns: usize = 4;
const rpm_sqlite_max_depth: u32 = 24;
const rpm_sqlite_page_budget: i64 = 200_000;

const c = if (builtin.os.tag == .windows) struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;
} else struct {
    extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*std.c.FILE;
    extern "c" fn fclose(stream: *std.c.FILE) c_int;
    extern "c" fn fread(ptr: [*]u8, size: usize, nmemb: usize, stream: *std.c.FILE) usize;
    extern "c" fn fseek(stream: *std.c.FILE, offset: c_long, whence: c_int) c_int;
    extern "c" fn ftell(stream: *std.c.FILE) c_long;
    extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn mmap(addr: ?*anyopaque, length: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) ?*anyopaque;
    extern "c" fn munmap(addr: *anyopaque, length: usize) c_int;
    const SEEK_SET: c_int = 0;
    const SEEK_END: c_int = 2;
    const PROT_READ: c_int = 1;
    const MAP_PRIVATE: c_int = 2;
};

fn readLe32(buf: []const u8) u32 {
    return std.mem.readInt(u32, buf[0..4], .little);
}

fn readBe32(buf: []const u8) u32 {
    return std.mem.readInt(u32, buf[0..4], .big);
}

fn readBe16(buf: []const u8) u32 {
    return std.mem.readInt(u16, buf[0..2], .big);
}

fn readAt(fp: *std.c.FILE, offset: i64, buf: []u8) bool {
    if (offset < 0) return false;
    if (c.fseek(fp, @intCast(offset), c.SEEK_SET) != 0) return false;
    return c.fread(buf.ptr, 1, buf.len, fp) == buf.len;
}

fn fileSize(fp: *std.c.FILE) i64 {
    if (c.fseek(fp, 0, c.SEEK_END) != 0) return -1;
    return @intCast(c.ftell(fp));
}

pub fn countNdbSlice(data: []const u8) ?i32 {
    if (data.len < rpm_ndb_header_size) return null;
    if (readLe32(data[0..4]) != rpm_ndb_magic) return null;
    const slot_pages = readLe32(data[rpm_ndb_offset_slotnpages..][0..4]);
    if (slot_pages == 0 or slot_pages > rpm_ndb_max_slot_pages) return null;

    var count: i32 = 0;
    var page_index: u32 = 0;
    while (page_index < slot_pages) : (page_index += 1) {
        const page_off: usize = @as(usize, page_index) * rpm_ndb_page_size;
        if (page_off + rpm_ndb_page_size > data.len) break;
        const page = data[page_off .. page_off + rpm_ndb_page_size];
        var offset: usize = if (page_index == 0) rpm_ndb_slot_start * rpm_ndb_slot_size else 0;
        while (offset + rpm_ndb_slot_size <= rpm_ndb_page_size) : (offset += rpm_ndb_slot_size) {
            const slot = page[offset .. offset + rpm_ndb_slot_size];
            if (readLe32(slot[0..4]) != rpm_ndb_slot_magic) {
                return if (count > 0) count else null;
            }
            if (readLe32(slot[8..12]) == 0 or readLe32(slot[4..8]) == 0) continue;
            count += 1;
        }
    }
    return if (count > 0) count else null;
}

fn countNdbFile(path: [*:0]const u8) ?i32 {
    const fp = c.fopen(path, "rb") orelse return null;
    defer _ = c.fclose(fp);

    var header: [rpm_ndb_header_size]u8 = undefined;
    if (!readAt(fp, 0, &header) or readLe32(header[0..4]) != rpm_ndb_magic) return null;
    const slot_pages = readLe32(header[rpm_ndb_offset_slotnpages..][0..4]);
    if (slot_pages == 0 or slot_pages > rpm_ndb_max_slot_pages) return null;

    var page: [rpm_ndb_page_size]u8 = undefined;
    var count: i32 = 0;
    var page_index: u32 = 0;
    while (page_index < slot_pages) : (page_index += 1) {
        if (!readAt(fp, @as(i64, page_index) * @as(i64, rpm_ndb_page_size), &page)) break;
        var offset: usize = if (page_index == 0) rpm_ndb_slot_start * rpm_ndb_slot_size else 0;
        while (offset + rpm_ndb_slot_size <= rpm_ndb_page_size) : (offset += rpm_ndb_slot_size) {
            const slot = page[offset .. offset + rpm_ndb_slot_size];
            if (readLe32(slot[0..4]) != rpm_ndb_slot_magic) {
                return if (count > 0) count else null;
            }
            if (readLe32(slot[8..12]) == 0 or readLe32(slot[4..8]) == 0) continue;
            count += 1;
        }
    }
    return if (count > 0) count else null;
}

pub fn countBdbSlice(meta: []const u8) ?i32 {
    if (meta.len < rpm_bdb_meta_size) return null;
    const swapped = if (readLe32(meta[rpm_bdb_offset_magic..][0..4]) == rpm_bdb_hash_magic)
        false
    else if (readBe32(meta[rpm_bdb_offset_magic..][0..4]) == rpm_bdb_hash_magic)
        true
    else
        return null;

    if (meta[rpm_bdb_offset_type] != rpm_bdb_type_hashmeta) return null;
    const nelem = if (swapped)
        readBe32(meta[rpm_bdb_offset_nelem..][0..4])
    else
        readLe32(meta[rpm_bdb_offset_nelem..][0..4]);
    if (nelem < 2 or nelem > rpm_bdb_max_nelem) return null;
    return @intCast(nelem - 1);
}

fn countBdbFile(path: [*:0]const u8) ?i32 {
    const fp = c.fopen(path, "rb") orelse return null;
    defer _ = c.fclose(fp);
    var meta: [rpm_bdb_meta_size]u8 = undefined;
    if (!readAt(fp, 0, &meta)) return null;
    return countBdbSlice(&meta);
}

const SqliteDb = struct {
    fp: ?*std.c.FILE = null,
    mapped: ?[]const u8 = null,
    gpa: std.mem.Allocator,
    page_size: u32,
    usable_size: u32,
    page_count: u32,
    budget: i64,

    fn slicePage(self: *SqliteDb, pgno: u32) ?[]const u8 {
        if (pgno == 0 or pgno > self.page_count or self.budget <= 0) return null;
        const m = self.mapped orelse return null;
        self.budget -= 1;
        const off: usize = @as(usize, pgno - 1) * @as(usize, self.page_size);
        if (off + self.page_size > m.len) return null;
        return m[off .. off + self.page_size];
    }

    fn readPage(self: *SqliteDb, pgno: u32, page: []u8) bool {
        if (pgno == 0 or pgno > self.page_count or self.budget <= 0) return false;
        self.budget -= 1;
        const off: i64 = @as(i64, pgno - 1) * @as(i64, self.page_size);
        return readAt(self.fp orelse return false, off, page);
    }

    fn maxCells(self: *const SqliteDb, header_offset: u32, cell_header: u32) u32 {
        if (self.usable_size <= header_offset + cell_header) return 0;
        return (self.usable_size - header_offset - cell_header) / 2;
    }
};

fn sqliteVarint(buf: []const u8) ?struct { val: u64, rest: []const u8 } {
    var value: u64 = 0;
    var idx: usize = 0;
    while (idx < 8) : (idx += 1) {
        if (idx >= buf.len) return null;
        const b = buf[idx];
        value = (value << 7) | @as(u64, b & 0x7f);
        if ((b & 0x80) == 0) {
            return .{ .val = value, .rest = buf[idx + 1 ..] };
        }
    }
    if (idx >= buf.len) return null;
    value = (value << 8) | @as(u64, buf[idx]);
    return .{ .val = value, .rest = buf[idx + 1 ..] };
}

fn sqliteSerialSize(serial: u64) u64 {
    const fixed = [10]u64{ 0, 1, 2, 3, 4, 6, 8, 8, 0, 0 };
    if (serial < 10) return fixed[@intCast(serial)];
    if (serial < 12) return 0;
    return (serial - 12) / 2;
}

fn sqliteReadInt(buf: []const u8) u64 {
    var v: u64 = 0;
    for (buf) |b| v = (v << 8) | @as(u64, b);
    return v;
}

fn sqliteIsText(serial: u64) bool {
    return serial >= 13 and (serial & 1) != 0;
}

fn sqliteMasterRoot(record: []const u8, table: []const u8) u32 {
    const hdr = sqliteVarint(record) orelse return 0;
    if (hdr.val < 1 or record.len < hdr.val) return 0;
    const header_size: usize = @intCast(hdr.val);

    var serial: [rpm_sqlite_master_columns]u64 = undefined;
    var types_slice = record[record.len - hdr.rest.len .. header_size];
    for (0..rpm_sqlite_master_columns) |i| {
        const s = sqliteVarint(types_slice) orelse return 0;
        serial[i] = s.val;
        types_slice = s.rest;
    }

    var val_slice = record[header_size..];
    for (0..rpm_sqlite_master_columns) |i| {
        const sz_u64 = sqliteSerialSize(serial[i]);
        if (val_slice.len < sz_u64) return 0;
        const sz: usize = @intCast(sz_u64);
        const col = val_slice[0..sz];
        if (i == 0 and (!sqliteIsText(serial[i]) or !std.mem.eql(u8, col, "table")))
            return 0;
        if (i == 1 and (!sqliteIsText(serial[i]) or !std.mem.eql(u8, col, table)))
            return 0;
        if (i == 3) {
            if (serial[i] < 1 or serial[i] > 6) return 0;
            return @truncate(sqliteReadInt(col));
        }
        val_slice = val_slice[sz..];
    }
    return 0;
}

fn sqliteFindTable(db: *SqliteDb, pgno: u32, table: []const u8, depth: u32) u32 {
    if (depth > rpm_sqlite_max_depth) return 0;
    var owned_page: ?[]u8 = null;
    defer if (owned_page) |p| db.gpa.free(p);
    const page: []const u8 = if (db.mapped != null)
        db.slicePage(pgno) orelse return 0
    else blk: {
        const p = db.gpa.alloc(u8, db.page_size) catch return 0;
        owned_page = p;
        if (!db.readPage(pgno, p)) return 0;
        break :blk p;
    };

    const header_offset: u32 = if (pgno == 1) rpm_sqlite_header_size else 0;
    const usable = page[0..db.usable_size];
    const page_type = page[header_offset];
    const cells = readBe16(page[header_offset + 3 ..][0..2]);

    var root: u32 = 0;
    if (page_type == rpm_sqlite_leaf_table and cells <= db.maxCells(header_offset, 8)) {
        var i: u32 = 0;
        while (i < cells and root == 0) : (i += 1) {
            const cell_offset = readBe16(page[header_offset + 8 + i * 2 ..][0..2]);
            if (cell_offset >= db.usable_size) continue;
            const p1 = sqliteVarint(usable[cell_offset..]) orelse continue;
            const p2 = sqliteVarint(p1.rest) orelse continue;
            root = sqliteMasterRoot(p2.rest, table);
        }
    } else if (page_type == rpm_sqlite_interior_table and cells <= db.maxCells(header_offset, 12)) {
        var i: u32 = 0;
        while (i < cells and root == 0) : (i += 1) {
            const cell_offset = readBe16(page[header_offset + 12 + i * 2 ..][0..2]);
            if (cell_offset + 4 > db.usable_size) continue;
            root = sqliteFindTable(db, readBe32(page[cell_offset..][0..4]), table, depth + 1);
        }
        if (root == 0) {
            root = sqliteFindTable(db, readBe32(page[header_offset + 8 ..][0..4]), table, depth + 1);
        }
    }
    return root;
}

fn sqliteCountRows(db: *SqliteDb, pgno: u32, depth: u32) ?i64 {
    if (depth > rpm_sqlite_max_depth) return null;
    var owned_page: ?[]u8 = null;
    const page: []const u8 = if (db.mapped != null)
        db.slicePage(pgno) orelse return null
    else blk: {
        const p = db.gpa.alloc(u8, db.page_size) catch return null;
        if (!db.readPage(pgno, p)) {
            db.gpa.free(p);
            return null;
        }
        owned_page = p;
        break :blk p;
    };

    const header_offset: u32 = if (pgno == 1) rpm_sqlite_header_size else 0;
    const page_type = page[header_offset];
    const cells = readBe16(page[header_offset + 3 ..][0..2]);
    if (page_type == rpm_sqlite_leaf_table) {
        const ok = cells <= db.maxCells(header_offset, 8);
        if (owned_page) |p| db.gpa.free(p);
        return if (ok) @as(i64, cells) else null;
    }
    if (page_type != rpm_sqlite_interior_table or cells > db.maxCells(header_offset, 12)) {
        if (owned_page) |p| db.gpa.free(p);
        return null;
    }

    var total: i64 = 0;
    var i: u32 = 0;
    while (i < cells) : (i += 1) {
        const cell_offset = readBe16(page[header_offset + 12 + i * 2 ..][0..2]);
        if (cell_offset + 4 > db.usable_size) {
            if (owned_page) |p| db.gpa.free(p);
            return null;
        }
        const sub = sqliteCountRows(db, readBe32(page[cell_offset..][0..4]), depth + 1) orelse {
            if (owned_page) |p| db.gpa.free(p);
            return null;
        };
        if (total > std.math.maxInt(i32) - sub) {
            if (owned_page) |p| db.gpa.free(p);
            return null;
        }
        total += sub;
    }
    const right_pgno = readBe32(page[header_offset + 8 ..][0..4]);
    if (owned_page) |p| db.gpa.free(p);

    const sub = sqliteCountRows(db, right_pgno, depth + 1) orelse return null;
    if (total > std.math.maxInt(i32) - sub) return null;
    return total + sub;
}

fn countSqliteHeader(header: *const [rpm_sqlite_header_size]u8, size: i64) ?struct { page_size: u32, usable_size: u32 } {
    const magic = "SQLite format 3\x00";
    if (!std.mem.eql(u8, header[0..16], magic)) return null;
    var page_size = readBe16(header[16..18]);
    if (page_size == 1) page_size = rpm_sqlite_max_page_size;
    const reserved: u32 = header[20];
    if (page_size < rpm_sqlite_min_page_size or
        (page_size & (page_size - 1)) != 0 or
        reserved >= page_size or
        size < @as(i64, page_size))
    {
        return null;
    }
    const usable_size = page_size - reserved;
    if (usable_size < rpm_sqlite_min_usable_size) return null;
    return .{ .page_size = page_size, .usable_size = usable_size };
}

fn countSqliteFile(gpa: std.mem.Allocator, path: [*:0]const u8, table_name: []const u8) ?i32 {
    if (builtin.os.tag != .windows) {
        const fd = c.open(path, util.O_RDONLY | util.O_CLOEXEC);
        if (fd >= 0) {
            var fsize: i64 = -1;
            if (builtin.os.tag == .linux) {
                var stx: std.os.linux.Statx = undefined;
                if (std.os.linux.errno(std.os.linux.statx(fd, "", 0x1000, .{ .SIZE = true }, &stx)) == .SUCCESS) {
                    fsize = @intCast(stx.size);
                }
            } else {
                var st: std.c.Stat = undefined;
                if (std.c.fstat(fd, &st) == 0) fsize = @intCast(st.size);
            }
            if (fsize >= @as(i64, rpm_sqlite_header_size) and fsize <= 512 * 1024 * 1024) {
                const map_len: usize = @intCast(fsize);
                const ptr = c.mmap(null, map_len, c.PROT_READ, c.MAP_PRIVATE, fd, 0);
                _ = c.close(fd);
                if (ptr != null and @intFromPtr(ptr.?) != std.math.maxInt(usize)) {
                    const mapped: [*]const u8 = @ptrCast(ptr.?);
                    defer _ = c.munmap(ptr.?, map_len);
                    const slice = mapped[0..map_len];
                    const hdr_info = countSqliteHeader(slice[0..rpm_sqlite_header_size], fsize) orelse return null;
                    var db = SqliteDb{
                        .mapped = slice,
                        .gpa = gpa,
                        .page_size = hdr_info.page_size,
                        .usable_size = hdr_info.usable_size,
                        .page_count = @intCast(@as(u64, map_len) / hdr_info.page_size),
                        .budget = rpm_sqlite_page_budget,
                    };
                    const root = sqliteFindTable(&db, 1, table_name, 0);
                    if (root == 0) return null;
                    const rows = sqliteCountRows(&db, root, 0) orelse return null;
                    if (rows <= 0 or rows > std.math.maxInt(i32)) return null;
                    return @intCast(rows);
                }
            } else {
                _ = c.close(fd);
            }
        }
    }

    const fp = c.fopen(path, "rb") orelse return null;
    defer _ = c.fclose(fp);

    const size = fileSize(fp);
    var header: [rpm_sqlite_header_size]u8 = undefined;
    if (!readAt(fp, 0, &header)) return null;
    const hdr_info = countSqliteHeader(&header, size) orelse return null;

    var db = SqliteDb{
        .fp = fp,
        .gpa = gpa,
        .page_size = hdr_info.page_size,
        .usable_size = hdr_info.usable_size,
        .page_count = @intCast(@as(u64, @intCast(size)) / hdr_info.page_size),
        .budget = rpm_sqlite_page_budget,
    };

    const root = sqliteFindTable(&db, 1, table_name, 0);
    if (root == 0) return null;
    const rows = sqliteCountRows(&db, root, 0) orelse return null;
    if (rows <= 0 or rows > std.math.maxInt(i32)) return null;
    return @intCast(rows);
}

pub fn countSqliteTable(gpa: std.mem.Allocator, path: []const u8, table_name: []const u8) ?i32 {
    if (path.len == 0 or path.len >= types.max_path) return null;
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    return countSqliteFile(gpa, zbuf[0..path.len :0], table_name);
}

pub fn locateRpmDb(dir: []const u8, out: []u8) ?[]const u8 {
    if (dir.len == 0 or !util.fileExists(dir)) return null;
    const candidates = [_][]const u8{ "rpmdb.sqlite", "Packages.db", "Packages" };
    for (candidates) |cand| {
        const p = types.bufPrintZ(out, "{s}/{s}", .{ dir, cand });
        if (p.len > 0 and util.fileExists(p)) return p;
    }
    return null;
}

pub fn locateDefaultRpmDb(out: []u8) ?[]const u8 {
    const dirs = [_][]const u8{ "/usr/lib/sysimage/rpm", "/usr/share/rpm", "/var/lib/rpm" };
    for (dirs) |d| {
        if (locateRpmDb(d, out)) |p| return p;
    }
    return null;
}

pub fn countRpmDbFile(gpa: std.mem.Allocator, path: []const u8) ?i32 {
    if (path.len == 0 or path.len >= types.max_path) return null;
    var zbuf: [types.max_path]u8 = undefined;
    @memcpy(zbuf[0..path.len], path);
    zbuf[path.len] = 0;
    const zpath: [*:0]const u8 = zbuf[0..path.len :0];
    if (std.mem.endsWith(u8, path, "rpmdb.sqlite")) return countSqliteFile(gpa, zpath, "Packages");
    if (std.mem.endsWith(u8, path, "Packages.db")) return countNdbFile(zpath);
    return countBdbFile(zpath);
}

pub fn countRpmDir(gpa: std.mem.Allocator, dir: []const u8) ?i32 {
    if (dir.len == 0 or !util.fileExists(dir)) return null;
    var path_buf: [types.max_path]u8 = undefined;

    const p1 = types.bufPrintZ(&path_buf, "{s}/rpmdb.sqlite", .{dir});
    if (countSqliteFile(gpa, path_buf[0..p1.len :0], "Packages")) |n| return n;

    const p2 = types.bufPrintZ(&path_buf, "{s}/Packages.db", .{dir});
    if (countNdbFile(path_buf[0..p2.len :0])) |n| return n;

    const p3 = types.bufPrintZ(&path_buf, "{s}/Packages", .{dir});
    return countBdbFile(path_buf[0..p3.len :0]);
}

pub fn countRpm(gpa: std.mem.Allocator) ?i32 {
    if (countRpmDir(gpa, "/usr/lib/sysimage/rpm")) |n| return n;
    if (countRpmDir(gpa, "/usr/share/rpm")) |n| return n;
    return countRpmDir(gpa, "/var/lib/rpm");
}

test "countBdbSlice and countNdbSlice parse synthetic headers" {
    var bdb: [rpm_bdb_meta_size]u8 = @splat(0);
    std.mem.writeInt(u32, bdb[rpm_bdb_offset_magic..][0..4], rpm_bdb_hash_magic, .little);
    bdb[rpm_bdb_offset_type] = rpm_bdb_type_hashmeta;
    std.mem.writeInt(u32, bdb[rpm_bdb_offset_nelem..][0..4], 43, .little);
    try std.testing.expectEqual(@as(?i32, 42), countBdbSlice(&bdb));

    var ndb: [rpm_ndb_page_size]u8 = @splat(0);
    std.mem.writeInt(u32, ndb[0..4], rpm_ndb_magic, .little);
    std.mem.writeInt(u32, ndb[rpm_ndb_offset_slotnpages..][0..4], 1, .little);
    // Slot 2: occupied; Slot 3: free; Slot 4: end (magic 0)
    const s2 = rpm_ndb_slot_start * rpm_ndb_slot_size;
    std.mem.writeInt(u32, ndb[s2..][0..4], rpm_ndb_slot_magic, .little);
    std.mem.writeInt(u32, ndb[s2 + 4 ..][0..4], 1, .little);
    std.mem.writeInt(u32, ndb[s2 + 8 ..][0..4], 10, .little);
    const s3 = s2 + rpm_ndb_slot_size;
    std.mem.writeInt(u32, ndb[s3..][0..4], rpm_ndb_slot_magic, .little);
    try std.testing.expectEqual(@as(?i32, 1), countNdbSlice(&ndb));
}
