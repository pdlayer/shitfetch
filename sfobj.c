#define _POSIX_C_SOURCE 200809L

#include "sfobj.h"

#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef HAVE_LIBPNG
#include <png.h>
#endif

#define SFOBJ_TARGET_EXTENT 12.0f
#define SFOBJ_MAX_FACE_VERTS 64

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

static void
set_err(char *err, size_t cap, const char *msg)
{
	if (err != NULL && cap > 0)
		snprintf(err, cap, "%s", msg);
}

static bool
vec2_push(struct vec2_buf *buf, float u, float v)
{
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 256u : buf->cap * 2u;
		struct vec2 *p;

		if (next < buf->cap)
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
vec3_push(struct vec3_buf *buf, float x, float y, float z)
{
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 256u : buf->cap * 2u;
		struct vec3 *p;

		if (next < buf->cap)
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
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 256u : buf->cap * 2u;
		struct sfobj_tri *p;

		if (next < buf->cap)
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
	if (buf->count == buf->cap) {
		size_t next = buf->cap == 0 ? 16u : buf->cap * 2u;
		struct mtl_entry *p;

		if (next < buf->cap)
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
	float len = sqrtf(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);

	if (len <= 1e-6f) {
		v[0] = 0.0f;
		v[1] = 0.0f;
		v[2] = -1.0f;
		return;
	}
	v[0] /= len;
	v[1] /= len;
	v[2] /= len;
}

static const char *
skip_ws(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')
		p++;
	return p;
}

static bool
parse_f32(const char **pp, float *out)
{
	const char *p = skip_ws(*pp);
	char *end = NULL;
	double v;

	if (*p == '\0')
		return false;
	errno = 0;
	v = strtod(p, &end);
	if (end == p || !isfinite(v))
		return false;
	*out = (float)v;
	*pp = end;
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

#ifdef HAVE_LIBPNG
static bool
try_load_png(const char *path, struct sfobj_tex *out)
{
	png_image img;
	unsigned char *buf;

	memset(&img, 0, sizeof(img));
	img.version = PNG_IMAGE_VERSION;
	if (!png_image_begin_read_from_file(&img, path))
		return false;
	img.format = PNG_FORMAT_RGBA;
	buf = malloc(PNG_IMAGE_SIZE(img));
	if (buf == NULL) {
		png_image_free(&img);
		return false;
	}
	if (!png_image_finish_read(&img, NULL, buf, 0, NULL)) {
		free(buf);
		png_image_free(&img);
		return false;
	}
	out->rgba = buf;
	out->width = (int)img.width;
	out->height = (int)img.height;
	return true;
}

static int
load_texture_for_mtl(struct sfobj_mesh *mesh, const char *obj_dir,
	const char *mtl_dir, const char *map_kd)
{
	char cand[4096];
	const char *base;
	struct sfobj_tex tex;
	bool loaded = false;

	if (map_kd == NULL || map_kd[0] == '\0')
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
	FILE *fp = NULL;
	char line[4096];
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
			fp = fopen(full_path, "rb");
			if (fp != NULL)
				snprintf(used_path, sizeof(used_path), "%s", full_path);
		}
		if (fp == NULL && obj_dir[0] != '\0' && base != mtl_rel) {
			snprintf(full_path, sizeof(full_path), "%s%s", obj_dir, base);
			fp = fopen(full_path, "rb");
			if (fp != NULL)
				snprintf(used_path, sizeof(used_path), "%s", full_path);
		}
	}
	if (fp == NULL) {
		fp = fopen(mtl_rel, "rb");
		if (fp != NULL)
			snprintf(used_path, sizeof(used_path), "%s", mtl_rel);
	}
	if (fp == NULL)
		return;

	{
		char mtl_dir[4096];

		path_dirname(used_path, mtl_dir, sizeof(mtl_dir));
		while (fgets(line, sizeof(line), fp) != NULL) {
			const char *p = skip_ws(line);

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
	fclose(fp);
}

/* Parses one OBJ face vertex token: v, v/vt, v//vn, or v/vt/vn.
   Returns false if the token is not a valid vertex reference. */
static bool
parse_face_token(const char **pp, size_t v_count, size_t vt_count, size_t vn_count,
	size_t *v_idx, bool *has_vt, size_t *vt_idx, bool *has_vn, size_t *vn_idx)
{
	const char *p = skip_ws(*pp);
	char *end = NULL;
	long vi;
	long ti = 0;
	long ni = 0;
	bool got_vt = false;
	bool got_vn = false;

	if (*p == '\0' || *p == '#')
		return false;

	vi = strtol(p, &end, 10);
	if (end == p || vi == 0)
		return false;
	p = end;

	if (*p == '/') {
		p++;
		if (*p != '/' && *p != '\0' && !isspace((unsigned char)*p)) {
			ti = strtol(p, &end, 10);
			if (end != p && ti != 0)
				got_vt = true;
			p = end;
		}
		if (*p == '/') {
			p++;
			if (*p != '\0' && !isspace((unsigned char)*p)) {
				ni = strtol(p, &end, 10);
				if (end != p && ni != 0)
					got_vn = true;
				p = end;
			}
		}
	}

	while (*p != '\0' && !isspace((unsigned char)*p))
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
	FILE *fp;
	char line[4096];
	char obj_dir[4096];
	struct vec3_buf verts = {0};
	struct vec2_buf uvs = {0};
	struct vec3_buf norms = {0};
	struct tri_buf tris = {0};
	struct mtl_buf mtls = {0};
	char (*group_names)[64] = NULL;
	size_t group_count = 0;
	bool seen_usemtl = false;
	unsigned char cur_color = 0;
	float min_x = 0.0f, max_x = 0.0f;
	float min_y = 0.0f, max_y = 0.0f;
	float min_z = 0.0f, max_z = 0.0f;
	bool have_bounds = false;
	float mid_x, mid_y, mid_z;
	float span_x, span_y, span_z, max_span, scale;
	size_t i;

	memset(out, 0, sizeof(*out));
	for (i = 0; i < SFOBJ_MAX_COLORS; i++)
		out->mat_tex[i] = -1;

	if (path == NULL || path[0] == '\0') {
		set_err(err, err_cap, "empty obj path");
		return -1;
	}
	path_dirname(path, obj_dir, sizeof(obj_dir));
	group_names = calloc(SFOBJ_MAX_COLORS, sizeof(*group_names));
	if (group_names == NULL) {
		set_err(err, err_cap, "out of memory while reading obj");
		return -1;
	}
	fp = fopen(path, "rb");
	if (fp == NULL) {
		free(group_names);
		if (err != NULL && err_cap > 0)
			snprintf(err, err_cap, "cannot open '%s': %s", path, strerror(errno));
		return -1;
	}

	while (fgets(line, sizeof(line), fp) != NULL) {
		const char *p = skip_ws(line);

		if (*p == '\0' || *p == '#')
			continue;

		if (p[0] == 'v' && isspace((unsigned char)p[1])) {
			float x, y, z;

			p += 2;
			if (!parse_f32(&p, &x) || !parse_f32(&p, &y) || !parse_f32(&p, &z))
				continue;
			if (!vec3_push(&verts, x, y, -z))
				goto oom;
			continue;
		}
		if (p[0] == 'v' && p[1] == 't' && isspace((unsigned char)p[2])) {
			float u, v = 0.0f;

			p += 3;
			if (!parse_f32(&p, &u))
				continue;
			(void)parse_f32(&p, &v);
			if (!vec2_push(&uvs, u, v))
				goto oom;
			continue;
		}
		if (p[0] == 'v' && p[1] == 'n' && isspace((unsigned char)p[2])) {
			float nx, ny, nz;

			p += 3;
			if (!parse_f32(&p, &nx) || !parse_f32(&p, &ny) || !parse_f32(&p, &nz))
				continue;
			if (!vec3_push(&norms, nx, ny, -nz))
				goto oom;
			continue;
		}
		if (strncmp(p, "mtllib", 6) == 0 && isspace((unsigned char)p[6])) {
			char mtl_name[1024];

			extract_name(p + 6, mtl_name, sizeof(mtl_name));
			if (mtl_name[0] != '\0')
				load_mtl_file(path, mtl_name, &mtls);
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
		if (p[0] == 'f' && isspace((unsigned char)p[1])) {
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
		}
	}

	fclose(fp);
	fp = NULL;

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
			float x = tris.data[i].v[j][0];
			float y = tris.data[i].v[j][1];
			float z = tris.data[i].v[j][2];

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

	mid_x = 0.5f * (min_x + max_x);
	mid_y = 0.5f * (min_y + max_y);
	mid_z = 0.5f * (min_z + max_z);
	span_x = max_x - min_x;
	span_y = max_y - min_y;
	span_z = max_z - min_z;
	max_span = span_x;
	if (span_y > max_span) max_span = span_y;
	if (span_z > max_span) max_span = span_z;
	scale = max_span > 1e-6f ? (SFOBJ_TARGET_EXTENT * 2.0f) / max_span : 1.0f;

	for (i = 0; i < tris.count; i++) {
		int j;

		for (j = 0; j < 3; j++) {
			float x = (tris.data[i].v[j][0] - mid_x) * scale;
			float y = (tris.data[i].v[j][1] - mid_y) * scale;
			float z = (tris.data[i].v[j][2] - mid_z) * scale;
			float r = sqrtf(x * x + y * y + z * z);

			tris.data[i].v[j][0] = x;
			tris.data[i].v[j][1] = y;
			tris.data[i].v[j][2] = z;
			if (r > out->radius) out->radius = r;
			if (fabsf(x) > out->ext_x) out->ext_x = fabsf(x);
			if (fabsf(y) > out->ext_y) out->ext_y = fabsf(y);
			if (fabsf(z) > out->ext_z) out->ext_z = fabsf(z);
		}
	}

	free(verts.data);
	free(uvs.data);
	free(norms.data);
	free(mtls.data);
	free(group_names);
	out->tris = tris.data;
	out->tri_count = tris.count;
	return 0;

oom:
	set_err(err, err_cap, "out of memory while reading obj");
fail:
	if (fp != NULL)
		fclose(fp);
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
	free(mesh->tris);
	for (i = 0; i < mesh->texture_count; i++)
		free(mesh->textures[i].rgba);
	free(mesh->textures);
	memset(mesh, 0, sizeof(*mesh));
}
