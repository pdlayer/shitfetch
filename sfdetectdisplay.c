#define _POSIX_C_SOURCE 200809L
#define _DEFAULT_SOURCE

#include "sfdetect.h"
#include "sfdetectdisplay.h"
#include "sfutil.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <windows.h>
#include <winreg.h>
#else
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#ifdef HAVE_LIBDRM
#include <xf86drm.h>
#include <xf86drmMode.h>
#endif
#endif

#ifdef _WIN32
static void
get_monitor_name(const unsigned char *edid, char *out, size_t cap)
{
	if (cap == 0)
		return;
	out[0] = '\0';
	if (edid == NULL)
		return;
	for (int i = 54; i <= 108; i += 18) {
		if (edid[i] == 0 && edid[i + 1] == 0 && edid[i + 2] == 0 &&
		    edid[i + 3] == 0xfc) {
			int j;

			for (j = 0; j < 13 && (size_t)j + 1 < cap; j++) {
				char c = (char)edid[i + 5 + j];

				if (c == 0x0a || c == 0x0d || c == 0x00)
					break;
				out[j] = c;
			}
			out[j] = '\0';
			shitfetch_trim(out);
			return;
		}
	}
}

static bool
read_monitor_name_from_registry(const char *device_id, char *out, size_t cap)
{
	HKEY key;
	BYTE edid[512];
	DWORD type = 0;
	DWORD size = sizeof(edid);
	char path[512];

	if (out == NULL || cap == 0)
		return false;
	out[0] = '\0';
	if (device_id == NULL)
		return false;
	if (strncmp(device_id, "MONITOR\\", 8) == 0)
		snprintf(path, sizeof(path), "SYSTEM\\CurrentControlSet\\Enum\\DISPLAY\\%s\\Device Parameters", device_id + 8);
	else if (strncmp(device_id, "DISPLAY\\", 8) == 0)
		snprintf(path, sizeof(path), "SYSTEM\\CurrentControlSet\\Enum\\%s\\Device Parameters", device_id);
	else
		return false;
	if (RegOpenKeyExA(HKEY_LOCAL_MACHINE, path, 0, KEY_READ, &key) != ERROR_SUCCESS)
		return false;
	if (RegQueryValueExA(key, "EDID", NULL, &type, edid, &size) == ERROR_SUCCESS &&
	    type == REG_BINARY && size >= 128) {
		get_monitor_name(edid, out, cap);
	}
	RegCloseKey(key);
	return out[0] != '\0';
}

static bool
find_monitor_name_from_registry(char *out, size_t cap)
{
	HKEY display_key;
	DWORD vendor_idx;
	char vendor[128];
	DWORD vendor_len;

	if (out == NULL || cap == 0)
		return false;
	out[0] = '\0';
	if (RegOpenKeyExA(HKEY_LOCAL_MACHINE, "SYSTEM\\CurrentControlSet\\Enum\\DISPLAY",
	    0, KEY_READ, &display_key) != ERROR_SUCCESS)
		return false;

	for (vendor_idx = 0; ; vendor_idx++) {
		HKEY vendor_key;
		DWORD instance_idx;

		vendor_len = sizeof(vendor);
		if (RegEnumKeyExA(display_key, vendor_idx, vendor, &vendor_len,
		    NULL, NULL, NULL, NULL) != ERROR_SUCCESS)
			break;
		if (RegOpenKeyExA(display_key, vendor, 0, KEY_READ, &vendor_key) != ERROR_SUCCESS)
			continue;

		for (instance_idx = 0; ; instance_idx++) {
			HKEY params_key;
			BYTE edid[512];
			DWORD type = 0;
			DWORD size = sizeof(edid);
			char instance[128];
			char params_path[256];
			DWORD instance_len = sizeof(instance);

			if (RegEnumKeyExA(vendor_key, instance_idx, instance, &instance_len,
			    NULL, NULL, NULL, NULL) != ERROR_SUCCESS)
				break;
			snprintf(params_path, sizeof(params_path), "%s\\Device Parameters", instance);
			if (RegOpenKeyExA(vendor_key, params_path, 0, KEY_READ, &params_key) != ERROR_SUCCESS)
				continue;
			if (RegQueryValueExA(params_key, "EDID", NULL, &type, edid, &size) == ERROR_SUCCESS &&
			    type == REG_BINARY && size >= 128) {
				get_monitor_name(edid, out, cap);
			}
			RegCloseKey(params_key);
			if (out[0] != '\0') {
				RegCloseKey(vendor_key);
				RegCloseKey(display_key);
				return true;
			}
		}
		RegCloseKey(vendor_key);
	}

	RegCloseKey(display_key);
	return false;
}

void
detect_display(char *id, size_t id_cap, char *out, size_t cap)
{
	DEVMODEA mode;
	DISPLAY_DEVICEA adapter;
	DISPLAY_DEVICEA monitor;
	int width = GetSystemMetrics(SM_CXSCREEN);
	int height = GetSystemMetrics(SM_CYSCREEN);

	id[0] = '\0';
	out[0] = '\0';
	memset(&adapter, 0, sizeof(adapter));
	adapter.cb = sizeof(adapter);
	memset(&monitor, 0, sizeof(monitor));
	monitor.cb = sizeof(monitor);

	if (EnumDisplayDevicesA(NULL, 0, &adapter, 0) &&
	    EnumDisplayDevicesA(adapter.DeviceName, 0, &monitor, 0)) {
		if (!read_monitor_name_from_registry(monitor.DeviceID, id, id_cap) &&
		    monitor.DeviceString[0] != '\0')
			snprintf(id, id_cap, "%s", monitor.DeviceString);
	}
	if ((id[0] == '\0' || strcmp(id, "Generic PnP Monitor") == 0) &&
	    find_monitor_name_from_registry(id, id_cap)) {
		/* keep EDID model from registry */
	}
	if (id[0] == '\0')
		snprintf(id, id_cap, "Display");

	memset(&mode, 0, sizeof(mode));
	mode.dmSize = sizeof(mode);
	if (EnumDisplaySettingsA(NULL, ENUM_CURRENT_SETTINGS, &mode) && mode.dmDisplayFrequency > 1) {
		snprintf(out, cap, "%ldx%ld@%ldHz",
			(long)mode.dmPelsWidth, (long)mode.dmPelsHeight, (long)mode.dmDisplayFrequency);
		return;
	}
	if (width > 0 && height > 0)
		snprintf(out, cap, "%dx%d", width, height);
	else
		snprintf(out, cap, "unknown");
}
#else

#ifdef HAVE_LIBDRM
static void
get_monitor_name(const unsigned char *edid, char *out, size_t cap)
{
	out[0] = '\0';
	if (!edid) return;
	for (int i = 54; i <= 108; i += 18) {
		if (edid[i] == 0 && edid[i+1] == 0 && edid[i+2] == 0 && edid[i+3] == 0xfc) {
			int j;
			for (j = 0; j < 13; j++) {
				char c = (char)edid[i + 5 + j];
				if (c == 0x0a || c == 0x0d || c == 0x00) break;
				if ((size_t)j + 1 < cap) {
					out[j] = c;
					out[j+1] = '\0';
				}
			}
			shitfetch_trim(out);
			return;
		}
	}
}
static void
format_display_mode(const drmModeModeInfo *mode, drmModeConnector *conn, char *out, size_t cap)
{
	double vrefresh;
	bool is_internal;
	double inches = 0;

	if (!mode || !conn || !out || cap == 0)
		return;

	vrefresh = mode->vrefresh;
	if (vrefresh == 0 && mode->clock > 0 && mode->htotal > 0 && mode->vtotal > 0)
		vrefresh = (double)mode->clock * 1000.0 / ((double)mode->htotal * (double)mode->vtotal);

	is_internal = conn->connector_type == DRM_MODE_CONNECTOR_eDP ||
		conn->connector_type == DRM_MODE_CONNECTOR_LVDS ||
		conn->connector_type == DRM_MODE_CONNECTOR_DSI;

	if (conn->mmWidth > 0 && conn->mmHeight > 0) {
		double w = (double)conn->mmWidth / 25.4;
		double h = (double)conn->mmHeight / 25.4;
		inches = sqrt(w * w + h * h);
	}

	if (inches > 0) {
		snprintf(out, cap, "%dx%d@%.0fHz, %.1f\" [%s]",
			mode->hdisplay, mode->vdisplay, round(vrefresh), inches,
			is_internal ? "Internal" : "External");
	} else {
		snprintf(out, cap, "%dx%d@%.0fHz, ?\" [%s]",
			mode->hdisplay, mode->vdisplay, round(vrefresh),
			is_internal ? "Internal" : "External");
	}
}

static const drmModeModeInfo *
pick_connector_mode(drmModeConnector *conn)
{
	const drmModeModeInfo *fallback = NULL;

	if (!conn || conn->count_modes <= 0)
		return NULL;

	for (int i = 0; i < conn->count_modes; i++) {
		if (conn->modes[i].type & DRM_MODE_TYPE_PREFERRED)
			return &conn->modes[i];
		if (!fallback)
			fallback = &conn->modes[i];
	}

	return fallback;
}
#endif

/* No /dev/dri access (e.g. Termux app): read the connector modes straight from
   sysfs, which is world-readable and needs no root. */
static void
detect_display_sysfs(char *id, size_t id_cap, char *out, size_t cap)
{
	DIR *drmdir = opendir("/sys/class/drm");

	if (drmdir == NULL)
		return;
	while (out[0] == '\0') {
		struct dirent *ent = readdir(drmdir);

		if (ent == NULL)
			break;
		if (strncmp(ent->d_name, "card", 4) != 0)
			continue;
		{
			char path[SHITFETCH_MAX_PATH];
			char status[16];
			FILE *mf;
			char mode[64];
			int w = 0;
			int h = 0;

			snprintf(path, sizeof(path), "/sys/class/drm/%s/status", ent->d_name);
			read_first_line(path, status, sizeof(status));
			if (strcmp(status, "connected") != 0)
				continue;
			snprintf(path, sizeof(path), "/sys/class/drm/%s/modes", ent->d_name);
			mf = fopen(path, "r");
			if (mf == NULL)
				continue;
			if (fgets(mode, sizeof(mode), mf) != NULL) {
				char *dash;

				shitfetch_trim(mode);
				if (sscanf(mode, "%dx%d", &w, &h) == 2 && w > 0 && h > 0) {
					dash = strchr(ent->d_name, '-');
					if (dash != NULL && id[0] == '\0')
						snprintf(id, id_cap, "%s", dash + 1);
					snprintf(out, cap, "%dx%d", w, h);
				}
			}
			fclose(mf);
		}
	}
	closedir(drmdir);
}

void
detect_display(char *id, size_t id_cap, char *out, size_t cap)
{
	id[0] = '\0';
	out[0] = '\0';

	if (shitfetch_is_android()) {
		char vs[64];
		int w = 0;
		int h = 0;

		read_first_line("/sys/class/graphics/fb0/virtual_size", vs, sizeof(vs));
		if (vs[0] != '\0' &&
		    (sscanf(vs, "%d,%d", &w, &h) == 2 || sscanf(vs, "%d %d", &w, &h) == 2) &&
		    w > 0 && h > 0) {
			snprintf(out, cap, "%dx%d", w, h);
			return;
		}
	}

#ifdef HAVE_LIBDRM
	{
		char card_path[64];

		for (int card_idx = 0; card_idx < 8 && out[0] == '\0'; card_idx++) {
			int fd;
			drmModeRes *res;

			snprintf(card_path, sizeof(card_path), "/dev/dri/card%d", card_idx);
		fd = open(card_path, O_RDONLY | O_CLOEXEC);
		if (fd < 0) continue;

		res = drmModeGetResources(fd);
		if (!res) {
			close(fd);
			continue;
		}

		for (int i = 0; i < res->count_connectors && out[0] == '\0'; i++) {
			drmModeConnector *conn = drmModeGetConnector(fd, res->connectors[i]);

			if (!conn) continue;

			if (conn->connection == DRM_MODE_CONNECTED) {
				const char *connector_name = "Unknown";
				static const char *connector_names[] = {
					"None", "VGA", "DVI-I", "DVI-D", "DVI-A",
					"Composite", "SVIDEO", "LVDS", "Component",
					"9PinDIN", "DisplayPort", "HDMI-A", "HDMI-B",
					"TV", "eDP", "VIRTUAL", "DSI", "DPI", "Writeback",
					"SPI", "USB"
				};
				drmModePropertyBlobPtr edid_blob = NULL;

				if (conn->connector_type < sizeof(connector_names)/sizeof(connector_names[0]))
					connector_name = connector_names[conn->connector_type];
				snprintf(id, id_cap, "%s-%u", connector_name, (unsigned int)conn->connector_type_id);

				for (int j = 0; j < conn->count_props; j++) {
					drmModePropertyPtr prop = drmModeGetProperty(fd, conn->props[j]);

					if (prop) {
						if (strcmp(prop->name, "EDID") == 0) {
							edid_blob = drmModeGetPropertyBlob(fd, conn->prop_values[j]);
							drmModeFreeProperty(prop);
							break;
						}
						drmModeFreeProperty(prop);
					}
				}
				if (edid_blob) {
					if (edid_blob->data != NULL && edid_blob->length >= 128) {
						char monitor_name[64];

						get_monitor_name((const unsigned char *)edid_blob->data, monitor_name, sizeof(monitor_name));
						if (monitor_name[0] != '\0')
							snprintf(id, id_cap, "%s", monitor_name);
					}
					drmModeFreePropertyBlob(edid_blob);
				}

				{
					drmModeEncoder *enc = drmModeGetEncoder(fd, conn->encoder_id);

					if (enc) {
						drmModeCrtc *crtc = drmModeGetCrtc(fd, enc->crtc_id);

						if (crtc != NULL && crtc->mode_valid)
							format_display_mode(&crtc->mode, conn, out, cap);
						if (crtc != NULL)
							drmModeFreeCrtc(crtc);
						drmModeFreeEncoder(enc);
					}
				}
				if (out[0] == '\0') {
					const drmModeModeInfo *mode = pick_connector_mode(conn);

					if (mode)
						format_display_mode(mode, conn, out, cap);
				}
				drmModeFreeConnector(conn);
				if (out[0] != '\0')
					break;
				continue;
			}
			drmModeFreeConnector(conn);
		}
			drmModeFreeResources(res);
			close(fd);
		}
	}
#endif

	if (out[0] == '\0')
		detect_display_sysfs(id, id_cap, out, cap);
	if (out[0] == '\0')
		snprintf(out, cap, "unknown");
}
#endif
