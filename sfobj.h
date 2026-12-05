#ifndef SHITFETCH_OBJ_H
#define SHITFETCH_OBJ_H

#include <stdbool.h>
#include <stddef.h>

#define SFOBJ_MAX_COLORS 254

struct sfobj_tex {
	unsigned char *rgba;
	int width;
	int height;
};

struct sfobj_tri {
	float v[3][3];
	float n[3][3];
	float uv[3][2];
	bool has_uv;
	unsigned char color_idx;
};

struct sfobj_mesh {
	struct sfobj_tri *tris;
	size_t tri_count;
	float radius;
	float ext_x;
	float ext_y;
	float ext_z;
	float cull_sign;
	char palette[SFOBJ_MAX_COLORS][32];
	bool palette_has_mtl[SFOBJ_MAX_COLORS];
	int mat_tex[SFOBJ_MAX_COLORS];
	struct sfobj_tex *textures;
	size_t texture_count;
	bool has_textures;
	size_t color_count;
	void *mmap_base;
	size_t mmap_len;
};

/* Loads a Wavefront .obj file (plus referenced .mtl materials and PNG map_Kd textures),
   triangulates faces, centers and normalizes it into sfspin's coordinate system
   (+X right, +Y up, -Z toward viewer).
   Returns 0 on success, -1 on error (with a human-readable message in err if non-NULL). */
int sfobj_load(const char *path, struct sfobj_mesh *out, char *err, size_t err_cap);
void sfobj_free(struct sfobj_mesh *mesh);

#endif
