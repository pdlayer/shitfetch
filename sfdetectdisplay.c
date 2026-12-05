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
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <dirent.h>
#ifdef HAVE_LIBDRM
#include <drm.h>
#include <drm_mode.h>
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
static int
drm_ioctl_retry(int fd, unsigned long req, void *arg)
{
	int ret;

	do {
		ret = ioctl(fd, req, arg);
	} while (ret == -1 && (errno == EINTR || errno == EAGAIN));
	return ret;
}

static void
format_display_mode(const struct drm_mode_modeinfo *mode, const struct drm_mode_get_connector *conn,
	char *out, size_t cap)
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

	if (conn->mm_width > 0 && conn->mm_height > 0) {
		double w = (double)conn->mm_width / 25.4;
		double h = (double)conn->mm_height / 25.4;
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

static const struct drm_mode_modeinfo *
pick_connector_mode(const struct drm_mode_modeinfo *modes, uint32_t count_modes)
{
	const struct drm_mode_modeinfo *fallback = NULL;

	if (!modes || count_modes == 0)
		return NULL;

	for (uint32_t i = 0; i < count_modes; i++) {
		if (modes[i].type & DRM_MODE_TYPE_PREFERRED)
			return &modes[i];
		if (!fallback)
			fallback = &modes[i];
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
			struct drm_mode_card_res res;
			uint32_t conn_ids[64];
			uint32_t *conn_alloc = NULL;
			uint32_t *conns = conn_ids;
			uint32_t count_conns;

			snprintf(card_path, sizeof(card_path), "/dev/dri/card%d", card_idx);
			fd = open(card_path, O_RDONLY | O_CLOEXEC);
			if (fd < 0)
				continue;

			memset(&res, 0, sizeof(res));
			if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETRESOURCES, &res) != 0 ||
				res.count_connectors == 0) {
				close(fd);
				continue;
			}
			count_conns = res.count_connectors;
			if (count_conns > sizeof(conn_ids) / sizeof(conn_ids[0])) {
				conn_alloc = malloc((size_t)count_conns * sizeof(*conn_alloc));
				if (conn_alloc == NULL) {
					close(fd);
					continue;
				}
				conns = conn_alloc;
			}
			res.fb_id_ptr = 0;
			res.crtc_id_ptr = 0;
			res.encoder_id_ptr = 0;
			res.count_fbs = 0;
			res.count_crtcs = 0;
			res.count_encoders = 0;
			res.connector_id_ptr = (uint64_t)(uintptr_t)conns;
			if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETRESOURCES, &res) != 0) {
				free(conn_alloc);
				close(fd);
				continue;
			}
			if (res.count_connectors < count_conns)
				count_conns = res.count_connectors;

			for (uint32_t i = 0; i < count_conns && out[0] == '\0'; i++) {
				struct drm_mode_get_connector conn;
				struct drm_mode_modeinfo probe_mode;
				uint32_t props_buf[64];
				uint64_t prop_vals_buf[64];
				struct drm_mode_modeinfo modes_buf[64];

				memset(&conn, 0, sizeof(conn));
				memset(&probe_mode, 0, sizeof(probe_mode));
				conn.connector_id = conns[i];
				/* Pass count_modes = 1 with a dummy buffer so the kernel returns
				   cached connector state without forcing a slow DDC re-probe. */
				conn.modes_ptr = (uint64_t)(uintptr_t)&probe_mode;
				conn.count_modes = 1;
				conn.props_ptr = (uint64_t)(uintptr_t)props_buf;
				conn.prop_values_ptr = (uint64_t)(uintptr_t)prop_vals_buf;
				conn.count_props = sizeof(props_buf) / sizeof(props_buf[0]);
				if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETCONNECTOR, &conn) != 0)
					continue;
				if (conn.connection != 1u) /* DRM_MODE_CONNECTED */
					continue;

				{
					const char *connector_name = "Unknown";
					static const char *connector_names[] = {
						"None", "VGA", "DVI-I", "DVI-D", "DVI-A",
						"Composite", "SVIDEO", "LVDS", "Component",
						"9PinDIN", "DisplayPort", "HDMI-A", "HDMI-B",
						"TV", "eDP", "VIRTUAL", "DSI", "DPI", "Writeback",
						"SPI", "USB"
					};
					uint32_t *props = props_buf;
					uint64_t *prop_vals = prop_vals_buf;
					uint32_t *props_alloc = NULL;
					uint64_t *prop_vals_alloc = NULL;
					uint32_t count_props = conn.count_props;

					if (conn.connector_type < sizeof(connector_names) / sizeof(connector_names[0]))
						connector_name = connector_names[conn.connector_type];
					snprintf(id, id_cap, "%s-%u", connector_name, (unsigned int)conn.connector_type_id);

					if (count_props > sizeof(props_buf) / sizeof(props_buf[0])) {
						props_alloc = malloc((size_t)count_props * sizeof(*props_alloc));
						prop_vals_alloc = malloc((size_t)count_props * sizeof(*prop_vals_alloc));
						if (props_alloc != NULL && prop_vals_alloc != NULL) {
							struct drm_mode_get_connector c2;

							memset(&c2, 0, sizeof(c2));
							c2.connector_id = conns[i];
							c2.modes_ptr = (uint64_t)(uintptr_t)&probe_mode;
							c2.count_modes = 1;
							c2.props_ptr = (uint64_t)(uintptr_t)props_alloc;
							c2.prop_values_ptr = (uint64_t)(uintptr_t)prop_vals_alloc;
							c2.count_props = count_props;
							if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETCONNECTOR, &c2) == 0) {
								props = props_alloc;
								prop_vals = prop_vals_alloc;
								if (c2.count_props < count_props)
									count_props = c2.count_props;
							} else {
								count_props = 0;
							}
						} else {
							count_props = 0;
						}
					}

					for (uint32_t j = 0; j < count_props; j++) {
						struct drm_mode_get_property prop;

						memset(&prop, 0, sizeof(prop));
						prop.prop_id = props[j];
						if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETPROPERTY, &prop) != 0)
							continue;
						if (strcmp(prop.name, "EDID") == 0) {
							if (prop_vals[j] != 0) {
								unsigned char edid_buf[512];
								unsigned char *edid_alloc = NULL;
								unsigned char *edid_ptr = edid_buf;
								struct drm_mode_get_blob blob;

								memset(&blob, 0, sizeof(blob));
								blob.blob_id = (uint32_t)prop_vals[j];
								if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETPROPBLOB, &blob) == 0 &&
									blob.length >= 128) {
									if (blob.length > sizeof(edid_buf)) {
										edid_alloc = malloc(blob.length);
										if (edid_alloc != NULL)
											edid_ptr = edid_alloc;
									}
									if (blob.length <= sizeof(edid_buf) || edid_alloc != NULL) {
										blob.data = (uint64_t)(uintptr_t)edid_ptr;
										if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETPROPBLOB, &blob) == 0 &&
											blob.length >= 128) {
											char monitor_name[64];

											get_monitor_name(edid_ptr, monitor_name, sizeof(monitor_name));
											if (monitor_name[0] != '\0')
												snprintf(id, id_cap, "%s", monitor_name);
										}
									}
									free(edid_alloc);
								}
							}
							break;
						}
					}
					free(props_alloc);
					free(prop_vals_alloc);
				}

				if (conn.encoder_id != 0) {
					struct drm_mode_get_encoder enc;

					memset(&enc, 0, sizeof(enc));
					enc.encoder_id = conn.encoder_id;
					if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETENCODER, &enc) == 0 &&
						enc.crtc_id != 0) {
						struct drm_mode_crtc crtc;

						memset(&crtc, 0, sizeof(crtc));
						crtc.crtc_id = enc.crtc_id;
						if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETCRTC, &crtc) == 0 &&
							crtc.mode_valid) {
							format_display_mode(&crtc.mode, &conn, out, cap);
						}
					}
				}
				if (out[0] == '\0') {
					struct drm_mode_get_connector cmodes;
					struct drm_mode_modeinfo *modes = modes_buf;
					struct drm_mode_modeinfo *modes_alloc = NULL;
					uint32_t nmodes = conn.count_modes;

					if (nmodes == 0) {
						memset(&cmodes, 0, sizeof(cmodes));
						cmodes.connector_id = conns[i];
						if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETCONNECTOR, &cmodes) == 0) {
							conn = cmodes;
							nmodes = cmodes.count_modes;
						}
					}
					if (nmodes > 0) {
						if (nmodes > sizeof(modes_buf) / sizeof(modes_buf[0])) {
							modes_alloc = malloc((size_t)nmodes * sizeof(*modes_alloc));
							if (modes_alloc != NULL)
								modes = modes_alloc;
							else
								nmodes = sizeof(modes_buf) / sizeof(modes_buf[0]);
						}
						memset(&cmodes, 0, sizeof(cmodes));
						cmodes.connector_id = conns[i];
						cmodes.modes_ptr = (uint64_t)(uintptr_t)modes;
						cmodes.count_modes = nmodes;
						if (drm_ioctl_retry(fd, DRM_IOCTL_MODE_GETCONNECTOR, &cmodes) == 0) {
							const struct drm_mode_modeinfo *mode;

							if (cmodes.count_modes < nmodes)
								nmodes = cmodes.count_modes;
							mode = pick_connector_mode(modes, nmodes);
							if (mode != NULL)
								format_display_mode(mode, &cmodes, out, cap);
						}
						free(modes_alloc);
					}
				}
				if (out[0] != '\0')
					break;
			}
			free(conn_alloc);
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
