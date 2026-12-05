#define _POSIX_C_SOURCE 200809L

#include "sfdetect.h"
#include "sfdetectdisk.h"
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
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/types.h>
#endif

#ifdef _WIN32
static bool
mount_selected(const struct shitfetch_settings *settings, const char *mountpoint)
{
	size_t i;

	if (settings->disk_mount_filter_count == 0)
		return settings->disk_all ? true : strcmp(mountpoint, "C:\\") == 0;
	for (i = 0; i < settings->disk_mount_filter_count; i++) {
		if (strcmp(settings->disk_mount_filter[i], mountpoint) == 0)
			return true;
	}
	return false;
}

void
detect_disks(const struct shitfetch_settings *settings, struct shitfetch_data *data)
{
	DWORD drives;
	char root[] = "A:\\";

	data->disk_count = 0;
	data->disk[0] = '\0';
	drives = GetLogicalDrives();
	for (root[0] = 'A'; root[0] <= 'Z' && data->disk_count < SHITFETCH_MAX_DISKS; root[0]++) {
		ULARGE_INTEGER free_bytes;
		ULARGE_INTEGER total_bytes;
		ULARGE_INTEGER avail_bytes;
		unsigned long long total;
		unsigned long long avail;
		unsigned long long used;
		unsigned int percent;
		size_t idx;
		char fs_name[32] = "unknown";

		if ((drives & (1UL << (root[0] - 'A'))) == 0)
			continue;
		if (GetDriveTypeA(root) != DRIVE_FIXED)
			continue;
		if (!mount_selected(settings, root))
			continue;
		if (!GetDiskFreeSpaceExA(root, &free_bytes, &total_bytes, &avail_bytes))
			continue;
		(void)GetVolumeInformationA(root, NULL, 0, NULL, NULL, NULL, fs_name, sizeof(fs_name));
		total = total_bytes.QuadPart;
		avail = avail_bytes.QuadPart;
		if (total == 0)
			continue;
		used = total > avail ? total - avail : 0;
		percent = (unsigned int)((used * 100ULL) / total);

		idx = data->disk_count++;
		snprintf(data->disk_mounts[idx], sizeof(data->disk_mounts[idx]), "%s", root);
		snprintf(data->disk_values[idx], sizeof(data->disk_values[idx]),
			"%llu / %llu GiB (%%{%u})%s",
			used / (1024ULL * 1024ULL * 1024ULL),
			total / (1024ULL * 1024ULL * 1024ULL),
			percent, settings->disk_show_fs ? " - " : "");
		if (settings->disk_show_fs)
			strncat(data->disk_values[idx], fs_name,
				sizeof(data->disk_values[idx]) - strlen(data->disk_values[idx]) - 1);
	}
	if (data->disk_count == 0) {
		snprintf(data->disk_mounts[0], sizeof(data->disk_mounts[0]), "C:\\");
		snprintf(data->disk_values[0], sizeof(data->disk_values[0]), "unknown");
		data->disk_count = 1;
	}
	snprintf(data->disk, sizeof(data->disk), "%s", data->disk_values[0]);
}
#else

static void
decode_mount_token(const char *src, char *dst, size_t cap)
{
	size_t i = 0;
	size_t o = 0;

	if (cap == 0)
		return;
	while (src[i] != '\0' && o + 1 < cap) {
		if (src[i] == '\\' && src[i + 1] >= '0' && src[i + 1] <= '7' &&
			src[i + 2] >= '0' && src[i + 2] <= '7' && src[i + 3] >= '0' && src[i + 3] <= '7') {
			int v = (src[i + 1] - '0') * 64 + (src[i + 2] - '0') * 8 + (src[i + 3] - '0');
			dst[o++] = (char)v;
			i += 4;
			continue;
		}
		dst[o++] = src[i++];
	}
	dst[o] = '\0';
}

static bool
is_pseudo_fs(const char *fs)
{
	static const char *skip[] = {
		"proc", "sysfs", "devtmpfs", "devpts", "tmpfs", "cgroup", "cgroup2", "pstore",
		"securityfs", "tracefs", "debugfs", "configfs", "fusectl", "mqueue", "hugetlbfs",
		"rpc_pipefs", "autofs", "overlay", "squashfs"
	};
	size_t i;

	for (i = 0; i < sizeof(skip) / sizeof(skip[0]); i++) {
		if (strcmp(fs, skip[i]) == 0)
			return true;
	}
	return false;
}

static bool
mount_selected(const struct shitfetch_settings *settings, const char *mountpoint)
{
	size_t i;

	if (settings->disk_mount_filter_count == 0)
		return settings->disk_all ? true : strcmp(mountpoint, "/") == 0;
	for (i = 0; i < settings->disk_mount_filter_count; i++) {
		if (strcmp(settings->disk_mount_filter[i], mountpoint) == 0)
			return true;
	}
	return false;
}

static bool
is_ignored_mount(const char *mountpoint)
{
	static const char *ignored[] = {
		"/boot",
		"/boot/efi",
		"/efi",
		"/snap",
	};
	/* Android's read-only system partitions plus all /apex runtime images; the
	   only mounts worth showing there are the ones carrying user data. */
	static const char *android_ignored[] = {
		"/apex",
		"/bootstrap-apex",
		"/metadata",
		"/system",
		"/system_ext",
		"/vendor",
		"/product",
		"/odm",
		"/vendor_dlkm",
		"/odm_dlkm",
		"/system_dlkm",
		"/mnt/vendor",
		"/mnt/product",
	};
	const char *const *list = ignored;
	size_t list_count = sizeof(ignored) / sizeof(ignored[0]);
	size_t i;

	if (shitfetch_is_android()) {
		list = android_ignored;
		list_count = sizeof(android_ignored) / sizeof(android_ignored[0]);
	}

	for (i = 0; i < list_count; i++) {
		size_t len = strlen(list[i]);

		if (strcmp(mountpoint, list[i]) == 0)
			return true;
		if (strncmp(mountpoint, list[i], len) == 0 && mountpoint[len] == '/')
			return true;
	}
	if (strlen(mountpoint) >= 9 && strcmp(mountpoint + strlen(mountpoint) - 9, "/boot/efi") == 0)
		return true;
	return false;
}

void
detect_disks(const struct shitfetch_settings *settings, struct shitfetch_data *data)
{
	FILE *fp;
	char io_buf[16384];
	char line[2048];
	char seen_dev[SHITFETCH_MAX_DISKS][256];
	char seen_fs[SHITFETCH_MAX_DISKS][64];

	data->disk_count = 0;
	data->disk[0] = '\0';
	fp = fopen("/proc/self/mounts", "r");
	if (fp == NULL) {
		snprintf(data->disk, sizeof(data->disk), "unknown");
		return;
	}
	(void)setvbuf(fp, io_buf, _IOFBF, sizeof(io_buf));

	while (fgets(line, sizeof(line), fp) != NULL && data->disk_count < SHITFETCH_MAX_DISKS) {
		struct statvfs st;
		char dev_enc[256];
		char dev[256];
		char mnt_enc[512];
		char mnt[512];
		char fstype[64];
		bool is_zfs;
		unsigned long long block_size;
		unsigned long long total;
		unsigned long long avail;
		unsigned long long used;
		unsigned int percent;
		size_t idx;
		size_t i;
		bool merged = false;

		if (strchr(line, '\n') == NULL) {
			int ch;
			while ((ch = fgetc(fp)) != '\n' && ch != EOF)
				;
		}
		if (line[0] == ' ' || line[0] == '\t')
			continue;
		if (sscanf(line, "%255s %511s %63s", dev_enc, mnt_enc, fstype) != 3)
			continue;
		decode_mount_token(dev_enc, dev, sizeof(dev));
		decode_mount_token(mnt_enc, mnt, sizeof(mnt));
		if (mnt[0] != '/')
			continue;
		if (is_pseudo_fs(fstype))
			continue;
		is_zfs = strcmp(fstype, "zfs") == 0;
		if (dev[0] != '/' && !is_zfs)
			continue;
		if (is_zfs && strchr(dev, '@') != NULL)
			continue;
		if (is_ignored_mount(mnt))
			continue;
		if (!mount_selected(settings, mnt))
			continue;
		for (i = 0; i < data->disk_count; i++) {
			if (strcmp(seen_dev[i], dev) == 0 && strcmp(seen_fs[i], fstype) == 0) {
				if (strlen(mnt) >= strlen(data->disk_mounts[i]))
					merged = true;
				break;
			}
		}
		if (merged)
			continue;
		if (statvfs(mnt, &st) != 0)
			continue;

		block_size = st.f_frsize != 0 ? (unsigned long long)st.f_frsize
			: (unsigned long long)st.f_bsize;
		total = (unsigned long long)st.f_blocks * block_size;
		avail = (unsigned long long)st.f_bavail * block_size;
		if (total == 0)
			continue;
		used = total > avail ? total - avail : 0;
		percent = (unsigned int)(((double)used * 100.0) / (double)total);

		for (i = 0; i < data->disk_count; i++) {
			if (strcmp(seen_dev[i], dev) == 0 && strcmp(seen_fs[i], fstype) == 0) {
				if (strlen(mnt) < strlen(data->disk_mounts[i]))
					snprintf(data->disk_mounts[i], sizeof(data->disk_mounts[i]), "%.63s", mnt);
				merged = true;
				break;
			}
		}
		if (merged)
			continue;

		idx = data->disk_count++;
		snprintf(seen_dev[idx], sizeof(seen_dev[idx]), "%.255s", dev);
		snprintf(seen_fs[idx], sizeof(seen_fs[idx]), "%.63s", fstype);
		snprintf(data->disk_mounts[idx], sizeof(data->disk_mounts[idx]), "%.63s", mnt);
		if (settings->disk_show_fs) {
			snprintf(data->disk_values[idx], sizeof(data->disk_values[idx]),
				"%llu / %llu GiB (%%{%u}) - %s",
				(unsigned long long)(used / (1024ULL * 1024ULL * 1024ULL)),
				(unsigned long long)(total / (1024ULL * 1024ULL * 1024ULL)),
				percent, fstype);
		} else {
			snprintf(data->disk_values[idx], sizeof(data->disk_values[idx]),
				"%llu / %llu GiB (%%{%u})",
				(unsigned long long)(used / (1024ULL * 1024ULL * 1024ULL)),
				(unsigned long long)(total / (1024ULL * 1024ULL * 1024ULL)),
				percent);
		}
	}
	fclose(fp);
	if (data->disk_count == 0) {
		snprintf(data->disk_mounts[0], sizeof(data->disk_mounts[0]), "/");
		snprintf(data->disk_values[0], sizeof(data->disk_values[0]), "unknown");
		data->disk_count = 1;
	}
	snprintf(data->disk, sizeof(data->disk), "%s", data->disk_values[0]);
}
#endif
