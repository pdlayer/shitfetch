#define _POSIX_C_SOURCE 200809L

#include "sfobj.h"

#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#ifndef _WIN32
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#endif

#ifdef HAVE_LIBPNG
#include <png.h>
#endif

#define SFOBJ_TARGET_EXTENT 12.0f
#define SFOBJ_MAX_FACE_VERTS 64
#define SFOBJ_TEX_MAX_DIM 256
#define SFOBJ_CACHE_MAGIC 0x434F4653u
#define SFOBJ_CACHE_VER 2u

/* Safety caps to prevent OOM, integer overflow, or hangs on malformed inputs. */
#define SFOBJ_MAX_OBJ_BYTES   (64u * 1024u * 1024u)
#define SFOBJ_MAX_MTL_BYTES   (8u * 1024u * 1024u)
#define SFOBJ_MAX_PNG_BYTES   (32u * 1024u * 1024u)
#define SFOBJ_MAX_CACHE_BYTES (256u * 1024u * 1024u)
#define SFOBJ_MAX_PNG_DIM     16384u
#define SFOBJ_MAX_VERTS       2000000u
#define SFOBJ_MAX_UVS         2000000u
#define SFOBJ_MAX_NORMS       2000000u
#define SFOBJ_MAX_TRIS        2000000u
#define SFOBJ_MAX_MTLS        1024u
#define SFOBJ_MAX_TEXTURES    64u
#define SFOBJ_MAX_MTLLIBS     32u

struct vec2 {
	float u;
	float v;
};

struct vec2_buf {
	struct vec2 *data;
	size_t count;
	size_t cap;
};

struct vec3 {
	float x;
	float y;
	float z;
};

struct vec3_buf {
	struct vec3 *data;
	size_t count;
	size_t cap;
};

struct tri_buf {
	struct sfobj_tri *data;
	size_t count;
	size_t cap;
};

struct mtl_entry {
	char name[64];
	bool has_kd;
	float kd[3];
	bool has_ke;
	float ke[3];
	bool has_ka;
	float ka[3];
	char map_kd[1024];
	char mtl_dir[4096];
};

struct mtl_buf {
	struct mtl_entry *data;
	size_t count;
	size_t cap;
};

struct sfobj_cache_hdr {
	uint32_t magic;
	uint32_t version;
	int64_t src_mtime;
	uint64_t src_size;
	float radius;
	float ext_x;
	float ext_y;
	float ext_z;
	float cull_sign;
	uint32_t tri_count;
	uint32_t texture_count;
	uint32_t color_count;
	uint32_t has_textures;
	char palette[SFOBJ_MAX_COLORS][32];
	uint8_t palette_has_mtl[SFOBJ_MAX_COLORS];
	int32_t mat_tex[SFOBJ_MAX_COLORS];
};

static void
set_err(char *err, size_t cap, const char *msg)
{
	if (err != NULL && cap > 0)
		snprintf(err, cap, "%s", msg);
}

static bool
vec2_push(struct vec2_buf *buf, float u, float v)
{
	if (buf->count >= SFOBJ_MAX_UVS)
		return false;
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 4096u : buf->cap * 2u;
		struct vec2 *p;

		if (next > SFOBJ_MAX_UVS)
			next = SFOBJ_MAX_UVS;
		if (next <= buf->cap || next > SIZE_MAX / sizeof(*p))
			return false;
		p = realloc(buf->data, next * sizeof(*p));
		if (p == NULL)
			return false;
		buf->data = p;
		buf->cap = next;
	}
	buf->data[buf->count].u = u;
	buf->data[buf->count].v = v;
	buf->count++;
	return true;
}

static bool
vec3_push(struct vec3_buf *buf, float x, float y, float z, size_t limit)
{
	if (buf->count >= limit)
		return false;
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 4096u : buf->cap * 2u;
		struct vec3 *p;

		if (next > limit)
			next = limit;
		if (next <= buf->cap || next > SIZE_MAX / sizeof(*p))
			return false;
		p = realloc(buf->data, next * sizeof(*p));
		if (p == NULL)
			return false;
		buf->data = p;
		buf->cap = next;
	}
	buf->data[buf->count].x = x;
	buf->data[buf->count].y = y;
	buf->data[buf->count].z = z;
	buf->count++;
	return true;
}

static bool
tri_push(struct tri_buf *buf, const struct sfobj_tri *tri)
{
	if (buf->count >= SFOBJ_MAX_TRIS)
		return false;
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 4096u : buf->cap * 2u;
		struct sfobj_tri *p;

		if (next > SFOBJ_MAX_TRIS)
			next = SFOBJ_MAX_TRIS;
		if (next <= buf->cap || next > SIZE_MAX / sizeof(*p))
			return false;
		p = realloc(buf->data, next * sizeof(*p));
		if (p == NULL)
			return false;
		buf->data = p;
		buf->cap = next;
	}
	buf->data[buf->count++] = *tri;
	return true;
}

static struct mtl_entry *
mtl_find_or_add(struct mtl_buf *buf, const char *name)
{
	size_t i;

	for (i = 0; i < buf->count; i++) {
		if (strcmp(buf->data[i].name, name) == 0)
			return &buf->data[i];
	}
	if (buf->count >= SFOBJ_MAX_MTLS)
		return NULL;
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 16u : buf->cap * 2u;
		struct mtl_entry *p;

		if (next > SFOBJ_MAX_MTLS)
			next = SFOBJ_MAX_MTLS;
		if (next <= buf->cap || next > SIZE_MAX / sizeof(*p))
			return NULL;
		p = realloc(buf->data, next * sizeof(*p));
		if (p == NULL)
			return NULL;
		buf->data = p;
		buf->cap = next;
	}
	memset(&buf->data[buf->count], 0, sizeof(buf->data[buf->count]));
	snprintf(buf->data[buf->count].name, sizeof(buf->data[buf->count].name), "%s", name);
	return &buf->data[buf->count++];
}

static void
normalize3(float v[3])
{
	double x = (double)v[0];
	double y = (double)v[1];
	double z = (double)v[2];
	double len = sqrt(x * x + y * y + z * z);

	if (!isfinite(len) || len <= 1e-12) {
		v[0] = 0.0f;
		v[1] = 0.0f;
		v[2] = -1.0f;
		return;
	}
	v[0] = (float)(x / len);
	v[1] = (float)(y / len);
	v[2] = (float)(z / len);
}

static inline const char *
skip_ws(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')
		p++;
	return p;
}

/* Fast locale-independent float parser (avoids strtod overhead on 100k+ OBJ lines). */
static inline bool
parse_f32(const char **pp, float *out)
{
	const char *p = *pp;
	bool neg = false;
	double val = 0.0;
	bool any = false;

	while (*p == ' ' || *p == '\t')
		p++;
	if (*p == '-') {
		neg = true;
		p++;
	} else if (*p == '+') {
		p++;
	}
	while (*p >= '0' && *p <= '9') {
		val = val * 10.0 + (double)(*p - '0');
		any = true;
		p++;
	}
	if (*p == '.') {
		double scale = 0.1;

		p++;
		while (*p >= '0' && *p <= '9') {
			if (scale >= 1e-9) {
				val += (double)(*p - '0') * scale;
				scale *= 0.1;
			}
			any = true;
			p++;
		}
	}
	if (!any)
		return false;
	if (*p == 'e' || *p == 'E') {
		bool eneg = false;
		int expv = 0;

		p++;
		if (*p == '-') {
			eneg = true;
			p++;
		} else if (*p == '+') {
			p++;
		}
		while (*p >= '0' && *p <= '9') {
			if (expv < 300)
				expv = expv * 10 + (*p - '0');
			p++;
		}
		if (expv != 0)
			val *= pow(10.0, eneg ? -expv : expv);
	}
	if (neg)
		val = -val;
	if (!isfinite(val) || fabs(val) > 1e30)
		return false;
	{
		float f = (float)val;

		if (!isfinite(f))
			return false;
		*out = f;
	}
	*pp = p;
	return true;
}

static inline bool
parse_long_fast(const char **pp, long *out)
{
	const char *p = *pp;
	bool neg = false;
	unsigned long val = 0;
	bool any = false;

	if (*p == '-') {
		neg = true;
		p++;
	} else if (*p == '+') {
		p++;
	}
	while (*p >= '0' && *p <= '9') {
		unsigned long d = (unsigned long)(*p - '0');

		if (val > 100000000UL)
			return false;
		val = val * 10UL + d;
		any = true;
		p++;
	}
	if (!any)
		return false;
	*out = neg ? -(long)val : (long)val;
	*pp = p;
	return true;
}

static bool
parse_rgb(const char *p, float rgb[3])
{
	if (!parse_f32(&p, &rgb[0]))
		return false;
	if (!parse_f32(&p, &rgb[1])) {
		rgb[1] = rgb[0];
		rgb[2] = rgb[0];
		return true;
	}
	if (!parse_f32(&p, &rgb[2]))
		rgb[2] = rgb[1];
	return true;
}

static int
to_u8(float c)
{
	int v;

	if (isnan(c) || c <= 0.0f)
		return 0;
	if (c >= 1.0f)
		return 255;
	v = (int)(c * 255.0f + 0.5f);
	if (v < 0)
		return 0;
	if (v > 255)
		return 255;
	return v;
}

static void
extract_name(const char *p, char *out, size_t cap)
{
	size_t len = 0;

	p = skip_ws(p);
	while (p[len] != '\0' && p[len] != '\r' && p[len] != '\n' && p[len] != '#')
		len++;
	while (len > 0 && (p[len - 1] == ' ' || p[len - 1] == '\t'))
		len--;
	if (len >= 2 && ((p[0] == '"' && p[len - 1] == '"') || (p[0] == '\'' && p[len - 1] == '\''))) {
		p++;
		len -= 2;
	}
	if (len >= cap)
		len = cap - 1;
	if (len > 0)
		memcpy(out, p, len);
	out[len] = '\0';
}

static const char *
path_basename(const char *p)
{
	const char *s1 = strrchr(p, '/');
	const char *s2 = strrchr(p, '\\');
	const char *s = s1;

	if (s2 != NULL && (s == NULL || s2 > s))
		s = s2;
	return s != NULL ? s + 1 : p;
}

static void
path_dirname(const char *p, char *out, size_t cap)
{
	const char *base = path_basename(p);
	size_t len = (size_t)(base - p);

	if (len >= cap)
		len = cap - 1;
	if (len > 0)
		memcpy(out, p, len);
	out[len] = '\0';
}

static bool
is_abs_path(const char *p)
{
	if (p[0] == '/' || p[0] == '\\')
		return true;
	if (isalpha((unsigned char)p[0]) && p[1] == ':' && (p[2] == '/' || p[2] == '\\'))
		return true;
	return false;
}

static unsigned char *
read_whole_file(const char *path, size_t max_bytes, size_t *out_len)
{
	unsigned char *buf = NULL;
	size_t len = 0;

	*out_len = 0;
#ifndef _WIN32
	{
		int fd = open(path, O_RDONLY | O_CLOEXEC);
		struct stat st;
		size_t off = 0;

		if (fd < 0)
			return NULL;
		if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 ||
			(uint64_t)st.st_size > (uint64_t)max_bytes) {
			close(fd);
			return NULL;
		}
		len = (size_t)st.st_size;
		buf = malloc(len + 1u);
		if (buf == NULL) {
			close(fd);
			return NULL;
		}
		while (off < len) {
			ssize_t n = read(fd, buf + off, len - off);

			if (n < 0) {
				if (errno == EINTR)
					continue;
				free(buf);
				close(fd);
				return NULL;
			}
			if (n == 0)
				break;
			off += (size_t)n;
		}
		close(fd);
		buf[off] = '\0';
		*out_len = off;
		return buf;
	}
#else
	{
		FILE *fp = fopen(path, "rb");
		struct stat st;
		size_t n;

		if (fp == NULL)
			return NULL;
		if (fstat(fileno(fp), &st) != 0 || (st.st_mode & _S_IFREG) == 0 ||
			st.st_size <= 0 || (uint64_t)st.st_size > (uint64_t)max_bytes) {
			fclose(fp);
			return NULL;
		}
		len = (size_t)st.st_size;
		buf = malloc(len + 1u);
		if (buf == NULL) {
			fclose(fp);
			return NULL;
		}
		n = fread(buf, 1, len, fp);
		fclose(fp);
		buf[n] = '\0';
		*out_len = n;
		return buf;
	}
#endif
}

static uint64_t
fnv1a64(const char *s)
{
	uint64_t h = 14695981039346656037ULL;

	while (*s != '\0') {
		h ^= (unsigned char)*s++;
		h *= 1099511628211ULL;
	}
	return h;
}

static bool
obj_cache_path(const char *obj_path, char *dir_out, size_t dir_cap, char *file_out, size_t file_cap)
{
#ifndef _WIN32
	const char *xdg = getenv("XDG_CACHE_HOME");
	const char *home = getenv("HOME");
	uint64_t h = fnv1a64(obj_path);
	int n;

	if (xdg != NULL && xdg[0] != '\0')
		n = snprintf(dir_out, dir_cap, "%s/shitfetch", xdg);
	else if (home != NULL && home[0] != '\0')
		n = snprintf(dir_out, dir_cap, "%s/.cache/shitfetch", home);
	else
		return false;
	if (n <= 0 || (size_t)n >= dir_cap)
		return false;
	n = snprintf(file_out, file_cap, "%s/obj_%016llx.bin", dir_out, (unsigned long long)h);
	return n > 0 && (size_t)n < file_cap;
#else
	(void)obj_path;
	(void)dir_out;
	(void)dir_cap;
	(void)file_out;
	(void)file_cap;
	return false;
#endif
}

static bool
load_from_cache(const char *obj_path, int64_t src_mtime, uint64_t src_size, struct sfobj_mesh *out)
{
#ifndef _WIN32
	char dir_path[4096];
	char cache_file[4096];
	int fd;
	struct stat st;
	unsigned char *buf;
	size_t len;
	size_t off = 0;
	struct sfobj_cache_hdr hdr;
	size_t tri_bytes;
	size_t i;

	if (!obj_cache_path(obj_path, dir_path, sizeof(dir_path), cache_file, sizeof(cache_file)))
		return false;
	fd = open(cache_file, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return false;
	if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
		st.st_size < (off_t)sizeof(hdr) ||
		(uint64_t)st.st_size > (uint64_t)SFOBJ_MAX_CACHE_BYTES) {
		close(fd);
		return false;
	}
	len = (size_t)st.st_size;
	buf = mmap(NULL, len, PROT_READ, MAP_PRIVATE, fd, 0);
	close(fd);
	if (buf == MAP_FAILED)
		return false;

	memcpy(&hdr, buf, sizeof(hdr));
	off = sizeof(hdr);
	if (hdr.magic != SFOBJ_CACHE_MAGIC || hdr.version != SFOBJ_CACHE_VER ||
		hdr.src_mtime != src_mtime || hdr.src_size != src_size ||
		hdr.tri_count == 0 || hdr.tri_count > SFOBJ_MAX_TRIS ||
		hdr.texture_count > SFOBJ_MAX_TEXTURES ||
		hdr.color_count > SFOBJ_MAX_COLORS ||
		!isfinite(hdr.radius) || hdr.radius <= 0.0f ||
		!isfinite(hdr.ext_x) || hdr.ext_x < 0.0f ||
		!isfinite(hdr.ext_y) || hdr.ext_y < 0.0f ||
		!isfinite(hdr.ext_z) || hdr.ext_z < 0.0f ||
		!isfinite(hdr.cull_sign)) {
		munmap(buf, len);
		return false;
	}
	if ((size_t)hdr.tri_count > (len - off) / sizeof(struct sfobj_tri)) {
		munmap(buf, len);
		return false;
	}
	tri_bytes = (size_t)hdr.tri_count * sizeof(struct sfobj_tri);

	out->mmap_base = buf;
	out->mmap_len = len;
	out->tris = (struct sfobj_tri *)(void *)(buf + off);
	off += tri_bytes;

	out->tri_count = hdr.tri_count;
	out->radius = hdr.radius;
	out->ext_x = hdr.ext_x;
	out->ext_y = hdr.ext_y;
	out->ext_z = hdr.ext_z;
	out->cull_sign = hdr.cull_sign;
	out->color_count = hdr.color_count > 0 ? hdr.color_count : 1u;
	out->has_textures = hdr.has_textures != 0 && hdr.texture_count > 0;
	memcpy(out->palette, hdr.palette, sizeof(out->palette));
	for (i = 0; i < SFOBJ_MAX_COLORS; i++) {
		out->palette[i][sizeof(out->palette[i]) - 1] = '\0';
		out->palette_has_mtl[i] = hdr.palette_has_mtl[i] != 0;
		if (hdr.mat_tex[i] >= 0 && (uint32_t)hdr.mat_tex[i] < hdr.texture_count)
			out->mat_tex[i] = (int)hdr.mat_tex[i];
		else
			out->mat_tex[i] = -1;
	}

	if (hdr.texture_count > 0) {
		out->textures = calloc(hdr.texture_count, sizeof(*out->textures));
		if (out->textures == NULL) {
			sfobj_free(out);
			return false;
		}
		out->texture_count = hdr.texture_count;
		for (i = 0; i < hdr.texture_count; i++) {
			int32_t dims[2];
			size_t px_bytes;

			if (sizeof(dims) > len - off) {
				sfobj_free(out);
				return false;
			}
			memcpy(dims, buf + off, sizeof(dims));
			off += sizeof(dims);
			if (dims[0] <= 0 || dims[1] <= 0 || dims[0] > 4096 || dims[1] > 4096) {
				sfobj_free(out);
				return false;
			}
			px_bytes = (size_t)dims[0] * (size_t)dims[1] * 4u;
			if (px_bytes > len - off) {
				sfobj_free(out);
				return false;
			}
			out->textures[i].rgba = buf + off;
			off += px_bytes;
			out->textures[i].width = dims[0];
			out->textures[i].height = dims[1];
		}
	}

	return true;
#else
	(void)obj_path;
	(void)src_mtime;
	(void)src_size;
	(void)out;
	return false;
#endif
}

static void
save_to_cache(const char *obj_path, int64_t src_mtime, uint64_t src_size,
	const struct sfobj_mesh *mesh)
{
#ifndef _WIN32
	char dir_path[4096];
	char cache_file[4096];
	char tmp_file[4096];
	struct sfobj_cache_hdr hdr;
	int fd;
	bool ok = false;
	size_t i;

	if (!obj_cache_path(obj_path, dir_path, sizeof(dir_path), cache_file, sizeof(cache_file)))
		return;
	if (snprintf(tmp_file, sizeof(tmp_file), "%s.tmp.%ld", cache_file, (long)getpid()) >= (int)sizeof(tmp_file))
		return;
	/* Ensure parent ~/.cache and ~/.cache/shitfetch exist. */
	{
		char parent[4096];

		path_dirname(dir_path, parent, sizeof(parent));
		if (parent[0] != '\0')
			(void)mkdir(parent, 0755);
		(void)mkdir(dir_path, 0755);
	}
	fd = open(tmp_file, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
	if (fd < 0)
		return;

	memset(&hdr, 0, sizeof(hdr));
	hdr.magic = SFOBJ_CACHE_MAGIC;
	hdr.version = SFOBJ_CACHE_VER;
	hdr.src_mtime = src_mtime;
	hdr.src_size = src_size;
	hdr.radius = mesh->radius;
	hdr.ext_x = mesh->ext_x;
	hdr.ext_y = mesh->ext_y;
	hdr.ext_z = mesh->ext_z;
	hdr.cull_sign = mesh->cull_sign;
	hdr.tri_count = (uint32_t)mesh->tri_count;
	hdr.texture_count = (uint32_t)mesh->texture_count;
	hdr.color_count = (uint32_t)mesh->color_count;
	hdr.has_textures = mesh->has_textures ? 1u : 0u;
	memcpy(hdr.palette, mesh->palette, sizeof(hdr.palette));
	for (i = 0; i < SFOBJ_MAX_COLORS; i++) {
		hdr.palette_has_mtl[i] = mesh->palette_has_mtl[i] ? 1u : 0u;
		hdr.mat_tex[i] = (int32_t)mesh->mat_tex[i];
	}

	if (write(fd, &hdr, sizeof(hdr)) != (ssize_t)sizeof(hdr))
		goto done;
	{
		const unsigned char *p = (const unsigned char *)mesh->tris;
		size_t rem = mesh->tri_count * sizeof(struct sfobj_tri);

		while (rem > 0) {
			ssize_t n = write(fd, p, rem);
			if (n <= 0)
				goto done;
			p += (size_t)n;
			rem -= (size_t)n;
		}
	}
	for (i = 0; i < mesh->texture_count; i++) {
		int32_t dims[2] = { mesh->textures[i].width, mesh->textures[i].height };
		const unsigned char *p = mesh->textures[i].rgba;
		size_t rem = (size_t)dims[0] * (size_t)dims[1] * 4u;

		if (write(fd, dims, sizeof(dims)) != (ssize_t)sizeof(dims))
			goto done;
		while (rem > 0) {
			ssize_t n = write(fd, p, rem);
			if (n <= 0)
				goto done;
			p += (size_t)n;
			rem -= (size_t)n;
		}
	}
	ok = true;
done:
	close(fd);
	if (ok) {
		if (rename(tmp_file, cache_file) != 0)
			(void)unlink(tmp_file);
	} else {
		(void)unlink(tmp_file);
	}
#else
	(void)obj_path;
	(void)src_mtime;
	(void)src_size;
	(void)mesh;
#endif
}

#ifdef HAVE_LIBPNG
/* Downsamples oversized textures to <= SFOBJ_TEX_MAX_DIM so sampling stays cache-friendly
   and the on-disk cache stays tiny. */
static void
downsample_texture(struct sfobj_tex *tex)
{
	int nw, nh, y, x;
	unsigned char *dst;

	if (tex->width <= SFOBJ_TEX_MAX_DIM && tex->height <= SFOBJ_TEX_MAX_DIM)
		return;
	if (tex->width >= tex->height) {
		nw = SFOBJ_TEX_MAX_DIM;
		nh = (int)((long)tex->height * SFOBJ_TEX_MAX_DIM / tex->width);
	} else {
		nh = SFOBJ_TEX_MAX_DIM;
		nw = (int)((long)tex->width * SFOBJ_TEX_MAX_DIM / tex->height);
	}
	if (nw < 1) nw = 1;
	if (nh < 1) nh = 1;
	dst = malloc((size_t)nw * (size_t)nh * 4u);
	if (dst == NULL)
		return;
	for (y = 0; y < nh; y++) {
		int sy = (int)((long)y * tex->height / nh);

		for (x = 0; x < nw; x++) {
			int sx = (int)((long)x * tex->width / nw);
			const unsigned char *sp = tex->rgba + ((size_t)sy * (size_t)tex->width + (size_t)sx) * 4u;
			unsigned char *dp = dst + ((size_t)y * (size_t)nw + (size_t)x) * 4u;

			dp[0] = sp[0];
			dp[1] = sp[1];
			dp[2] = sp[2];
			dp[3] = sp[3];
		}
	}
	free(tex->rgba);
	tex->rgba = dst;
	tex->width = nw;
	tex->height = nh;
}

static bool
try_load_png(const char *path, struct sfobj_tex *out)
{
	png_image img;
	unsigned char *file_buf;
	size_t file_len = 0;
	unsigned char *buf;
#ifndef _WIN32
	typedef int (*png_begin_fn)(png_imagep, png_const_voidp, size_t);
	typedef int (*png_finish_fn)(png_imagep, png_const_colorp, void *, png_int_32, void *);
	typedef void (*png_free_fn)(png_imagep);
	static bool png_tried = false;
	static png_begin_fn fn_begin = NULL;
	static png_finish_fn fn_finish = NULL;
	static png_free_fn fn_free = NULL;

	if (!png_tried) {
		static const char *const libs[] = {
			"libpng16.so.16",
			"libpng16.so",
			"libpng.so",
		};
		size_t i;

		png_tried = true;
		for (i = 0; i < sizeof(libs) / sizeof(libs[0]); i++) {
			void *h = dlopen(libs[i], RTLD_LAZY);
			void *s1;
			void *s2;
			void *s3;

			if (h == NULL)
				continue;
			s1 = dlsym(h, "png_image_begin_read_from_memory");
			s2 = dlsym(h, "png_image_finish_read");
			s3 = dlsym(h, "png_image_free");
			if (s1 != NULL && s2 != NULL && s3 != NULL) {
				memcpy(&fn_begin, &s1, sizeof(fn_begin));
				memcpy(&fn_finish, &s2, sizeof(fn_finish));
				memcpy(&fn_free, &s3, sizeof(fn_free));
				break;
			}
			dlclose(h);
		}
	}
	if (fn_begin == NULL || fn_finish == NULL || fn_free == NULL)
		return false;
#define SF_PNG_BEGIN fn_begin
#define SF_PNG_FINISH fn_finish
#define SF_PNG_FREE fn_free
#else
#define SF_PNG_BEGIN png_image_begin_read_from_memory
#define SF_PNG_FINISH png_image_finish_read
#define SF_PNG_FREE png_image_free
#endif

	file_buf = read_whole_file(path, SFOBJ_MAX_PNG_BYTES, &file_len);
	if (file_buf == NULL)
		return false;
	memset(&img, 0, sizeof(img));
	img.version = PNG_IMAGE_VERSION;
	if (!SF_PNG_BEGIN(&img, file_buf, file_len)) {
		free(file_buf);
		return false;
	}
	if (img.width == 0 || img.height == 0 ||
		img.width > SFOBJ_MAX_PNG_DIM || img.height > SFOBJ_MAX_PNG_DIM) {
		SF_PNG_FREE(&img);
		free(file_buf);
		return false;
	}
	img.format = PNG_FORMAT_RGBA;
	buf = malloc((size_t)img.width * (size_t)img.height * 4u);
	if (buf == NULL) {
		SF_PNG_FREE(&img);
		free(file_buf);
		return false;
	}
	if (!SF_PNG_FINISH(&img, NULL, buf, 0, NULL)) {
		free(buf);
		SF_PNG_FREE(&img);
		free(file_buf);
		return false;
	}
	free(file_buf);
	out->rgba = buf;
	out->width = (int)img.width;
	out->height = (int)img.height;
	downsample_texture(out);
	return true;
#undef SF_PNG_BEGIN
#undef SF_PNG_FINISH
#undef SF_PNG_FREE
}

static int
load_texture_for_mtl(struct sfobj_mesh *mesh, const char *obj_dir,
	const char *mtl_dir, const char *map_kd)
{
	char cand[4096];
	const char *base;
	struct sfobj_tex tex;
	bool loaded = false;

	if (map_kd == NULL || map_kd[0] == '\0' || mesh->texture_count >= SFOBJ_MAX_TEXTURES)
		return -1;
	base = path_basename(map_kd);
	memset(&tex, 0, sizeof(tex));

	if (is_abs_path(map_kd)) {
		loaded = try_load_png(map_kd, &tex);
	} else {
		if (!loaded && mtl_dir[0] != '\0') {
			snprintf(cand, sizeof(cand), "%s%s", mtl_dir, map_kd);
			loaded = try_load_png(cand, &tex);
		}
		if (!loaded && obj_dir[0] != '\0') {
			snprintf(cand, sizeof(cand), "%s%s", obj_dir, map_kd);
			loaded = try_load_png(cand, &tex);
		}
		if (!loaded && mtl_dir[0] != '\0' && base != map_kd) {
			snprintf(cand, sizeof(cand), "%s%s", mtl_dir, base);
			loaded = try_load_png(cand, &tex);
		}
		if (!loaded && obj_dir[0] != '\0') {
			snprintf(cand, sizeof(cand), "%s%s", obj_dir, base);
			loaded = try_load_png(cand, &tex);
		}
		if (!loaded && obj_dir[0] != '\0') {
			snprintf(cand, sizeof(cand), "%s../%s", obj_dir, map_kd);
			loaded = try_load_png(cand, &tex);
		}
		if (!loaded && obj_dir[0] != '\0' && base != map_kd) {
			snprintf(cand, sizeof(cand), "%s../%s", obj_dir, base);
			loaded = try_load_png(cand, &tex);
		}
		if (!loaded && obj_dir[0] != '\0') {
			snprintf(cand, sizeof(cand), "%s../textures/%s", obj_dir, base);
			loaded = try_load_png(cand, &tex);
		}
		if (!loaded)
			loaded = try_load_png(map_kd, &tex);
	}
	if (!loaded)
		return -1;

	{
		struct sfobj_tex *p = realloc(mesh->textures,
			(mesh->texture_count + 1u) * sizeof(*p));
		if (p == NULL) {
			free(tex.rgba);
			return -1;
		}
		mesh->textures = p;
		mesh->textures[mesh->texture_count] = tex;
		mesh->has_textures = true;
		return (int)(mesh->texture_count++);
	}
}
#endif

static void
load_mtl_file(const char *obj_path, const char *mtl_rel, struct mtl_buf *mtls)
{
	char obj_dir[4096];
	char full_path[4096];
	char used_path[4096];
	unsigned char *buf = NULL;
	size_t buf_len = 0;
	struct mtl_entry *cur = NULL;
	const char *base;

	if (mtl_rel == NULL || mtl_rel[0] == '\0')
		return;
	path_dirname(obj_path, obj_dir, sizeof(obj_dir));
	base = path_basename(mtl_rel);
	used_path[0] = '\0';

	if (!is_abs_path(mtl_rel)) {
		if (obj_dir[0] != '\0') {
			snprintf(full_path, sizeof(full_path), "%s%s", obj_dir, mtl_rel);
			buf = read_whole_file(full_path, SFOBJ_MAX_MTL_BYTES, &buf_len);
			if (buf != NULL)
				snprintf(used_path, sizeof(used_path), "%s", full_path);
		}
		if (buf == NULL && obj_dir[0] != '\0' && base != mtl_rel) {
			snprintf(full_path, sizeof(full_path), "%s%s", obj_dir, base);
			buf = read_whole_file(full_path, SFOBJ_MAX_MTL_BYTES, &buf_len);
			if (buf != NULL)
				snprintf(used_path, sizeof(used_path), "%s", full_path);
		}
	}
	if (buf == NULL) {
		buf = read_whole_file(mtl_rel, SFOBJ_MAX_MTL_BYTES, &buf_len);
		if (buf != NULL)
			snprintf(used_path, sizeof(used_path), "%s", mtl_rel);
	}
	if (buf == NULL)
		return;

	{
		char mtl_dir[4096];
		char *cur_line = (char *)buf;
		char *end = cur_line + buf_len;

		path_dirname(used_path, mtl_dir, sizeof(mtl_dir));
		while (cur_line < end) {
			char *nl = memchr(cur_line, '\n', (size_t)(end - cur_line));
			const char *p;

			if (nl != NULL)
				*nl = '\0';
			p = skip_ws(cur_line);
			cur_line = nl != NULL ? nl + 1 : end;

			if (*p == '\0' || *p == '#')
				continue;
			if (strncmp(p, "newmtl", 6) == 0 && isspace((unsigned char)p[6])) {
				char name[64];

				extract_name(p + 6, name, sizeof(name));
				cur = name[0] != '\0' ? mtl_find_or_add(mtls, name) : NULL;
				if (cur != NULL)
					snprintf(cur->mtl_dir, sizeof(cur->mtl_dir), "%s", mtl_dir);
				continue;
			}
			if (cur == NULL)
				continue;
			if (p[0] == 'K' && p[1] == 'd' && isspace((unsigned char)p[2])) {
				if (parse_rgb(p + 3, cur->kd))
					cur->has_kd = true;
			} else if (p[0] == 'K' && p[1] == 'e' && isspace((unsigned char)p[2])) {
				if (parse_rgb(p + 3, cur->ke))
					cur->has_ke = true;
			} else if (p[0] == 'K' && p[1] == 'a' && isspace((unsigned char)p[2])) {
				if (parse_rgb(p + 3, cur->ka))
					cur->has_ka = true;
			} else if (strncmp(p, "map_Kd", 6) == 0 && isspace((unsigned char)p[6])) {
				extract_name(p + 6, cur->map_kd, sizeof(cur->map_kd));
			}
		}
	}
	free(buf);
}

static inline bool
parse_face_token(const char **pp, size_t v_count, size_t vt_count, size_t vn_count,
	size_t *v_idx, bool *has_vt, size_t *vt_idx, bool *has_vn, size_t *vn_idx)
{
	const char *p = *pp;
	long vi;
	long ti = 0;
	long ni = 0;
	bool got_vt = false;
	bool got_vn = false;

	while (*p == ' ' || *p == '\t' || *p == '\r')
		p++;
	if (*p == '\0' || *p == '#')
		return false;

	if (!parse_long_fast(&p, &vi) || vi == 0)
		return false;

	if (*p == '/') {
		p++;
		if (*p != '/' && *p != '\0' && *p != ' ' && *p != '\t' && *p != '\r') {
			if (parse_long_fast(&p, &ti) && ti != 0)
				got_vt = true;
		}
		if (*p == '/') {
			p++;
			if (*p != '\0' && *p != ' ' && *p != '\t' && *p != '\r') {
				if (parse_long_fast(&p, &ni) && ni != 0)
					got_vn = true;
			}
		}
	}

	while (*p != '\0' && *p != ' ' && *p != '\t' && *p != '\r')
		p++;
	*pp = p;

	if (vi > 0) {
		if ((size_t)vi > v_count)
			return false;
		*v_idx = (size_t)(vi - 1);
	} else {
		long rel = (long)v_count + vi;

		if (rel < 0 || (size_t)rel >= v_count)
			return false;
		*v_idx = (size_t)rel;
	}

	*has_vt = false;
	*vt_idx = 0;
	if (got_vt && vt_count > 0) {
		if (ti > 0 && (size_t)ti <= vt_count) {
			*has_vt = true;
			*vt_idx = (size_t)(ti - 1);
		} else if (ti < 0) {
			long rel = (long)vt_count + ti;

			if (rel >= 0 && (size_t)rel < vt_count) {
				*has_vt = true;
				*vt_idx = (size_t)rel;
			}
		}
	}

	*has_vn = false;
	*vn_idx = 0;
	if (got_vn && vn_count > 0) {
		if (ni > 0 && (size_t)ni <= vn_count) {
			*has_vn = true;
			*vn_idx = (size_t)(ni - 1);
		} else if (ni < 0) {
			long rel = (long)vn_count + ni;

			if (rel >= 0 && (size_t)rel < vn_count) {
				*has_vn = true;
				*vn_idx = (size_t)rel;
			}
		}
	}
	return true;
}

static unsigned char
palette_slot_for_name(char names[SFOBJ_MAX_COLORS][64], size_t *count, const char *name)
{
	size_t i;

	if (name == NULL || name[0] == '\0')
		return 0;
	for (i = 0; i < *count; i++) {
		if (strcmp(names[i], name) == 0)
			return (unsigned char)i;
	}
	if (*count < SFOBJ_MAX_COLORS) {
		snprintf(names[*count], 64, "%s", name);
		return (unsigned char)((*count)++);
	}
	return (unsigned char)(*count % SFOBJ_MAX_COLORS);
}

int
sfobj_load(const char *path, struct sfobj_mesh *out, char *err, size_t err_cap)
{
	struct stat src_st;
	bool have_stat = false;
	unsigned char *file_buf = NULL;
	size_t file_len = 0;
	char *cur_line;
	char *file_end;
	char obj_dir[4096];
	struct vec3_buf verts = {0};
	struct vec2_buf uvs = {0};
	struct vec3_buf norms = {0};
	struct tri_buf tris = {0};
	struct mtl_buf mtls = {0};
	char (*group_names)[64] = NULL;
	size_t group_count = 0;
	size_t mtllib_count = 0;
	bool seen_usemtl = false;
	unsigned char cur_color = 0;
	double min_x = 0.0, max_x = 0.0;
	double min_y = 0.0, max_y = 0.0;
	double min_z = 0.0, max_z = 0.0;
	bool have_bounds = false;
	double mid_x, mid_y, mid_z;
	double span_x, span_y, span_z, max_span, scale;
	size_t i;

	memset(out, 0, sizeof(*out));
	for (i = 0; i < SFOBJ_MAX_COLORS; i++)
		out->mat_tex[i] = -1;

	if (path == NULL || path[0] == '\0') {
		set_err(err, err_cap, "empty obj path");
		return -1;
	}
	if (stat(path, &src_st) == 0) {
#ifdef _WIN32
		bool is_reg = (src_st.st_mode & _S_IFREG) != 0;
#else
		bool is_reg = S_ISREG(src_st.st_mode);
#endif
		if (!is_reg) {
			set_err(err, err_cap, "obj path is not a regular file");
			return -1;
		}
		if (src_st.st_size <= 0) {
			set_err(err, err_cap, "obj file is empty");
			return -1;
		}
		if ((uint64_t)src_st.st_size > (uint64_t)SFOBJ_MAX_OBJ_BYTES) {
			set_err(err, err_cap, "obj file exceeds 64 MiB safety limit");
			return -1;
		}
		have_stat = true;
		if (load_from_cache(path, (int64_t)src_st.st_mtime, (uint64_t)src_st.st_size, out))
			return 0;
	}

	path_dirname(path, obj_dir, sizeof(obj_dir));
	group_names = calloc(SFOBJ_MAX_COLORS, sizeof(*group_names));
	if (group_names == NULL) {
		set_err(err, err_cap, "out of memory while reading obj");
		return -1;
	}
	file_buf = read_whole_file(path, SFOBJ_MAX_OBJ_BYTES, &file_len);
	if (file_buf == NULL) {
		free(group_names);
		if (err != NULL && err_cap > 0)
			snprintf(err, err_cap, "cannot open '%s': %s", path, strerror(errno));
		return -1;
	}

	cur_line = (char *)file_buf;
	file_end = cur_line + file_len;
	while (cur_line < file_end) {
		char *nl = memchr(cur_line, '\n', (size_t)(file_end - cur_line));
		const char *p;

		if (nl != NULL)
			*nl = '\0';
		p = skip_ws(cur_line);
		cur_line = nl != NULL ? nl + 1 : file_end;

		if (*p == '\0' || *p == '#')
			continue;

		if (p[0] == 'v' && (p[1] == ' ' || p[1] == '\t')) {
			float x, y, z;

			p += 2;
			if (!parse_f32(&p, &x) || !parse_f32(&p, &y) || !parse_f32(&p, &z))
				continue;
			if (!vec3_push(&verts, x, y, -z, SFOBJ_MAX_VERTS))
				goto oom;
			continue;
		}
		if (p[0] == 'v' && p[1] == 't' && (p[2] == ' ' || p[2] == '\t')) {
			float u, v = 0.0f;

			p += 3;
			if (!parse_f32(&p, &u))
				continue;
			(void)parse_f32(&p, &v);
			if (!vec2_push(&uvs, u, v))
				goto oom;
			continue;
		}
		if (p[0] == 'v' && p[1] == 'n' && (p[2] == ' ' || p[2] == '\t')) {
			float nx, ny, nz;

			p += 3;
			if (!parse_f32(&p, &nx) || !parse_f32(&p, &ny) || !parse_f32(&p, &nz))
				continue;
			if (!vec3_push(&norms, nx, ny, -nz, SFOBJ_MAX_NORMS))
				goto oom;
			continue;
		}
		if (p[0] == 'f' && (p[1] == ' ' || p[1] == '\t')) {
			size_t fv[SFOBJ_MAX_FACE_VERTS];
			size_t fvt[SFOBJ_MAX_FACE_VERTS];
			size_t fn[SFOBJ_MAX_FACE_VERTS];
			bool fhas_vt[SFOBJ_MAX_FACE_VERTS];
			bool fhas_n[SFOBJ_MAX_FACE_VERTS];
			size_t nverts = 0;
			size_t k;

			p += 2;
			while (nverts < SFOBJ_MAX_FACE_VERTS) {
				if (!parse_face_token(&p, verts.count, uvs.count, norms.count,
					&fv[nverts], &fhas_vt[nverts], &fvt[nverts],
					&fhas_n[nverts], &fn[nverts]))
					break;
				nverts++;
			}
			if (nverts < 3)
				continue;

			for (k = 1; k + 1 < nverts; k++) {
				struct sfobj_tri tri;
				size_t idx[3] = { fv[0], fv[k], fv[k + 1] };
				bool has_vt[3] = { fhas_vt[0], fhas_vt[k], fhas_vt[k + 1] };
				size_t tidx[3] = { fvt[0], fvt[k], fvt[k + 1] };
				bool has_n[3] = { fhas_n[0], fhas_n[k], fhas_n[k + 1] };
				size_t nidx[3] = { fn[0], fn[k], fn[k + 1] };
				float face_n[3];
				float e1[3], e2[3];
				int j;

				memset(&tri, 0, sizeof(tri));
				for (j = 0; j < 3; j++) {
					tri.v[j][0] = verts.data[idx[j]].x;
					tri.v[j][1] = verts.data[idx[j]].y;
					tri.v[j][2] = verts.data[idx[j]].z;
				}
				tri.has_uv = has_vt[0] && has_vt[1] && has_vt[2];
				if (tri.has_uv) {
					for (j = 0; j < 3; j++) {
						tri.uv[j][0] = uvs.data[tidx[j]].u;
						tri.uv[j][1] = uvs.data[tidx[j]].v;
					}
				}
				if (!(has_n[0] && has_n[1] && has_n[2])) {
					e1[0] = tri.v[1][0] - tri.v[0][0];
					e1[1] = tri.v[1][1] - tri.v[0][1];
					e1[2] = tri.v[1][2] - tri.v[0][2];
					e2[0] = tri.v[2][0] - tri.v[0][0];
					e2[1] = tri.v[2][1] - tri.v[0][1];
					e2[2] = tri.v[2][2] - tri.v[0][2];
					face_n[0] = e2[1] * e1[2] - e2[2] * e1[1];
					face_n[1] = e2[2] * e1[0] - e2[0] * e1[2];
					face_n[2] = e2[0] * e1[1] - e2[1] * e1[0];
					normalize3(face_n);
				}

				for (j = 0; j < 3; j++) {
					if (has_n[j]) {
						tri.n[j][0] = norms.data[nidx[j]].x;
						tri.n[j][1] = norms.data[nidx[j]].y;
						tri.n[j][2] = norms.data[nidx[j]].z;
						normalize3(tri.n[j]);
					} else {
						tri.n[j][0] = face_n[0];
						tri.n[j][1] = face_n[1];
						tri.n[j][2] = face_n[2];
					}
				}
				tri.color_idx = cur_color;
				if (!tri_push(&tris, &tri))
					goto oom;
			}
			continue;
		}
		if (strncmp(p, "mtllib", 6) == 0 && isspace((unsigned char)p[6])) {
			char mtl_name[1024];

			if (mtllib_count < SFOBJ_MAX_MTLLIBS) {
				mtllib_count++;
				extract_name(p + 6, mtl_name, sizeof(mtl_name));
				if (mtl_name[0] != '\0')
					load_mtl_file(path, mtl_name, &mtls);
			}
			continue;
		}
		if (strncmp(p, "usemtl", 6) == 0 && isspace((unsigned char)p[6])) {
			char name[64];

			if (!seen_usemtl) {
				seen_usemtl = true;
				group_count = 0;
			}
			extract_name(p + 6, name, sizeof(name));
			cur_color = palette_slot_for_name(group_names, &group_count, name);
			continue;
		}
		if (!seen_usemtl && (p[0] == 'g' || p[0] == 'o') && isspace((unsigned char)p[1])) {
			char name[64];

			extract_name(p + 1, name, sizeof(name));
			if (name[0] != '\0')
				cur_color = palette_slot_for_name(group_names, &group_count, name);
			continue;
		}
	}

	free(file_buf);
	file_buf = NULL;

	if (tris.count == 0) {
		set_err(err, err_cap, "obj file contains no valid faces");
		goto fail;
	}

	out->color_count = group_count > 0 ? group_count : 1u;
	if (seen_usemtl && mtls.count == 0) {
		size_t plen = strlen(path);

		if (plen > 4 && plen + 1 < 4096) {
			char guess[4096];

			memcpy(guess, path, plen - 4);
			memcpy(guess + plen - 4, ".mtl", 5);
			load_mtl_file(path, guess, &mtls);
		}
	}
	if (seen_usemtl && mtls.count > 0) {
		for (i = 0; i < group_count; i++) {
			size_t m;

			for (m = 0; m < mtls.count; m++) {
				const struct mtl_entry *me = &mtls.data[m];
				const float *rgb = NULL;

				if (strcmp(me->name, group_names[i]) != 0)
					continue;
				if (me->has_kd && (me->kd[0] > 0.0f || me->kd[1] > 0.0f || me->kd[2] > 0.0f))
					rgb = me->kd;
				else if (me->has_ke && (me->ke[0] > 0.0f || me->ke[1] > 0.0f || me->ke[2] > 0.0f))
					rgb = me->ke;
				else if (me->has_kd)
					rgb = me->kd;
				else if (me->has_ka)
					rgb = me->ka;
				if (rgb != NULL) {
					snprintf(out->palette[i], sizeof(out->palette[i]),
						"38;2;%d;%d;%d", to_u8(rgb[0]), to_u8(rgb[1]), to_u8(rgb[2]));
					out->palette_has_mtl[i] = true;
				}
#ifdef HAVE_LIBPNG
				if (me->map_kd[0] != '\0')
					out->mat_tex[i] = load_texture_for_mtl(out, obj_dir, me->mtl_dir, me->map_kd);
#endif
				break;
			}
		}
	}

	for (i = 0; i < tris.count; i++) {
		int j;

		for (j = 0; j < 3; j++) {
			double x = (double)tris.data[i].v[j][0];
			double y = (double)tris.data[i].v[j][1];
			double z = (double)tris.data[i].v[j][2];

			if (!have_bounds) {
				min_x = max_x = x;
				min_y = max_y = y;
				min_z = max_z = z;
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

	mid_x = 0.5 * (min_x + max_x);
	mid_y = 0.5 * (min_y + max_y);
	mid_z = 0.5 * (min_z + max_z);
	span_x = max_x - min_x;
	span_y = max_y - min_y;
	span_z = max_z - min_z;
	max_span = span_x;
	if (span_y > max_span) max_span = span_y;
	if (span_z > max_span) max_span = span_z;
	scale = (isfinite(max_span) && max_span > 1e-6)
		? ((double)SFOBJ_TARGET_EXTENT * 2.0) / max_span
		: 1.0;

	{
		double signed_vol = 0.0;

		for (i = 0; i < tris.count; i++) {
			int j;

			for (j = 0; j < 3; j++) {
				float x = (float)(((double)tris.data[i].v[j][0] - mid_x) * scale);
				float y = (float)(((double)tris.data[i].v[j][1] - mid_y) * scale);
				float z = (float)(((double)tris.data[i].v[j][2] - mid_z) * scale);
				float r;

				if (!isfinite(x)) x = 0.0f;
				if (!isfinite(y)) y = 0.0f;
				if (!isfinite(z)) z = 0.0f;
				r = sqrtf(x * x + y * y + z * z);

				tris.data[i].v[j][0] = x;
				tris.data[i].v[j][1] = y;
				tris.data[i].v[j][2] = z;
				if (r > out->radius) out->radius = r;
				if (fabsf(x) > out->ext_x) out->ext_x = fabsf(x);
				if (fabsf(y) > out->ext_y) out->ext_y = fabsf(y);
				if (fabsf(z) > out->ext_z) out->ext_z = fabsf(z);
			}
			{
				const float *a = tris.data[i].v[0];
				const float *b = tris.data[i].v[1];
				const float *c = tris.data[i].v[2];
				double cx = (double)b[1] * c[2] - (double)b[2] * c[1];
				double cy = (double)b[2] * c[0] - (double)b[0] * c[2];
				double cz = (double)b[0] * c[1] - (double)b[1] * c[0];

				signed_vol += (double)a[0] * cx + (double)a[1] * cy + (double)a[2] * cz;
			}
		}
		if (!isfinite(out->radius) || out->radius <= 1e-6f)
			out->radius = 1.0f;
		/* Closed meshes have a consistent winding volume; enable back-face culling. */
		if (isfinite(signed_vol) && fabs(signed_vol) > 1.0)
			out->cull_sign = signed_vol > 0.0 ? 1.0f : -1.0f;
	}

	free(verts.data);
	free(uvs.data);
	free(norms.data);
	free(mtls.data);
	free(group_names);
	out->tris = tris.data;
	out->tri_count = tris.count;
	if (have_stat)
		save_to_cache(path, (int64_t)src_st.st_mtime, (uint64_t)src_st.st_size, out);
	return 0;

oom:
	set_err(err, err_cap, "out of memory while reading obj");
fail:
	free(file_buf);
	free(verts.data);
	free(uvs.data);
	free(norms.data);
	free(mtls.data);
	free(group_names);
	free(tris.data);
	sfobj_free(out);
	return -1;
}

void
sfobj_free(struct sfobj_mesh *mesh)
{
	size_t i;

	if (mesh == NULL)
		return;
#ifndef _WIN32
	if (mesh->mmap_base != NULL) {
		free(mesh->textures);
		munmap(mesh->mmap_base, mesh->mmap_len);
		memset(mesh, 0, sizeof(*mesh));
		return;
	}
#endif
	free(mesh->tris);
	for (i = 0; i < mesh->texture_count; i++)
		free(mesh->textures[i].rgba);
	free(mesh->textures);
	memset(mesh, 0, sizeof(*mesh));
}
