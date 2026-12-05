#define _POSIX_C_SOURCE 200809L

#include "sf.h"
#include "sfspin.h"
#include "sfobj.h"
#include "sfcolor.h"
#include "sfutil.h"

#include <errno.h>
#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef _WIN32
#include <conio.h>
#include <io.h>
#include <windows.h>
#else
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#endif

#define SPIN_LAYERS 5
#define SPIN_CAM_MUL 7.0f
#define SPIN_CAM_PAD 5.0f
#define SPIN_SPEC_POWER 8.0f
#define SPIN_NORMAL_FLAT 1.5f
#define SPIN_DITHER_FLOOR 0.35f
#define SPIN_MAX_SPAN 6
#define SPIN_MIN_COLS 12
#define SPIN_MIN_ROWS 6
#define SPIN_RGB 0xFEu
#define SPIN_EMPTY 0xFFu

struct spin_point {
	float x, y, z;
	float nx, ny, nz;
	unsigned char color_idx;
};

struct spin_model {
	struct spin_point *points;
	size_t count;
	float radius;
	float ext_x;
	float ext_y;
	float ext_z;
};

struct spin_frame {
	unsigned int *ch;
	unsigned char *color;
	unsigned char *rgb;
	float *zbuf;
	int cols;
	int rows;
	int sub_x;
	int sub_y;
};

/* Right-hand column: the user@host header followed by the info lines, rebuilt whenever
   the live values tick. */
struct spin_side {
	char text[SHITFETCH_MAX_LINE * 2];
};

static bool g_last_obj_angle_valid = false;
static float g_last_obj_ax = 0.0f;
static float g_last_obj_ay = 0.0f;
static float g_last_obj_az = 0.0f;
static int g_last_obj_cols = 0;
static int g_last_obj_rows = 0;

static float
ascii_density(unsigned int cp)
{
	static const struct {
		const char *chars;
		float weight;
	} tiers[] = {
		{".'`,^\"", 0.12f},
		{":;_-~!iIl|/\\", 0.22f},
		{"()[]{}<>=+?*rcvxzsenaoutfjy", 0.38f},
		{"1723459JLCTYZFVP", 0.52f},
		{"680kbdpqhmwgHSUXAEGKNRDOQ&%", 0.70f},
		{"#$MW@B", 0.95f},
	};
	size_t i;

	for (i = 0; i < sizeof(tiers) / sizeof(tiers[0]); i++) {
		if (strchr(tiers[i].chars, (int)cp) != NULL)
			return tiers[i].weight;
	}
	return 0.55f;
}

/* Visual ink weight of a glyph, 0..1. Zero means the cell is empty and contributes no
   geometry at all; everything else becomes relief height. */
static float
glyph_density(unsigned int cp)
{
	static const float quadrants[10] = {
		0.25f, 0.25f, 0.25f, 0.75f, 0.5f, 0.75f, 0.75f, 0.25f, 0.5f, 0.75f
	};

	if (cp == 0 || cp == ' ' || cp == '\t' || cp == 0x00A0u)
		return 0.0f;
	if (cp > ' ' && cp < 0x7Fu)
		return ascii_density(cp);
	if (cp >= 0x2800u && cp <= 0x28FFu) {
		unsigned int bits = cp & 0xFFu;
		unsigned int n = 0;

		while (bits != 0) {
			n += bits & 1u;
			bits >>= 1;
		}
		return (float)n / 8.0f;
	}
	if (cp == 0x2580u || cp == 0x2590u)
		return 0.5f;
	if (cp >= 0x2581u && cp <= 0x2588u)
		return (float)(cp - 0x2580u) / 8.0f;
	if (cp >= 0x2589u && cp <= 0x258Fu)
		return (float)(0x2590u - cp) / 8.0f;
	if (cp == 0x2591u)
		return 0.25f;
	if (cp == 0x2592u)
		return 0.5f;
	if (cp == 0x2593u)
		return 0.75f;
	if (cp == 0x2594u || cp == 0x2595u)
		return 0.125f;
	if (cp >= 0x2596u && cp <= 0x259Fu)
		return quadrants[cp - 0x2596u];
	if (cp >= 0x2500u && cp <= 0x257Fu)
		return 0.35f;
	if (cp >= 0x25A0u && cp <= 0x25FFu)
		return 0.6f;
	return 0.55f;
}

/* Counts printable columns, skipping CSI sequences and UTF-8 continuation bytes. */
static size_t
visible_width(const char *s)
{
	size_t w = 0;

	while (*s != '\0') {
		if (*s == '\033') {
			s++;
			if (*s == '[') {
				s++;
				while (*s != '\0' && *s != '\n') {
					unsigned char ch = (unsigned char)*s;
					s++;
					if (ch >= 0x40 && ch <= 0x7E)
						break;
				}
			} else if (*s != '\0') {
				s++;
			}
			continue;
		}
		if (((unsigned char)*s & 0xC0u) != 0x80u)
			w++;
		s++;
	}
	return w;
}

static float
clampf(float v, float lo, float hi)
{
	if (isnan(v) || v < lo)
		return lo;
	if (v > hi)
		return hi;
	return v;
}

static void
vec_norm(float *x, float *y, float *z)
{
	float len = sqrtf((*x) * (*x) + (*y) * (*y) + (*z) * (*z));

	if (len <= 1e-6f) {
		*x = 0.0f;
		*y = 0.0f;
		*z = -1.0f;
		return;
	}
	*x /= len;
	*y /= len;
	*z /= len;
}

static float
height_at(const float *h, size_t rows, size_t cols, long row, long col)
{
	if (row < 0 || col < 0 || (size_t)row >= rows || (size_t)col >= cols)
		return 0.0f;
	return h[(size_t)row * cols + (size_t)col];
}

/* Uniform art (a logo drawn with a single repeated glyph) has almost no height variance
   and would render as a sheet of paper, so the flatter the source the thicker the slab. */
static float
auto_depth(const float *h, size_t n)
{
	double sum = 0.0;
	double sumsq = 0.0;
	size_t used = 0;
	size_t i;
	double mean;
	double var;
	float stddev;

	for (i = 0; i < n; i++) {
		if (h[i] <= 0.0f)
			continue;
		sum += h[i];
		sumsq += (double)h[i] * h[i];
		used++;
	}
	if (used == 0)
		return 3.0f;
	mean = sum / (double)used;
	var = sumsq / (double)used - mean * mean;
	stddev = var > 0.0 ? (float)sqrt(var) : 0.0f;
	return 1.0f + 4.0f * (1.0f - fminf(1.0f, stddev / 0.25f));
}

static void
add_point(struct spin_model *model, float x, float y, float z,
	float nx, float ny, float nz, unsigned char color_idx)
{
	struct spin_point *p = &model->points[model->count++];
	float r;

	p->x = x;
	p->y = y;
	p->z = z;
	vec_norm(&nx, &ny, &nz);
	p->nx = nx;
	p->ny = ny;
	p->nz = nz;
	p->color_idx = color_idx;
	r = sqrtf(x * x + y * y + z * z);
	if (r > model->radius)
		model->radius = r;
	if (fabsf(x) > model->ext_x)
		model->ext_x = fabsf(x);
	if (fabsf(y) > model->ext_y)
		model->ext_y = fabsf(y);
	if (fabsf(z) > model->ext_z)
		model->ext_z = fabsf(z);
}

/* Turns the logo grid into a point cloud: interior cells get SPIN_LAYERS slices for a
   solid extrusion, edge cells only front and back plus one outward-facing point per
   open side so the silhouette survives a 90 degree turn. */
static int
build_model(const struct shitfetch_logo_grid *grid, const struct shitfetch_spin *spin,
	struct spin_model *out)
{
	float *h;
	size_t n = grid->rows * grid->cols;
	size_t nonempty = 0;
	size_t i;
	size_t row;
	size_t col;
	float depth;

	memset(out, 0, sizeof(*out));
	h = malloc(n * sizeof(*h));
	if (h == NULL)
		return -1;
	for (i = 0; i < n; i++) {
		h[i] = glyph_density(grid->cells[i].cp);
		if (h[i] > 0.0f)
			nonempty++;
	}
	if (nonempty == 0) {
		free(h);
		return -1;
	}

	depth = spin->depth > 0.0f ? spin->depth : auto_depth(h, n);
	depth = clampf(depth, 0.1f, 10.0f);

	out->points = malloc(nonempty * (SPIN_LAYERS + 4) * sizeof(*out->points));
	if (out->points == NULL) {
		free(h);
		return -1;
	}

	for (row = 0; row < grid->rows; row++) {
		for (col = 0; col < grid->cols; col++) {
			float d = h[row * grid->cols + col];
			float hz;
			float wx;
			float wy;
			float dhx;
			float dhy;
			bool open_l;
			bool open_r;
			bool open_u;
			bool open_d;
			unsigned char ci;

			if (d <= 0.0f)
				continue;
			hz = d * depth;
			wx = (float)col - (float)(grid->cols - 1) * 0.5f;
			wy = ((float)(grid->rows - 1) * 0.5f - (float)row) * 2.0f;
			ci = grid->cells[row * grid->cols + col].color_idx;

			dhx = height_at(h, grid->rows, grid->cols, (long)row, (long)col + 1) -
				height_at(h, grid->rows, grid->cols, (long)row, (long)col - 1);
			dhy = height_at(h, grid->rows, grid->cols, (long)row - 1, (long)col) -
				height_at(h, grid->rows, grid->cols, (long)row + 1, (long)col);
			open_l = height_at(h, grid->rows, grid->cols, (long)row, (long)col - 1) <= 0.0f;
			open_r = height_at(h, grid->rows, grid->cols, (long)row, (long)col + 1) <= 0.0f;
			open_u = height_at(h, grid->rows, grid->cols, (long)row - 1, (long)col) <= 0.0f;
			open_d = height_at(h, grid->rows, grid->cols, (long)row + 1, (long)col) <= 0.0f;

			if (!open_l && !open_r && !open_u && !open_d) {
				int k;

				for (k = 0; k < SPIN_LAYERS; k++) {
					float t = (float)k / (float)(SPIN_LAYERS - 1);
					float z = -hz * 0.5f + t * hz;

					if (z < 0.0f)
						add_point(out, wx, wy, z, -dhx, -dhy, -SPIN_NORMAL_FLAT, ci);
					else
						add_point(out, wx, wy, z, dhx, dhy, SPIN_NORMAL_FLAT, ci);
				}
				continue;
			}
			add_point(out, wx, wy, -hz * 0.5f, -dhx, -dhy, -SPIN_NORMAL_FLAT, ci);
			add_point(out, wx, wy, hz * 0.5f, dhx, dhy, SPIN_NORMAL_FLAT, ci);
			if (open_l)
				add_point(out, wx, wy, 0.0f, -1.0f, 0.0f, 0.0f, ci);
			if (open_r)
				add_point(out, wx, wy, 0.0f, 1.0f, 0.0f, 0.0f, ci);
			if (open_u)
				add_point(out, wx, wy, 0.0f, 0.0f, 1.0f, 0.0f, ci);
			if (open_d)
				add_point(out, wx, wy, 0.0f, 0.0f, -1.0f, 0.0f, ci);
		}
	}
	free(h);
	if (out->radius <= 1e-3f)
		out->radius = 1.0f;
	return 0;
}

static volatile sig_atomic_t g_stop;
static volatile sig_atomic_t g_resized;
static bool g_term_active;
static bool g_keep_frame;
static int g_block_rows;

#ifdef _WIN32
static DWORD g_saved_in_mode;
static DWORD g_saved_out_mode;
#else
static struct termios g_saved_term;
static struct sigaction g_prev_sigint;
static struct sigaction g_prev_sigterm;
static struct sigaction g_prev_sighup;
static struct sigaction g_prev_sigwinch;
static bool g_signals_installed;
#endif

static void
emit(const char *buf, size_t len)
{
#ifdef _WIN32
	size_t off = 0;

	while (off < len) {
		unsigned int chunk = (len - off) > 0x7fffffffu ? 0x7fffffffu : (unsigned int)(len - off);
		int n = _write(_fileno(stdout), buf + off, chunk);

		if (n <= 0)
			break;
		off += (size_t)n;
	}
#else
	size_t off = 0;

	while (off < len) {
		ssize_t n = write(STDOUT_FILENO, buf + off, len - off);

		if (n < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		if (n == 0)
			break;
		off += (size_t)n;
	}
#endif
}

/* Walks back to the first row of the drawn block and wipes it. The animation lives in the
   normal screen right where the prompt left the cursor, so only those rows are ever
   touched: scrollback above them stays readable and nothing needs a full clear. */
static void
block_erase(void)
{
	char seq[32];
	int n;

	if (g_block_rows <= 0)
		return;
	if (g_block_rows > 1)
		n = snprintf(seq, sizeof(seq), "\r\033[%dA\033[J", g_block_rows - 1);
	else
		n = snprintf(seq, sizeof(seq), "\r\033[J");
	g_block_rows = 0;
	if (n > 0)
		emit(seq, (size_t)n);
}

static void
term_leave(void)
{
	if (!g_term_active)
		return;
	g_term_active = false;
	if (g_keep_frame && g_block_rows > 0) {
		g_block_rows = 0;
		emit("\n", 1);
	} else {
		block_erase();
	}
	g_keep_frame = false;
	emit("\033[?25h", 6);
#ifdef _WIN32
	SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), g_saved_in_mode);
	SetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), g_saved_out_mode);
#else
	tcsetattr(STDIN_FILENO, TCSAFLUSH, &g_saved_term);
	if (g_signals_installed) {
		sigaction(SIGINT, &g_prev_sigint, NULL);
		sigaction(SIGTERM, &g_prev_sigterm, NULL);
		sigaction(SIGHUP, &g_prev_sighup, NULL);
		sigaction(SIGWINCH, &g_prev_sigwinch, NULL);
		g_signals_installed = false;
	}
#endif
}

static void
on_stop(int sig)
{
	(void)sig;
	g_stop = 1;
}

#ifndef _WIN32
static void
on_winch(int sig)
{
	(void)sig;
	g_resized = 1;
}
#endif

static void
install_signals(void)
{
#ifdef _WIN32
	signal(SIGINT, on_stop);
	signal(SIGTERM, on_stop);
#else
	struct sigaction sa;

	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = on_stop;
	sigemptyset(&sa.sa_mask);
	sigaction(SIGINT, &sa, &g_prev_sigint);
	sigaction(SIGTERM, &sa, &g_prev_sigterm);
	sigaction(SIGHUP, &sa, &g_prev_sighup);
	sa.sa_handler = on_winch;
	sigaction(SIGWINCH, &sa, &g_prev_sigwinch);
	g_signals_installed = true;
#endif
}

static bool
term_enter(void)
{
#ifdef _WIN32
	HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
	HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE);
	DWORD in_mode;
	DWORD out_mode;

	if (!_isatty(_fileno(stdout)))
		return false;
	if (!GetConsoleMode(in, &in_mode) || !GetConsoleMode(out, &out_mode))
		return false;
	g_saved_in_mode = in_mode;
	g_saved_out_mode = out_mode;
	if (!SetConsoleMode(out, out_mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING))
		return false;
	SetConsoleMode(in, in_mode & (DWORD)~(ENABLE_ECHO_INPUT | ENABLE_LINE_INPUT));
#else
	struct termios raw;

	if (!isatty(STDOUT_FILENO) || !isatty(STDIN_FILENO))
		return false;
	if (tcgetattr(STDIN_FILENO, &g_saved_term) != 0)
		return false;
	raw = g_saved_term;
	raw.c_lflag &= (tcflag_t)~(ECHO | ICANON);
	raw.c_cc[VMIN] = 0;
	raw.c_cc[VTIME] = 0;
	if (tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) != 0)
		return false;
#endif
	g_term_active = true;
	atexit(term_leave);
	install_signals();
	fflush(stdout);
	emit("\033[?25l", 6);
	return true;
}

static void
term_size(int *cols, int *rows)
{
#ifdef _WIN32
	CONSOLE_SCREEN_BUFFER_INFO csbi;

	if (GetConsoleScreenBufferInfo(GetStdHandle(STD_OUTPUT_HANDLE), &csbi)) {
		*cols = csbi.srWindow.Right - csbi.srWindow.Left + 1;
		*rows = csbi.srWindow.Bottom - csbi.srWindow.Top + 1;
		if (*cols > 0 && *rows > 0)
			return;
	}
#else
	struct winsize ws;

	if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0 && ws.ws_row > 0) {
		*cols = ws.ws_col;
		*rows = ws.ws_row;
		return;
	}
#endif
	*cols = 80;
	*rows = 24;
}

static bool
key_pressed(void)
{
#ifdef _WIN32
	if (_kbhit()) {
		int ch = _getch();
		if ((ch == 0 || ch == 0xE0) && _kbhit())
			(void)_getch();
		return true;
	}
	return false;
#else
	char c;

	return read(STDIN_FILENO, &c, 1) > 0;
#endif
}

static double
now_seconds(void)
{
#ifdef _WIN32
	return (double)GetTickCount64() / 1000.0;
#else
	struct timespec ts;

	if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
		return 0.0;
	return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
#endif
}

static void
sleep_seconds(double s)
{
	if (s <= 0.0)
		return;
#ifdef _WIN32
	Sleep((DWORD)(s * 1000.0));
#else
	struct timespec ts;

	ts.tv_sec = (time_t)s;
	ts.tv_nsec = (long)((s - (double)ts.tv_sec) * 1e9);
	if (ts.tv_nsec >= 1000000000L) {
		ts.tv_sec += ts.tv_nsec / 1000000000L;
		ts.tv_nsec %= 1000000000L;
	} else if (ts.tv_nsec < 0) {
		ts.tv_nsec = 0;
	}
	nanosleep(&ts, NULL);
#endif
}

static void
light_vector(enum shitfetch_spin_light light, float *lx, float *ly, float *lz)
{
	static const float dirs[9][3] = {
		{-0.6f, 0.6f, -0.5f},   /* top-left */
		{0.0f, 0.7f, -0.7f},    /* top */
		{0.6f, 0.6f, -0.5f},    /* top-right */
		{-0.7f, 0.0f, -0.7f},   /* left */
		{0.0f, 0.0f, -1.0f},    /* front */
		{0.7f, 0.0f, -0.7f},    /* right */
		{-0.6f, -0.6f, -0.5f},  /* bottom-left */
		{0.0f, -0.7f, -0.7f},   /* bottom */
		{0.6f, -0.6f, -0.5f},   /* bottom-right */
	};
	int i = (int)light;

	if (i < 0 || i > 8)
		i = 0;
	*lx = dirs[i][0];
	*ly = dirs[i][1];
	*lz = dirs[i][2];
	vec_norm(lx, ly, lz);
}

bool
shitfetch_spin_parse_axis(const char *value, enum shitfetch_spin_axis *out)
{
	if (value == NULL)
		return false;
	if (strcmp(value, "x") == 0)
		*out = SHITFETCH_SPIN_AXIS_X;
	else if (strcmp(value, "y") == 0)
		*out = SHITFETCH_SPIN_AXIS_Y;
	else if (strcmp(value, "xy") == 0 || strcmp(value, "yx") == 0 || strcmp(value, "both") == 0)
		*out = SHITFETCH_SPIN_AXIS_XY;
	else if (strcmp(value, "z") == 0 || strcmp(value, "cw") == 0 ||
		strcmp(value, "clockwise") == 0)
		*out = SHITFETCH_SPIN_AXIS_Z;
	else
		return false;
	return true;
}

bool
shitfetch_spin_parse_light(const char *value, enum shitfetch_spin_light *out)
{
	static const struct {
		const char *name;
		enum shitfetch_spin_light light;
	} names[] = {
		{"top-left", SHITFETCH_SPIN_LIGHT_TOP_LEFT},
		{"top", SHITFETCH_SPIN_LIGHT_TOP},
		{"top-right", SHITFETCH_SPIN_LIGHT_TOP_RIGHT},
		{"left", SHITFETCH_SPIN_LIGHT_LEFT},
		{"front", SHITFETCH_SPIN_LIGHT_FRONT},
		{"right", SHITFETCH_SPIN_LIGHT_RIGHT},
		{"bottom-left", SHITFETCH_SPIN_LIGHT_BOTTOM_LEFT},
		{"bottom", SHITFETCH_SPIN_LIGHT_BOTTOM},
		{"bottom-right", SHITFETCH_SPIN_LIGHT_BOTTOM_RIGHT},
	};
	size_t i;

	if (value == NULL)
		return false;
	for (i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
		if (strcmp(value, names[i].name) == 0) {
			*out = names[i].light;
			return true;
		}
	}
	return false;
}

bool
shitfetch_spin_parse_shade(const char *value, enum shitfetch_spin_shade *out)
{
	if (value == NULL)
		return false;
	if (strcmp(value, "auto") == 0)
		*out = SHITFETCH_SPIN_SHADE_AUTO;
	else if (strcmp(value, "ascii") == 0)
		*out = SHITFETCH_SPIN_SHADE_ASCII;
	else if (strcmp(value, "braille") == 0)
		*out = SHITFETCH_SPIN_SHADE_BRAILLE;
	else if (strcmp(value, "blocks") == 0)
		*out = SHITFETCH_SPIN_SHADE_BLOCKS;
	else
		return false;
	return true;
}

void
shitfetch_spin_clamp(struct shitfetch_spin *spin)
{
	if (spin->axis != SHITFETCH_SPIN_AXIS_X && spin->axis != SHITFETCH_SPIN_AXIS_Y &&
		spin->axis != SHITFETCH_SPIN_AXIS_Z)
		spin->axis = SHITFETCH_SPIN_AXIS_XY;
	if ((int)spin->light < 0 || (int)spin->light > 8)
		spin->light = SHITFETCH_SPIN_LIGHT_TOP_LEFT;
	if (spin->shade != SHITFETCH_SPIN_SHADE_AUTO &&
		spin->shade != SHITFETCH_SPIN_SHADE_ASCII &&
		spin->shade != SHITFETCH_SPIN_SHADE_BRAILLE &&
		spin->shade != SHITFETCH_SPIN_SHADE_BLOCKS)
		spin->shade = SHITFETCH_SPIN_SHADE_AUTO;
	spin->speed = clampf(spin->speed, 0.05f, 20.0f);
	spin->size = clampf(spin->size, 0.5f, 5.0f);
	if (spin->depth > 0.0f)
		spin->depth = clampf(spin->depth, 0.1f, 10.0f);
	else
		spin->depth = 0.0f;
	if (spin->height > 0) {
		if (spin->height < SPIN_MIN_ROWS)
			spin->height = SPIN_MIN_ROWS;
		if (spin->height > 200)
			spin->height = 200;
	} else {
		spin->height = 0;
	}
	if (spin->frames < 0)
		spin->frames = 0;
	if (spin->fps < 1)
		spin->fps = 1;
	if (spin->fps > 120)
		spin->fps = 120;
	if (spin->ramp[0] == '\0')
		snprintf(spin->ramp, sizeof(spin->ramp), "%s", SHITFETCH_SPIN_RAMP_DEFAULT);
}

static void
frame_free(struct spin_frame *f)
{
	free(f->ch);
	free(f->color);
	free(f->rgb);
	free(f->zbuf);
	memset(f, 0, sizeof(*f));
}

/* Reads the alphabet the art is drawn with and shades it in kind. Braille and block-element
   logos carry their whole shape in solid coverage, so re-rasterizing them on the matching
   subpixel grid keeps the silhouette they were designed for; art assembled from mixed ASCII
   punctuation already spells its own density out glyph by glyph, and the character ramp
   reproduces that better than a one-bit dither. Mixed art follows whichever family owns at
   least half the ink. */
static enum shitfetch_spin_shade
detect_shade(const struct shitfetch_logo_grid *grid)
{
	size_t total = 0;
	size_t braille = 0;
	size_t blocks = 0;
	size_t i;
	size_t n = grid->rows * grid->cols;

	for (i = 0; i < n; i++) {
		unsigned int cp = grid->cells[i].cp;

		if (cp == 0 || cp == ' ')
			continue;
		total++;
		if (cp >= 0x2800u && cp <= 0x28FFu)
			braille++;
		else if (cp >= 0x2580u && cp <= 0x259Fu)
			blocks++;
	}
	if (total == 0)
		return SHITFETCH_SPIN_SHADE_ASCII;
	if (braille * 2 >= total)
		return SHITFETCH_SPIN_SHADE_BRAILLE;
	if (blocks * 2 >= total)
		return SHITFETCH_SPIN_SHADE_BLOCKS;
	return SHITFETCH_SPIN_SHADE_ASCII;
}

/* Subpixels per cell for a shading target. Cells are about twice as tall as wide, so the 2x4
   braille grid is the only one whose subpixels come out square. */
static void
shade_subdivision(enum shitfetch_spin_shade shade, int *sub_x, int *sub_y)
{
	switch (shade) {
	case SHITFETCH_SPIN_SHADE_BRAILLE:
		*sub_x = 2;
		*sub_y = 4;
		return;
	case SHITFETCH_SPIN_SHADE_BLOCKS:
		*sub_x = 2;
		*sub_y = 2;
		return;
	case SHITFETCH_SPIN_SHADE_ASCII:
	default:
		*sub_x = 1;
		*sub_y = 1;
		return;
	}
}

static int
frame_alloc(struct spin_frame *f, int cols, int rows, enum shitfetch_spin_shade shade)
{
	int sub_x;
	int sub_y;
	size_t n;

	shade_subdivision(shade, &sub_x, &sub_y);
	n = (size_t)cols * (size_t)sub_x * (size_t)rows * (size_t)sub_y;

	frame_free(f);
	f->ch = malloc(n * sizeof(*f->ch));
	f->color = malloc(n);
	f->rgb = malloc(n * 3u);
	f->zbuf = malloc(n * sizeof(*f->zbuf));
	if (f->ch == NULL || f->color == NULL || f->rgb == NULL || f->zbuf == NULL) {
		frame_free(f);
		return -1;
	}
	f->cols = cols;
	f->rows = rows;
	f->sub_x = sub_x;
	f->sub_y = sub_y;
	return 0;
}

static size_t
decode_ramp(const char *ramp, unsigned int ramp_cps[64])
{
	const unsigned char *rp = (const unsigned char *)ramp;
	size_t ramp_len = 0;

	while (*rp != '\0' && ramp_len < 64) {
		unsigned int cp = *rp;
		size_t adv = 1;

		if (cp < 0x80u) {
			adv = 1;
		} else if ((cp & 0xE0u) == 0xC0u && (rp[1] & 0xC0u) == 0x80u) {
			cp = ((cp & 0x1Fu) << 6) | (rp[1] & 0x3Fu);
			adv = 2;
		} else if ((cp & 0xF0u) == 0xE0u && (rp[1] & 0xC0u) == 0x80u && (rp[2] & 0xC0u) == 0x80u) {
			cp = ((cp & 0x0Fu) << 12) | ((rp[1] & 0x3Fu) << 6) | (rp[2] & 0x3Fu);
			adv = 3;
		} else if ((cp & 0xF8u) == 0xF0u && (rp[1] & 0xC0u) == 0x80u &&
			(rp[2] & 0xC0u) == 0x80u && (rp[3] & 0xC0u) == 0x80u) {
			cp = ((cp & 0x07u) << 18) | ((rp[1] & 0x3Fu) << 12) |
				((rp[2] & 0x3Fu) << 6) | (rp[3] & 0x3Fu);
			adv = 4;
		}
		ramp_cps[ramp_len++] = cp;
		rp += adv;
	}
	if (ramp_len == 0) {
		ramp_cps[0] = '#';
		ramp_len = 1;
	}
	return ramp_len;
}

/* Rotates the cloud, projects it with a z-buffer and shades each surviving sample. In ascii
   mode a sample is a whole cell holding a ramp character; in the subpixel modes it is one dot
   of the cell's grid holding a brightness for serialize() to turn into ink. Occupancy itself
   is never dithered, so a silhouette edge keeps the exact subpixel it landed on. */
static void
render_frame(struct spin_frame *f, const struct spin_model *model,
	const struct shitfetch_spin *spin, float angle_x, float angle_y, float angle_z,
	float cam, float k1)
{
	bool sub = f->sub_x > 1 || f->sub_y > 1;
	int width = f->cols * f->sub_x;
	int height = f->rows * f->sub_y;
	size_t n = (size_t)width * (size_t)height;
	size_t i;
	float sinx = sinf(angle_x);
	float cosx = cosf(angle_x);
	float siny = sinf(angle_y);
	float cosy = cosf(angle_y);
	float sinz = sinf(angle_z);
	float cosz = cosf(angle_z);
	float cx = (float)width * 0.5f;
	float cy = (float)height * 0.5f;
	float fx = (float)f->sub_x;
	float fy = (float)f->sub_y * 0.5f;
	float lx;
	float ly;
	float lz;
	float hx;
	float hy;
	float hz;
	unsigned int ramp_cps[64];
	size_t ramp_len = decode_ramp(spin->ramp, ramp_cps);
	light_vector(spin->light, &lx, &ly, &lz);
	hx = lx;
	hy = ly;
	hz = lz - 1.0f;
	vec_norm(&hx, &hy, &hz);

	for (i = 0; i < n; i++)
		f->ch[i] = ' ';
	memset(f->color, SPIN_EMPTY, n);
	for (i = 0; i < n; i++)
		f->zbuf[i] = 0.0f;

	for (i = 0; i < model->count; i++) {
		const struct spin_point *p = &model->points[i];
		/* Clockwise in-plane turn first: the logo spins like a wheel facing the
		   camera, then the x/y tumbles tilt the disc if those axes are also on. */
		float xr = p->x * cosz + p->y * sinz;
		float yr = p->y * cosz - p->x * sinz;
		float nxr = p->nx * cosz + p->ny * sinz;
		float nyr = p->ny * cosz - p->nx * sinz;
		float y1 = yr * cosx - p->z * sinx;
		float z1 = yr * sinx + p->z * cosx;
		float x2 = xr * cosy + z1 * siny;
		float z2 = -xr * siny + z1 * cosy;
		float ny1 = nyr * cosx - p->nz * sinx;
		float nz1 = nyr * sinx + p->nz * cosx;
		float nx2 = nxr * cosy + nz1 * siny;
		float nz2 = -nxr * siny + nz1 * cosy;
		float denom = z2 + cam;
		float ooz;
		float ndotl;
		float ndoth;
		float bright;
		unsigned int ink;
		int span_x;
		int span_y;
		int sx;
		int sy;
		int dx;
		int dy;

		if (denom <= 1.0f)
			continue;
		ooz = 1.0f / denom;
		sx = (int)(cx + fx * k1 * ooz * x2);
		sy = (int)(cy - fy * k1 * ooz * y1);

		ndotl = nx2 * lx + ny1 * ly + nz2 * lz;
		ndoth = nx2 * hx + ny1 * hy + nz2 * hz;
		if (ndotl < 0.0f)
			ndotl = 0.0f;
		if (ndoth < 0.0f)
			ndoth = 0.0f;
		bright = 0.15f + 0.65f * ndotl + 0.35f * powf(ndoth, SPIN_SPEC_POWER);
		bright = clampf(bright, 0.0f, 1.0f);
		ink = sub ? (unsigned int)(bright * 255.0f)
			: ramp_cps[(size_t)(bright * (float)(ramp_len - 1))];

		/* One source cell covers k1*ooz cells on each axis, so a magnified cloud is splatted
		   over that footprint; without it the samples separate into holes. */
		span_x = (int)(k1 * ooz * fx + 0.999f);
		span_y = (int)(k1 * ooz * fy + 0.999f);
		if (span_x < 1)
			span_x = 1;
		if (span_y < 1)
			span_y = 1;
		if (span_x > SPIN_MAX_SPAN * f->sub_x)
			span_x = SPIN_MAX_SPAN * f->sub_x;
		if (span_y > SPIN_MAX_SPAN * f->sub_y)
			span_y = SPIN_MAX_SPAN * f->sub_y;
		sx -= (span_x - 1) / 2;
		sy -= (span_y - 1) / 2;
		for (dy = 0; dy < span_y; dy++) {
			int py = sy + dy;

			if (py < 0 || py >= height)
				continue;
			for (dx = 0; dx < span_x; dx++) {
				int px = sx + dx;
				size_t idx;

				if (px < 0 || px >= width)
					continue;
				idx = (size_t)py * (size_t)width + (size_t)px;
				if (ooz <= f->zbuf[idx])
					continue;
				f->zbuf[idx] = ooz;
				f->ch[idx] = ink;
				f->color[idx] = p->color_idx;
			}
		}
	}
}

static void
sample_tex(const struct sfobj_tex *tex, float u, float v, float shade, unsigned char out[3])
{
	float fu;
	float fv;
	int tx;
	int ty;
	const unsigned char *px;
	float lit = 0.35f + 0.65f * shade;

	if (!isfinite(u)) u = 0.0f;
	if (!isfinite(v)) v = 0.0f;
	fu = u - floorf(u);
	fv = 1.0f - (v - floorf(v));
	tx = (int)(fu * (float)tex->width);
	ty = (int)(fv * (float)tex->height);

	if (tx < 0) tx = 0;
	if (tx >= tex->width) tx = tex->width - 1;
	if (ty < 0) ty = 0;
	if (ty >= tex->height) ty = tex->height - 1;
	px = tex->rgba + ((size_t)ty * (size_t)tex->width + (size_t)tx) * 4u;
	out[0] = (unsigned char)clampf((float)px[0] * lit, 0.0f, 255.0f);
	out[1] = (unsigned char)clampf((float)px[1] * lit, 0.0f, 255.0f);
	out[2] = (unsigned char)clampf((float)px[2] * lit, 0.0f, 255.0f);
}

/* Rasterizes a triangle mesh directly into the subpixel frame with z-buffering,
   precomputed rotation matrix, back-face culling for closed meshes, and lazy normal/UV
   evaluation (only computed for pixels that actually win the z-buffer). */
static void
render_mesh_frame(struct spin_frame *f, const struct sfobj_mesh *mesh,
	const struct shitfetch_spin *spin, bool use_textures,
	float angle_x, float angle_y, float angle_z, float cam, float k1)
{
	bool sub = f->sub_x > 1 || f->sub_y > 1;
	int width = f->cols * f->sub_x;
	int height = f->rows * f->sub_y;
	size_t n = (size_t)width * (size_t)height;
	size_t i;
	float sinx = sinf(angle_x);
	float cosx = cosf(angle_x);
	float siny = sinf(angle_y);
	float cosy = cosf(angle_y);
	float sinz = sinf(angle_z);
	float cosz = cosf(angle_z);
	float m00 = cosz * cosy - sinz * sinx * siny;
	float m01 = sinz * cosy + cosz * sinx * siny;
	float m02 = cosx * siny;
	float m10 = -sinz * cosx;
	float m11 = cosz * cosx;
	float m12 = -sinx;
	float m20 = -cosz * siny - sinz * sinx * cosy;
	float m21 = -sinz * siny + cosz * sinx * cosy;
	float m22 = cosx * cosy;
	float cx = (float)width * 0.5f;
	float cy = (float)height * 0.5f;
	float fk_x = (float)f->sub_x * k1;
	float fk_y = (float)f->sub_y * 0.5f * k1;
	float cull_sign = mesh->cull_sign;
	float lx, ly, lz;
	float hx, hy, hz;
	unsigned int ramp_cps[64];
	size_t ramp_len = decode_ramp(spin->ramp, ramp_cps);

	light_vector(spin->light, &lx, &ly, &lz);
	hx = lx;
	hy = ly;
	hz = lz - 1.0f;
	vec_norm(&hx, &hy, &hz);

	for (i = 0; i < n; i++)
		f->ch[i] = ' ';
	memset(f->color, SPIN_EMPTY, n);
	memset(f->zbuf, 0, n * sizeof(*f->zbuf));

	for (i = 0; i < mesh->tri_count; i++) {
		const struct sfobj_tri *tri = &mesh->tris[i];
		float sx[3], sy[3], ooz[3];
		float area, inv_area;
		float fminx, fmaxx, fminy, fmaxy;
		int min_x, max_x, min_y, max_y;
		float a0, b0, c0, a1, b1, c1;
		int py, px, j;
		bool behind = false;
		bool shade_ready = false;
		const struct sfobj_tex *tex = NULL;
		float rnx[3], rny[3], rnz[3];
		float uo[3], vo[3];

		for (j = 0; j < 3; j++) {
			float x = tri->v[j][0];
			float y = tri->v[j][1];
			float z = tri->v[j][2];
			float x2 = m00 * x + m01 * y + m02 * z;
			float y1 = m10 * x + m11 * y + m12 * z;
			float z2 = m20 * x + m21 * y + m22 * z;
			float denom = z2 + cam;

			if (denom <= 1.0f) {
				behind = true;
				break;
			}
			ooz[j] = 1.0f / denom;
			sx[j] = cx + fk_x * ooz[j] * x2;
			sy[j] = cy - fk_y * ooz[j] * y1;
		}
		if (behind)
			continue;

		area = (sx[1] - sx[0]) * (sy[2] - sy[0]) - (sy[1] - sy[0]) * (sx[2] - sx[0]);
		if (cull_sign != 0.0f) {
			if (area * cull_sign <= 1e-4f)
				continue;
		} else if (fabsf(area) < 1e-4f) {
			continue;
		}

		fminx = sx[0]; fmaxx = sx[0];
		if (sx[1] < fminx) fminx = sx[1];
		if (sx[1] > fmaxx) fmaxx = sx[1];
		if (sx[2] < fminx) fminx = sx[2];
		if (sx[2] > fmaxx) fmaxx = sx[2];
		if (fmaxx < 0.5f || fminx >= (float)width - 0.5f)
			continue;

		fminy = sy[0]; fmaxy = sy[0];
		if (sy[1] < fminy) fminy = sy[1];
		if (sy[1] > fmaxy) fmaxy = sy[1];
		if (sy[2] < fminy) fminy = sy[2];
		if (sy[2] > fmaxy) fmaxy = sy[2];
		if (fmaxy < 0.5f || fminy >= (float)height - 0.5f)
			continue;

		min_x = fminx > 0.5f ? (int)(fminx - 0.5f) : 0;
		max_x = (int)(fmaxx - 0.5f);
		if (max_x >= width) max_x = width - 1;
		if (min_x > max_x)
			continue;

		min_y = fminy > 0.5f ? (int)(fminy - 0.5f) : 0;
		max_y = (int)(fmaxy - 0.5f);
		if (max_y >= height) max_y = height - 1;
		if (min_y > max_y)
			continue;

		inv_area = 1.0f / area;
		a0 = (sy[1] - sy[2]) * inv_area;
		b0 = (sx[2] - sx[1]) * inv_area;
		c0 = (sx[1] * sy[2] - sy[1] * sx[2]) * inv_area;
		a1 = (sy[2] - sy[0]) * inv_area;
		b1 = (sx[0] - sx[2]) * inv_area;
		c1 = (sx[2] * sy[0] - sy[2] * sx[0]) * inv_area;

		for (py = min_y; py <= max_y; py++) {
			float fpy = (float)py + 0.5f;
			float fpx0 = (float)min_x + 0.5f;
			float w0 = a0 * fpx0 + b0 * fpy + c0;
			float w1 = a1 * fpx0 + b1 * fpy + c1;
			size_t row_off = (size_t)py * (size_t)width;

			for (px = min_x; px <= max_x; px++, w0 += a0, w1 += a1) {
				float w2 = 1.0f - w0 - w1;
				float ooz_p;
				size_t idx;
				float nx, ny, nz;
				float ndotl, ndoth, spec, bright;
				unsigned int ink;

				if (w0 < -1e-4f || w1 < -1e-4f || w2 < -1e-4f)
					continue;
				ooz_p = w0 * ooz[0] + w1 * ooz[1] + w2 * ooz[2];
				idx = row_off + (size_t)px;
				if (ooz_p <= f->zbuf[idx])
					continue;

				if (!shade_ready) {
					shade_ready = true;
					if (use_textures && tri->has_uv && tri->color_idx < SFOBJ_MAX_COLORS) {
						int tid = mesh->mat_tex[tri->color_idx];

						if (tid >= 0 && (size_t)tid < mesh->texture_count &&
							mesh->textures[tid].rgba != NULL &&
							mesh->textures[tid].width > 0 && mesh->textures[tid].height > 0)
							tex = &mesh->textures[tid];
					}
					for (j = 0; j < 3; j++) {
						float x = tri->n[j][0];
						float y = tri->n[j][1];
						float z = tri->n[j][2];

						rnx[j] = m00 * x + m01 * y + m02 * z;
						rny[j] = m10 * x + m11 * y + m12 * z;
						rnz[j] = m20 * x + m21 * y + m22 * z;
						if (tex != NULL) {
							uo[j] = tri->uv[j][0] * ooz[j];
							vo[j] = tri->uv[j][1] * ooz[j];
						}
					}
				}

				nx = w0 * rnx[0] + w1 * rnx[1] + w2 * rnx[2];
				ny = w0 * rny[0] + w1 * rny[1] + w2 * rny[2];
				nz = w0 * rnz[0] + w1 * rnz[1] + w2 * rnz[2];
				vec_norm(&nx, &ny, &nz);
				if (nz > 0.0f) {
					nx = -nx;
					ny = -ny;
					nz = -nz;
				}
				ndotl = nx * lx + ny * ly + nz * lz;
				ndoth = nx * hx + ny * hy + nz * hz;
				if (ndotl < 0.0f) ndotl = 0.0f;
				if (ndoth < 0.0f) ndoth = 0.0f;
				spec = ndoth * ndoth;
				spec *= spec;
				spec *= spec;
				bright = 0.15f + 0.65f * ndotl + 0.35f * spec;
				bright = clampf(bright, 0.0f, 1.0f);
				ink = sub ? (unsigned int)(bright * 255.0f)
					: ramp_cps[(size_t)(bright * (float)(ramp_len - 1))];

				f->zbuf[idx] = ooz_p;
				f->ch[idx] = ink;
				if (tex != NULL && ooz_p > 1e-6f) {
					float u = (w0 * uo[0] + w1 * uo[1] + w2 * uo[2]) / ooz_p;
					float v = (w0 * vo[0] + w1 * vo[1] + w2 * vo[2]) / ooz_p;

					sample_tex(tex, u, v, bright, &f->rgb[idx * 3u]);
					f->color[idx] = SPIN_RGB;
				} else {
					f->color[idx] = tri->color_idx < SFOBJ_MAX_COLORS ? tri->color_idx : 0;
				}
			}
		}
	}
}

static void
buf_put(char *out, size_t cap, size_t *o, const char *s, size_t n)
{
	if (*o >= cap)
		return;
	if (n > cap - *o)
		n = cap - *o;
	memcpy(out + *o, s, n);
	*o += n;
}

static void
buf_puts(char *out, size_t cap, size_t *o, const char *s)
{
	buf_put(out, cap, o, s, strlen(s));
}

static void
buf_putcp(char *out, size_t cap, size_t *o, unsigned int cp)
{
	char seq[4];
	size_t n;

	if (cp < 0x80u) {
		seq[0] = (char)cp;
		n = 1;
	} else if (cp < 0x800u) {
		seq[0] = (char)(0xC0u | (cp >> 6));
		seq[1] = (char)(0x80u | (cp & 0x3Fu));
		n = 2;
	} else if (cp < 0x10000u) {
		seq[0] = (char)(0xE0u | (cp >> 12));
		seq[1] = (char)(0x80u | ((cp >> 6) & 0x3Fu));
		seq[2] = (char)(0x80u | (cp & 0x3Fu));
		n = 3;
	} else {
		seq[0] = (char)(0xF0u | (cp >> 18));
		seq[1] = (char)(0x80u | ((cp >> 12) & 0x3Fu));
		seq[2] = (char)(0x80u | ((cp >> 6) & 0x3Fu));
		seq[3] = (char)(0x80u | (cp & 0x3Fu));
		n = 4;
	}
	buf_put(out, cap, o, seq, n);
}

/* Collapses one cell's subpixel grid into a glyph and a colour. A cell the surface only
   partly covers becomes the braille or quadrant glyph for exactly those subpixels, which is
   what buys the subpixel modes their sharp silhouette. A fully covered cell has no edge to
   describe, so its glyph carries brightness instead: one of the four shade blocks, or for
   braille a cell-local threshold pattern, both of which read as an even texture rather than
   as noise. The colour comes from the nearest lit subpixel so a cell straddling two logo
   colours takes the one in front. Returns 0 when nothing in the cell is lit. */
static unsigned int
cell_glyph(const struct spin_frame *f, int row, int col, unsigned char *color_out,
	unsigned char rgb_out[3])
{
	static const unsigned char braille_bit[8] = { 0, 3, 1, 4, 2, 5, 6, 7 };
	static const unsigned char braille_thr[8] = { 0, 4, 6, 2, 1, 5, 7, 3 };
	static const unsigned short blocks[16] = {
		0x0020, 0x2598, 0x259D, 0x2580, 0x2596, 0x258C, 0x259E, 0x259B,
		0x2597, 0x259A, 0x2590, 0x259C, 0x2584, 0x2599, 0x259F, 0x2588
	};
	static const unsigned short shades[4] = { 0x2591, 0x2592, 0x2593, 0x2588 };
	bool braille = f->sub_x == 2 && f->sub_y == 4;
	int width = f->cols * f->sub_x;
	int base_x = col * f->sub_x;
	int base_y = row * f->sub_y;
	unsigned int mask = 0;
	unsigned int sum = 0;
	int lit = 0;
	float best = 0.0f;
	float bright;
	int sx;
	int sy;
	int i;

	*color_out = SPIN_EMPTY;
	rgb_out[0] = 0;
	rgb_out[1] = 0;
	rgb_out[2] = 0;
	for (sy = 0; sy < f->sub_y; sy++) {
		for (sx = 0; sx < f->sub_x; sx++) {
			size_t idx = (size_t)(base_y + sy) * (size_t)width + (size_t)(base_x + sx);

			if (f->color[idx] == SPIN_EMPTY)
				continue;
			lit++;
			sum += (unsigned char)f->ch[idx];
			if (braille)
				mask |= 1u << braille_bit[sy * 2 + sx];
			else
				mask |= 1u << (sy * f->sub_x + sx);
			if (f->zbuf[idx] > best) {
				best = f->zbuf[idx];
				*color_out = f->color[idx];
				if (f->color[idx] == SPIN_RGB) {
					rgb_out[0] = f->rgb[idx * 3u + 0u];
					rgb_out[1] = f->rgb[idx * 3u + 1u];
					rgb_out[2] = f->rgb[idx * 3u + 2u];
				}
			}
		}
	}
	if (lit == 0)
		return 0;
	if (f->sub_x == 1 && f->sub_y == 1)
		return f->ch[(size_t)base_y * (size_t)width + (size_t)base_x];

	if (lit < f->sub_x * f->sub_y)
		return braille ? 0x2800u + mask : blocks[mask & 0xFu];

	bright = (float)sum / (float)lit / 255.0f;
	if (!braille)
		return shades[(int)clampf(bright * 4.0f, 0.0f, 3.0f)];
	/* Lifted off zero so the darkest interior still holds a couple of dots and the shape
	   does not develop holes where the light falls away. */
	bright = SPIN_DITHER_FLOOR + (1.0f - SPIN_DITHER_FLOOR) * bright;
	mask = 0;
	for (i = 0; i < 8; i++) {
		if ((float)braille_thr[i] / 8.0f < bright)
			mask |= 1u << braille_bit[i];
	}
	return 0x2800u + (mask != 0 ? mask : 1u);
}

static void
build_obj_palette(const struct shitfetch_settings *settings, const char *os_id,
	const struct sfobj_mesh *mesh, char out[SFOBJ_MAX_COLORS][32])
{
	char logo_pal[9][32];
	bool force_logo = settings->logo_color_spec[0] != '\0';
	size_t i;

	shitfetch_logo_palette(settings, os_id, logo_pal);
	for (i = 0; i < SFOBJ_MAX_COLORS; i++) {
		if (!force_logo && mesh->palette_has_mtl[i])
			snprintf(out[i], 32, "%s", mesh->palette[i]);
		else
			snprintf(out[i], 32, "%s", logo_pal[i % 9u]);
	}
}

static size_t
serialize(const struct spin_frame *f, const char (*palette)[32], size_t palette_count,
	const struct spin_side *side, int side_count, char *out, size_t cap, int rewind_rows)
{
	size_t o = 0;
	int row;

	if (rewind_rows > 1) {
		char seq[32];

		snprintf(seq, sizeof(seq), "\r\033[%dA", rewind_rows - 1);
		buf_puts(out, cap, &o, seq);
	} else if (rewind_rows == 1) {
		buf_put(out, cap, &o, "\r", 1);
	}
	for (row = 0; row < f->rows; row++) {
		unsigned char last = SPIN_EMPTY;
		unsigned char last_rgb[3] = {0, 0, 0};
		int col;

		for (col = 0; col < f->cols; col++) {
			unsigned char c;
			unsigned char rgb[3];
			unsigned int cp = cell_glyph(f, row, col, &c, rgb);

			if (cp == 0 || cp == ' ' || c == SPIN_EMPTY ||
				(c != SPIN_RGB && (size_t)c >= palette_count)) {
				if (last != SPIN_EMPTY) {
					buf_puts(out, cap, &o, "\033[0m");
					last = SPIN_EMPTY;
				}
				buf_put(out, cap, &o, " ", 1);
				continue;
			}
			if (c == SPIN_RGB) {
				if (last != SPIN_RGB || rgb[0] != last_rgb[0] ||
					rgb[1] != last_rgb[1] || rgb[2] != last_rgb[2]) {
					char seq[48];

					snprintf(seq, sizeof(seq), "\033[38;2;%u;%u;%um",
						rgb[0], rgb[1], rgb[2]);
					buf_puts(out, cap, &o, seq);
					last = SPIN_RGB;
					last_rgb[0] = rgb[0];
					last_rgb[1] = rgb[1];
					last_rgb[2] = rgb[2];
				}
			} else if (c != last) {
				char seq[48];

				snprintf(seq, sizeof(seq), "\033[%sm", palette[c]);
				buf_puts(out, cap, &o, seq);
				last = c;
			}
			buf_putcp(out, cap, &o, cp);
		}
		if (last != SPIN_EMPTY)
			buf_puts(out, cap, &o, "\033[0m");
		if (row < side_count && side[row].text[0] != '\0') {
			buf_puts(out, cap, &o, "  ");
			buf_puts(out, cap, &o, side[row].text);
		}
		buf_puts(out, cap, &o, "\033[K");
		if (row + 1 < f->rows)
			buf_put(out, cap, &o, "\n", 1);
	}
	return o;
}

/* Mirrors the right-hand column of shitfetch_render: the user@host header, its dashed
   underline, the info lines verbatim, then the ANSI swatch rows after a blank line. */
static int
build_side(const struct shitfetch_settings *settings, const struct shitfetch_data *data,
	const char *key_color, struct shitfetch_info_line *info, struct spin_side *side, int cap)
{
	char user[128];
	char host[128];
	char dash[256];
	char header_color[32];
	char border_color[32];
	const char *effective_header = key_color;
	const char *effective_border = "38;5;244";
	size_t header_rows = settings->show_header ?
		(settings->template == SHITFETCH_TEMPLATE_MINI ? 1u : 2u) : 0u;
	size_t info_count;
	size_t dash_len;
	size_t i;
	size_t used = 0;
	bool has_colors_entry = false;

	for (i = 0; i < settings->entry_count; i++) {
		if (settings->entries[i].kind == SHITFETCH_ENTRY_COLORS && settings->entries[i].enabled) {
			has_colors_entry = true;
			break;
		}
	}
	if (settings->header_color_spec[0] != '\0' &&
		sfcolor_resolve(settings->header_color_spec, key_color, header_color, sizeof(header_color)))
		effective_header = header_color;
	if (settings->border_color_spec[0] != '\0' &&
		sfcolor_resolve(settings->border_color_spec, key_color, border_color, sizeof(border_color)))
		effective_border = border_color;

	shitfetch_identity(user, sizeof(user), host, sizeof(host));
	dash_len = strlen(user) + 1 + strlen(host);
	if (dash_len >= sizeof(dash))
		dash_len = sizeof(dash) - 1;
	memset(dash, '-', dash_len);
	dash[dash_len] = '\0';

	info_count = shitfetch_build_info_lines(settings, key_color, data, info, SHITFETCH_MAX_INFO_LINES);

	for (i = 0; i < header_rows && used < (size_t)cap; i++) {
		if (i == 0)
			snprintf(side[used].text, sizeof(side[used].text), "\033[1;%sm%s\033[0m@%s",
				effective_header, user, host);
		else
			snprintf(side[used].text, sizeof(side[used].text), "\033[%sm%s\033[0m",
				effective_border, dash);
		used++;
	}
	for (i = 0; i < info_count && used < (size_t)cap; i++)
		snprintf(side[used++].text, sizeof(side[used - 1].text), "%s", info[i].text);

	if (settings->show_ansi && !has_colors_entry) {
		int pass;

		if (used < (size_t)cap)
			side[used++].text[0] = '\0';
		for (pass = 0; pass < 2 && used < (size_t)cap; pass++) {
			char row[SHITFETCH_MAX_LINE];
			size_t o = 0;
			int j;

			for (j = 0; j < 8 && o < sizeof(row); j++)
				o += (size_t)snprintf(row + o, sizeof(row) - o, "\033[%dm   \033[0m",
					(pass == 0 ? 40 : 100) + j);
			snprintf(side[used++].text, sizeof(side[used - 1].text), "%s", row);
		}
	}
	return (int)used;
}

static int
side_width(const struct spin_side *side, int count)
{
	int width = 0;
	int i;

	for (i = 0; i < count; i++) {
		int w = (int)visible_width(side[i].text);

		if (w > width)
			width = w;
	}
	return width;
}

/* Fits the relief box to the current terminal and reallocates the frame plus the output
   buffer. want_cols/want_rows are the size the rotating cloud actually needs, so the box
   does not claim every free column and the info panel stays where the static layout puts
   it. A terminal too narrow to leave a usable relief width loses the panel instead. */
static int
relayout(struct spin_frame *frame, char **out, size_t *out_cap,
	const struct shitfetch_spin *spin, const struct spin_side *side, int side_count,
	int want_cols, int want_rows, int *visible_side)
{
	int tcols;
	int trows;
	int avail;
	int cols;
	int rows;
	int width;
	size_t cap;
	char *buf;

	term_size(&tcols, &trows);
	if (tcols < SPIN_MIN_COLS || trows < SPIN_MIN_ROWS)
		return -1;
	width = side_width(side, side_count);
	avail = width > 0 ? tcols - width - 2 : tcols;
	*visible_side = side_count;
	if (avail < SPIN_MIN_COLS) {
		avail = tcols;
		*visible_side = 0;
	}
	cols = want_cols < avail ? want_cols : avail;
	if (cols < SPIN_MIN_COLS)
		cols = avail < SPIN_MIN_COLS ? avail : SPIN_MIN_COLS;
	if (spin->height > 0) {
		rows = spin->height;
	} else {
		rows = side_count > want_rows ? side_count : want_rows;
		if (rows > trows - 1)
			rows = trows - 1;
	}
	if (rows > trows)
		rows = trows;
	if (rows < SPIN_MIN_ROWS)
		rows = SPIN_MIN_ROWS;
	if (frame_alloc(frame, cols, rows, spin->shade) != 0)
		return -1;
	cap = (size_t)rows * ((size_t)cols * 32u + sizeof(side[0].text) + 32u) + 64u;
	buf = realloc(*out, cap);
	if (buf == NULL)
		return -1;
	*out = buf;
	*out_cap = cap;
	return 0;
}

/* Largest projection scale that still keeps the cloud inside the relief box at its closest
   approach to the camera. Both extents are widened by the Z extent because rotation swaps
   depth into width and height, and by the x/y diagonal when the logo turns in-plane — that
   turn shrinks the scale instead of growing the box, so the relief keeps its place next to
   the info panel; --spin-size is already folded into the box dimensions. */
static float
projection_scale_obj(const struct sfobj_mesh *mesh, int cols, int rows, float cam)
{
	float bound = mesh->radius > 1e-3f ? mesh->radius : 1.0f;
	float front = cam - mesh->radius;
	float fit;

	if (front < 1.0f)
		front = 1.0f;
	fit = fminf((float)cols * 0.5f / bound, (float)rows / bound);
	return front * fit;
}

static float
projection_scale_extents(float ext_x, float ext_y, float ext_z, float radius,
	int cols, int rows, float cam, enum shitfetch_spin_axis axis)
{
	float wide = sqrtf(ext_x * ext_x + ext_z * ext_z);
	float tall = sqrtf(ext_y * ext_y + ext_z * ext_z);
	float front = cam - radius;
	float fit;

	if ((axis & SHITFETCH_SPIN_AXIS_Z) != 0) {
		float diag = sqrtf(ext_x * ext_x + ext_y * ext_y);

		if (diag > wide)
			wide = diag;
		if (diag > tall)
			tall = diag;
	}

	if (wide < 1e-3f)
		wide = 1e-3f;
	if (tall < 1e-3f)
		tall = 1e-3f;
	if (front < 1.0f)
		front = 1.0f;
	fit = fminf((float)cols * 0.5f / wide, (float)rows / tall);
	return front * fit;
}

int
shitfetch_spin_run(const struct shitfetch_settings *settings, struct shitfetch_data *data,
	const char *key_color)
{
	const int side_cap = SHITFETCH_MAX_INFO_LINES + 5;
	struct shitfetch_logo_grid grid;
	struct sfobj_mesh mesh;
	bool use_obj = settings->spin.obj_path[0] != '\0';
	char (*palette)[32] = NULL;
	size_t palette_count = 0;
	struct shitfetch_spin spin;
	struct spin_model model;
	struct spin_frame frame;
	struct shitfetch_info_line *info;
	struct spin_side *side;
	char *out = NULL;
	size_t out_cap = 0;
	int side_count = 0;
	int visible_side = 0;
	int panel_w = 0;
	int want_cols = SPIN_MIN_COLS;
	int want_rows = SPIN_MIN_ROWS;
	long frame_no = 0;
	float angle_x = 0.0f;
	float angle_y = 0.0f;
	float angle_z = 0.0f;
	float ext_x, ext_y, ext_z, radius;
	float cam;
	float k1 = 1.0f;
	double last;
	double tick;
	double target;
	bool ok = true;
	int tcols;
	int trows;

	term_size(&tcols, &trows);
	if (tcols < SPIN_MIN_COLS || trows < SPIN_MIN_ROWS)
		return -1;
	if (key_color == NULL || key_color[0] == '\0')
		key_color = "36";
	memset(&grid, 0, sizeof(grid));
	memset(&mesh, 0, sizeof(mesh));
	memset(&model, 0, sizeof(model));
	memset(&frame, 0, sizeof(frame));
	spin = settings->spin;

	palette = calloc(SFOBJ_MAX_COLORS, sizeof(*palette));
	if (palette == NULL)
		return -1;

	if (use_obj) {
		char obj_err[256];

		if (sfobj_load(settings->spin.obj_path, &mesh, obj_err, sizeof(obj_err)) != 0) {
			fprintf(stderr, "shitfetch: obj: %s\n", obj_err);
			free(palette);
			return -1;
		}
		build_obj_palette(settings, data->os_id, &mesh, palette);
		palette_count = SFOBJ_MAX_COLORS;
		if (spin.shade == SHITFETCH_SPIN_SHADE_AUTO)
			spin.shade = SHITFETCH_SPIN_SHADE_BRAILLE;
		ext_x = mesh.ext_x;
		ext_y = mesh.ext_y;
		ext_z = mesh.ext_z;
		radius = mesh.radius;
	} else {
		if (shitfetch_load_logo_grid(settings, data->os_id, &grid) != 0) {
			free(palette);
			return -1;
		}
		memcpy(palette, grid.palette, sizeof(grid.palette));
		palette_count = 9;
		if (spin.shade == SHITFETCH_SPIN_SHADE_AUTO)
			spin.shade = detect_shade(&grid);
		if (build_model(&grid, &spin, &model) != 0) {
			shitfetch_logo_grid_free(&grid);
			free(palette);
			return -1;
		}
		ext_x = model.ext_x;
		ext_y = model.ext_y;
		ext_z = model.ext_z;
		radius = model.radius;
	}

	info = malloc(SHITFETCH_MAX_INFO_LINES * sizeof(*info));
	side = malloc((size_t)side_cap * sizeof(*side));
	if (info == NULL || side == NULL || !term_enter())
		ok = false;
	if (ok) {
		float wide = sqrtf(ext_x * ext_x + ext_z * ext_z);
		float tall = sqrtf(ext_y * ext_y + ext_z * ext_z);

		side_count = build_side(settings, data, key_color, info, side, side_cap);
		cam = radius * SPIN_CAM_MUL + SPIN_CAM_PAD;
		if (use_obj) {
			want_rows = spin.height > 0 ? spin.height : (side_count > 16 ? side_count : 16);
			want_cols = (int)(2.0f * (float)want_rows * spin.size) + 2;
		} else {
			want_cols = (int)(2.0f * wide * spin.size) + 2;
			want_rows = (int)(tall * spin.size) + 1;
		}
		target = 1.0 / (double)(spin.fps > 0 ? spin.fps : 30);
		last = now_seconds();
		tick = last;
		g_stop = 0;
		g_resized = 1;
		while (!g_stop) {
			double now;
			double dt;
			size_t len;

			if (g_resized) {
				g_resized = 0;
				block_erase();
				if (relayout(&frame, &out, &out_cap, &spin, side, side_count,
					want_cols, want_rows, &visible_side) != 0) {
					ok = false;
					break;
				}
				panel_w = side_width(side, visible_side);
				k1 = use_obj
					? projection_scale_obj(&mesh, frame.cols, frame.rows, cam)
					: projection_scale_extents(ext_x, ext_y, ext_z, radius,
						frame.cols, frame.rows, cam, spin.axis);
			}
			if (use_obj)
				render_mesh_frame(&frame, &mesh, &spin,
					settings->logo_color_spec[0] == '\0' && mesh.has_textures,
					angle_x, angle_y, angle_z, cam, k1);
			else
				render_frame(&frame, &model, &spin, angle_x, angle_y, angle_z, cam, k1);
			len = serialize(&frame, palette, palette_count, side, visible_side, out, out_cap, g_block_rows);
			emit(out, len);
			g_block_rows = frame.rows;
			if (key_pressed())
				break;
			if (spin.frames > 0 && ++frame_no >= spin.frames)
				break;

			now = now_seconds();
			dt = now - last;
			if (dt <= 0.0 || dt > 0.25)
				dt = target;
			last = now;
			if (now - tick >= 1.0) {
				int prev_side = side_count;

				tick = now;
				shitfetch_refresh_live(settings, data);
				side_count = build_side(settings, data, key_color, info, side, side_cap);
				/* A longer uptime or a wider memory reading steals a column from the
				   relief, so the box has to be measured again. */
				if (side_count != prev_side || side_width(side, visible_side) != panel_w)
					g_resized = 1;
			}
			if ((spin.axis & SHITFETCH_SPIN_AXIS_X) != 0)
				angle_x = fmodf(angle_x + spin.speed * (float)dt, 6.283185307f);
			if ((spin.axis & SHITFETCH_SPIN_AXIS_Y) != 0)
				angle_y = fmodf(angle_y + spin.speed * (float)dt, 6.283185307f);
			if ((spin.axis & SHITFETCH_SPIN_AXIS_Z) != 0)
				angle_z = fmodf(angle_z + spin.speed * (float)dt, 6.283185307f);
			sleep_seconds(last + target - now_seconds());
		}
		if (use_obj) {
			g_last_obj_angle_valid = true;
			g_last_obj_ax = angle_x;
			g_last_obj_ay = angle_y;
			g_last_obj_az = angle_z;
			g_last_obj_cols = frame.cols;
			g_last_obj_rows = frame.rows;
			if (ok && g_block_rows > 0)
				g_keep_frame = true;
		}
	}
	term_leave();
	frame_free(&frame);
	free(out);
	free(model.points);
	sfobj_free(&mesh);
	free(info);
	free(side);
	free(palette);
	shitfetch_logo_grid_free(&grid);
	return ok ? 0 : -1;
}

size_t
shitfetch_spin_load_obj_logo(const struct shitfetch_settings *settings,
	const char *os_id, size_t info_rows,
	struct shitfetch_logo_line *lines, size_t cap,
	char *err, size_t err_cap)
{
	struct sfobj_mesh mesh;
	struct shitfetch_spin spin;
	struct spin_frame frame;
	char (*palette)[32];
	float angle_x = 0.30f;
	float angle_y = 0.55f;
	float angle_z = 0.0f;
	float cam, k1;
	int rows, cols;
	int r, c;
	size_t out_rows = 0;

	if (cap == 0 || settings->spin.obj_path[0] == '\0')
		return 0;
	if (sfobj_load(settings->spin.obj_path, &mesh, err, err_cap) != 0)
		return 0;
	palette = calloc(SFOBJ_MAX_COLORS, sizeof(*palette));
	if (palette == NULL) {
		sfobj_free(&mesh);
		return 0;
	}

	spin = settings->spin;
	if (spin.shade == SHITFETCH_SPIN_SHADE_AUTO)
		spin.shade = SHITFETCH_SPIN_SHADE_BRAILLE;
	build_obj_palette(settings, os_id, &mesh, palette);

	if (g_last_obj_angle_valid && g_last_obj_cols > 0 && g_last_obj_rows > 0) {
		angle_x = g_last_obj_ax;
		angle_y = g_last_obj_ay;
		angle_z = g_last_obj_az;
		cols = g_last_obj_cols;
		rows = g_last_obj_rows;
	} else {
		if (spin.height > 0) {
			rows = spin.height;
		} else {
			rows = info_rows > 16 ? (int)info_rows : 16;
			if (rows > 36)
				rows = 36;
		}
		cols = (int)(2.0f * (float)rows * spin.size) + 2;
	}
	if ((size_t)rows > cap)
		rows = (int)cap;
	if (rows < SPIN_MIN_ROWS)
		rows = SPIN_MIN_ROWS;
	if (cols < SPIN_MIN_COLS)
		cols = SPIN_MIN_COLS;
	if (cols > SHITFETCH_MAX_LOGO_COLS)
		cols = SHITFETCH_MAX_LOGO_COLS;

	memset(&frame, 0, sizeof(frame));
	if (frame_alloc(&frame, cols, rows, spin.shade) != 0) {
		free(palette);
		sfobj_free(&mesh);
		return 0;
	}

	cam = mesh.radius * SPIN_CAM_MUL + SPIN_CAM_PAD;
	k1 = projection_scale_obj(&mesh, frame.cols, frame.rows, cam);
	render_mesh_frame(&frame, &mesh, &spin,
		settings->logo_color_spec[0] == '\0' && mesh.has_textures,
		angle_x, angle_y, angle_z, cam, k1);

	for (r = 0; r < frame.rows && out_rows < cap; r++) {
		char *dst = lines[out_rows].text;
		size_t dst_cap = sizeof(lines[out_rows].text);
		size_t o = 0;
		unsigned char last = SPIN_EMPTY;
		unsigned char last_rgb[3] = {0, 0, 0};

		for (c = 0; c < frame.cols; c++) {
			unsigned char col_idx;
			unsigned char rgb[3];
			unsigned int cp = cell_glyph(&frame, r, c, &col_idx, rgb);

			if (cp == 0 || cp == ' ' || col_idx == SPIN_EMPTY) {
				if (last != SPIN_EMPTY) {
					buf_puts(dst, dst_cap - 1, &o, "\033[0m");
					last = SPIN_EMPTY;
				}
				buf_put(dst, dst_cap - 1, &o, " ", 1);
				continue;
			}
			if (col_idx == SPIN_RGB) {
				if (last != SPIN_RGB || rgb[0] != last_rgb[0] ||
					rgb[1] != last_rgb[1] || rgb[2] != last_rgb[2]) {
					char seq[48];

					snprintf(seq, sizeof(seq), "\033[38;2;%u;%u;%um",
						rgb[0], rgb[1], rgb[2]);
					buf_puts(dst, dst_cap - 1, &o, seq);
					last = SPIN_RGB;
					last_rgb[0] = rgb[0];
					last_rgb[1] = rgb[1];
					last_rgb[2] = rgb[2];
				}
			} else if (col_idx != last) {
				char seq[48];

				snprintf(seq, sizeof(seq), "\033[%sm", palette[col_idx]);
				buf_puts(dst, dst_cap - 1, &o, seq);
				last = col_idx;
			}
			buf_putcp(dst, dst_cap - 1, &o, cp);
		}
		if (last != SPIN_EMPTY)
			buf_puts(dst, dst_cap - 1, &o, "\033[0m");
		dst[o] = '\0';
		lines[out_rows].visible_len = (size_t)frame.cols;
		out_rows++;
	}

	frame_free(&frame);
	free(palette);
	sfobj_free(&mesh);
	return out_rows;
}
