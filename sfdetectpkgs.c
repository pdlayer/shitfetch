#define _POSIX_C_SOURCE 200809L
#define _DEFAULT_SOURCE

#include "sfdetect.h"
#include "sfdetectpkgs.h"
#include "sfdetectrpm.h"
#include "sfutil.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <windows.h>
#else
#include <dirent.h>
#include <fcntl.h>
#include <stdint.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>
#if defined(__SSE2__)
#include <emmintrin.h>
#endif
#endif

#ifdef _WIN32
static bool
append_pkg_segment(char *dst, size_t cap, const char *segment)
{
	size_t have = strlen(dst);
	size_t seg_len = strlen(segment);
	if (have == 0)
		return snprintf(dst, cap, "%s", segment) > 0;
	if (have + 2 + seg_len >= cap)
		return false;
	dst[have++] = ',';
	dst[have++] = ' ';
	memcpy(dst + have, segment, seg_len + 1);
	return true;
}

static int
count_dirs(const char *path)
{
	WIN32_FIND_DATAA fd;
	HANDLE h;
	char pattern[SHITFETCH_MAX_PATH];
	int count = 0;

	if (path == NULL || path[0] == '\0')
		return -1;
	snprintf(pattern, sizeof(pattern), "%s\\*", path);
	h = FindFirstFileA(pattern, &fd);
	if (h == INVALID_HANDLE_VALUE)
		return -1;
	do {
		if (fd.cFileName[0] == '.')
			continue;
		if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
			count++;
	} while (FindNextFileA(h, &fd));
	FindClose(h);
	return count;
}

static bool
append_pkg_count(char *packages, size_t packages_cap, const char *label, int count)
{
	char seg[64];
	if (count <= 0)
		return false;
	snprintf(seg, sizeof(seg), "%d (%s)", count, label);
	append_pkg_segment(packages, packages_cap, seg);
	return true;
}

static int
count_cygwin_db(const char *path)
{
	FILE *fp;
	char line[256];
	int count = 0;

	if (path == NULL || path[0] == '\0')
		return -1;
	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		if (line[0] == '\0' || line[0] == '\r' || line[0] == '\n')
			continue;
		if (strncmp(line, "INSTALLED.DB", 12) == 0)
			continue;
		count++;
	}
	fclose(fp);
	return count;
}

void
detect_packages(const char *os_id, char *packages, size_t packages_cap)
{
	const char *programdata = getenv("ProgramData");
	const char *userprofile = getenv("USERPROFILE");
	const char *scoop = getenv("SCOOP");
	const char *msys2_root = getenv("MSYS2_ROOT");
	char path[SHITFETCH_MAX_PATH];
	bool has_any = false;
	bool has_msys = false;

	(void)os_id;
	packages[0] = '\0';
	if (scoop != NULL && scoop[0] != '\0') {
		snprintf(path, sizeof(path), "%s\\apps", scoop);
		has_any |= append_pkg_count(packages, packages_cap, "scoop", count_dirs(path));
	}
	if (!has_any && userprofile != NULL && userprofile[0] != '\0') {
		snprintf(path, sizeof(path), "%s\\scoop\\apps", userprofile);
		has_any |= append_pkg_count(packages, packages_cap, "scoop", count_dirs(path));
	}
	if (programdata != NULL && programdata[0] != '\0') {
		snprintf(path, sizeof(path), "%s\\chocolatey\\lib", programdata);
		has_any |= append_pkg_count(packages, packages_cap, "choco", count_dirs(path));
	}
	if (msys2_root != NULL && msys2_root[0] != '\0') {
		snprintf(path, sizeof(path), "%s\\var\\lib\\pacman\\local", msys2_root);
		has_msys = append_pkg_count(packages, packages_cap, "pacman", count_dirs(path));
	}
	if (!has_msys)
		has_msys = append_pkg_count(packages, packages_cap, "pacman", count_dirs("C:\\msys64\\var\\lib\\pacman\\local"));
	if (!has_msys)
		has_msys = append_pkg_count(packages, packages_cap, "pacman", count_dirs("C:\\msys32\\var\\lib\\pacman\\local"));
	has_any |= has_msys;
	if (!append_pkg_count(packages, packages_cap, "cygwin", count_cygwin_db("C:\\cygwin64\\etc\\setup\\installed.db")))
		has_any |= append_pkg_count(packages, packages_cap, "cygwin", count_cygwin_db("C:\\cygwin\\etc\\setup\\installed.db"));
	else
		has_any = true;
	if (!has_any)
		snprintf(packages, packages_cap, "unknown");
}
#else

static bool
append_pkg_segment(char *dst, size_t cap, const char *segment)
{
	size_t have = strlen(dst);
	size_t seg_len = strlen(segment);
	if (have == 0)
		return snprintf(dst, cap, "%s", segment) > 0;
	if (have + 2 + seg_len >= cap)
		return false;
	dst[have++] = ',';
	dst[have++] = ' ';
	memcpy(dst + have, segment, seg_len + 1);
	return true;
}

static int
count_nonhidden_dir_entries(const char *path)
{
	DIR *dir;
	struct dirent *ent;
	int count = 0;

	if (path == NULL || !shitfetch_file_exists(path))
		return -1;
	dir = opendir(path);
	if (dir == NULL) return -1;
	while ((ent = readdir(dir)) != NULL) {
		if (ent->d_name[0] == '.') continue;
		count++;
	}
	closedir(dir);
	return count;
}

static bool
dir_contains_file(const char *dir_path, const char *file_name)
{
	char path[SHITFETCH_MAX_PATH];
	struct stat st;

	if (dir_path == NULL || file_name == NULL)
		return false;
	snprintf(path, sizeof(path), "%s/%s", dir_path, file_name);
	return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

#define DEFINE_PATH_COUNTER(name, helper, path_literal) static int name##_path(const char *path) { return helper(path); } static int name(void) { return name##_path(path_literal); }

DEFINE_PATH_COUNTER(count_pacman_local, count_nonhidden_dir_entries, "/var/lib/pacman/local")


#define SF_PKG_CACHE_MAGIC 0x434B5053u
#define SF_PKG_CACHE_VER   2u
#define SF_PKG_CACHE_SLOTS 16u

struct pkg_cache_entry {
	uint64_t path_hash;
	uint64_t dev;
	uint64_t ino;
	uint64_t size;
	int64_t mtime_sec;
	int64_t mtime_nsec;
	int32_t count;
	uint32_t pad;
};

struct pkg_cache_file {
	uint32_t magic;
	uint32_t version;
	uint32_t count;
	uint32_t pad;
	struct pkg_cache_entry entries[SF_PKG_CACHE_SLOTS];
};

static struct pkg_cache_file g_pkg_cache;
static bool g_pkg_cache_loaded = false;
static bool g_pkg_cache_dirty = false;

static uint64_t
pkg_hash_path(const char *s)
{
	uint64_t h = 14695981039346656037ULL;

	while (*s != '\0') {
		h ^= (unsigned char)*s++;
		h *= 1099511628211ULL;
	}
	return h;
}

static bool
pkg_cache_path(char *dir_out, size_t dir_cap, char *file_out, size_t file_cap)
{
	const char *xdg = getenv("XDG_CACHE_HOME");
	int n;

	if (xdg != NULL && xdg[0] != '\0') {
		n = snprintf(dir_out, dir_cap, "%s/shitfetch", xdg);
	} else {
		const char *home = getenv("HOME");

		if (home == NULL || home[0] == '\0')
			return false;
		n = snprintf(dir_out, dir_cap, "%s/.cache/shitfetch", home);
	}
	if (n < 0 || (size_t)n >= dir_cap)
		return false;
	n = snprintf(file_out, file_cap, "%s/pkgs.cache", dir_out);
	return n > 0 && (size_t)n < file_cap;
}

static void
pkg_cache_load(void)
{
	char dir_path[SHITFETCH_MAX_PATH];
	char file_path[SHITFETCH_MAX_PATH];
	int fd;
	ssize_t n;

	g_pkg_cache_loaded = true;
	g_pkg_cache_dirty = false;
	memset(&g_pkg_cache, 0, sizeof(g_pkg_cache));
	g_pkg_cache.magic = SF_PKG_CACHE_MAGIC;
	g_pkg_cache.version = SF_PKG_CACHE_VER;

	if (!pkg_cache_path(dir_path, sizeof(dir_path), file_path, sizeof(file_path)))
		return;
	fd = open(file_path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return;
	n = read(fd, &g_pkg_cache, sizeof(g_pkg_cache));
	close(fd);
	if (n != (ssize_t)sizeof(g_pkg_cache) ||
		g_pkg_cache.magic != SF_PKG_CACHE_MAGIC ||
		g_pkg_cache.version != SF_PKG_CACHE_VER ||
		g_pkg_cache.count > SF_PKG_CACHE_SLOTS) {
		memset(&g_pkg_cache, 0, sizeof(g_pkg_cache));
		g_pkg_cache.magic = SF_PKG_CACHE_MAGIC;
		g_pkg_cache.version = SF_PKG_CACHE_VER;
	}
}

static void
pkg_cache_save(void)
{
	char dir_path[SHITFETCH_MAX_PATH];
	char file_path[SHITFETCH_MAX_PATH];
	char *slash;
	int fd;

	if (!g_pkg_cache_dirty)
		return;
	if (!pkg_cache_path(dir_path, sizeof(dir_path), file_path, sizeof(file_path)))
		return;
	slash = strrchr(dir_path, '/');
	if (slash != NULL && slash != dir_path) {
		*slash = '\0';
		(void)mkdir(dir_path, 0755);
		*slash = '/';
	}
	(void)mkdir(dir_path, 0755);
	fd = open(file_path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
	if (fd < 0)
		return;
	(void)write(fd, &g_pkg_cache, sizeof(g_pkg_cache));
	close(fd);
	g_pkg_cache_dirty = false;
}

static bool
pkg_cache_lookup(const char *path, const struct stat *st, int *count_out)
{
	uint64_t h;
	uint32_t i;

	if (!g_pkg_cache_loaded)
		return false;
	h = pkg_hash_path(path);
	for (i = 0; i < g_pkg_cache.count; i++) {
		const struct pkg_cache_entry *e = &g_pkg_cache.entries[i];

		if (e->path_hash == h &&
			e->dev == (uint64_t)st->st_dev &&
			e->ino == (uint64_t)st->st_ino &&
			e->size == (uint64_t)st->st_size &&
			e->mtime_sec == (int64_t)st->st_mtim.tv_sec &&
			e->mtime_nsec == (int64_t)st->st_mtim.tv_nsec) {
			*count_out = (int)e->count;
			return true;
		}
	}
	return false;
}

static void
pkg_cache_store(const char *path, const struct stat *st, int count)
{
	uint64_t h;
	uint32_t i;
	struct pkg_cache_entry *slot;

	if (!g_pkg_cache_loaded)
		return;
	h = pkg_hash_path(path);
	slot = NULL;
	for (i = 0; i < g_pkg_cache.count; i++) {
		if (g_pkg_cache.entries[i].path_hash == h) {
			slot = &g_pkg_cache.entries[i];
			break;
		}
	}
	if (slot == NULL) {
		if (g_pkg_cache.count < SF_PKG_CACHE_SLOTS)
			slot = &g_pkg_cache.entries[g_pkg_cache.count++];
		else
			slot = &g_pkg_cache.entries[0];
	}
	slot->path_hash = h;
	slot->dev = (uint64_t)st->st_dev;
	slot->ino = (uint64_t)st->st_ino;
	slot->size = (uint64_t)st->st_size;
	slot->mtime_sec = (int64_t)st->st_mtim.tv_sec;
	slot->mtime_nsec = (int64_t)st->st_mtim.tv_nsec;
	slot->count = (int32_t)count;
	slot->pad = 0;
	g_pkg_cache_dirty = true;
}

static bool
dpkg_status_line_installed(const char *line, size_t len)
{
	static const char prefix[] = "Status: ";
	static const char suffix[] = " ok installed";
	const size_t plen = sizeof(prefix) - 1;
	const size_t slen = sizeof(suffix) - 1;

	while (len > 0 && (line[len - 1] == '\r' || line[len - 1] == '\n' || line[len - 1] == ' '))
		len--;
	if (len < plen + slen)
		return false;
	return memcmp(line, prefix, plen) == 0 &&
		memcmp(line + len - slen, suffix, slen) == 0;
}

static int
count_dpkg_status_file(const char *path)
{
	struct stat st;
	int fd;
	int count = 0;

	if (path == NULL || path[0] == '\0')
		return -1;
	if (stat(path, &st) != 0)
		return -1;
	if (S_ISREG(st.st_mode) && pkg_cache_lookup(path, &st, &count))
		return count;

	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	if (S_ISREG(st.st_mode) && st.st_size > 0) {
		size_t sz = (size_t)st.st_size;
		const char *data = mmap(NULL, sz, PROT_READ, MAP_PRIVATE, fd, 0);

		if (data != MAP_FAILED) {
			size_t pos = 0;

			while (pos < sz) {
				const char *nl = memchr(data + pos, '\n', sz - pos);
				size_t line_len = nl != NULL ? (size_t)(nl - (data + pos)) : (sz - pos);

				if (line_len >= 21 && data[pos] == 'S' &&
					dpkg_status_line_installed(data + pos, line_len))
					count++;
				if (nl == NULL)
					break;
				pos = (size_t)(nl - data) + 1;
			}
			munmap((void *)data, sz);
			close(fd);
			pkg_cache_store(path, &st, count);
			return count;
		}
	}
	{
		FILE *fp = fdopen(fd, "r");
		char io_buf[65536];
		char line[256];

		if (fp == NULL) {
			close(fd);
			return -1;
		}
		(void)setvbuf(fp, io_buf, _IOFBF, sizeof(io_buf));
		while (fgets(line, sizeof(line), fp) != NULL) {
			if (line[0] == 'S' && dpkg_status_line_installed(line, strlen(line)))
				count++;
		}
		fclose(fp);
	}
	if (S_ISREG(st.st_mode))
		pkg_cache_store(path, &st, count);
	return count;
}

static int
count_dpkg_status(void)
{
	int primary = count_dpkg_status_file("/var/lib/dpkg/status");
	if (primary > 0 || !shitfetch_file_exists("/bedrock/etc/bedrock-release"))
		return primary;
	DIR *dir = opendir("/bedrock/strata");
	struct dirent *ent;
	int total = 0;
	bool any = false;
	if (dir == NULL)
		return primary;
	while ((ent = readdir(dir)) != NULL) {
		char path[SHITFETCH_MAX_PATH];
		int n;
		if (ent->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "/bedrock/strata/%s/var/lib/dpkg/status", ent->d_name);
		n = count_dpkg_status_file(path);
		if (n > 0) {
			total += n;
			any = true;
		}
	}
	closedir(dir);
	return any ? total : primary;
}

static int
count_apk_installed_path(const char *path)
{
	struct stat st;
	int fd;
	int count = 0;

	if (path == NULL || path[0] == '\0')
		return -1;
	if (stat(path, &st) != 0)
		return -1;
	if (S_ISREG(st.st_mode) && pkg_cache_lookup(path, &st, &count))
		return count;

	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	if (S_ISREG(st.st_mode) && st.st_size > 0) {
		size_t sz = (size_t)st.st_size;
		const char *data = mmap(NULL, sz, PROT_READ, MAP_PRIVATE, fd, 0);

		if (data != MAP_FAILED) {
			size_t i = 0;

			if (sz >= 2 && data[0] == 'P' && data[1] == ':')
				count++;
#if defined(__SSE2__)
			{
				const __m128i c_nl = _mm_set1_epi8('\n');
				const __m128i c_P = _mm_set1_epi8('P');
				const __m128i c_colon = _mm_set1_epi8(':');

				for (; i + 18 <= sz; i += 16) {
					__m128i v0 = _mm_loadu_si128((const __m128i *)(const void *)(data + i));
					__m128i v1 = _mm_loadu_si128((const __m128i *)(const void *)(data + i + 1));
					__m128i v2 = _mm_loadu_si128((const __m128i *)(const void *)(data + i + 2));
					__m128i m = _mm_and_si128(
						_mm_and_si128(_mm_cmpeq_epi8(v0, c_nl), _mm_cmpeq_epi8(v1, c_P)),
						_mm_cmpeq_epi8(v2, c_colon));
					int mask = _mm_movemask_epi8(m);

					if (mask != 0)
						count += __builtin_popcount((unsigned int)mask);
				}
			}
#endif
			for (; i + 2 < sz; i++) {
				if (data[i] == '\n' && data[i + 1] == 'P' && data[i + 2] == ':')
					count++;
			}
			munmap((void *)data, sz);
			close(fd);
			pkg_cache_store(path, &st, count);
			return count;
		}
	}
	{
		char buf[65536];
		ssize_t n;
		int state = 0; /* 0 = start of line, 1 = saw 'P' at start of line, 2 = mid-line */

		while ((n = read(fd, buf, sizeof(buf))) > 0) {
			ssize_t i = 0;

			while (i < n) {
				if (state == 0) {
					if (buf[i] == 'P') {
						state = 1;
						i++;
						continue;
					}
					state = (buf[i] == '\n') ? 0 : 2;
					i++;
				} else if (state == 1) {
					if (buf[i] == ':')
						count++;
					state = (buf[i] == '\n') ? 0 : 2;
					i++;
				} else {
					const char *nl = memchr(buf + i, '\n', (size_t)(n - i));

					if (nl == NULL)
						break;
					i = (ssize_t)(nl - buf) + 1;
					state = 0;
				}
			}
		}
	}
	close(fd);
	if (S_ISREG(st.st_mode))
		pkg_cache_store(path, &st, count);
	return count;
}

static int
count_apk_installed(void)
{
	return count_apk_installed_path("/lib/apk/db/installed");
}

static int
count_xbps_db_path(const char *path)
{
	DIR *dir = opendir(path);
	struct dirent *ent;
	int count = 0;
	size_t len;
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		len = strlen(ent->d_name);
		if (len > 6 && strcmp(ent->d_name + len - 6, ".plist") == 0)
			count++;
	}
	closedir(dir);
	return count;
}

static int
count_xbps_db(void)
{
	return count_xbps_db_path("/var/db/xbps");
}

DEFINE_PATH_COUNTER(count_pkgtools, count_nonhidden_dir_entries, "/var/log/packages")
DEFINE_PATH_COUNTER(count_scratchpkg, count_nonhidden_dir_entries, "/var/db/scratchpkg/index")

static int
count_paludis_exndbam_path(const char *path)
{
	DIR *cats = opendir(path);
	struct dirent *cat;
	int count = 0;
	if (cats == NULL)
		return -1;
	while ((cat = readdir(cats)) != NULL) {
		DIR *pkgs;
		struct dirent *pkg;
		char cat_path[SHITFETCH_MAX_PATH];
		if (cat->d_name[0] == '.')
			continue;
		snprintf(cat_path, sizeof(cat_path), "%s/%s", path, cat->d_name);
		pkgs = opendir(cat_path);
		if (pkgs == NULL)
			continue;
		while ((pkg = readdir(pkgs)) != NULL) {
			char pkg_path[SHITFETCH_MAX_PATH];
			struct stat st;
			if (pkg->d_name[0] == '.')
				continue;
			snprintf(pkg_path, sizeof(pkg_path), "%s/%s", cat_path, pkg->d_name);
			if (stat(pkg_path, &st) == 0 && S_ISDIR(st.st_mode))
				count++;
		}
		closedir(pkgs);
	}
	closedir(cats);
	return count;
}

static int
count_paludis_exndbam(void)
{
	return count_paludis_exndbam_path("/var/db/paludis/repositories/installed");
}

static int
count_portage_vardb_path(const char *path)
{
	DIR *cats;
	struct dirent *cat;
	int count = 0;

	cats = opendir(path);
	if (cats == NULL)
		return -1;
	while ((cat = readdir(cats)) != NULL) {
		DIR *pkgs;
		struct dirent *pkg;
		char cat_path[SHITFETCH_MAX_PATH];

		if (cat->d_name[0] == '.')
			continue;
		snprintf(cat_path, sizeof(cat_path), "%s/%s", path, cat->d_name);
		pkgs = opendir(cat_path);
		if (pkgs == NULL)
			continue;
		while ((pkg = readdir(pkgs)) != NULL) {
			char pkg_path[SHITFETCH_MAX_PATH];

			if (pkg->d_name[0] == '.')
				continue;
			snprintf(pkg_path, sizeof(pkg_path), "%s/%s", cat_path, pkg->d_name);
			if (dir_contains_file(pkg_path, "CONTENTS"))
				count++;
		}
		closedir(pkgs);
	}
	closedir(cats);
	return count;
}

static int
count_portage_vardb(void)
{
	return count_portage_vardb_path("/var/db/pkg");
}

DEFINE_PATH_COUNTER(count_sorcery, count_nonhidden_dir_entries, "/var/log/sorcery/install")
DEFINE_PATH_COUNTER(count_kiss_installed, count_nonhidden_dir_entries, "/var/db/kiss/installed")
DEFINE_PATH_COUNTER(count_cpt_installed, count_nonhidden_dir_entries, "/var/db/cpt/installed")
DEFINE_PATH_COUNTER(count_tazpkg_installed, count_nonhidden_dir_entries, "/var/lib/tazpkg/installed")

static int
count_whitespace_tuple_file(const char *path)
{
	FILE *fp;
	char line[512];
	int count = 0;

	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		char first[128];
		char second[128];
		char *p = line;

		while (*p == ' ' || *p == '\t')
			p++;
		if (*p == '\0' || *p == '\n' || *p == '#')
			continue;
		if (sscanf(p, "%127s %127s", first, second) == 2)
			count++;
	}
	fclose(fp);
	return count;
}

static int
count_butch(void)
{
	return count_whitespace_tuple_file("/var/lib/butch.db");
}

static int
count_pisi_package_path(const char *path)
{
	DIR *dir;
	struct dirent *ent;
	int count = 0;

	dir = opendir(path);
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		char pkg_path[SHITFETCH_MAX_PATH];

		if (ent->d_name[0] == '.')
			continue;
		snprintf(pkg_path, sizeof(pkg_path), "%s/%s", path, ent->d_name);
		if (dir_contains_file(pkg_path, "metadata.xml") || dir_contains_file(pkg_path, "files.xml"))
			count++;
	}
	closedir(dir);
	return count;
}

static int
count_pisi(void)
{
	return count_pisi_package_path("/var/lib/pisi/package");
}

static int
count_first_positive_path(const char *const *paths, size_t count, int (*fn)(const char *));

static int
count_pkgsrc_path(const char *path)
{
	DIR *dir;
	struct dirent *ent;
	int count = 0;

	dir = opendir(path);
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		char pkg_path[SHITFETCH_MAX_PATH];

		if (ent->d_name[0] == '.')
			continue;
		snprintf(pkg_path, sizeof(pkg_path), "%s/%s", path, ent->d_name);
		if (dir_contains_file(pkg_path, "+CONTENTS"))
			count++;
	}
	closedir(dir);
	return count;
}

static int
count_pkgsrc(void)
{
	static const char *paths[] = {
		"/var/db/pkg",
		"/usr/pkg/pkgdb",
	};

	return count_first_positive_path(paths, sizeof(paths) / sizeof(paths[0]), count_pkgsrc_path);
}

static int
count_pkgutils_db_file(const char *path)
{
	FILE *fp;
	char line[512];
	int count = 0;

	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		char *p = line;

		while (*p == ' ' || *p == '\t')
			p++;
		if (*p == '\0' || *p == '\n' || *p == '#')
			continue;
		if (strchr(p, '#') != NULL && strstr(p, ".pkg.tar") != NULL)
			count++;
	}
	fclose(fp);
	return count;
}

static bool
has_cards(void)
{
	return shitfetch_file_exists("/etc/cards.conf");
}

static int
count_cards(void)
{
	if (!has_cards())
		return -1;
	return count_pkgutils_db_file("/var/lib/pkg/db");
}

static int
count_pkgutils(void)
{
	if (has_cards())
		return -1;
	return count_pkgutils_db_file("/var/lib/pkg/db");
}

static int
count_gobo_programs_path(const char *path)
{
	DIR *dir;
	struct dirent *ent;
	int count = 0;

	dir = opendir(path);
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		char current_path[SHITFETCH_MAX_PATH];
		struct stat st;

		if (ent->d_name[0] == '.')
			continue;
		snprintf(current_path, sizeof(current_path), "%s/%s/Current", path, ent->d_name);
		if (stat(current_path, &st) == 0 && S_ISDIR(st.st_mode))
			count++;
	}
	closedir(dir);
	return count;
}

static int
count_gobo(void)
{
	if (!shitfetch_file_exists("/System/Index"))
		return -1;
	return count_gobo_programs_path("/Programs");
}

static int
count_opkg_status_file(const char *path)
{
	FILE *fp;
	char line[256];
	int count = 0;
	if (path == NULL || path[0] == '\0' || !shitfetch_file_exists(path))
		return -1;
	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		if (strncmp(line, "Status:", 7) == 0 && strstr(line, " installed") != NULL)
			count++;
	}
	fclose(fp);
	return count;
}

static int
count_opkg(void)
{
	return count_opkg_status_file("/usr/lib/opkg/status");
}

static int
count_ipkg(void)
{
	return count_opkg_status_file("/usr/lib/ipkg/status");
}

DEFINE_PATH_COUNTER(count_pacstall, count_nonhidden_dir_entries, "/var/lib/pacstall/metadata")
DEFINE_PATH_COUNTER(count_tce, count_nonhidden_dir_entries, "/usr/local/tce.installed")
DEFINE_PATH_COUNTER(count_kpkg, count_nonhidden_dir_entries, "/var/cache/kpkg/installed")

static int
count_lunar_path(const char *path)
{
	FILE *fp;
	char line[512];
	int count = 0;

	if (path == NULL || path[0] == '\0' || !shitfetch_file_exists(path))
		return -1;
	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		if (strstr(line, ":installed:") != NULL)
			count++;
	}
	fclose(fp);
	return count;
}

static int
count_lunar(void)
{
	return count_lunar_path("/var/state/lunar/packages");
}

static int
count_nonempty_lines_file(const char *path)
{
	FILE *fp;
	char line[512];
	int count = 0;

	if (path == NULL || path[0] == '\0' || !shitfetch_file_exists(path))
		return -1;
	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		char *p = line;

		while (*p == ' ' || *p == '\t')
			p++;
		if (*p != '\0' && *p != '\r' && *p != '\n' && *p != '#')
			count++;
	}
	fclose(fp);
	return count;
}

static int
count_petget_path(const char *dir)
{
	char path[SHITFETCH_MAX_PATH];
	int user_n;
	int woof_n;
	int total = 0;

	if (dir == NULL || dir[0] == '\0' || !shitfetch_file_exists(dir))
		return -1;
	snprintf(path, sizeof(path), "%s/user-installed-packages", dir);
	user_n = count_nonempty_lines_file(path);
	snprintf(path, sizeof(path), "%s/woof-installed-packages", dir);
	woof_n = count_nonempty_lines_file(path);
	if (user_n < 0 && woof_n < 0)
		return -1;
	if (user_n > 0)
		total += user_n;
	if (woof_n > 0)
		total += woof_n;
	return total;
}

static int
count_petget(void)
{
	return count_petget_path("/root/.packages");
}

static int
count_qi_path(const char *path)
{
	return count_nonhidden_dir_entries(path);
}

static int
count_qi(void)
{
	if (!shitfetch_file_exists("/etc/qirc"))
		return -1;
	return count_qi_path("/usr/pkg");
}

static int
count_luet_path(const char *path)
{
	DIR *cats;
	struct dirent *cat;
	int count = 0;

	if (path == NULL || path[0] == '\0' || !shitfetch_file_exists(path))
		return -1;
	cats = opendir(path);
	if (cats == NULL)
		return -1;
	while ((cat = readdir(cats)) != NULL) {
		DIR *pkgs;
		struct dirent *pkg;
		char cat_path[SHITFETCH_MAX_PATH];

		if (cat->d_name[0] == '.')
			continue;
		snprintf(cat_path, sizeof(cat_path), "%s/%s", path, cat->d_name);
		pkgs = opendir(cat_path);
		if (pkgs == NULL)
			continue;
		while ((pkg = readdir(pkgs)) != NULL) {
			if (pkg->d_name[0] == '.')
				continue;
			count++;
		}
		closedir(pkgs);
	}
	closedir(cats);
	return count;
}

static int
count_luet(void)
{
	return count_luet_path("/var/luet/db/packages");
}

DEFINE_PATH_COUNTER(count_eopkg, count_nonhidden_dir_entries, "/var/lib/eopkg/package")

static int
count_swupd_path(const char *path)
{
	DIR *dir;
	struct dirent *ent;
	int count = 0;

	dir = opendir(path);
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		size_t len;

		if (ent->d_name[0] == '.')
			continue;
		len = strlen(ent->d_name);
		if (len > 8 && strcmp(ent->d_name + len - 8, ".version") == 0)
			continue;
		count++;
	}
	closedir(dir);
	return count;
}

static int
count_swupd(void)
{
	return count_swupd_path("/usr/share/clear/bundles");
}

static int
count_manifest_nix_file(const char *path)
{
	FILE *fp;
	char line[512];
	int count = 0;

	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		char *p = line;

		while (*p == ' ' || *p == '\t')
			p++;
		if (strncmp(p, "{ meta", 6) == 0 || strncmp(p, "{ name", 6) == 0)
			count++;
	}
	fclose(fp);
	return count;
}

static int
count_manifest_json_file(const char *path)
{
	static const char needle[] = "\"storePath\"";
	const size_t nlen = sizeof(needle) - 1;
	FILE *fp;
	char buf[4096];
	size_t carry = 0;
	int count = 0;

	fp = fopen(path, "rb");
	if (fp == NULL)
		return -1;
	for (;;) {
		size_t got = fread(buf + carry, 1, sizeof(buf) - 1 - carry, fp);
		size_t total = carry + got;
		char *p;

		if (total == 0)
			break;
		buf[total] = '\0';
		p = buf;
		while ((p = strstr(p, needle)) != NULL) {
			count++;
			p += nlen;
		}
		if (got == 0)
			break;
		if (total >= nlen - 1) {
			carry = nlen - 1;
			memmove(buf, buf + total - carry, carry);
		} else {
			carry = total;
		}
	}
	fclose(fp);
	return count;
}

static int
count_nix_profile_path(const char *path)
{
	char manifest_path[SHITFETCH_MAX_PATH];
	int count;

	snprintf(manifest_path, sizeof(manifest_path), "%s/manifest.json", path);
	count = count_manifest_json_file(manifest_path);
	if (count > 0)
		return count;
	snprintf(manifest_path, sizeof(manifest_path), "%s/manifest.nix", path);
	return count_manifest_nix_file(manifest_path);
}

static bool
nix_manifest_seen(const struct stat *seen, size_t seen_count, const struct stat *st)
{
	size_t i;

	for (i = 0; i < seen_count; i++) {
		if (seen[i].st_dev == st->st_dev && seen[i].st_ino == st->st_ino)
			return true;
	}
	return false;
}

static void
add_nix_profile_count(const char *path, int *total, struct stat *seen, size_t *seen_count, size_t seen_cap)
{
	char manifest_path[SHITFETCH_MAX_PATH];
	struct stat st;
	int count;

	if (path == NULL || total == NULL || seen == NULL || seen_count == NULL)
		return;
	snprintf(manifest_path, sizeof(manifest_path), "%s/manifest.json", path);
	if (stat(manifest_path, &st) == 0) {
		if (nix_manifest_seen(seen, *seen_count, &st))
			return;
		count = count_manifest_json_file(manifest_path);
		if (count > 0) {
			if (*seen_count < seen_cap)
				seen[(*seen_count)++] = st;
			*total += count;
		}
		return;
	}
	snprintf(manifest_path, sizeof(manifest_path), "%s/manifest.nix", path);
	if (stat(manifest_path, &st) == 0) {
		if (nix_manifest_seen(seen, *seen_count, &st))
			return;
		count = count_manifest_nix_file(manifest_path);
		if (count > 0) {
			if (*seen_count < seen_cap)
				seen[(*seen_count)++] = st;
			*total += count;
		}
	}
}

static int
count_nix(void)
{
	const char *home = getenv("HOME");
	const char *user = getenv("USER");
	const char *xdg_state = getenv("XDG_STATE_HOME");
	char path[SHITFETCH_MAX_PATH];
	struct stat seen[8];
	size_t seen_count = 0;
	int total = 0;

	if (xdg_state != NULL && xdg_state[0] != '\0') {
		snprintf(path, sizeof(path), "%s/nix/profiles/profile", xdg_state);
		add_nix_profile_count(path, &total, seen, &seen_count, sizeof(seen) / sizeof(seen[0]));
	} else if (home != NULL && home[0] != '\0') {
		snprintf(path, sizeof(path), "%s/.local/state/nix/profiles/profile", home);
		add_nix_profile_count(path, &total, seen, &seen_count, sizeof(seen) / sizeof(seen[0]));
	}
	if (home != NULL && home[0] != '\0') {
		snprintf(path, sizeof(path), "%s/.nix-profile", home);
		add_nix_profile_count(path, &total, seen, &seen_count, sizeof(seen) / sizeof(seen[0]));
	}
	if (shitfetch_file_exists("/nix")) {
		if (user != NULL && user[0] != '\0') {
			snprintf(path, sizeof(path), "/nix/var/nix/profiles/per-user/%s/profile", user);
			add_nix_profile_count(path, &total, seen, &seen_count, sizeof(seen) / sizeof(seen[0]));
		}
		add_nix_profile_count("/nix/var/nix/profiles/per-user/root/profile",
			&total, seen, &seen_count, sizeof(seen) / sizeof(seen[0]));
		add_nix_profile_count("/nix/var/nix/profiles/system",
			&total, seen, &seen_count, sizeof(seen) / sizeof(seen[0]));
	}
	return total > 0 ? total : -1;
}

static int
count_guix_manifest_file(const char *path)
{
	FILE *fp;
	char line[512];
	int count = 0;

	if (path == NULL || !shitfetch_file_exists(path))
		return -1;
	fp = fopen(path, "r");
	if (fp == NULL)
		return -1;
	while (fgets(line, sizeof(line), fp) != NULL) {
		char *p = line;

		while (*p == ' ' || *p == '\t')
			p++;
		if (strncmp(p, "(name ", 6) == 0 || strncmp(p, "(\"", 2) == 0)
			count++;
	}
	fclose(fp);
	return count;
}

static int
count_guix_store_path(const char *path)
{
	return count_nonhidden_dir_entries(path);
}

static int
count_guix(void)
{
	const char *home = getenv("HOME");
	const char *user = getenv("USER");
	const char *profile = getenv("GUIX_PROFILE");
	char path[SHITFETCH_MAX_PATH];
	int count;

	if (profile != NULL && profile[0] != '\0') {
		snprintf(path, sizeof(path), "%s/manifest", profile);
		count = count_guix_manifest_file(path);
		if (count > 0)
			return count;
	}
	if (home != NULL && home[0] != '\0') {
		snprintf(path, sizeof(path), "%s/.guix-profile/manifest", home);
		count = count_guix_manifest_file(path);
		if (count > 0)
			return count;
	}
	if (shitfetch_file_exists("/var/guix")) {
		if (user != NULL && user[0] != '\0') {
			snprintf(path, sizeof(path), "/var/guix/profiles/per-user/%s/guix-profile/manifest", user);
			count = count_guix_manifest_file(path);
			if (count > 0)
				return count;
		}
		count = count_guix_manifest_file("/var/guix/profiles/per-user/root/guix-profile/manifest");
		if (count > 0)
			return count;
	}
	return count_guix_store_path("/gnu/store");
}

static int
count_flatpak_dir(const char *path)
{
	return count_nonhidden_dir_entries(path);
}

static int
count_flatpak_system(void)
{
	int count = 0;
	int apps = count_flatpak_dir("/var/lib/flatpak/app");
	int runtimes = count_flatpak_dir("/var/lib/flatpak/runtime");
	if (apps > 0)
		count += apps;
	if (runtimes > 0)
		count += runtimes;
	return count;
}

static int
count_flatpak_user(void)
{
	const char *home;
	char path[SHITFETCH_MAX_PATH];
	int apps;
	int runtimes;
	int count = 0;

	home = getenv("HOME");
	if (home == NULL || home[0] == '\0')
		return -1;
	snprintf(path, sizeof(path), "%s/.local/share/flatpak/app", home);
	apps = count_nonhidden_dir_entries(path);
	snprintf(path, sizeof(path), "%s/.local/share/flatpak/runtime", home);
	runtimes = count_nonhidden_dir_entries(path);
	if (apps < 0 && runtimes < 0)
		return -1;
	if (apps > 0)
		count += apps;
	if (runtimes > 0)
		count += runtimes;
	return count;
}

static int
count_snap_core(void)
{
	DIR *dir = opendir("/snap");
	struct dirent *ent;
	int count = 0;
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		bool is_dir = false;
		if (ent->d_name[0] == '.' || strcmp(ent->d_name, "bin") == 0)
			continue;
		if (ent->d_type == DT_DIR) {
			is_dir = true;
		} else if (ent->d_type == DT_UNKNOWN) {
			char full[SHITFETCH_MAX_PATH];
			struct stat st;
			snprintf(full, sizeof(full), "/snap/%s", ent->d_name);
			if (stat(full, &st) == 0 && S_ISDIR(st.st_mode))
				is_dir = true;
		}
		if (is_dir)
			count++;
	}
	closedir(dir);
	return count;
}

static int
count_snap_varlib(void)
{
	DIR *dir = opendir("/var/lib/snapd/snaps");
	struct dirent *ent;
	int count = 0;
	size_t len;
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		len = strlen(ent->d_name);
		if (len > 5 && strcmp(ent->d_name + len - 5, ".snap") == 0)
			count++;
	}
	closedir(dir);
	return count;
}

static int
count_snap(void)
{
	int cores = count_snap_core();
	int varlib = count_snap_varlib();
	if (varlib > 0)
		return varlib;
	if (cores > 0)
		return cores;
	return -1;
}


static int
count_homebrew_cellar_path(const char *path)
{
	DIR *dir;
	struct dirent *ent;
	int count = 0;

	if (path == NULL || !shitfetch_file_exists(path))
		return -1;
	dir = opendir(path);
	if (dir == NULL)
		return -1;
	while ((ent = readdir(dir)) != NULL) {
		DIR *vers;
		struct dirent *v;
		char version_path[SHITFETCH_MAX_PATH];
		if (ent->d_name[0] == '.')
			continue;
		snprintf(version_path, sizeof(version_path), "%s/%s", path, ent->d_name);
		vers = opendir(version_path);
		if (vers == NULL)
			continue;
		while ((v = readdir(vers)) != NULL) {
			if (v->d_name[0] == '.')
				continue;
			count++;
		}
		closedir(vers);
	}
	closedir(dir);
	return count;
}

static int
count_macports_path(const char *path)
{
	return count_homebrew_cellar_path(path);
}

static int
count_macports(void)
{
	return count_macports_path("/opt/local/var/macports/software");
}

static int
count_first_positive_path(const char *const *paths, size_t count, int (*fn)(const char *))
{
	size_t i;
	int last = -1;
	for (i = 0; i < count; i++) {
		last = fn(paths[i]);
		if (last > 0)
			return last;
	}
	return last;
}

static int
count_homebrew_opt(void)
{
	const char *home = getenv("HOME");
	char user_linuxbrew[SHITFETCH_MAX_PATH];
	char user_homebrew[SHITFETCH_MAX_PATH];
	const char *paths[4];
	if (home == NULL || home[0] == '\0')
		home = "/root";
	snprintf(user_linuxbrew, sizeof(user_linuxbrew), "%s/.linuxbrew/opt", home);
	snprintf(user_homebrew, sizeof(user_homebrew), "%s/homebrew/opt", home);
	paths[0] = user_linuxbrew;
	paths[1] = "/home/linuxbrew/.linuxbrew/opt";
	paths[2] = user_homebrew;
	paths[3] = "/usr/local/opt";
	return count_first_positive_path(paths, 4, count_nonhidden_dir_entries);
}

static int
count_homebrew_cellar(void)
{
	const char *home = getenv("HOME");
	char user_linuxbrew[SHITFETCH_MAX_PATH];
	char user_homebrew[SHITFETCH_MAX_PATH];
	const char *paths[4];
	if (home == NULL || home[0] == '\0')
		home = "/root";
	snprintf(user_linuxbrew, sizeof(user_linuxbrew), "%s/.linuxbrew/Cellar", home);
	snprintf(user_homebrew, sizeof(user_homebrew), "%s/homebrew/Cellar", home);
	paths[0] = user_linuxbrew;
	paths[1] = "/home/linuxbrew/.linuxbrew/Cellar";
	paths[2] = user_homebrew;
	paths[3] = "/usr/local/Cellar";
	return count_first_positive_path(paths, 4, count_homebrew_cellar_path);
}

struct package_spec {
	const char *label;
	int (*count)(void);
	int (*count_path)(const char *path);
	const char *bedrock_relpath;
};

static const struct package_spec package_specs[] = {
	{"pacman", count_pacman_local, count_pacman_local_path, "var/lib/pacman/local"},
	{"dpkg", count_dpkg_status, count_dpkg_status_file, "var/lib/dpkg/status"},
	{"rpm", shitfetch_count_rpm, shitfetch_count_rpm_dir, "var/lib/rpm"},
	{"apk", count_apk_installed, count_apk_installed_path, "lib/apk/db/installed"},
	{"xbps", count_xbps_db, count_xbps_db_path, "var/db/xbps"},
	{"pkgtools", count_pkgtools, count_pkgtools_path, "var/log/packages"},
	{"scratchpkg", count_scratchpkg, count_scratchpkg_path, "var/db/scratchpkg/index"},
	{"paludis", count_paludis_exndbam, count_paludis_exndbam_path, "var/db/paludis/repositories/installed"},
	{"portage", count_portage_vardb, count_portage_vardb_path, "var/db/pkg"},
	{"sorcery", count_sorcery, count_sorcery_path, "var/log/sorcery/install"},
	{"kiss", count_kiss_installed, count_kiss_installed_path, "var/db/kiss/installed"},
	{"cpt", count_cpt_installed, count_cpt_installed_path, "var/db/cpt/installed"},
	{"butch", count_butch, count_whitespace_tuple_file, "var/lib/butch.db"},
	{"tazpkg", count_tazpkg_installed, count_tazpkg_installed_path, "var/lib/tazpkg/installed"},
	{"pisi", count_pisi, count_pisi_package_path, "var/lib/pisi/package"},
	{"pkgsrc", count_pkgsrc, count_pkgsrc_path, "var/db/pkg"},
	{"cards", count_cards, count_pkgutils_db_file, "var/lib/pkg/db"},
	{"pkgutils", count_pkgutils, count_pkgutils_db_file, "var/lib/pkg/db"},
	{"gobo", count_gobo, count_gobo_programs_path, "Programs"},
	{"opkg", count_opkg, count_opkg_status_file, "usr/lib/opkg/status"},
	{"ipkg", count_ipkg, count_opkg_status_file, "usr/lib/ipkg/status"},
	{"eopkg", count_eopkg, count_eopkg_path, "var/lib/eopkg/package"},
	{"swupd", count_swupd, count_swupd_path, "usr/share/clear/bundles"},
	{"pacstall", count_pacstall, count_pacstall_path, "var/lib/pacstall/metadata"},
	{"tce", count_tce, count_tce_path, "usr/local/tce.installed"},
	{"lunar", count_lunar, count_lunar_path, "var/state/lunar/packages"},
	{"petget", count_petget, count_petget_path, "root/.packages"},
	{"qi", count_qi, count_qi_path, "usr/pkg"},
	{"luet", count_luet, count_luet_path, "var/luet/db/packages"},
	{"kpkg", count_kpkg, count_kpkg_path, "var/cache/kpkg/installed"},
	{"nix", count_nix, count_nix_profile_path, "nix/var/nix/profiles/system"},
	{"guix", count_guix, count_guix_store_path, "gnu/store"},
	{"macports", count_macports, count_macports_path, "opt/local/var/macports/software"},
};

static const struct package_spec bedrock_package_specs[] = {
	{"pacman", count_pacman_local, count_pacman_local_path, "var/lib/pacman/local"},
	{"dpkg", count_dpkg_status, count_dpkg_status_file, "var/lib/dpkg/status"},
	{"rpm", shitfetch_count_rpm, shitfetch_count_rpm_dir, "var/lib/rpm"},
	{"apk", count_apk_installed, count_apk_installed_path, "lib/apk/db/installed"},
	{"xbps", count_xbps_db, count_xbps_db_path, "var/db/xbps"},
	{"pkgtools", count_pkgtools, count_pkgtools_path, "var/log/packages"},
	{"paludis", count_paludis_exndbam, count_paludis_exndbam_path, "var/db/paludis/repositories/installed"},
	{"portage", count_portage_vardb, count_portage_vardb_path, "var/db/pkg"},
	{"kiss", count_kiss_installed, count_kiss_installed_path, "var/db/kiss/installed"},
	{"pkgutils", count_pkgutils, count_pkgutils_db_file, "var/lib/pkg/db"},
	{"opkg", count_opkg, count_opkg_status_file, "usr/lib/opkg/status"},
	{"eopkg", count_eopkg, count_eopkg_path, "var/lib/eopkg/package"},
	{"swupd", count_swupd, count_swupd_path, "usr/share/clear/bundles"},
};

static bool
append_pkg_count(char *packages, size_t packages_cap, const char *label, int count)
{
	char seg[64];
	if (count <= 0)
		return false;
	snprintf(seg, sizeof(seg), "%d (%s)", count, label);
	append_pkg_segment(packages, packages_cap, seg);
	return true;
}

static int
count_homebrew(void)
{
	int opt = count_homebrew_opt();
	if (opt > 0)
		return opt;
	return count_homebrew_cellar();
}

static bool
detect_homebrew(const char *home)
{
	char path[SHITFETCH_MAX_PATH];
	snprintf(path, sizeof(path), "%s/.linuxbrew/opt", home);
	if (shitfetch_file_exists(path) || shitfetch_file_exists("/home/linuxbrew/.linuxbrew/opt"))
		return true;
	snprintf(path, sizeof(path), "%s/homebrew/opt", home);
	return shitfetch_file_exists(path) || shitfetch_file_exists("/usr/local/opt");
}

static bool
collect_bedrock_packages(char *packages, size_t packages_cap)
{
	DIR *dir;
	struct dirent *ent;
	int totals[sizeof(bedrock_package_specs) / sizeof(bedrock_package_specs[0])] = {0};
	bool any = false;
	size_t i;
	dir = opendir("/bedrock/strata");
	if (dir == NULL)
		return false;
	while ((ent = readdir(dir)) != NULL) {
		const char *stratum = ent->d_name;
		char root[SHITFETCH_MAX_PATH];
		char path[SHITFETCH_MAX_PATH];
		int n;
		if (stratum[0] == '.')
			continue;
		if (strcmp(stratum, "bedrock") == 0 || strcmp(stratum, "init") == 0 ||
			strcmp(stratum, "local") == 0 || strcmp(stratum, "hijacked") == 0)
			continue;
		snprintf(root, sizeof(root), "/bedrock/strata/%s", stratum);
		for (i = 0; i < sizeof(bedrock_package_specs) / sizeof(bedrock_package_specs[0]); i++) {
			snprintf(path, sizeof(path), "%s/%s", root, bedrock_package_specs[i].bedrock_relpath);
			n = bedrock_package_specs[i].count_path(path);
			if (n > 0) {
				totals[i] += n;
				any = true;
			}
		}
	}
	closedir(dir);
	packages[0] = '\0';
	for (i = 0; i < sizeof(bedrock_package_specs) / sizeof(bedrock_package_specs[0]); i++)
		append_pkg_count(packages, packages_cap, bedrock_package_specs[i].label, totals[i]);
	return any;
}

void
detect_packages(const char *os_id, char *packages, size_t packages_cap)
{
	bool has_any = false;
	bool is_bedrock = strcmp(os_id, "bedrock") == 0;
	bool have_flatpak_system = shitfetch_file_exists("/var/lib/flatpak/app") ||
		shitfetch_file_exists("/var/lib/flatpak/runtime");
	bool have_flatpak_user = false;
	bool have_snap = shitfetch_file_exists("/var/lib/snapd/snaps") || shitfetch_file_exists("/snap");
	const char *home = getenv("HOME");
	const char *prefix = getenv("PREFIX");
	char path[SHITFETCH_MAX_PATH];
	size_t i;
	int count;
	packages[0] = '\0';
	pkg_cache_load();
	/* Termux installs packages with apt into $PREFIX/var/lib/dpkg/status. */
	if (prefix != NULL && prefix[0] != '\0' && strstr(prefix, "com.termux") != NULL) {
		snprintf(path, sizeof(path), "%s/var/lib/dpkg/status", prefix);
		count = count_dpkg_status_file(path);
		if (append_pkg_count(packages, packages_cap, "dpkg", count)) {
			pkg_cache_save();
			return;
		}
	}
	if (is_bedrock && collect_bedrock_packages(packages, packages_cap)) {
		pkg_cache_save();
		return;
	}
	if (home == NULL || home[0] == '\0')
		home = "/root";
	snprintf(path, sizeof(path), "%s/.local/share/flatpak/app", home);
	have_flatpak_user = shitfetch_file_exists(path);
	if (!have_flatpak_user) {
		snprintf(path, sizeof(path), "%s/.local/share/flatpak/runtime", home);
		have_flatpak_user = shitfetch_file_exists(path);
	}
	{
		bool have_var_db = shitfetch_file_exists("/var/db");

		for (i = 0; i < sizeof(package_specs) / sizeof(package_specs[0]); i++) {
			if (!have_var_db && strncmp(package_specs[i].bedrock_relpath, "var/db/", 7) == 0 &&
				strcmp(package_specs[i].label, "pkgsrc") != 0)
				continue;
			count = package_specs[i].count();
			if (append_pkg_count(packages, packages_cap, package_specs[i].label, count))
				has_any = true;
		}
	}
	if (have_flatpak_system || have_flatpak_user) {
		int fp_sys = have_flatpak_system ? count_flatpak_system() : 0;
		int fp_usr = have_flatpak_user ? count_flatpak_user() : 0;

		count = (fp_sys > 0 ? fp_sys : 0) + (fp_usr > 0 ? fp_usr : 0);
		if (append_pkg_count(packages, packages_cap, "flatpak", count))
			has_any = true;
	}
	if (have_snap) {
		count = count_snap();
		if (append_pkg_count(packages, packages_cap, "snap", count))
			has_any = true;
	}
	if (detect_homebrew(home)) {
		count = count_homebrew();
		if (append_pkg_count(packages, packages_cap, "homebrew", count))
			has_any = true;
	}
	pkg_cache_save();
	if (!has_any) {
		if (is_bedrock && shitfetch_executable_exists("brl")) {
			snprintf(packages, packages_cap, "strata-managed");
			return;
		}
		snprintf(packages, packages_cap, "unknown");
	}
}
#endif
