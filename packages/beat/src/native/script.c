/* A Lua state for a visualizer that came with a skin, which is a program of a stranger's. It has an allocator with an
 * end to it and a clock that is looked at every so many instructions, and everything it can reach is what
 * `script.lua` beside the player put there. What it draws is written down here and drawn by beat afterwards, so that
 * nothing of beat's is ever called by it. */
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#define EXPORT __declspec(dllexport)
static double now_ms(void) {
	LARGE_INTEGER count, rate;
	QueryPerformanceCounter(&count);
	QueryPerformanceFrequency(&rate);
	return (double)count.QuadPart * 1000.0 / (double)rate.QuadPart;
}
#else
#include <time.h>
#define EXPORT __attribute__((visibility("default")))
static double now_ms(void) {
	struct timespec at;
	clock_gettime(CLOCK_MONOTONIC, &at);
	return (double)at.tv_sec * 1000.0 + (double)at.tv_nsec / 1e6;
}
#endif

typedef struct lua_State lua_State;
typedef struct lua_Debug lua_Debug;
typedef int (*lua_CFunction)(lua_State*);
typedef void (*lua_Hook)(lua_State*, lua_Debug*);
typedef void* (*lua_Alloc)(void*, void*, size_t, size_t);

#define LUA_MASKCOUNT 8
#define LUA_TBOOLEAN 1
#define LUA_TNUMBER 3
#define LUA_TSTRING 4
#define LUA_TTABLE 5
#define LUA_TFUNCTION 6
#define LUA_GLOBALSINDEX (-10002)

/* Lua is in the program that loads this, which says where: a library can't be linked with it everywhere. */
typedef struct script_api {
	lua_State* (*newstate)(void);
	lua_Alloc (*getallocf)(lua_State*, void**);
	void (*setallocf)(lua_State*, lua_Alloc, void*);
	void (*close)(lua_State*);
	void (*openlibs)(lua_State*);
	int (*setmode)(lua_State*, int, int);
	int (*sethook)(lua_State*, lua_Hook, int, int);
	int (*cpcall)(lua_State*, lua_CFunction, void*);
	int (*pcall)(lua_State*, int, int, int);
	int (*loadbufferx)(lua_State*, const char*, size_t, const char*, const char*);
	int (*error)(lua_State*);
	int (*gettop)(lua_State*);
	void (*settop)(lua_State*, int);
	void (*pushvalue)(lua_State*, int);
	int (*type)(lua_State*, int);
	double (*tonumber)(lua_State*, int);
	int (*toboolean)(lua_State*, int);
	const char* (*tolstring)(lua_State*, int, size_t*);
	void* (*touserdata)(lua_State*, int);
	size_t (*objlen)(lua_State*, int);
	void (*pushnumber)(lua_State*, double);
	void (*pushboolean)(lua_State*, int);
	void (*pushlstring)(lua_State*, const char*, size_t);
	void (*pushcclosure)(lua_State*, lua_CFunction, int);
	void (*pushlightuserdata)(lua_State*, void*);
	void (*createtable)(lua_State*, int, int);
	void (*getfield)(lua_State*, int, const char*);
	void (*setfield)(lua_State*, int, const char*);
	void (*rawgeti)(lua_State*, int, int);
	void (*rawseti)(lua_State*, int, int);
	int (*setfenv)(lua_State*, int);
} script_api;

#ifdef __wasm__
/* In a browser it is all one program, where they are found by their names. */
extern lua_State* luaL_newstate(void);
extern lua_Alloc lua_getallocf(lua_State*, void**);
extern void lua_setallocf(lua_State*, lua_Alloc, void*);
extern void lua_close(lua_State*);
extern void luaL_openlibs(lua_State*);
extern int luaJIT_setmode(lua_State*, int, int);
extern int lua_sethook(lua_State*, lua_Hook, int, int);
extern int lua_cpcall(lua_State*, lua_CFunction, void*);
extern int lua_pcall(lua_State*, int, int, int);
extern int luaL_loadbufferx(lua_State*, const char*, size_t, const char*, const char*);
extern int lua_error(lua_State*);
extern int lua_gettop(lua_State*);
extern void lua_settop(lua_State*, int);
extern void lua_pushvalue(lua_State*, int);
extern int lua_type(lua_State*, int);
extern double lua_tonumber(lua_State*, int);
extern int lua_toboolean(lua_State*, int);
extern const char* lua_tolstring(lua_State*, int, size_t*);
extern void* lua_touserdata(lua_State*, int);
extern size_t lua_objlen(lua_State*, int);
extern void lua_pushnumber(lua_State*, double);
extern void lua_pushboolean(lua_State*, int);
extern void lua_pushlstring(lua_State*, const char*, size_t);
extern void lua_pushcclosure(lua_State*, lua_CFunction, int);
extern void lua_pushlightuserdata(lua_State*, void*);
extern void lua_createtable(lua_State*, int, int);
extern void lua_getfield(lua_State*, int, const char*);
extern void lua_setfield(lua_State*, int, const char*);
extern void lua_rawgeti(lua_State*, int, int);
extern void lua_rawseti(lua_State*, int, int);
extern int lua_setfenv(lua_State*, int);
static const script_api HERE = {
	luaL_newstate, lua_getallocf, lua_setallocf, lua_close, luaL_openlibs, luaJIT_setmode, lua_sethook, lua_cpcall, lua_pcall, luaL_loadbufferx, lua_error, lua_gettop, lua_settop, lua_pushvalue, lua_type, lua_tonumber, lua_toboolean, lua_tolstring, lua_touserdata, lua_objlen, lua_pushnumber, lua_pushboolean, lua_pushlstring, lua_pushcclosure, lua_pushlightuserdata, lua_createtable, lua_getfield, lua_setfield, lua_rawgeti, lua_rawseti, lua_setfenv
};
#endif

static script_api A;

enum { SHAPE_RECT, SHAPE_QUAD, SHAPE_COVER, SHAPE_PICTURE, SHAPE_TEXT, SHAPE_PANEL };
enum { BANDS = 48, SPECTRUM = 256, WAVE = 512, MOST_SHAPES = 16384, MOST_TEXT = 256, SAID = 2048, MOST_PICTURES = 32, MOST_NAME = 96, MOST_WRITTEN = 65536, MOST_LINE = 2048 };
enum { WANTS_MOUSE = 1, WANTS_FRAMES = 2, WANTS_LIBRARY = 4, WANTS_CURSOR = 8, MOST_SOUNDS = 8, MOST_ZONES = 512, MOST_ACTION = 16 };

typedef struct script_shape {
	float at[8];
	float radius;
	uint32_t color;
	int32_t kind;
	int32_t of; /* Which picture, which font, or whose cover */
	int32_t from, length; /* Where what is written is among all of it */
	float part[4]; /* Of a cover that is not a box: how much of it */
} script_shape;

/* Where something can be pressed, and what that does. */
typedef struct script_zone {
	double x, y, width, height, value;
	int32_t hasValue;
	char action[MOST_ACTION];
} script_zone;

/* What a frame is drawn from. */
typedef struct script_frame {
	double width, height, scale, time, dt, position, duration;
	double left, top, right, bottom; /* What shows of it, from its own corner */
	int32_t playing, hasCover, place;
	double bands[BANDS];
	const double* power; /* Of each bin, or nothing */
	double powerScale;
	const float* ring; /* What was heard, or nothing */
	int32_t ringMask;
	double heard;
	uint32_t colors[8];
	double mouseX, mouseY, originX, originY;
	int32_t mouseDown, mouseInside;
	double scrolled;
	const char* key; /* The one pressed since the last, or nothing */
} script_frame;

typedef struct script_state {
	lua_State* L;
	ptrdiff_t used, most;
	lua_Alloc allocate; /* Of Lua itself. */
	void* allocator;
	double deadline;
	int late, slow; /* Over its time in this frame, and how many in a row were. */
	int count;
	script_shape* shapes;
	const script_frame* frame;
	char pictures[MOST_PICTURES][MOST_NAME]; /* The names of those it has drawn so far */
	int pictureCount;
	char written[MOST_WRITTEN];
	int writtenLength;
	int wants;
	double rate;
	int sounds[MOST_SOUNDS];
	double volumes[MOST_SOUNDS];
	int soundCount;
	script_zone zones[MOST_ZONES];
	int zoneCount, enter, tracksOf, tracksHas;
	double field[5]; /* Where one types, and how large */
	int hasField;
	char hint[64];
	double bassAverage, beat, beatAt;
	const char* text;
	size_t textLength;
	const char* name;
	char error[512];
	char said[SAID];
	int saidLength;
} script_state;

static const char* COLOR_NAMES[8] = { "accent", "text", "muted", "bg", "surface", "border", "cover", "faint" };

static const char* PLACES[] = { "bar", "player", "widget", "background", "overlay", "playing", "loading", "play", "pause", "cover", "stage" };
enum { PLACE_COUNT = sizeof(PLACES) / sizeof(PLACES[0]) };

/* Counts what Lua's own allocator gives. malloc() is no use to it on ARM, where its addresses can be too high for
 * Lua. What the state was made of isn't counted, so there can be less than nothing. */
static void* allocate(void* data, void* old, size_t from, size_t to) {
	script_state* s = data;
	ptrdiff_t more = (ptrdiff_t)to - (ptrdiff_t)from;
	void* made;
	if (more > 0 && s->used + more > s->most) return NULL;
	made = s->allocate(s->allocator, old, from, to);
	if (made != NULL || to == 0) s->used += more;
	return made;
}

/* One state draws at a time, on the one thread that draws. */
static script_state* S;

static int fail(lua_State* L, const char* why) {
	A.pushlstring(L, why, strlen(why));
	return A.error(L);
}

static void look(lua_State* L, lua_Debug* at) {
	(void)at;
	if (!S->late && now_ms() < S->deadline) return;
	/* From here on every instruction fails, so that one that catches errors can't go on either. */
	S->late = 1;
	A.sethook(L, look, LUA_MASKCOUNT, 1);
	fail(L, "takes too long");
}

/* Colors are numbers, 0xrrggbbaa, or strings as in a skin. */

static uint32_t pack(double r, double g, double b, double a) {
	double c[4] = { r, g, b, a };
	uint32_t out = 0;
	int i;
	for (i = 0; i < 4; i++) {
		double v = c[i] > 0 ? c[i] : 0; /* And nought for what is no number */
		out = out << 8 | (uint32_t)((v < 1 ? v : 1) * 255.0 + 0.5);
	}
	return out;
}

static double number(lua_State* L, int at, double otherwise) {
	double value;
	if (A.type(L, at) != LUA_TNUMBER) return otherwise;
	value = A.tonumber(L, at);
	/* Far from the screen is as good as endless, and endless is nothing to reckon with. */
	if (!(value == value)) return otherwise;
	return value > 1e7 ? 1e7 : value < -1e7 ? -1e7 : value;
}

static int digit(char c) {
	return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
}

static uint32_t color(lua_State* L, int at) {
	int type = A.type(L, at);
	if (type == LUA_TNUMBER) {
		double value = A.tonumber(L, at);
		return value >= 0 && value <= 4294967295.0 ? (uint32_t)value : 0xffffffffu;
	}
	if (type == LUA_TSTRING) {
		size_t length, i;
		uint32_t out = 0;
		const char* text = A.tolstring(L, at, &length);
		if (text[0] != '#' || (length != 7 && length != 9)) fail(L, "a color is written as \"#rrggbb\" or \"#rrggbbaa\"");
		for (i = 1; i < length; i++) {
			int d = digit(text[i]);
			if (d < 0) fail(L, "a color is written as \"#rrggbb\" or \"#rrggbbaa\"");
			out = out << 4 | (uint32_t)d;
		}
		return length == 7 ? out << 8 | 0xff : out;
	}
	if (type > 0) fail(L, "a color is a number or a string");
	return S->frame != NULL ? S->frame->colors[0] : 0xffffffffu;
}

static uint32_t faded(uint32_t c, double by) {
	double a = (c & 0xff) * (by > 0 ? by < 1 ? by : 1 : 0);
	return (c & 0xffffff00u) | (uint32_t)(a + 0.5);
}

static uint32_t mixed(uint32_t from, uint32_t to, double at) {
	uint32_t out = 0;
	int shift;
	at = at > 0 ? at < 1 ? at : 1 : 0;
	for (shift = 24; shift >= 0; shift -= 8) {
		double a = from >> shift & 0xff, b = to >> shift & 0xff;
		out |= (uint32_t)(a + (b - a) * at + 0.5) << shift;
	}
	return out;
}

static int l_rgb(lua_State* L) {
	A.pushnumber(L, pack(number(L, 1, 0), number(L, 2, 0), number(L, 3, 0), number(L, 4, 1)));
	return 1;
}

static int l_hsv(lua_State* L) {
	double h = number(L, 1, 0), s = number(L, 2, 1), v = number(L, 3, 1), c[3];
	int i;
	h -= floor(h);
	for (i = 0; i < 3; i++) {
		double k = fmod((i == 0 ? 5 : i == 1 ? 3 : 1) + h * 6, 6), f = k < 4 - k ? k : 4 - k;
		c[i] = v - v * s * (f < 0 ? 0 : f > 1 ? 1 : f);
	}
	A.pushnumber(L, pack(c[0], c[1], c[2], number(L, 4, 1)));
	return 1;
}

static int l_fade(lua_State* L) {
	A.pushnumber(L, faded(color(L, 1), number(L, 2, 1)));
	return 1;
}

static int l_mix(lua_State* L) {
	A.pushnumber(L, mixed(color(L, 1), color(L, 2), number(L, 3, 0.5)));
	return 1;
}

/* Shapes */

static script_shape* shape(int kind, uint32_t c) {
	script_shape* made;
	if (S->frame == NULL || S->count >= MOST_SHAPES || (c & 0xff) == 0) return NULL;
	made = &S->shapes[S->count++];
	made->kind = kind;
	made->color = c;
	made->radius = 0;
	return made;
}

static void rect(double x, double y, double w, double h, uint32_t c, double radius) {
	const script_frame* f = S->frame;
	script_shape* made;
	if (w < 0) { x += w; w = -w; }
	if (h < 0) { y += h; h = -h; }
	if (f == NULL || w == 0 || h == 0 || x >= f->right || y >= f->bottom || x + w <= f->left || y + h <= f->top) return;
	made = shape(SHAPE_RECT, c);
	if (made == NULL) return;
	made->at[0] = (float)x, made->at[1] = (float)y, made->at[2] = (float)w, made->at[3] = (float)h;
	if (radius > w / 2) radius = w / 2;
	if (radius > h / 2) radius = h / 2;
	made->radius = radius > 0 ? (float)radius : 0;
}

/* A shape of any corners that bulges nowhere inwards, with what is outside taken off. */
static void polygon(double (*p)[2], int count, uint32_t c) {
	const script_frame* f = S->frame;
	double other[2][24][2], (*from)[2] = other[0], (*to)[2] = other[1];
	double left = 1e9, right = -1e9, top = 1e9, bottom = -1e9, edges[4];
	int i, side;
	if (f == NULL || count < 3 || count > 16) return;
	for (i = 0; i < count; i++) {
		double x = p[i][0], y = p[i][1];
		from[i][0] = x, from[i][1] = y;
		left = x < left ? x : left, right = x > right ? x : right, top = y < top ? y : top, bottom = y > bottom ? y : bottom;
	}
	if (left >= f->right || right <= f->left || top >= f->bottom || bottom <= f->top) return;
	edges[0] = f->left, edges[1] = f->right, edges[2] = f->top, edges[3] = f->bottom;
	if (left < f->left || right > f->right || top < f->top || bottom > f->bottom) {
		for (side = 0; side < 4 && count >= 3; side++) {
			int axis = side / 2, out = 0;
			double edge = edges[side], sign = side % 2 == 0 ? 1 : -1;
			double (*swap)[2];
			for (i = 0; i < count; i++) {
				double *a = from[i], *b = from[(i + 1) % count];
				double da = (a[axis] - edge) * sign, db = (b[axis] - edge) * sign;
				if (da >= 0) { to[out][0] = a[0], to[out][1] = a[1]; out++; }
				if ((da >= 0) != (db >= 0)) {
					double k = da / (da - db);
					to[out][0] = a[0] + (b[0] - a[0]) * k, to[out][1] = a[1] + (b[1] - a[1]) * k;
					out++;
				}
			}
			count = out, swap = from, from = to, to = swap;
		}
	}
	for (i = 1; i + 1 < count; i += 2) {
		int last = i + 2 < count ? i + 2 : i + 1, k;
		int corners[4];
		script_shape* made = shape(SHAPE_QUAD, c);
		if (made == NULL) return;
		corners[0] = 0, corners[1] = i, corners[2] = i + 1, corners[3] = last;
		for (k = 0; k < 4; k++) made->at[k * 2] = (float)from[corners[k]][0], made->at[k * 2 + 1] = (float)from[corners[k]][1];
	}
}

/* Edges that go across pixels are soft: less of the color on either side of a line that is a little thinner. */
static void line(double x1, double y1, double x2, double y2, double thick, uint32_t c) {
	double dx = x2 - x1, dy = y2 - y1, length = sqrt(dx * dx + dy * dy), nx, ny, half, soft = 0.6, p[4][2];
	int side;
	if (!(length > 0) || !(thick > 0)) return;
	nx = -dy / length, ny = dx / length;
	if (dx == 0 || dy == 0) {
		rect(dx == 0 ? x1 - thick / 2 : x1, dy == 0 ? y1 - thick / 2 : y1, dx == 0 ? thick : dx, dy == 0 ? thick : dy, c, 0);
		return;
	}
	half = thick / 2 - soft / 2;
	if (half < 0.15) half = 0.15;
	p[0][0] = x1 + nx * half, p[0][1] = y1 + ny * half, p[1][0] = x2 + nx * half, p[1][1] = y2 + ny * half;
	p[2][0] = x2 - nx * half, p[2][1] = y2 - ny * half, p[3][0] = x1 - nx * half, p[3][1] = y1 - ny * half;
	polygon(p, 4, c);
	for (side = -1; side <= 1; side += 2) {
		double in = half * side, past = (half + soft) * side;
		p[0][0] = x1 + nx * in, p[0][1] = y1 + ny * in, p[1][0] = x2 + nx * in, p[1][1] = y2 + ny * in;
		p[2][0] = x2 + nx * past, p[2][1] = y2 + ny * past, p[3][0] = x1 + nx * past, p[3][1] = y1 + ny * past;
		polygon(p, 4, faded(c, 0.4));
	}
}

static int l_rect(lua_State* L) {
	rect(number(L, 1, 0), number(L, 2, 0), number(L, 3, 0), number(L, 4, 0), color(L, 5), number(L, 6, 0));
	return 0;
}

static int l_circle(lua_State* L) {
	double x = number(L, 1, 0), y = number(L, 2, 0), r = number(L, 3, 0);
	if (r > 0) rect(x - r, y - r, r * 2, r * 2, color(L, 4), r);
	return 0;
}

static int l_line(lua_State* L) {
	line(number(L, 1, 0), number(L, 2, 0), number(L, 3, 0), number(L, 4, 0), number(L, 5, 1), color(L, 6));
	return 0;
}

/* A part of a circle's edge, from one angle to another: 0 is to the right, and a whole turn is 2 * math.pi. */
static int l_arc(lua_State* L) {
	double x = number(L, 1, 0), y = number(L, 2, 0), r = number(L, 3, 0), from = number(L, 4, 0), to = number(L, 5, 6.283185307), thick = number(L, 6, 1);
	uint32_t c = color(L, 7);
	double turn = to - from, half = thick / 2, p[4][2];
	int i, steps = (int)(fabs(turn) * sqrt(r > 0 ? r : 0) * 1.2) + 1;
	if (r <= 0 || thick <= 0) return 0;
	if (fabs(turn) > 6.283185308) turn = turn > 0 ? 6.283185307 : -6.283185307;
	if (steps > 256) steps = 256;
	for (i = 0; i < steps; i++) {
		double a = from + turn * i / steps, b = from + turn * (i + 1) / steps;
		double ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b);
		p[0][0] = x + ca * (r - half), p[0][1] = y + sa * (r - half), p[1][0] = x + ca * (r + half), p[1][1] = y + sa * (r + half);
		p[2][0] = x + cb * (r + half), p[2][1] = y + sb * (r + half), p[3][0] = x + cb * (r - half), p[3][1] = y + sb * (r - half);
		polygon(p, 4, c);
	}
	return 0;
}

/* x1, y1, x2, y2, x3, y3[, x4, y4], color */
static int l_triangle(lua_State* L) {
	double p[3][2];
	int i;
	for (i = 0; i < 6; i++) p[i / 2][i % 2] = number(L, i + 1, 0);
	polygon(p, 3, color(L, 7));
	return 0;
}

static int l_quad(lua_State* L) {
	double p[4][2];
	int i;
	for (i = 0; i < 8; i++) p[i / 2][i % 2] = number(L, i + 1, 0);
	polygon(p, 4, color(L, 9));
	return 0;
}

static int l_gradient(lua_State* L) {
	double x = number(L, 1, 0), y = number(L, 2, 0), w = number(L, 3, 0), h = number(L, 4, 0);
	uint32_t from = color(L, 5), to = color(L, 6);
	int across = A.toboolean(L, 7), i, steps = (int)((across ? w : h) / 2) + 1;
	if (w <= 0 || h <= 0) return 0;
	if (steps > 48) steps = 48;
	for (i = 0; i < steps; i++) {
		/* On whole pixels, or a line shows between two. */
		double size = across ? w : h, a = floor(size * i / steps + 0.5), b = floor(size * (i + 1) / steps + 0.5);
		uint32_t c = mixed(from, to, steps > 1 ? (double)i / (steps - 1) : 0);
		if (across) rect(x + a, y, b - a, h, c, 0); else rect(x, y + a, w, b - a, c, 0);
	}
	return 0;
}

/* Letters of five by seven squares, a column each with its top in the lowest bit, from the space up. */
static const unsigned char LETTERS[95][5] = {
	{0,0,0,0,0},{0,0,95,0,0},{0,7,0,7,0},{20,127,20,127,20},{36,42,127,42,18},{35,19,8,100,98},{54,73,86,32,80},{0,8,7,3,0},
	{0,28,34,65,0},{0,65,34,28,0},{42,28,127,28,42},{8,8,62,8,8},{0,128,112,48,0},{8,8,8,8,8},{0,0,96,96,0},{32,16,8,4,2},
	{62,81,73,69,62},{0,66,127,64,0},{114,73,73,73,70},{33,65,73,77,51},{24,20,18,127,16},{39,69,69,69,57},{60,74,73,73,49},{65,33,17,9,7},
	{54,73,73,73,54},{70,73,73,41,30},{0,0,20,0,0},{0,64,52,0,0},{0,8,20,34,65},{20,20,20,20,20},{0,65,34,20,8},{2,1,89,9,6},
	{62,65,93,89,78},{124,18,17,18,124},{127,73,73,73,54},{62,65,65,65,34},{127,65,65,65,62},{127,73,73,73,65},{127,9,9,9,1},{62,65,65,81,115},
	{127,8,8,8,127},{0,65,127,65,0},{32,64,65,63,1},{127,8,20,34,65},{127,64,64,64,64},{127,2,28,2,127},{127,4,8,16,127},{62,65,65,65,62},
	{127,9,9,9,6},{62,65,81,33,94},{127,9,25,41,70},{38,73,73,73,50},{3,1,127,1,3},{63,64,64,64,63},{31,32,64,32,31},{63,64,56,64,63},
	{99,20,8,20,99},{3,4,120,4,3},{97,89,73,77,67},{0,127,65,65,65},{2,4,8,16,32},{0,65,65,65,127},{4,2,1,2,4},{64,64,64,64,64},
	{0,3,7,8,0},{32,84,84,120,64},{127,40,68,68,56},{56,68,68,68,40},{56,68,68,40,127},{56,84,84,84,24},{0,8,126,9,2},{24,164,164,156,120},
	{127,8,4,4,120},{0,68,125,64,0},{32,64,64,61,0},{127,16,40,68,0},{0,65,127,64,0},{124,4,120,4,120},{124,8,4,4,120},{56,68,68,68,56},
	{252,24,36,36,24},{24,36,36,24,252},{124,8,4,4,8},{72,84,84,84,36},{4,4,63,68,36},{60,64,64,32,124},{28,32,64,32,28},{60,64,48,64,60},
	{68,40,16,40,68},{76,144,144,144,124},{68,100,84,76,68},{0,8,54,65,0},{0,0,119,0,0},{0,65,54,8,0},{2,1,2,4,2}
};

/* text, x, y, size of a square, color; says how wide it came to be */
static int l_text(lua_State* L) {
	size_t length, i;
	double x, y, size;
	uint32_t c;
	const char* text;
	int at = 0;
	if (A.type(L, 1) != LUA_TSTRING && A.type(L, 1) != LUA_TNUMBER) return fail(L, "text(what, x, y, size, color) is told what to write first");
	text = A.tolstring(L, 1, &length);
	x = number(L, 2, 0), y = number(L, 3, 0), size = number(L, 4, 2), c = color(L, 5);
	for (i = 0; i < length && at < MOST_TEXT; i++) {
		unsigned char letter = (unsigned char)text[i];
		int column, row;
		if ((letter & 0xc0) == 0x80) continue; /* The rest of a letter it doesn't have */
		if (letter < 32 || letter > 126) letter = '?';
		for (column = 0; column < 5; column++) {
			int bits = LETTERS[letter - 32][column];
			for (row = 0; row < 8; row++) {
				int start = row;
				if (!(bits >> row & 1)) continue;
				while (row < 7 && bits >> (row + 1) & 1) row++;
				rect(x + (at * 6 + column) * size, y + start * size, size, (row - start + 1) * size, c, 0);
			}
		}
		at++;
	}
	A.pushnumber(L, at > 0 ? (at * 6 - 1) * size : 0);
	return 1;
}

/* The number of a name, which is a picture's or a font's. */
static int named(const char* name, size_t length) {
	int at;
	if (length == 0 || length >= MOST_NAME) return -1;
	for (at = 0; at < S->pictureCount; at++) if (strcmp(S->pictures[at], name) == 0) return at;
	if (at == MOST_PICTURES) return -1;
	memcpy(S->pictures[at], name, length + 1);
	S->pictureCount++;
	return at;
}

static double clamp(double value) { return value > 0 ? value < 1 ? value : 1 : 0; }

/* A box with a picture in it: x, y, width, height, strength, radius, and the part of it to draw, from 0 to 1. */
static script_shape* pictured(lua_State* L, int first, int kind, int of) {
	double x = number(L, first, 0), y = number(L, first + 1, 0), w = number(L, first + 2, 0), h = number(L, first + 3, w), strength = clamp(number(L, first + 4, 1)), radius = number(L, first + 5, 0);
	script_shape* made;
	int i;
	if (S->frame == NULL || !(w > 0) || !(h > 0) || strength <= 0) return NULL;
	made = shape(kind, 0xffffff00u | (uint32_t)(strength * 255 + 0.5));
	if (made == NULL) return NULL;
	made->of = of;
	made->at[0] = (float)x, made->at[1] = (float)y, made->at[2] = (float)w, made->at[3] = (float)h;
	made->radius = radius > 0 ? (float)(radius < w / 2 ? radius < h / 2 ? radius : h / 2 : w / 2) : 0;
	for (i = 0; i < 4; i++) made->at[4 + i] = (float)clamp(number(L, first + 6 + i, i < 2 ? 0 : 1));
	return made;
}

/* cover(x, y, width, height, strength, radius, left, top, right, bottom, album) */
static int l_cover(lua_State* L) {
	int album = (int)number(L, 11, 0), has = S->frame != NULL && (S->frame->hasCover || album > 0);
	if (has) pictured(L, 1, SHAPE_COVER, album);
	A.pushboolean(L, has);
	return 1;
}

/* panel(x1, y1, x2, y2, x3, y3, x4, y4, album, strength, shade, left, top, right, bottom): a cover with its corners anywhere,
 * which is what one that is seen from the side is. The corners go round from the upper left. */
static int l_panel(lua_State* L) {
	int album = (int)number(L, 9, 0), has = S->frame != NULL && (S->frame->hasCover || album > 0), i;
	double strength = clamp(number(L, 10, 1)), shade = clamp(number(L, 11, 1));
	const script_frame* f = S->frame;
	float at[8], left = 1e9f, right = -1e9f, top = 1e9f, bottom = -1e9f;
	script_shape* made;
	A.pushboolean(L, has);
	if (!has || strength <= 0) return 1;
	for (i = 0; i < 8; i++) at[i] = (float)number(L, i + 1, 0);
	for (i = 0; i < 8; i += 2) {
		left = at[i] < left ? at[i] : left, right = at[i] > right ? at[i] : right;
		top = at[i + 1] < top ? at[i + 1] : top, bottom = at[i + 1] > bottom ? at[i + 1] : bottom;
	}
	if (!(left < f->right && right > f->left && top < f->bottom && bottom > f->top)) return 1;
	i = (int)(shade * 255 + 0.5);
	made = shape(SHAPE_PANEL, (uint32_t)i << 24 | (uint32_t)i << 16 | (uint32_t)i << 8 | (uint32_t)(strength * 255 + 0.5));
	if (made == NULL) return 1;
	made->of = album;
	memcpy(made->at, at, sizeof(at));
	for (i = 0; i < 4; i++) made->part[i] = (float)clamp(number(L, 12 + i, i < 2 ? 0 : 1));
	return 1;
}

/* picture(file, x, y, width, height, strength, radius, left, top, right, bottom) */
static int l_picture(lua_State* L) {
	size_t length = 0;
	const char* name = A.type(L, 1) == LUA_TSTRING ? A.tolstring(L, 1, &length) : NULL;
	int of = name != NULL ? named(name, length) : -1;
	if (of >= 0) pictured(L, 2, SHAPE_PICTURE, of);
	return 0;
}

/* write(what, x, y, size, color, align, font, room): in the skin's font, or another of its own. */
static int l_write(lua_State* L) {
	size_t length = 0, fontLength = 0, alignLength = 0;
	const char *what, *font, *align;
	double size = number(L, 4, 16), room = number(L, 8, 0);
	script_shape* made;
	int of = -1;
	if (A.type(L, 1) != LUA_TSTRING && A.type(L, 1) != LUA_TNUMBER) return fail(L, "write(what, x, y, size, color, align, font, room) is told what to write first");
	what = A.tolstring(L, 1, &length);
	font = A.type(L, 7) == LUA_TSTRING ? A.tolstring(L, 7, &fontLength) : NULL;
	align = A.type(L, 6) == LUA_TSTRING ? A.tolstring(L, 6, &alignLength) : "";
	if (length > MOST_LINE) length = MOST_LINE;
	while (length > 0 && length == MOST_LINE && ((unsigned char)what[length] & 0xc0) == 0x80) length--;
	if (S->frame == NULL || length == 0 || !(size >= 1) || (size_t)S->writtenLength + length > MOST_WRITTEN) return 0;
	if (font != NULL) of = named(font, fontLength);
	made = shape(SHAPE_TEXT, color(L, 5));
	if (made == NULL) return 0;
	made->of = of;
	made->from = S->writtenLength, made->length = (int)length;
	memcpy(S->written + S->writtenLength, what, length);
	S->writtenLength += (int)length;
	made->at[0] = (float)number(L, 2, 0), made->at[1] = (float)number(L, 3, 0), made->at[2] = (float)(size < 2000 ? size : 2000), made->at[4] = room > 0 ? (float)room : 0;
	made->at[3] = align[0] == 'c' ? 1.f : align[0] == 'r' ? 2.f : 0.f;
	return 0;
}

/* What tells how wide words are, which only beat knows. */
typedef void (*measure_call)(const char* text, int length, double size, const char* font, double* answer);
static measure_call MEASURE;

/* measure(what, size, font): how wide and how tall. */
static int l_measure(lua_State* L) {
	size_t length = 0, fontLength = 0;
	const char *what, *font;
	double size = number(L, 2, 16), answer[2];
	if (A.type(L, 1) != LUA_TSTRING && A.type(L, 1) != LUA_TNUMBER) return fail(L, "measure(what, size, font) is told what to measure first");
	what = A.tolstring(L, 1, &length);
	font = A.type(L, 3) == LUA_TSTRING ? A.tolstring(L, 3, &fontLength) : "";
	if (length > MOST_LINE) length = MOST_LINE;
	answer[0] = (double)length * size * 0.55, answer[1] = size * 1.3;
	if (MEASURE != NULL && S->frame != NULL && size >= 1 && size <= 2000) {
		script_state* now = S;
		MEASURE(what, (int)length, size, font, answer);
		S = now;
	}
	A.pushnumber(L, answer[0]), A.pushnumber(L, answer[1]);
	return 2;
}

/* mouse(): where it is from the corner of what is drawn, whether it is pressed, and whether it is over it. */
static int l_mouse(lua_State* L) {
	const script_frame* f = S->frame;
	S->wants |= WANTS_MOUSE;
	A.pushnumber(L, f != NULL ? f->mouseX : -1), A.pushnumber(L, f != NULL ? f->mouseY : -1);
	A.pushboolean(L, f != NULL && f->mouseDown), A.pushboolean(L, f != NULL && f->mouseInside);
	return 4;
}

/* animate(times): to be drawn that many times a second also while nothing plays. */
static int l_animate(lua_State* L) {
	double rate = number(L, 1, 30);
	S->wants |= WANTS_FRAMES;
	if (rate > S->rate) S->rate = rate < 1 ? 1 : rate > 60 ? 60 : rate;
	return 0;
}

/* sound(name, volume): one the skin has. */
static int l_sound(lua_State* L) {
	size_t length = 0;
	const char* name = A.type(L, 1) == LUA_TSTRING ? A.tolstring(L, 1, &length) : NULL;
	int of = name != NULL ? named(name, length) : -1;
	if (of < 0 || S->frame == NULL || S->soundCount >= MOST_SOUNDS) return 0;
	S->volumes[S->soundCount] = clamp(number(L, 2, 1));
	S->sounds[S->soundCount++] = of;
	return 0;
}

/* hideCursor(): there is one drawn here instead. Said with every frame that draws it. */
static int l_hide_cursor(lua_State* L) {
	(void)L;
	S->wants |= WANTS_MOUSE | WANTS_CURSOR;
	return 0;
}

/* press(x, y, width, height, action, value): what is pressed there does that. Whether the pointer is on it. */
static int l_press(lua_State* L) {
	const script_frame* f = S->frame;
	size_t length = 0;
	const char* action = A.type(L, 5) == LUA_TSTRING ? A.tolstring(L, 5, &length) : NULL;
	double x = number(L, 1, 0), y = number(L, 2, 0), w = number(L, 3, 0), h = number(L, 4, 0);
	script_zone* made;
	S->wants |= WANTS_MOUSE;
	if (action == NULL) return fail(L, "press(x, y, width, height, action, value) is told what it does");
	if (f == NULL || length == 0 || length >= MOST_ACTION || !(w > 0) || !(h > 0) || S->zoneCount >= MOST_ZONES) return 0;
	made = &S->zones[S->zoneCount++];
	made->x = x, made->y = y, made->width = w, made->height = h;
	made->hasValue = A.type(L, 6) == LUA_TNUMBER, made->value = number(L, 6, 0);
	memcpy(made->action, action, length + 1);
	A.pushboolean(L, f->mouseInside && f->mouseX >= x && f->mouseY >= y && f->mouseX < x + w && f->mouseY < y + h);
	return 1;
}

/* enter(): the key does what the last place said to be pressed does. */
static int l_enter(lua_State* L) {
	(void)L;
	S->enter = S->zoneCount - 1;
	return 0;
}

/* field(x, y, width, height, hint, size): beat's own field for a search is there. What it says while it is empty is the hint. */
static int l_field(lua_State* L) {
	size_t length = 0;
	const char* hint = A.type(L, 5) == LUA_TSTRING ? A.tolstring(L, 5, &length) : "";
	int i;
	if (S->frame == NULL || !(number(L, 3, 0) > 0) || !(number(L, 4, 0) > 0)) return 0;
	for (i = 0; i < 4; i++) S->field[i] = number(L, i + 1, 0);
	S->field[4] = number(L, 6, 0);
	if (length >= sizeof(S->hint)) length = 0;
	memcpy(S->hint, hint, length);
	S->hint[length] = 0;
	S->hasField = 1;
	return 0;
}

/* scroll(): how far the wheel was turned since the last frame. */
static int l_scroll(lua_State* L) {
	S->wants |= WANTS_MOUSE;
	A.pushnumber(L, S->frame != NULL ? S->frame->scrolled : 0);
	return 1;
}

/* key(): which of the keys one moves by was pressed since the last frame. */
static int l_key(lua_State* L) {
	if (S->frame == NULL || S->frame->key == NULL) return 0;
	A.pushlstring(L, S->frame->key, strlen(S->frame->key));
	return 1;
}

/* tracks(album): what is on one, with a frame after it was asked for. */
static int l_tracks(lua_State* L) {
	int album = (int)number(L, 1, 0);
	if (album <= 0) return 0;
	S->tracksOf = album;
	if (S->tracksHas != album) return 0;
	A.getfield(L, LUA_GLOBALSINDEX, "beat_tracks");
	return 1;
}

/* library(): all the albums, artists and playlists. There is none the first time, and it is there with the next frame. */
static int l_library(lua_State* L) {
	S->wants |= WANTS_LIBRARY;
	A.getfield(L, LUA_GLOBALSINDEX, "beat_library");
	return 1;
}

static int l_print(lua_State* L) {
	int i, top = A.gettop(L);
	for (i = 1; i <= top + 1; i++) {
		size_t length = 1;
		const char* text = "\n";
		if (i <= top) {
			int type = A.type(L, i);
			text = type == LUA_TSTRING || type == LUA_TNUMBER ? A.tolstring(L, i, &length) : NULL;
			if (text == NULL) text = type == LUA_TBOOLEAN ? A.toboolean(L, i) ? "true" : "false" : type == LUA_TTABLE ? "a table" : type == LUA_TFUNCTION ? "a function" : "nil", length = strlen(text);
		}
		if (length > (size_t)(SAID - 1 - S->saidLength)) length = (size_t)(SAID - 1 - S->saidLength);
		memcpy(S->said + S->saidLength, text, length);
		S->saidLength += (int)length;
		if (i < top && S->saidLength < SAID - 1) S->said[S->saidLength++] = ' ';
	}
	return 0;
}

static const struct { const char* name; lua_CFunction call; } GIVEN[] = {
	{ "rect", l_rect }, { "circle", l_circle }, { "line", l_line }, { "arc", l_arc }, { "triangle", l_triangle }, { "quad", l_quad },
	{ "gradient", l_gradient }, { "text", l_text }, { "cover", l_cover }, { "picture", l_picture }, { "panel", l_panel }, { "press", l_press }, { "enter", l_enter }, { "field", l_field }, { "scroll", l_scroll }, { "key", l_key }, { "tracks", l_tracks },
	{ "write", l_write }, { "measure", l_measure }, { "mouse", l_mouse }, { "animate", l_animate }, { "library", l_library }, { "sound", l_sound }, { "hideCursor", l_hide_cursor }, { "print", l_print },
	{ "rgb", l_rgb }, { "hsv", l_hsv }, { "fade", l_fade }, { "mix", l_mix }
};

/* Everything a script can reach. Patterns are left out, since one can be written that never ends and is looked at by
 * nothing, and so is whatever makes code out of data or data out of code. */
static const char PRELUDE[] =
	"local env, given, most = {}, ..., 4096\n"
	"local type, error, rep, sort, concat = type, error, string.rep, table.sort, table.concat\n"
	"for name, value in pairs(given) do env[name] = value end\n"
	"for _, name in ipairs({ 'assert', 'error', 'ipairs', 'next', 'pairs', 'pcall', 'rawequal', 'rawget', 'rawset', 'select', 'tonumber', 'tostring', 'type', 'unpack', 'setmetatable' }) do env[name] = _G[name] end\n"
	"local function some(from, names) local made = {} for _, name in ipairs(names) do made[name] = from[name] end return made end\n"
	"env.math, env.bit = some(math, { 'abs', 'acos', 'asin', 'atan', 'atan2', 'ceil', 'cos', 'cosh', 'deg', 'exp', 'floor', 'fmod', 'frexp', 'huge', 'ldexp', 'log', 'log10', 'max', 'min', 'modf', 'pi', 'pow', 'rad', 'random', 'randomseed', 'sin', 'sinh', 'sqrt', 'tan', 'tanh' }), some(bit, { 'arshift', 'band', 'bnot', 'bor', 'bswap', 'bxor', 'lshift', 'rol', 'ror', 'rshift', 'tobit', 'tohex' })\n"
	"env.table = some(table, { 'concat', 'insert', 'maxn', 'remove' })\n"
	"env.table.sort = function(list, by) if type(list) ~= 'table' or #list > most then error('sort takes up to 4096', 2) end return sort(list, by) end\n"
	"env.string = some(string, { 'byte', 'char', 'format', 'len', 'lower', 'reverse', 'sub', 'upper' })\n"
	"env.string.rep = function(text, times) if type(text) ~= 'string' or type(times) ~= 'number' or #text * times > 65536 then error('rep makes up to 65536 letters', 2) end return rep(text, times) end\n"
	"local meta = getmetatable('')\n"
	"meta.__index, meta.__metatable = env.string, false\n"
	"env._G = env\n"
	"return env\n";

static int start(lua_State* L) {
	size_t i;
	A.openlibs(L);
	A.setmode(L, 0, 0); /* What is compiled runs without being looked at. */
	if (A.loadbufferx(L, PRELUDE, sizeof(PRELUDE) - 1, "=beat", "t") != 0) return A.error(L);
	A.createtable(L, 0, 32);
	for (i = 0; i < sizeof(GIVEN) / sizeof(GIVEN[0]); i++) {
		A.pushcclosure(L, GIVEN[i].call, 0);
		A.setfield(L, -2, GIVEN[i].name);
	}
	if (A.pcall(L, 1, 1, 0) != 0) return A.error(L);
	/* The frame it is handed is one table for as long as it lives. */
	A.createtable(L, 0, 32);
	A.createtable(L, BANDS, 0), A.setfield(L, -2, "bands");
	A.createtable(L, SPECTRUM, 0), A.setfield(L, -2, "spectrum");
	A.createtable(L, WAVE, 0), A.setfield(L, -2, "wave");
	A.pushlstring(L, "", 0), A.setfield(L, -2, "title");
	A.pushlstring(L, "", 0), A.setfield(L, -2, "artist");
	A.pushlstring(L, "", 0), A.setfield(L, -2, "album");
	A.setfield(L, LUA_GLOBALSINDEX, "beat_frame");
	A.setfield(L, LUA_GLOBALSINDEX, "beat_env");
	/* Everything the libraries put beside those two can only be reached with the globals, which no script is given. */
	if (A.loadbufferx(L, S->text, S->textLength, S->name, "t") != 0) return A.error(L);
	A.getfield(L, LUA_GLOBALSINDEX, "beat_env");
	A.setfenv(L, -2);
	S->deadline = now_ms() + 250, S->late = 0;
	A.sethook(L, look, LUA_MASKCOUNT, 1000);
	if (A.pcall(L, 0, 0, 0) != 0) return A.error(L);
	A.getfield(L, LUA_GLOBALSINDEX, "beat_env");
	A.getfield(L, -1, "draw");
	if (A.type(L, -1) != LUA_TFUNCTION) return fail(L, "has no function called draw");
	return 0;
}


static void put(lua_State* L, const char* name, double value) {
	A.pushnumber(L, value);
	A.setfield(L, -2, name);
}

static int draw(lua_State* L) {
	const script_frame* f = S->frame;
	double bass = 0, mid = 0, treble = 0, level = 0, top = 1e-9;
	int i;
	A.getfield(L, LUA_GLOBALSINDEX, "beat_env");
	A.getfield(L, -1, "draw");
	if (A.type(L, -1) != LUA_TFUNCTION) return fail(L, "has no function called draw");
	A.getfield(L, LUA_GLOBALSINDEX, "beat_frame");
	for (i = 0; i < BANDS; i++) {
		double value = f->bands[i];
		if (i < 14) bass += value / 14; else if (i < 34) mid += value / 20; else treble += value / 14;
		level += value / BANDS;
	}
	/* A beat is when the low end is well above what it lately was. */
	if (f->playing && bass > S->bassAverage * 1.25 + 0.06 && f->time - S->beatAt > 0.18) S->beat = 1, S->beatAt = f->time;
	else S->beat *= exp(-f->dt * 6);
	S->bassAverage += (bass - S->bassAverage) * (1 - exp(-f->dt * 3));
	put(L, "width", f->width), put(L, "height", f->height), put(L, "scale", f->scale), put(L, "time", f->time), put(L, "dt", f->dt);
	put(L, "position", f->position), put(L, "duration", f->duration), put(L, "left", f->originX), put(L, "top", f->originY);
	put(L, "bass", bass), put(L, "mid", mid), put(L, "treble", treble), put(L, "level", level), put(L, "beat", S->beat);
	for (i = 0; i < 8; i++) put(L, COLOR_NAMES[i], f->colors[i]);
	A.pushboolean(L, f->playing), A.setfield(L, -2, "playing");
	A.pushlstring(L, PLACES[f->place >= 0 && f->place < PLACE_COUNT ? f->place : 0], strlen(PLACES[f->place >= 0 && f->place < PLACE_COUNT ? f->place : 0])), A.setfield(L, -2, "place");
	A.getfield(L, -1, "bands");
	if (A.type(L, -1) == LUA_TTABLE) for (i = 0; i < BANDS; i++) A.pushnumber(L, f->bands[i]), A.rawseti(L, -2, i + 1);
	A.settop(L, -2);
	A.getfield(L, -1, "spectrum");
	if (A.type(L, -1) == LUA_TTABLE) {
		for (i = 0; i < SPECTRUM; i++) {
			double value = 0;
			if (f->power != NULL && f->playing) {
				double a = f->power[i * 2], b = f->power[i * 2 + 1 < 512 ? i * 2 + 1 : i * 2];
				value = clamp(1 + 8.685889638 * log(sqrt(a > b ? a : b) * f->powerScale * (1 + 4.0 * i / SPECTRUM) + top) / 60);
			}
			A.pushnumber(L, value), A.rawseti(L, -2, i + 1);
		}
	}
	A.settop(L, -2);
	A.getfield(L, -1, "wave");
	if (A.type(L, -1) == LUA_TTABLE) {
		for (i = 0; i < WAVE; i++) {
			double value = 0;
			if (f->ring != NULL && f->playing && f->heard >= WAVE) value = f->ring[(int64_t)(f->heard - WAVE + i) & f->ringMask];
			A.pushnumber(L, value), A.rawseti(L, -2, i + 1);
		}
	}
	A.settop(L, -2);
	if (A.pcall(L, 1, 0, 0) != 0) return A.error(L);
	return 0;
}

static void keepError(script_state* s) {
	size_t length = 0;
	const char* text = A.gettop(s->L) > 0 && A.type(s->L, -1) == LUA_TSTRING ? A.tolstring(s->L, -1, &length) : NULL;
	if (s->late) text = "takes too long";
	else if (text == NULL) text = "stopped with an error";
	length = strlen(text);
	if (length > sizeof(s->error) - 1) length = sizeof(s->error) - 1;
	memcpy(s->error, text, length);
	s->error[length] = 0;
}

EXPORT void script_free(script_state* s) {
	if (s == NULL) return;
	S = s;
	if (s->L != NULL) {
		A.sethook(s->L, NULL, 0, 0);
		/* It only gives its memory back as a whole if it is asked by its own name. */
		A.setallocf(s->L, s->allocate, s->allocator);
		A.close(s->L);
	}
	free(s->shapes);
	free(s);
}

/* One that has an error can only be freed. */
EXPORT script_state* script_new(const script_api* api, const char* name, const char* text, size_t length, size_t most) {
	script_state* s = calloc(1, sizeof(script_state));
	if (s == NULL) return NULL;
#ifdef __wasm__
	(void)api;
	A = HERE;
#else
	A = *api;
#endif
	S = s;
	s->most = (ptrdiff_t)most;
	s->beatAt = -1;
	s->shapes = malloc(sizeof(script_shape) * MOST_SHAPES);
	s->L = s->shapes != NULL ? A.newstate() : NULL;
	if (s->L == NULL) {
		script_free(s);
		return NULL;
	}
	s->allocate = A.getallocf(s->L, &s->allocator);
	A.setallocf(s->L, allocate, s);
	s->text = text, s->textLength = length, s->name = name;
	if (A.cpcall(s->L, start, NULL) != 0) keepError(s);
	else A.settop(s->L, 0);
	s->text = s->name = NULL;
	return s;
}

static const char* NEXT[3];
static size_t NEXT_LENGTH[3];

static int describe(lua_State* L) {
	static const char* FIELDS[3] = { "title", "artist", "album" };
	int i;
	A.getfield(L, LUA_GLOBALSINDEX, "beat_frame");
	for (i = 0; i < 3; i++) A.pushlstring(L, NEXT[i], NEXT_LENGTH[i]), A.setfield(L, -2, FIELDS[i]);
	return 0;
}

EXPORT void script_track(script_state* s, const char* title, size_t titleLength, const char* artist, size_t artistLength, const char* album, size_t albumLength) {
	if (s->error[0] != 0) return;
	S = s;
	NEXT[0] = title, NEXT[1] = artist, NEXT[2] = album;
	NEXT_LENGTH[0] = titleLength, NEXT_LENGTH[1] = artistLength, NEXT_LENGTH[2] = albumLength;
	if (A.cpcall(s->L, describe, NULL) != 0) keepError(s);
	A.settop(s->L, 0);
}

/* How many shapes there are to draw, or less than none once it has an error. */
EXPORT int script_draw(script_state* s, const script_frame* frame, double milliseconds) {
	int failed;
	if (s->error[0] != 0) return -1;
	S = s;
	s->count = s->writtenLength = s->wants = s->soundCount = s->zoneCount = s->hasField = 0;
	s->enter = -1;
	s->rate = 0;
	s->frame = frame;
	s->deadline = now_ms() + milliseconds;
	failed = A.cpcall(s->L, draw, NULL);
	s->frame = NULL;
	/* The machine may have been busy with something else. One that is always too slow is over. */
	if (failed && s->late && ++s->slow < 3) {
		A.settop(s->L, 0);
		s->late = s->count = 0;
		A.sethook(s->L, look, LUA_MASKCOUNT, 1000);
		return 0;
	}
	if (failed) {
		keepError(s);
		return -1;
	}
	s->slow = 0;
	A.settop(s->L, 0);
	return s->count;
}

EXPORT const script_shape* script_shapes(const script_state* s) { return s->shapes; }
EXPORT const char* script_written(const script_state* s) { return s->written; }
EXPORT int script_wants(const script_state* s, double* rate) { *rate = s->rate; return s->wants; }
EXPORT int script_sound(const script_state* s, int at, double* volume) {
	if (at < 0 || at >= s->soundCount) return -1;
	*volume = s->volumes[at];
	return s->sounds[at];
}
EXPORT const double* script_field(const script_state* s) { return s->hasField ? s->field : NULL; }
EXPORT const char* script_hint(const script_state* s) { return s->hint; }
EXPORT int script_zones(const script_state* s) { return s->zoneCount; }
EXPORT const script_zone* script_zone_at(const script_state* s, int at) { return at >= 0 && at < s->zoneCount ? &s->zones[at] : NULL; }
EXPORT int script_enter(const script_state* s) { return s->enter; }
EXPORT int script_tracks(const script_state* s) { return s->tracksOf; }
EXPORT void script_measure(measure_call call) { MEASURE = call; }

static const char* GIVEN_NAME;

static int give(lua_State* L) {
	if (A.loadbufferx(L, S->text, S->textLength, "=beat", "t") != 0) return A.error(L);
	A.createtable(L, 0, 0);
	A.setfenv(L, -2);
	if (A.pcall(L, 0, 1, 0) != 0) return A.error(L);
	if (strcmp(GIVEN_NAME, "library") == 0) {
		A.setfield(L, LUA_GLOBALSINDEX, "beat_library");
		return 0;
	}
	if (strcmp(GIVEN_NAME, "tracks") == 0) {
		A.setfield(L, LUA_GLOBALSINDEX, "beat_tracks");
		S->tracksHas = S->tracksOf;
		return 0;
	}
	A.getfield(L, LUA_GLOBALSINDEX, "beat_frame");
	A.pushvalue(L, -2);
	A.setfield(L, -2, GIVEN_NAME);
	return 0;
}

/* Hands it a table, written as Lua writes one: a field of what it is drawn with, or its library. */
EXPORT void script_give(script_state* s, const char* name, const char* text, size_t length) {
	if (s->error[0] != 0) return;
	S = s;
	s->text = text, s->textLength = length;
	GIVEN_NAME = name;
	s->deadline = now_ms() + 2000, s->late = 0;
	if (A.cpcall(s->L, give, NULL) != 0) keepError(s);
	s->text = NULL;
	A.settop(s->L, 0);
}

/* What a picture is called, by the number its shape has for a radius. */
EXPORT const char* script_picture(const script_state* s, int at) { return at >= 0 && at < s->pictureCount ? s->pictures[at] : ""; }
EXPORT const char* script_error(const script_state* s) { return s->error; }
EXPORT size_t script_used(const script_state* s) { return s->used > 0 ? (size_t)s->used : 0; }
EXPORT const char* script_said(script_state* s) {
	s->said[s->saidLength] = 0;
	s->saidLength = 0;
	return s->said;
}
