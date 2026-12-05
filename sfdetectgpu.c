#define _POSIX_C_SOURCE 200809L

#include "sfdetect.h"
#include "sfdetectgpu.h"
#include "sfutil.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <windows.h>
#else
#include <dirent.h>
#include <fcntl.h>
#include <sys/types.h>
#include <unistd.h>
#endif

#ifdef _WIN32
void
detect_gpu(struct shitfetch_data *data)
{
	data->gpu[0] = '\0';
	data->gpu_count = 0;
	for (DWORD i = 0; data->gpu_count < SHITFETCH_MAX_GPUS; i++) {
		DISPLAY_DEVICEA dd;
		bool seen = false;

		memset(&dd, 0, sizeof(dd));
		dd.cb = sizeof(dd);
		if (!EnumDisplayDevicesA(NULL, i, &dd, 0))
			break;
		if ((dd.StateFlags & DISPLAY_DEVICE_MIRRORING_DRIVER) != 0)
			continue;
		if (dd.DeviceString[0] == '\0')
			continue;
		for (size_t j = 0; j < data->gpu_count; j++) {
			if (strcmp(data->gpu_values[j], dd.DeviceString) == 0) {
				seen = true;
				break;
			}
		}
		if (seen)
			continue;
		snprintf(data->gpu_ids[data->gpu_count], sizeof(data->gpu_ids[data->gpu_count]),
			"%s", dd.DeviceName);
		snprintf(data->gpu_values[data->gpu_count], sizeof(data->gpu_values[data->gpu_count]),
			"%s", dd.DeviceString);
		data->gpu_count++;
		if (data->gpu_count >= SHITFETCH_MAX_GPUS)
			break;
	}
	if (data->gpu_count > 0)
		snprintf(data->gpu, sizeof(data->gpu), "%s", data->gpu_values[0]);
	else
		snprintf(data->gpu, sizeof(data->gpu), "unknown");
}
#else

static bool
find_pci_ids_path(char *out, size_t cap)
{
	static const char *paths[] = {
		"/usr/share/hwdata/pci.ids",
		"/usr/share/misc/pci.ids",
		"/usr/share/pci.ids",
	};
	size_t i;
	if (out == NULL || cap == 0)
		return false;
	out[0] = '\0';
	for (i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
		if (shitfetch_file_exists(paths[i])) {
			snprintf(out, cap, "%s", paths[i]);
			return true;
		}
	}
	return false;
}

static void
format_pci_gpu_name(const char *vendor, const char *device_name, char *out, size_t cap)
{
	const char *bracket_open;
	const char *bracket_close;
	if (out == NULL || cap == 0)
		return;
	out[0] = '\0';
	if (device_name == NULL || device_name[0] == '\0') {
		snprintf(out, cap, "%s Graphics", vendor ? vendor : "Unknown");
		return;
	}
	bracket_open = strchr(device_name, '[');
	bracket_close = bracket_open ? strchr(bracket_open, ']') : NULL;
	if (bracket_open != NULL && bracket_close != NULL && bracket_close > bracket_open + 1) {
		char codename[128];
		char pretty[192];
		size_t code_len = (size_t)(bracket_open - device_name);
		size_t pretty_len = (size_t)(bracket_close - bracket_open - 1);
		while (code_len > 0 && isspace((unsigned char)device_name[code_len - 1]))
			code_len--;
		if (code_len >= sizeof(codename))
			code_len = sizeof(codename) - 1;
		if (pretty_len >= sizeof(pretty))
			pretty_len = sizeof(pretty) - 1;
		memcpy(codename, device_name, code_len);
		codename[code_len] = '\0';
		memcpy(pretty, bracket_open + 1, pretty_len);
		pretty[pretty_len] = '\0';
		shitfetch_trim(codename);
		shitfetch_trim(pretty);
		if (pretty[0] != '\0' && codename[0] != '\0') {
			if (strcmp(vendor ? vendor : "", "AMD") == 0 &&
				strstr(pretty, "Radeon Vega") != NULL) {
				snprintf(out, cap, "AMD Radeon Vega %s", codename);
				return;
			}
			snprintf(out, cap, "%s %s (%s)", vendor ? vendor : "Unknown", pretty, codename);
			return;
		}
		if (pretty[0] != '\0') {
			snprintf(out, cap, "%s %s", vendor ? vendor : "Unknown", pretty);
			return;
		}
	}
	snprintf(out, cap, "%s %s", vendor ? vendor : "Unknown", device_name);
}


static bool
lookup_pci_device_name(const char *vendor_id, const char *device_id,
	const char *subsystem_vendor_id, const char *subsystem_device_id,
	char *out, size_t cap)
{
	char pci_ids_path[SHITFETCH_MAX_PATH];
	FILE *fp;
	char line[512];
	char vendor_hex[16];
	char device_hex[16];
	char subvendor_hex[16];
	char subdevice_hex[16];
	char io_buf[65536];
	bool in_vendor = false;
	bool in_device = false;
	if (out == NULL || cap == 0)
		return false;
	out[0] = '\0';
	if (vendor_id == NULL || device_id == NULL)
		return false;
	if (!find_pci_ids_path(pci_ids_path, sizeof(pci_ids_path)))
		return false;
	snprintf(vendor_hex, sizeof(vendor_hex), "%s", vendor_id);
	snprintf(device_hex, sizeof(device_hex), "%s", device_id);
	shitfetch_strlower(vendor_hex);
	shitfetch_strlower(device_hex);
	if (strncmp(vendor_hex, "0x", 2) == 0)
		memmove(vendor_hex, vendor_hex + 2, strlen(vendor_hex + 2) + 1);
	if (strncmp(device_hex, "0x", 2) == 0)
		memmove(device_hex, device_hex + 2, strlen(device_hex + 2) + 1);
	subvendor_hex[0] = '\0';
	subdevice_hex[0] = '\0';
	if (subsystem_vendor_id != NULL && subsystem_vendor_id[0] != '\0') {
		snprintf(subvendor_hex, sizeof(subvendor_hex), "%s", subsystem_vendor_id);
		shitfetch_strlower(subvendor_hex);
		if (strncmp(subvendor_hex, "0x", 2) == 0)
			memmove(subvendor_hex, subvendor_hex + 2, strlen(subvendor_hex + 2) + 1);
	}
	if (subsystem_device_id != NULL && subsystem_device_id[0] != '\0') {
		snprintf(subdevice_hex, sizeof(subdevice_hex), "%s", subsystem_device_id);
		shitfetch_strlower(subdevice_hex);
		if (strncmp(subdevice_hex, "0x", 2) == 0)
			memmove(subdevice_hex, subdevice_hex + 2, strlen(subdevice_hex + 2) + 1);
	}
	fp = fopen(pci_ids_path, "r");
	if (fp == NULL)
		return false;
	(void)setvbuf(fp, io_buf, _IOFBF, sizeof(io_buf));
	if (strlen(vendor_hex) < 4 || strlen(device_hex) < 4) {
		fclose(fp);
		return false;
	}
	while (fgets(line, sizeof(line), fp) != NULL) {
		char *name;
		if (line[0] == '#')
			continue;
		if (line[0] != '\t') {
			if (in_vendor && out[0] != '\0')
				break;
			in_vendor = false;
			in_device = false;
			if (strncmp(line, vendor_hex, 4) == 0 &&
				isspace((unsigned char)line[4])) {
				in_vendor = true;
			}
			continue;
		}
		if (!in_vendor)
			continue;
		if (line[1] != '\t') {
			in_device = false;
			if (strncmp(line + 1, device_hex, 4) == 0 &&
				isspace((unsigned char)line[5])) {
				in_device = true;
				name = line + 6;
				shitfetch_trim(name);
				snprintf(out, cap, "%s", name);
			}
			continue;
		}
		if (!in_device || strlen(subvendor_hex) < 4 || strlen(subdevice_hex) < 4)
			continue;
		if (strncmp(line + 2, subvendor_hex, 4) == 0 &&
			isspace((unsigned char)line[6]) &&
			strncmp(line + 7, subdevice_hex, 4) == 0 &&
			isspace((unsigned char)line[11])) {
			name = line + 12;
			shitfetch_trim(name);
			snprintf(out, cap, "%s", name);
			fclose(fp);
			return true;
		}
	}
	fclose(fp);
	return out[0] != '\0';
}

void
detect_gpu(struct shitfetch_data *data)
{
	DIR *dir;
	struct dirent *ent;
	char path[256];
	char info_path[256];
	char vendor_id[64];
	char subsystem_vendor_id[64];
	char subsystem_device_id[64];
	char slot_name[64];
	char model[256];
	const char *vendor;
	size_t gpu_count = 0;
	data->gpu[0] = '\0';
	data->gpu_count = 0;

	if (shitfetch_is_android()) {
		char gpu_model[256];

		gpu_model[0] = '\0';
		/* Qualcomm 4.x/5.x exposes the Adreno model here; kernel 6.x with the
		   msm DRM driver keeps it under debugfs (root only). */
		read_first_line("/sys/class/kgsl/kgsl-3d0/gpu_model", gpu_model, sizeof(gpu_model));
		if (gpu_model[0] == '\0')
			read_first_line("/sys/kernel/debug/msm_gpu/gpu_model", gpu_model, sizeof(gpu_model));
		if (gpu_model[0] == '\0')
			read_first_line("/sys/kernel/gpu/gpu_model", gpu_model, sizeof(gpu_model));
		if (gpu_model[0] != '\0') {
			char *tm = strstr(gpu_model, "(TM)");

			if (tm != NULL) {
				memmove(tm, tm + 4, strlen(tm + 4) + 1);
				shitfetch_trim(gpu_model);
			}
			if ((gpu_model[0] == 'N' || gpu_model[0] == 'A') &&
			    (gpu_model[1] == ' ' || (gpu_model[1] >= '0' && gpu_model[1] <= '9'))) {
				char tmp[256];
				const char *num = gpu_model + 1;

				while (*num == ' ')
					num++;
				/* newer kernels report the Adreno generational letter, e.g. "N 730" */
				snprintf(tmp, sizeof(tmp), "Adreno %s", num);
				snprintf(gpu_model, sizeof(gpu_model), "%s", tmp);
			} else {
				gpu_model[0] = (char)toupper((unsigned char)gpu_model[0]);
			}
			snprintf(data->gpu_ids[0], sizeof(data->gpu_ids[0]), "kgsl-3d0");
			snprintf(data->gpu_values[0], sizeof(data->gpu_values[0]), "%s", gpu_model);
			data->gpu_count = 1;
			snprintf(data->gpu, sizeof(data->gpu), "%s", gpu_model);
			return;
		}
		{
			char egl[64];

			/* ro.hardware.egl is the standard GL driver property ("adreno", "mali",
			   "powervr"); ro.board.gpu is a vendor/ROM-specific extra. */
			egl[0] = '\0';
			if (!shitfetch_android_prop("ro.hardware.egl", egl, sizeof(egl)))
				shitfetch_android_prop("ro.board.gpu", egl, sizeof(egl));
			if (egl[0] != '\0') {
				if (strcmp(egl, "powervr") == 0)
					snprintf(egl, sizeof(egl), "PowerVR");
				else
					egl[0] = (char)toupper((unsigned char)egl[0]);
				snprintf(data->gpu_ids[0], sizeof(data->gpu_ids[0]), "egl");
				snprintf(data->gpu_values[0], sizeof(data->gpu_values[0]), "%s", egl);
				data->gpu_count = 1;
				snprintf(data->gpu, sizeof(data->gpu), "%s", egl);
				return;
			}
		}
	}
	dir = opendir("/sys/class/drm");
	if (dir != NULL) {
		while ((ent = readdir(dir)) != NULL) {
			char value[256];
			char uevent_buf[1024];
			bool have_model = false;
			int ufd;

			if (strncmp(ent->d_name, "card", 4) != 0 || strchr(ent->d_name, '-') != NULL)
				continue;
			if (gpu_count >= SHITFETCH_MAX_GPUS)
				break;

			vendor_id[0] = '\0';
			model[0] = '\0';
			subsystem_vendor_id[0] = '\0';
			subsystem_device_id[0] = '\0';
			slot_name[0] = '\0';

			/* Read device/uevent once to get PCI_ID, PCI_SUBSYS_ID, and PCI_SLOT_NAME
			   instead of opening 4-5 separate sysfs files per GPU. */
			snprintf(path, sizeof(path), "/sys/class/drm/%.120s/device/uevent", ent->d_name);
			ufd = open(path, O_RDONLY | O_CLOEXEC);
			if (ufd >= 0) {
				ssize_t un = read(ufd, uevent_buf, sizeof(uevent_buf) - 1);
				close(ufd);
				if (un > 0) {
					char *p = uevent_buf;
					char *end = uevent_buf + un;

					uevent_buf[un] = '\0';
					while (p < end) {
						char *nl = memchr(p, '\n', (size_t)(end - p));
						if (nl != NULL)
							*nl = '\0';
						if (strncmp(p, "PCI_ID=", 7) == 0) {
							char *colon = strchr(p + 7, ':');
							if (colon != NULL) {
								*colon = '\0';
								snprintf(vendor_id, sizeof(vendor_id), "0x%s", p + 7);
								snprintf(model, sizeof(model), "0x%s", colon + 1);
								shitfetch_strlower(vendor_id);
								shitfetch_strlower(model);
							}
						} else if (strncmp(p, "PCI_SUBSYS_ID=", 14) == 0) {
							char *colon = strchr(p + 14, ':');
							if (colon != NULL) {
								*colon = '\0';
								snprintf(subsystem_vendor_id, sizeof(subsystem_vendor_id), "0x%s", p + 14);
								snprintf(subsystem_device_id, sizeof(subsystem_device_id), "0x%s", colon + 1);
								shitfetch_strlower(subsystem_vendor_id);
								shitfetch_strlower(subsystem_device_id);
							}
						} else if (strncmp(p, "PCI_SLOT_NAME=", 14) == 0) {
							snprintf(slot_name, sizeof(slot_name), "%s", p + 14);
							shitfetch_trim(slot_name);
						}
						if (nl == NULL)
							break;
						p = nl + 1;
					}
				}
			}

			if (vendor_id[0] == '\0') {
				snprintf(path, sizeof(path), "/sys/class/drm/%.120s/device/vendor", ent->d_name);
				read_first_line(path, vendor_id, sizeof(vendor_id));
				if (vendor_id[0] == '\0')
					continue;
			}
			if (strcmp(vendor_id, "0x10de") == 0)
				vendor = "NVIDIA";
			else if (strcmp(vendor_id, "0x1002") == 0 || strcmp(vendor_id, "0x1022") == 0)
				vendor = "AMD";
			else if (strcmp(vendor_id, "0x8086") == 0)
				vendor = "Intel";
			else
				vendor = "Unknown";
			snprintf(data->gpu_ids[gpu_count], sizeof(data->gpu_ids[gpu_count]), "%s", ent->d_name);
			if (strcmp(vendor_id, "0x10de") == 0 && slot_name[0] != '\0') {
				snprintf(info_path, sizeof(info_path),
					"/proc/driver/nvidia/gpus/%s/information", slot_name);
				if (read_keyed_line(info_path, "Model:", value, sizeof(value)) && value[0] != '\0') {
					snprintf(data->gpu_values[gpu_count], sizeof(data->gpu_values[gpu_count]), "%s", value);
					have_model = true;
				}
			}
			if (!have_model) {
				if (model[0] == '\0') {
					snprintf(path, sizeof(path), "/sys/class/drm/%.120s/device/device", ent->d_name);
					read_first_line(path, model, sizeof(model));
				}
				if (subsystem_vendor_id[0] == '\0') {
					snprintf(path, sizeof(path), "/sys/class/drm/%.120s/device/subsystem_vendor", ent->d_name);
					read_first_line(path, subsystem_vendor_id, sizeof(subsystem_vendor_id));
				}
				if (subsystem_device_id[0] == '\0') {
					snprintf(path, sizeof(path), "/sys/class/drm/%.120s/device/subsystem_device", ent->d_name);
					read_first_line(path, subsystem_device_id, sizeof(subsystem_device_id));
				}
				if (model[0] != '\0' &&
					lookup_pci_device_name(vendor_id, model, subsystem_vendor_id, subsystem_device_id,
						value, sizeof(value))) {
					format_pci_gpu_name(vendor, value,
						data->gpu_values[gpu_count], sizeof(data->gpu_values[gpu_count]));
				} else if (model[0] != '\0') {
					snprintf(data->gpu_values[gpu_count], sizeof(data->gpu_values[gpu_count]),
						"%s Graphics (%s)", vendor, model);
				} else {
					snprintf(data->gpu_values[gpu_count], sizeof(data->gpu_values[gpu_count]),
						"%s Graphics", vendor);
				}
			}
			gpu_count++;
		}
		closedir(dir);
	}
	data->gpu_count = gpu_count;
	if (gpu_count > 0) {
		snprintf(data->gpu, sizeof(data->gpu), "%s", data->gpu_values[0]);
		return;
	}
	snprintf(data->gpu, sizeof(data->gpu), "unknown");
}
#endif
