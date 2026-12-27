/* Pure-C NetHack 5.0 shim_graphics runtime for nh.soluna.
 * Runs nhmain() on a dedicated worker thread and synchronizes snapshots
 * and blocking input requests with the host frontend via mutex/condvar.
 */
#ifdef _WIN32
/* Include Win32 headers BEFORE NetHack's hack.h so NetHack's `Protection` macro
 * in youprop.h never collides with Windows SDK struct fields. */
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <direct.h>
#include <sys/stat.h>
#include <io.h>
#endif

#include "hack.h"
#include "dlb.h"
#include "func_tab.h"
#include "nh_runtime.h"
#undef exit

#include <errno.h>
#include <setjmp.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
typedef CRITICAL_SECTION nh_mutex_t;
typedef CONDITION_VARIABLE nh_cond_t;
typedef HANDLE nh_thread_t;
static void nh_mutex_init(nh_mutex_t *m) { InitializeCriticalSection(m); }
static void nh_mutex_destroy(nh_mutex_t *m) { DeleteCriticalSection(m); }
static void nh_mutex_lock(nh_mutex_t *m) { EnterCriticalSection(m); }
static void nh_mutex_unlock(nh_mutex_t *m) { LeaveCriticalSection(m); }
static void nh_cond_init(nh_cond_t *c) { InitializeConditionVariable(c); }
static void nh_cond_destroy(nh_cond_t *c) { (void)c; }
static void nh_cond_wait(nh_cond_t *c, nh_mutex_t *m) { SleepConditionVariableCS(c, m, INFINITE); }
static void nh_cond_broadcast(nh_cond_t *c) { WakeAllConditionVariable(c); }
static void nh_sleep_ms(unsigned ms) { Sleep(ms); }
#else
#include <pthread.h>
#include <unistd.h>
#include <time.h>
#include <sys/stat.h>
typedef pthread_mutex_t nh_mutex_t;
typedef pthread_cond_t nh_cond_t;
typedef pthread_t nh_thread_t;
static void nh_mutex_init(nh_mutex_t *m) { pthread_mutex_init(m, NULL); }
static void nh_mutex_destroy(nh_mutex_t *m) { pthread_mutex_destroy(m); }
static void nh_mutex_lock(nh_mutex_t *m) { pthread_mutex_lock(m); }
static void nh_mutex_unlock(nh_mutex_t *m) { pthread_mutex_unlock(m); }
static void nh_cond_init(nh_cond_t *c) { pthread_cond_init(c, NULL); }
static void nh_cond_destroy(nh_cond_t *c) { pthread_cond_destroy(c); }
static void nh_cond_wait(nh_cond_t *c, nh_mutex_t *m) { pthread_cond_wait(c, m); }
static void nh_cond_broadcast(nh_cond_t *c) { pthread_cond_broadcast(c); }
static void nh_sleep_ms(unsigned ms) {
	struct timespec ts;
	ts.tv_sec = ms / 1000;
	ts.tv_nsec = (long)(ms % 1000) * 1000000L;
	nanosleep(&ts, NULL);
}
#endif

extern int nhmain(int argc, char **argv);

#ifdef SND_LIB_VISSOUND
/* Silent sound_procs stub enabling NetHack's native SetVoice() speaker metadata (gv.voice)
 * without activating audio playback (nosound_procs stays default; sound_triggers = 0). */
struct sound_procs vissound_procs = {
	SOUNDID(vissound),
	0L,
	(void (*)(void)) 0,
	(void (*)(const char *)) 0,
	(void (*)(schar, schar, int32_t)) 0,
	(void (*)(char *, int32_t, int32_t)) 0,
	(void (*)(int32_t, const char *, int32_t)) 0,
	(void (*)(char *, int32_t, int32_t)) 0,
	(void (*)(int32_t, int32_t, int32_t)) 0,
	(void (*)(char *, int32_t, int32_t, int32_t, int32_t)) 0,
};
#endif

#define MAX_WINDOWS 64
#define MAX_SELECTED 512

struct nh_text_entry {
	int32_t attr;
	char *text;
};

struct nh_menu_entry {
	ANY_P identifier;
	int32_t glyph;
	char ch;
	char gch;
	int32_t attr;
	int32_t color;
	uint32_t itemflags;
	int32_t selectable;
	int32_t preselected;
	char *text;
};

struct nh_window {
	int active;
	int type;
	int curs_x;
	int curs_y;
	unsigned long mbehavior;
	int32_t text_kind;
	char text_tag[48];
	char prompt[NHRT_LINE_BUF];

	struct nh_text_entry *lines;
	int32_t line_count;
	int32_t line_cap;

	struct nh_menu_entry *items;
	int32_t item_count;
	int32_t item_cap;
};

struct nh_reply {
	int ready;
	int32_t key;
	int32_t pos_x;
	int32_t pos_y;
	int32_t pos_mod;
	int32_t is_pos;
	int32_t tile_act;
	int32_t cancelled;
	char line[BUFSZ];
	int32_t menu_count;
	int32_t menu_indices[MAX_SELECTED];
	int64_t menu_counts[MAX_SELECTED];
	int32_t ext_cmd_index;
};

struct nhrt_state {
	int initialized;
	nh_mutex_t mu;
	nh_cond_t cv;

	/* Everything from `thread` onward is zeroed on nhrt_reset() while keeping mu/cv intact. */
	nh_thread_t thread;
	int thread_joinable;
#ifndef _WIN32
	pid_t worker_pid;
#endif
	jmp_buf exit_jmp;
	int exit_jmp_armed;
	char orig_cwd[1024];

	int started;
	int running;
	volatile int in_game;
	int stopping;
	int exited;
	int exit_saved;
	char save_file[NHRT_LINE_BUF];
	uint64_t generation;
	int32_t bell_count;

	/* Standard window ids */
	winid win_message;
	winid win_status;
	winid win_map;
	winid win_perminv;

	struct nh_window windows[MAX_WINDOWS];

	/* Map grid (80x21) */
	struct nhrt_cell cells[NHRT_ROWS][NHRT_COLS];
	int32_t curs_x;
	int32_t curs_y;
	int32_t map_drawn;

	/* Structured read-only world snapshot captured synchronously on worker thread */
	struct nhrt_world world;
	uint32_t last_terrain_hash;
	uint32_t last_vis_hash;
	int32_t last_dnum;
	int32_t last_dlevel;
	int32_t door_dnum;
	int32_t door_dlevel;
	/* Current-level door sub-state memory (disambiguates broken_door vs doorway
	 * and preserves last-seen door state while an object/monster covers it).
	 * General per-level terrain memory uses NetHack's native svl.lastseentyp[][]. */
	uint8_t door_mem[NHRT_ROWS][NHRT_COLS];
	int32_t hero_track_valid;
	int32_t hero_track_dnum;
	int32_t hero_track_dlevel;
	int32_t hero_track_x;
	int32_t hero_track_y;
	uint32_t hero_step_seq;
	uint32_t hero_snap_seq;
	int16_t hero_step_x[NHRT_HERO_STEP_RING];
	int16_t hero_step_y[NHRT_HERO_STEP_RING];
	uint8_t hero_step_vis[NHRT_HERO_STEP_RING][NHRT_VIS_PACKED];
	uint32_t hero_step_vis_seq[NHRT_HERO_STEP_RING];
	int32_t hero_step_vis_pending;

	/* Double-buffered status lines (staging buffer prevents blank mid-turn flashes) */
	char status[NHRT_STATUS_ROWS][NHRT_LINE_BUF];
	int32_t status_rows;
	char status_buf[NHRT_STATUS_ROWS][NHRT_LINE_BUF];
	int32_t status_buf_rows;
	int32_t status_buf_dirty;
	int32_t status_curs_y;
	uint32_t cond_mask;

	/* Current turn messages + persistent history ring */
	char messages[NHRT_MAX_MSG_LINES][NHRT_LINE_BUF];
	uint8_t message_flags[NHRT_MAX_MSG_LINES];
	uint32_t message_seqs[NHRT_MAX_MSG_LINES];
	int16_t message_sx[NHRT_MAX_MSG_LINES];
	int16_t message_sy[NHRT_MAX_MSG_LINES];
	char message_speaker[NHRT_MAX_MSG_LINES][48];
	uint32_t msg_seq;
	int32_t message_count;
	int32_t clear_msgs_on_next;

	char history[NHRT_MAX_HISTORY][NHRT_LINE_BUF];
	int32_t history_count;
	int32_t history_head; /* oldest index when full */
	int32_t history_iter;

	/* Active blocking prompt */
	int32_t prompt_kind;
	int32_t prompt_win;
	int32_t prompt_how;
	int32_t prompt_input_state;
	uint8_t prompt_erase_key;
	int32_t turn_cmd_read; /* engine-thread only: reset in nhw_get_nh_event() */
	int32_t auto_ext_plus1; /* engine-thread only: 0 inactive, >0 -> extcmdlist[v-1] */
	int32_t in_whatis_lookup; /* engine-thread only: tracks active '/' / ';' lookup flow */
	int32_t count_active;  /* engine-thread only: 1 inside parse()/get_count() */
	long count_val;        /* engine-thread only: mirrors get_count() cnt for safe Backspace */
	uint32_t dir_serial;
	uint8_t dir_walk[NHRT_N_DIRS];
	uint8_t dir_run[NHRT_N_DIRS];
	int32_t dir_inited;
	char prompt_query[NHRT_LINE_BUF];
	char prompt_resp[64];
	char prompt_def;
	char exit_msg[NHRT_LINE_BUF];

	struct nh_reply reply;

	/* Startup arguments for worker thread */
	int argc;
	char **argv;
	char playground_dir[1024];
	char options[1024];
};

static struct nhrt_state *G_ptr = NULL;
#define G (*G_ptr)

static int ensure_state(void) {
	if (G_ptr && G.initialized) return 1;
	if (!G_ptr) {
		G_ptr = (struct nhrt_state *)calloc(1, sizeof(struct nhrt_state));
		if (!G_ptr) return 0;
	}
	if (!G.initialized) {
		nh_mutex_init(&G.mu);
		nh_cond_init(&G.cv);
		G.initialized = 1;
	}
	return 1;
}

#if defined(_MSC_VER)
__declspec(noreturn) void nhrt_nh_exit(int status)
#else
__attribute__((noreturn)) void nhrt_nh_exit(int status)
#endif
{
#if !defined(_WIN32) && !defined(__EMSCRIPTEN__)
	if (G_ptr && G.worker_pid > 0 && getpid() != G.worker_pid) {
		_exit(status);
	}
#endif
	if (G_ptr && G.exit_jmp_armed) {
		G.exit_jmp_armed = 0;
		longjmp(G.exit_jmp, status == 0 ? 1 : 2);
	}
#ifdef _WIN32
	ExitThread((DWORD)status);
#else
	pthread_exit(NULL);
#endif
}

static size_t utf8_valid_len(const unsigned char *p) {
	unsigned char b0 = p[0];
	if (b0 < 0x80) return 1;
	if (b0 >= 0xC2 && b0 <= 0xDF) {
		unsigned char b1 = p[1];
		if ((b1 & 0xC0) != 0x80) return 0;
		return 2;
	}
	if (b0 >= 0xE0 && b0 <= 0xEF) {
		unsigned char b1 = p[1];
		if ((b1 & 0xC0) != 0x80) return 0;
		if (b0 == 0xE0 && b1 < 0xA0) return 0; /* overlong */
		if (b0 == 0xED && b1 >= 0xA0) return 0; /* UTF-16 surrogate */
		unsigned char b2 = p[2];
		if ((b2 & 0xC0) != 0x80) return 0;
		return 3;
	}
	if (b0 >= 0xF0 && b0 <= 0xF4) {
		unsigned char b1 = p[1];
		if ((b1 & 0xC0) != 0x80) return 0;
		if (b0 == 0xF0 && b1 < 0x90) return 0; /* overlong */
		if (b0 == 0xF4 && b1 > 0x8F) return 0; /* > U+10FFFF */
		unsigned char b2 = p[2];
		if ((b2 & 0xC0) != 0x80) return 0;
		unsigned char b3 = p[3];
		if ((b3 & 0xC0) != 0x80) return 0;
		return 4;
	}
	return 0;
}

/* Copies UTF-8 text while stripping truncated/invalid byte sequences (e.g. NetHack botl.c
 * byte-truncating a multi-byte player name mid-character) so Soluna renders the full line. */
static void copy_utf8_clean(char *dst, size_t cap, const char *src) {
	if (!dst || cap == 0) return;
	if (!src) {
		dst[0] = '\0';
		return;
	}
	const unsigned char *p = (const unsigned char *)src;
	size_t out = 0;
	while (*p && out + 1 < cap) {
		size_t n = utf8_valid_len(p);
		if (n == 0) {
			p++;
			continue;
		}
		if (out + n >= cap) break;
		memcpy(dst + out, p, n);
		out += n;
		p += n;
	}
	dst[out] = '\0';
}

static char *dup_utf8_clean(const char *s) {
	if (!s) s = "";
	size_t cap = strlen(s) + 1;
	char *p = (char *)malloc(cap);
	if (p) copy_utf8_clean(p, cap, s);
	return p;
}

static void copy_str(char *dst, size_t cap, const char *src) {
	if (!dst || cap == 0) return;
	if (!src) {
		dst[0] = '\0';
		return;
	}
	size_t n = strlen(src);
	if (n >= cap) n = cap - 1;
	memcpy(dst, src, n);
	dst[n] = '\0';
}

static char *dup_cstr(const char *s) {
	if (!s) s = "";
	size_t n = strlen(s);
	char *p = (char *)malloc(n + 1);
	if (p) memcpy(p, s, n + 1);
	return p;
}

static void clear_map_locked(void) {
	G.map_drawn = 0;
	for (int y = 0; y < NHRT_ROWS; y++) {
		for (int x = 0; x < NHRT_COLS; x++) {
			struct nhrt_cell *c = &G.cells[y][x];
			c->glyph = NO_GLYPH;
			c->ch = ' ';
			c->color = NO_COLOR;
			c->flags = 0;
			c->utf8[0] = ' ';
			c->utf8[1] = '\0';
		}
	}
}

static int is_door_terrain(uint8_t t) {
	return t >= NHRT_TERRAIN_DOORWAY && t <= NHRT_TERRAIN_BROKEN_DOOR;
}

static void classify_typ_terrain(int typ, const struct rm *loc, int allow_live_door,
                                 uint8_t *out_terrain, uint8_t *out_orient) {
	uint8_t t = NHRT_TERRAIN_STONE;
	uint8_t o = NHRT_ORIENT_NONE;
	switch (typ) {
	case STONE:
	case SCORR:
		t = NHRT_TERRAIN_STONE;
		break;
	case VWALL:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NS; break;
	case HWALL:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_EW; break;
	case TLCORNER:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_ES; break;
	case TRCORNER:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_WS; break;
	case BLCORNER:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_EN; break;
	case BRCORNER:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_WN; break;
	case CROSSWALL:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NESW; break;
	case TUWALL:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NEW; break;
	case TDWALL:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_SEW; break;
	case TLWALL:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NSW; break;
	case TRWALL:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NSE; break;
	case DBWALL:
	case SDOOR:
		t = NHRT_TERRAIN_WALL;
		o = loc->horizontal ? NHRT_ORIENT_EW : NHRT_ORIENT_NS;
		break;
	case ROOM:
	case AIR:
	case CLOUD:
		t = loc->lit ? NHRT_TERRAIN_ROOM_LIT : NHRT_TERRAIN_ROOM_DARK;
		break;
	case CORR:
		t = NHRT_TERRAIN_CORRIDOR;
		break;
	case DOOR:
		o = loc->horizontal ? NHRT_ORIENT_EW : NHRT_ORIENT_NS;
		if (!allow_live_door)
			t = NHRT_TERRAIN_CLOSED_DOOR;
		else if (loc->doormask & D_ISOPEN)
			t = NHRT_TERRAIN_OPEN_DOOR;
		else if (loc->doormask & (D_CLOSED | D_LOCKED))
			t = NHRT_TERRAIN_CLOSED_DOOR;
		else if (loc->doormask & D_BROKEN)
			t = NHRT_TERRAIN_BROKEN_DOOR;
		else
			t = NHRT_TERRAIN_DOORWAY;
		break;
	case STAIRS:
	case LADDER:
		t = (loc->ladder & LA_DOWN) ? NHRT_TERRAIN_STAIRS_DOWN : NHRT_TERRAIN_STAIRS_UP;
		break;
	case FOUNTAIN:
		t = NHRT_TERRAIN_FOUNTAIN; break;
	case ALTAR:
		t = NHRT_TERRAIN_ALTAR; break;
	case SINK:
		t = NHRT_TERRAIN_SINK; break;
	case THRONE:
		t = NHRT_TERRAIN_THRONE; break;
	case POOL:
	case MOAT:
	case WATER:
		t = NHRT_TERRAIN_POOL; break;
	case LAVAPOOL:
	case LAVAWALL:
		t = NHRT_TERRAIN_LAVA; break;
	case ICE:
		t = NHRT_TERRAIN_ICE; break;
	case GRAVE:
		t = NHRT_TERRAIN_GRAVE; break;
	case TREE:
		t = NHRT_TERRAIN_TREE; break;
	case IRONBARS:
		t = NHRT_TERRAIN_IRONBARS; break;
	case DRAWBRIDGE_UP:
	case DRAWBRIDGE_DOWN:
		t = NHRT_TERRAIN_DRAWBRIDGE; break;
	default:
		t = NHRT_TERRAIN_STONE;
		break;
	}
	*out_terrain = t;
	*out_orient = o;
}

static int classify_cmap_terrain(int cmap, const struct rm *loc, uint8_t *out_terrain, uint8_t *out_orient) {
	uint8_t t = NHRT_TERRAIN_STONE;
	uint8_t o = NHRT_ORIENT_NONE;
	switch (cmap) {
	case S_stone:
		t = NHRT_TERRAIN_STONE; break;
	case S_vwall:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NS; break;
	case S_hwall:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_EW; break;
	case S_tlcorn:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_ES; break;
	case S_trcorn:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_WS; break;
	case S_blcorn:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_EN; break;
	case S_brcorn:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_WN; break;
	case S_crwall:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NESW; break;
	case S_tuwall:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NEW; break;
	case S_tdwall:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_SEW; break;
	case S_tlwall:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NSW; break;
	case S_trwall:
		t = NHRT_TERRAIN_WALL; o = NHRT_ORIENT_NSE; break;
	case S_ndoor:
		t = NHRT_TERRAIN_DOORWAY;
		o = loc->horizontal ? NHRT_ORIENT_EW : NHRT_ORIENT_NS;
		break;
	case S_vodoor:
		t = NHRT_TERRAIN_OPEN_DOOR; o = NHRT_ORIENT_NS; break;
	case S_hodoor:
		t = NHRT_TERRAIN_OPEN_DOOR; o = NHRT_ORIENT_EW; break;
	case S_vcdoor:
		t = NHRT_TERRAIN_CLOSED_DOOR; o = NHRT_ORIENT_NS; break;
	case S_hcdoor:
		t = NHRT_TERRAIN_CLOSED_DOOR; o = NHRT_ORIENT_EW; break;
	case S_bars:
		t = NHRT_TERRAIN_IRONBARS; break;
	case S_tree:
		t = NHRT_TERRAIN_TREE; break;
	case S_room:
	case S_engroom:
		t = NHRT_TERRAIN_ROOM_LIT; break;
	case S_darkroom:
		t = NHRT_TERRAIN_ROOM_DARK; break;
	case S_corr:
	case S_litcorr:
	case S_engrcorr:
		t = NHRT_TERRAIN_CORRIDOR; break;
	case S_upstair:
	case S_upladder:
	case S_brupstair:
	case S_brupladder:
		t = NHRT_TERRAIN_STAIRS_UP; break;
	case S_dnstair:
	case S_dnladder:
	case S_brdnstair:
	case S_brdnladder:
		t = NHRT_TERRAIN_STAIRS_DOWN; break;
	case S_altar:
		t = NHRT_TERRAIN_ALTAR; break;
	case S_grave:
		t = NHRT_TERRAIN_GRAVE; break;
	case S_throne:
		t = NHRT_TERRAIN_THRONE; break;
	case S_sink:
		t = NHRT_TERRAIN_SINK; break;
	case S_fountain:
		t = NHRT_TERRAIN_FOUNTAIN; break;
	case S_pool:
	case S_water:
		t = NHRT_TERRAIN_POOL; break;
	case S_ice:
		t = NHRT_TERRAIN_ICE; break;
	case S_lava:
	case S_lavawall:
		t = NHRT_TERRAIN_LAVA; break;
	case S_vodbridge:
	case S_hodbridge:
	case S_vcdbridge:
	case S_hcdbridge:
		t = NHRT_TERRAIN_DRAWBRIDGE; break;
	default:
		return 0;
	}
	*out_terrain = t;
	*out_orient = o;
	return 1;
}

/* Read-only world capture executed synchronously on the NetHack worker thread
 * while holding G.mu (never mutates NetHack engine state). */
static inline void push_entity_locked(struct nhrt_world *w, int32_t *ent_n,
                                      int x, int y, uint8_t kind, uint8_t eflags,
                                      const struct nhrt_cell *mc) {
	if (*ent_n < NHRT_MAX_ENTITIES) {
		struct nhrt_entity *e = &w->entities[(*ent_n)++];
		e->x = (int16_t)x;
		e->y = (int16_t)y;
		e->kind = kind;
		e->ch = (uint8_t)(mc->ch & 0xff);
		e->color = (uint8_t)(mc->color & 0xff);
		e->flags = eflags;
	}
}

static void pack_current_vis_locked(uint8_t *dst) {
	memset(dst, 0, NHRT_VIS_PACKED);
	int idx = 0;
	for (int y = 0; y < NHRT_ROWS; y++) {
		for (int x = 0; x < NHRT_COLS; x++) {
			uint8_t v = NHRT_VIS_UNEXPLORED;
			if (x > 0) {
				const struct rm *loc = &levl[x][y];
				if (cansee(x, y)) {
					v = NHRT_VIS_VISIBLE;
				} else if (loc->seenv != 0 || svl.lastseentyp[x][y] != STONE) {
					v = NHRT_VIS_EXPLORED;
				}
			}
			dst[idx >> 2] |= (uint8_t)(v << ((idx & 3) * 2));
			idx++;
		}
	}
}

static void record_hero_step_locked(int pack_ready) {
	if (!G.in_game || u.uz.dlevel <= 0 || !isok(u.ux, u.uy)) {
		return;
	}
	int32_t dnum = (int32_t)u.uz.dnum;
	int32_t dlevel = (int32_t)u.uz.dlevel;
	int32_t hx = (int32_t)u.ux;
	int32_t hy = (int32_t)u.uy;
	if (!G.hero_track_valid || dnum != G.hero_track_dnum || dlevel != G.hero_track_dlevel) {
		G.hero_track_valid = 1;
		G.hero_track_dnum = dnum;
		G.hero_track_dlevel = dlevel;
		G.hero_track_x = hx;
		G.hero_track_y = hy;
		G.hero_snap_seq++;
		G.hero_step_vis_pending = 0;
		return;
	}
	int32_t dx = hx - G.hero_track_x;
	int32_t dy = hy - G.hero_track_y;
	if (dx == 0 && dy == 0) {
		if (pack_ready && G.hero_step_vis_pending) {
			uint32_t slot = G.hero_step_seq & (NHRT_HERO_STEP_RING - 1);
			pack_current_vis_locked(G.hero_step_vis[slot]);
			G.hero_step_vis_seq[slot] = G.hero_step_seq;
			G.hero_step_vis_pending = 0;
		}
		return;
	}
	G.hero_track_x = hx;
	G.hero_track_y = hy;
	if (dx >= -1 && dx <= 1 && dy >= -1 && dy <= 1) {
		uint32_t seq = ++G.hero_step_seq;
		uint32_t slot = seq & (NHRT_HERO_STEP_RING - 1);
		G.hero_step_x[slot] = (int16_t)hx;
		G.hero_step_y[slot] = (int16_t)hy;
		G.hero_step_vis_seq[slot] = 0;
		G.hero_step_vis_pending = 1;
	} else {
		G.hero_snap_seq++;
		G.hero_step_vis_pending = 0;
	}
}

static void commit_status_locked(void) {
	if (!G.status_buf_dirty) {
		return;
	}
	memcpy(G.status, G.status_buf, sizeof(G.status));
	G.status_rows = G.status_buf_rows;
	G.status_buf_dirty = 0;
}

/* Strictly read-only object display label for HUD status / underfoot caption.
 * NEVER calls xname/cxname/doname/observe_object/find_artifact/nextobuf so
 * snapshots cannot mutate obj->dknown, obj->known, obj->bknown, oc_encountered,
 * or artifact/item discovery tables. */
static void format_obj_readonly(const struct obj *obj, char *out, size_t out_sz) {
	if (!out || out_sz == 0) return;
	out[0] = '\0';
	if (!obj || Hallucination) return;
	int typ = obj->otyp;
	if (typ <= STRANGE_OBJECT || typ >= NUM_OBJECTS) return;

	const struct objclass *ocl = &objects[typ];
	const char *actualn = OBJ_NAME(*ocl);
	const char *dn = OBJ_DESCR(*ocl);
	const char *un = ocl->oc_uname;
	if (Role_if(PM_SAMURAI)) {
		actualn = Japanese_item_name(typ, actualn);
		if (typ == WOODEN_HARP || typ == MAGIC_HARP) dn = "koto";
	}
	if (!actualn || !*actualn) actualn = "item";

	if (obj->oartifact && has_oname(obj) && obj->known && obj->dknown) {
		copy_utf8_clean(out, out_sz, ONAME(obj));
		return;
	}

	int dknown = obj->dknown ? 1 : 0;
	int nn = ocl->oc_name_known ? 1 : 0;
	char tmp[128];
	tmp[0] = '\0';

	switch (obj->oclass) {
	case COIN_CLASS:
		snprintf(tmp, sizeof(tmp), "%s", actualn);
		break;
	case AMULET_CLASS:
		if (!dknown) {
			snprintf(tmp, sizeof(tmp), "amulet");
		} else if (typ == AMULET_OF_YENDOR || typ == FAKE_AMULET_OF_YENDOR) {
			snprintf(tmp, sizeof(tmp), "%s", obj->known ? actualn : ((dn && *dn) ? dn : "amulet"));
		} else if (nn) {
			snprintf(tmp, sizeof(tmp), "%s", actualn);
		} else if (un && *un) {
			snprintf(tmp, sizeof(tmp), "amulet called %s", un);
		} else if (dn && *dn) {
			snprintf(tmp, sizeof(tmp), "%s amulet", dn);
		} else {
			snprintf(tmp, sizeof(tmp), "amulet");
		}
		break;
	case POTION_CLASS:
	case SCROLL_CLASS:
	case WAND_CLASS:
	case RING_CLASS:
	case SPBOOK_CLASS: {
		const char *noun =
			(obj->oclass == POTION_CLASS) ? "potion" :
			(obj->oclass == SCROLL_CLASS) ? "scroll" :
			(obj->oclass == WAND_CLASS)   ? "wand" :
			(obj->oclass == RING_CLASS)   ? "ring" :
			(typ == SPE_NOVEL ? (nn ? "novel" : "book") : "spellbook");
		if (!dknown) {
			snprintf(tmp, sizeof(tmp), "%s", noun);
		} else if (nn && typ != SPE_NOVEL) {
			if (ocl->oc_unique) {
				snprintf(tmp, sizeof(tmp), "%s", actualn);
			} else {
				snprintf(tmp, sizeof(tmp), "%s of %s", noun, actualn);
			}
		} else if (un && *un) {
			snprintf(tmp, sizeof(tmp), "%s called %s", noun, un);
		} else if (dn && *dn) {
			if (obj->oclass == SCROLL_CLASS) {
				snprintf(tmp, sizeof(tmp), "scroll labeled %s", dn);
			} else {
				snprintf(tmp, sizeof(tmp), "%s %s", dn, noun);
			}
		} else {
			snprintf(tmp, sizeof(tmp), "%s", noun);
		}
		break;
	}
	case GEM_CLASS:
		if (!dknown) {
			snprintf(tmp, sizeof(tmp), "%s", (ocl->oc_material == MINERAL) ? "stone" : "gem");
		} else if (nn) {
			snprintf(tmp, sizeof(tmp), "%s", actualn);
		} else if (un && *un) {
			snprintf(tmp, sizeof(tmp), "%s", un);
		} else if (dn && *dn) {
			snprintf(tmp, sizeof(tmp), "%s %s", dn, (ocl->oc_material == MINERAL) ? "stone" : "gem");
		} else {
			snprintf(tmp, sizeof(tmp), "%s", actualn);
		}
		break;
	default:
		if (typ == CORPSE) {
			const char *mn = (dknown && obj->corpsenm >= LOW_PM && obj->corpsenm < NUMMONS)
				? mons[obj->corpsenm].pmnames[0]
				: NULL;
			if (mn && *mn) {
				snprintf(tmp, sizeof(tmp), "%s corpse", mn);
			} else {
				snprintf(tmp, sizeof(tmp), "corpse");
			}
		} else if (!dknown) {
			snprintf(tmp, sizeof(tmp), "%s", (dn && *dn) ? dn : actualn);
		} else if (nn) {
			snprintf(tmp, sizeof(tmp), "%s", actualn);
		} else if (un && *un) {
			snprintf(tmp, sizeof(tmp), "%s", un);
		} else {
			snprintf(tmp, sizeof(tmp), "%s", (dn && *dn) ? dn : actualn);
		}
		break;
	}
	copy_utf8_clean(out, out_sz, tmp);
}

static int tile_in_shop_room_readonly(coordxy x, coordxy y, schar rmno) {
	if (!isok(x, y) || rmno < ROOMOFFSET) return 0;
	int ridx = (int)(unsigned char)rmno - ROOMOFFSET;
	if (ridx < 0 || ridx >= (int)SIZE(svr.rooms) || svr.rooms[ridx].rtype < SHOPBASE) {
		return 0;
	}
	schar r = levl[x][y].roomno;
	if (r == rmno) return 1;
	if (r != SHARED && r != SHARED_PLUS) return 0;
	int step = (r == SHARED) ? 2 : 1;
	int min_x = (int)x - 1;
	int max_x = (int)x + 1;
	int min_y = (int)y - 1;
	int max_y = (int)y + 1;
	if (min_y < 0) min_y += step;
	if (max_y >= ROWNO) max_y -= step;
	for (int cx = min_x; cx <= max_x; cx += step) {
		for (int cy = min_y; cy <= max_y; cy += step) {
			if (isok(cx, cy) && levl[cx][cy].roomno == rmno) {
				return 1;
			}
		}
	}
	return 0;
}

/* Strictly read-only shop debt query replacing doinvbill(0) > 0.
 * Never calls shop_keeper() (which invokes rile_shk() and mutates surcharge/bill prices
 * when the shopkeeper is angry) and never calls in_rooms() (static buffer). */
static int shop_has_unpaid_bill_readonly(char rmno) {
	if (rmno < ROOMOFFSET) return 0;
	int ridx = (int)(unsigned char)rmno - ROOMOFFSET;
	if (ridx < 0 || ridx >= (int)SIZE(svr.rooms)) return 0;
	struct monst *shkp = svr.rooms[ridx].resident;
	if (!shkp || DEADMONSTER(shkp) || !has_eshk(shkp)) return 0;
	const struct eshk *eshkp = ESHK(shkp);
	if (eshkp->shoplevel.dnum != u.uz.dnum || eshkp->shoplevel.dlevel != u.uz.dlevel) {
		return 0;
	}
	if (!tile_in_shop_room_readonly(shkp->mx, shkp->my, eshkp->shoproom)) {
		return 0;
	}
	if (eshkp->debit > 0L || eshkp->loan > 0L) {
		return 1;
	}
	int cnt = eshkp->billct;
	if (cnt > 0) {
		if (cnt > BILLSZ) cnt = BILLSZ;
		const struct bill_x *bill = eshkp->bill_p ? eshkp->bill_p : eshkp->bill;
		for (int i = 0; i < cnt; i++) {
			if (bill[i].useup) return 1;
			const struct obj *obj = find_oid(bill[i].bo_id);
			if (obj && obj->quan < bill[i].bquan) return 1;
		}
	}
	return 0;
}

static void capture_world_locked(void) {
	struct nhrt_world *w = &G.world;
	if (!G.map_drawn || u.uz.dlevel <= 0 || !isok(u.ux, u.uy)) {
		w->ready = 0;
		return;
	}
	record_hero_step_locked(0);
	w->hero_step_seq = G.hero_step_seq;
	w->hero_snap_seq = G.hero_snap_seq;
	memcpy(w->hero_step_x, G.hero_step_x, sizeof(w->hero_step_x));
	memcpy(w->hero_step_y, G.hero_step_y, sizeof(w->hero_step_y));

	/* If the latest step has not yet had post-vision packed (e.g. prompt fired inside
	 * spoteffects before moveloop_core's post-vision cliparound), reuse this loop's vis. */
	uint8_t *fill_vis = NULL;
	uint32_t fill_slot = 0;
	if (G.hero_step_vis_pending) {
		fill_slot = G.hero_step_seq & (NHRT_HERO_STEP_RING - 1);
		fill_vis = G.hero_step_vis[fill_slot];
		memset(fill_vis, 0, NHRT_VIS_PACKED);
	}

	w->ready = 1;
	w->dnum = (int32_t)u.uz.dnum;
	w->dlevel = (int32_t)u.uz.dlevel;
	if (w->dnum != G.door_dnum || w->dlevel != G.door_dlevel) {
		G.door_dnum = w->dnum;
		G.door_dlevel = w->dlevel;
		memset(G.door_mem, 0, sizeof(G.door_mem));
	}
	w->hero_x = (int32_t)u.ux;
	w->hero_y = (int32_t)u.uy;
	w->hp = (int32_t)(Upolyd ? u.mh : u.uhp);
	w->hpmax = (int32_t)(Upolyd ? u.mhmax : u.uhpmax);
	w->pw = (int32_t)u.uen;
	w->pwmax = (int32_t)u.uenmax;
	w->ac = (int32_t)u.uac;
	w->xl = (int32_t)u.ulevel;
	w->gold = (int32_t)money_cnt(gi.invent);
	w->moves = (int32_t)svm.moves;
	w->hungry = (int32_t)u.uhs;
	w->encumbrance = (int32_t)stat_cap_indx();
	w->cond_mask = G.cond_mask;
	w->twoweap = u.twoweap ? 1 : 0;
	w->has_spells = (svs.spl_book[0].sp_id != NO_SPELL) ? 1 : 0;
	w->autopickup = flags.pickup ? 1 : 0;
	w->has_lock_tool = (carrying(SKELETON_KEY) || carrying(LOCK_PICK) || carrying(CREDIT_CARD)) ? 1 : 0;

	copy_utf8_clean(w->hero_name, sizeof(w->hero_name), svp.plname);
	copy_str(w->role_code, sizeof(w->role_code), gu.urole.filecode ? gu.urole.filecode : "");
	{
		char lbuf[BUFSZ];
		lbuf[0] = '\0';
		(void)describe_level(lbuf, 0);
		size_t llen = strlen(lbuf);
		while (llen > 0 && lbuf[llen - 1] == ' ') {
			lbuf[--llen] = '\0';
		}
		copy_utf8_clean(w->level_desc, sizeof(w->level_desc), lbuf);
	}

	w->wep_name[0] = '\0';
	if (uwep) {
		if (Hallucination) {
			copy_str(w->wep_name, sizeof(w->wep_name), "???");
		} else {
			format_obj_readonly(uwep, w->wep_name, sizeof(w->wep_name));
		}
	}

	w->underfoot_kind = NHRT_UNDERFOOT_NONE;
	w->underfoot_count = 0;
	w->underfoot_label[0] = '\0';
	if (!u.uswallow) {
		struct trap *tr = t_at(u.ux, u.uy);
		int can_reach = can_reach_floor(tr && is_pit(tr->ttyp)) ? 1 : 0;
		int can_reach_std = can_reach_floor(FALSE) ? 1 : 0;
		int cmap = glyph_to_cmap(levl[u.ux][u.uy].glyph);
		stairway *st = stairway_at(u.ux, u.uy);
		struct obj *otmp = svl.level.objects[u.ux][u.uy];

		int up_ok = (st && st->up)
			&& (!Blind || can_reach_std || cmap == S_upstair || cmap == S_upladder);
		int dn_ok = (st && !st->up) && can_reach_std && !Levitation;
		int pickup_ok = (otmp != NULL) && can_reach
			&& !(is_pool(u.ux, u.uy) && !Underwater)
			&& !is_lava(u.ux, u.uy)
			&& !notake(gy.youmonst.data);

		if (up_ok) {
			w->underfoot_kind = NHRT_UNDERFOOT_STAIRS_UP;
		} else if (dn_ok) {
			w->underfoot_kind = NHRT_UNDERFOOT_STAIRS_DOWN;
		} else if (pickup_ok) {
			if (Blind || Hallucination) {
				w->underfoot_kind = NHRT_UNDERFOOT_ITEM;
				w->underfoot_count = 1;
			} else {
				uint16_t cnt = 0;
				for (struct obj *o = otmp; o && cnt < 999; o = o->nexthere) {
					cnt++;
				}
				int heavy_box = (cnt == 1 && otmp->dknown
					&& (otmp->otyp == CHEST || otmp->otyp == LARGE_BOX || otmp->otyp == ICE_BOX));
				w->underfoot_kind = heavy_box ? NHRT_UNDERFOOT_CONTAINER : NHRT_UNDERFOOT_ITEM;
				w->underfoot_count = cnt;
				if (otmp->dknown) {
					format_obj_readonly(otmp, w->underfoot_label, sizeof(w->underfoot_label));
				}
			}
		} else if (u.ushops[0] && (count_unpaid(gi.invent) > 0 || shop_has_unpaid_bill_readonly(u.ushops[0]))) {
			w->underfoot_kind = NHRT_UNDERFOOT_SHOP_PAY;
		} else if (can_reach_std) {
			int utyp = levl[u.ux][u.uy].typ;
			if (IS_FOUNTAIN(utyp)) {
				w->underfoot_kind = NHRT_UNDERFOOT_FOUNTAIN;
			} else if (IS_ALTAR(utyp)) {
				w->underfoot_kind = NHRT_UNDERFOOT_ALTAR;
			} else if (IS_SINK(utyp)) {
				w->underfoot_kind = NHRT_UNDERFOOT_SINK;
			} else if (IS_THRONE(utyp)) {
				w->underfoot_kind = NHRT_UNDERFOOT_THRONE;
			} else if (tr && tr->tseen && tr->ttyp != VIBRATING_SQUARE) {
				w->underfoot_kind = NHRT_UNDERFOOT_TRAP;
			}
		}
	}

	uint32_t hflags = 0;
	if (Blind) hflags |= NHRT_HFLAG_BLIND;
	if (Confusion) hflags |= NHRT_HFLAG_CONFUSED;
	if (Stunned) hflags |= NHRT_HFLAG_STUNNED;
	if (Hallucination) hflags |= NHRT_HFLAG_HALLU;
	if (wizard) hflags |= NHRT_HFLAG_WIZARD;
	if (In_tutorial(&u.uz) || (!G.in_game && flags.tutorial)) hflags |= NHRT_HFLAG_TUTORIAL;
	w->hero_flags = hflags;

	uint32_t hash = 2166136261u;
	uint32_t vis_hash = 2166136261u;
	uint32_t floor_sig = 0;
	int32_t ent_n = 0;

	for (int y = 0; y < NHRT_ROWS; y++) {
		for (int x = 0; x < NHRT_COLS; x++) {
			struct nhrt_world_cell *wc = &w->cells[y][x];
			if (x == 0) {
				wc->terrain = NHRT_TERRAIN_STONE;
				wc->orient = NHRT_ORIENT_NONE;
				wc->room = -1;
				wc->vis = NHRT_VIS_UNEXPLORED;
				wc->flags = 0;
				continue;
			}
			const struct rm *loc = &levl[x][y];
			const struct nhrt_cell *mc = &G.cells[y][x];
			int has_glyph = (mc->glyph != NO_GLYPH && mc->ch != ' ' && mc->ch != 0);
			/* Determine terrain visibility strictly from player sight/exploration state
			 * (never from floating detected-monster/object glyphs on unknown cells). */
			uint8_t vis = NHRT_VIS_UNEXPLORED;
			if (cansee(x, y)) {
				vis = NHRT_VIS_VISIBLE;
			} else if (loc->seenv != 0 || svl.lastseentyp[x][y] != STONE) {
				vis = NHRT_VIS_EXPLORED;
			}

			uint8_t terrain = NHRT_TERRAIN_STONE;
			uint8_t orient = NHRT_ORIENT_NONE;
			if (vis == NHRT_VIS_VISIBLE) {
				classify_typ_terrain((int)loc->typ, loc, 1, &terrain, &orient);
				G.door_mem[y][x] = is_door_terrain(terrain) ? terrain : 0;
			} else if (vis == NHRT_VIS_EXPLORED) {
				int seen_typ = (int)svl.lastseentyp[x][y];
				if (seen_typ == DOOR) {
					uint8_t ct = NHRT_TERRAIN_CLOSED_DOOR;
					uint8_t co = loc->horizontal ? NHRT_ORIENT_EW : NHRT_ORIENT_NS;
					if (glyph_is_cmap(loc->glyph)
						&& classify_cmap_terrain(glyph_to_cmap(loc->glyph), loc, &ct, &co)
						&& is_door_terrain(ct)) {
						if (ct == NHRT_TERRAIN_DOORWAY && G.door_mem[y][x] == NHRT_TERRAIN_BROKEN_DOOR) {
							ct = NHRT_TERRAIN_BROKEN_DOOR;
						}
						G.door_mem[y][x] = ct;
						terrain = ct;
						orient = co;
					} else if (G.door_mem[y][x] != 0) {
						terrain = G.door_mem[y][x];
						orient = loc->horizontal ? NHRT_ORIENT_EW : NHRT_ORIENT_NS;
					} else {
						/* Explored door covered by an entity glyph without cached sub-state:
						 * safe closed fallback, never peek live doormask outside FOV. */
						terrain = NHRT_TERRAIN_CLOSED_DOOR;
						orient = loc->horizontal ? NHRT_ORIENT_EW : NHRT_ORIENT_NS;
					}
				} else if (seen_typ != STONE) {
					/* Use NetHack's native per-level svl.lastseentyp[][] (persisted across
					 * levels & saves via save.c/restore.c and reset on new level generation
					 * via dungeon.c:2883) so wall_angle()->S_stone and S_darkroom display
					 * glyphs never overwrite confirmed structure when walking past walls. */
					classify_typ_terrain(seen_typ, loc, 0, &terrain, &orient);
					G.door_mem[y][x] = 0;
				} else if (glyph_is_cmap(loc->glyph)
					&& classify_cmap_terrain(glyph_to_cmap(loc->glyph), loc, &terrain, &orient)) {
					if (terrain == NHRT_TERRAIN_DOORWAY && G.door_mem[y][x] == NHRT_TERRAIN_BROKEN_DOOR) {
						terrain = NHRT_TERRAIN_BROKEN_DOOR;
					}
					G.door_mem[y][x] = is_door_terrain(terrain) ? terrain : 0;
				} else {
					terrain = NHRT_TERRAIN_STONE;
					orient = NHRT_ORIENT_NONE;
					G.door_mem[y][x] = 0;
				}
			} else {
				G.door_mem[y][x] = 0;
				/* Do not leak or rehash unseen door-state changes outside player knowledge */
				classify_typ_terrain((int)loc->typ, loc, 0, &terrain, &orient);
			}

			int room_idx = (int)loc->roomno - ROOMOFFSET;
			if (room_idx < 0 || room_idx > 120) room_idx = -1;

			uint8_t cflags = 0;
			if (loc->lit || templit(x, y)) cflags |= NHRT_WFLAG_LIT;

			int is_hero = (x == u.ux && y == u.uy);
			if (is_hero) {
				cflags |= NHRT_WFLAG_HERO;
			}
			if (has_glyph) {
				/* Trust solely NetHack's current displayed glyph (includes detected/telepathy/
				 * warning/invisible-remembered/object/trap glyphs without peeking hidden structs). */
				if (glyph_is_monster(mc->glyph)
					|| glyph_is_warning(mc->glyph)
					|| glyph_is_invisible(mc->glyph)) {
					if (!is_hero) {
						int is_pet = glyph_is_pet(mc->glyph) != 0;
						uint8_t eflags = is_pet ? NHRT_EFLAG_PEACEFUL : 0;
						if (!is_pet && glyph_is_monster(mc->glyph)) {
							struct monst *mt = m_at(x, y);
							if (mt && !DEADMONSTER(mt) && canspotmon(mt) && (mt->mpeaceful || mt->mtame)) {
								eflags |= NHRT_EFLAG_PEACEFUL;
							}
						}
						cflags |= is_pet ? NHRT_WFLAG_PET : NHRT_WFLAG_MON;
						push_entity_locked(w, &ent_n, x, y,
							is_pet ? NHRT_ENT_PET : NHRT_ENT_MONSTER, eflags, mc);
					}
				} else if (glyph_is_object(mc->glyph)) {
					uint8_t eflags = 0;
					if (!Hallucination && glyph_is_normal_object(mc->glyph)) {
						/* Strictly display-only container check from the visible object glyph
						 * (never peeks live svl.level.objects or triggers identification). */
						int otyp = glyph_to_obj(mc->glyph);
						if (otyp >= LARGE_BOX && otyp <= BAG_OF_TRICKS) {
							eflags |= NHRT_EFLAG_CONTAINER;
						}
					}
					cflags |= NHRT_WFLAG_OBJ;
					push_entity_locked(w, &ent_n, x, y, NHRT_ENT_ITEM, eflags, mc);
				} else if (glyph_is_trap(mc->glyph)) {
					cflags |= NHRT_WFLAG_TRAP;
					push_entity_locked(w, &ent_n, x, y, NHRT_ENT_TRAP, 0, mc);
				}
			}

			wc->terrain = terrain;
			wc->orient = orient;
			wc->room = (int8_t)room_idx;
			wc->vis = vis;
			wc->flags = cflags;
			if (fill_vis) {
				int vidx = y * NHRT_COLS + x;
				fill_vis[vidx >> 2] |= (uint8_t)(vis << ((vidx & 3) * 2));
			}

			if (!floor_sig && (terrain == NHRT_TERRAIN_ROOM_LIT || terrain == NHRT_TERRAIN_ROOM_DARK)) {
				floor_sig = (uint32_t)(x * 31 + y * 97);
			}
			/* Hash static terrain layout so terrain_ver only bumps on structural map changes.
			 * Normalize ROOM_DARK -> ROOM_LIT because both share identical geometry and FOV
			 * updates lighting via vis_ver / WFLAG_LIT without rebuilding the scene. */
			uint8_t struct_terrain = (terrain == NHRT_TERRAIN_ROOM_DARK) ? NHRT_TERRAIN_ROOM_LIT : terrain;
			uint32_t cell_sig = ((uint32_t)struct_terrain)
				| ((uint32_t)orient << 8)
				| ((uint32_t)(uint8_t)(room_idx + 1) << 16);
			hash ^= cell_sig;
			hash *= 16777619u;

			vis_hash ^= ((uint32_t)vis | ((uint32_t)(terrain != NHRT_TERRAIN_STONE) << 3));
			vis_hash *= 16777619u;
		}
	}
	w->entity_count = ent_n;
	if (fill_vis) {
		G.hero_step_vis_seq[fill_slot] = G.hero_step_seq;
		G.hero_step_vis_pending = 0;
	}

	w->level_seed = (uint32_t)w->dnum * 1009u + (uint32_t)w->dlevel * 9176u + floor_sig + 2452u;
	if (hash != G.last_terrain_hash || w->dnum != G.last_dnum || w->dlevel != G.last_dlevel) {
		G.last_terrain_hash = hash;
		G.last_dnum = w->dnum;
		G.last_dlevel = w->dlevel;
		w->terrain_ver++;
	}
	if (vis_hash != G.last_vis_hash) {
		G.last_vis_hash = vis_hash;
		w->vis_ver++;
	}
}

static void win_clear_contents(struct nh_window *w) {
	if (!w) return;
	for (int32_t i = 0; i < w->line_count; i++) {
		free(w->lines[i].text);
	}
	w->line_count = 0;
	for (int32_t i = 0; i < w->item_count; i++) {
		free(w->items[i].text);
	}
	w->item_count = 0;
	w->prompt[0] = '\0';
	w->text_kind = NHRT_TEXT_DEFAULT;
	w->text_tag[0] = '\0';
	w->curs_x = 0;
	w->curs_y = 0;
}

static void win_free(struct nh_window *w) {
	if (!w) return;
	win_clear_contents(w);
	free(w->lines);
	free(w->items);
	memset(w, 0, sizeof(*w));
}

static struct nh_window *get_win_locked(winid id) {
	if (id <= 0 || id >= MAX_WINDOWS) return NULL;
	if (!G.windows[id].active) return NULL;
	return &G.windows[id];
}

static void win_append_line_locked(struct nh_window *w, int32_t attr, const char *str) {
	if (!w) return;
	if (w->line_count >= w->line_cap) {
		int32_t new_cap = w->line_cap ? w->line_cap * 2 : 32;
		struct nh_text_entry *nl = (struct nh_text_entry *)realloc(w->lines, (size_t)new_cap * sizeof(*nl));
		if (!nl) return;
		w->lines = nl;
		w->line_cap = new_cap;
	}
	w->lines[w->line_count].attr = attr;
	w->lines[w->line_count].text = dup_utf8_clean(str);
	w->line_count++;
}

static void win_append_item_locked(
	struct nh_window *w,
	const glyph_info *g,
	const ANY_P *id,
	char ch,
	char gch,
	int32_t attr,
	int32_t color,
	const char *str,
	uint32_t itemflags
) {
	if (!w) return;
	if (w->item_count >= w->item_cap) {
		int32_t new_cap = w->item_cap ? w->item_cap * 2 : 32;
		struct nh_menu_entry *ni = (struct nh_menu_entry *)realloc(w->items, (size_t)new_cap * sizeof(*ni));
		if (!ni) return;
		w->items = ni;
		w->item_cap = new_cap;
	}
	struct nh_menu_entry *e = &w->items[w->item_count++];
	memset(e, 0, sizeof(*e));
	if (id) {
		e->identifier = *id;
		e->selectable = (id->a_void != NULL) ? 1 : 0;
	}
	e->glyph = g ? g->glyph : NO_GLYPH;
	e->ch = ch;
	e->gch = gch;
	e->attr = attr;
	e->color = color;
	e->itemflags = itemflags;
	e->preselected = (itemflags & MENU_ITEMFLAGS_SELECTED) ? 1 : 0;
	e->text = dup_utf8_clean(str);
}

static void push_history_locked(const char *msg) {
	if (!msg || !*msg) return;
	int32_t slot;
	if (G.history_count < NHRT_MAX_HISTORY) {
		slot = (G.history_head + G.history_count) % NHRT_MAX_HISTORY;
		G.history_count++;
	} else {
		slot = G.history_head;
		G.history_head = (G.history_head + 1) % NHRT_MAX_HISTORY;
	}
	copy_utf8_clean(G.history[slot], NHRT_LINE_BUF, msg);
}

/* Strictly read-only speaker lookup for visible NPC verbalize/speech lines.
 * Never reveals hidden/invisible/out-of-FOV monsters and never calls shop_keeper(). */
static void format_speaker_readonly(const struct monst *m, char *out, size_t cap) {
	out[0] = '\0';
	if (!m || Hallucination) return;
	const char *src = NULL;
	if (m->isshk && has_eshk(m)) {
		const char *sn = ESHK(m)->shknam;
		if (sn && sn[0]) {
			/* NetHack prefixes non-person/special shopkeeper names with '_', '+', '-', '.', '|' */
			if (sn[0] == '_' || sn[0] == '+' || sn[0] == '-' || sn[0] == '.' || sn[0] == '|') {
				sn++;
			}
			if (sn[0]) src = sn;
		}
	}
	if (!src && has_mgivenname(m) && MGIVENNAME(m)[0]) {
		src = MGIVENNAME(m);
	}
	if (!src && m->data) {
		const char *pm = pmname(m->data, m->female ? FEMALE : MALE);
		if (pm && pm[0]) {
			src = pm;
		}
	}
	if (!src) return;
	copy_utf8_clean(out, cap, src);
	if (out[0] >= 'a' && out[0] <= 'z') {
		out[0] = (char)(out[0] - 'a' + 'A');
	}
}

static void resolve_visible_speaker_readonly(int16_t *out_x, int16_t *out_y, char *out_name, size_t cap) {
	*out_x = -1;
	*out_y = -1;
	out_name[0] = '\0';
#ifdef SND_SPEECH
	if (!G.in_game || u.uz.dlevel <= 0 || !isok(u.ux, u.uy) || Blind) return;
	/* Only bind speaker coordinates/name when NetHack explicitly declared the voice
	 * via SetVoice() on this message (never guess from nearby bystanders or blame
	 * NPCs for deity/artifact/throne/narrator voices). */
	if ((gp.pline_flags & PLINE_SPEECH) == 0) return;

	struct monst *best = NULL;
	int32_t mi = gv.voice.moreinfo;
	if (mi != 0) {
		if ((mi & voice_oracle) != 0) {
			if (u.dx != 0 || u.dy != 0) {
				int tx = (int)u.ux + (int)u.dx;
				int ty = (int)u.uy + (int)u.dy;
				if (isok(tx, ty)) {
					struct monst *m = m_at(tx, ty);
					if (m && !DEADMONSTER(m) && m->mnum == PM_ORACLE && canspotmon(m)) {
						best = m;
					}
				}
			}
			if (!best) {
				for (int dy = -1; dy <= 1 && !best; dy++) {
					for (int dx = -1; dx <= 1; dx++) {
						if (dx == 0 && dy == 0) continue;
						int tx = (int)u.ux + dx;
						int ty = (int)u.uy + dy;
						if (!isok(tx, ty)) continue;
						struct monst *m = m_at(tx, ty);
						if (m && !DEADMONSTER(m) && m->mnum == PM_ORACLE && canspotmon(m)) {
							best = m;
							break;
						}
					}
				}
			}
		}
		/* voice_deity / voice_talking_artifact / voice_throne / voice_death -> nameless */
	} else if (gv.voice.serialno > 2) {
		unsigned target_id = (unsigned)gv.voice.serialno;
		for (struct monst *m = fmon; m; m = m->nmon) {
			if (m->m_id == target_id) {
				if (!DEADMONSTER(m) && canspotmon(m)) {
					best = m;
				}
				break;
			}
		}
	}
	if (best) {
		*out_x = (int16_t)best->mx;
		*out_y = (int16_t)best->my;
		format_speaker_readonly(best, out_name, cap);
	}
#else
	(void)cap;
#endif
}

static void push_message_locked(int32_t attr, const char *str) {
	extern const char what_is_a_location[];
	if (!str || !*str) return;
	if (strstr(str, what_is_a_location) != NULL) {
		G.in_whatis_lookup = 1;
	}
	uint8_t mflags = 0;
	if ((attr & ATR_URGENT) || (gp.pline_flags & URGENT_MESSAGE)) {
		mflags |= NHRT_MFLAG_URGENT;
	}
	if ((gp.pline_flags & PLINE_VERBALIZE) != 0
		|| ((gp.pline_flags & PLINE_SPEECH) != 0 && str[0] == '"')) {
		mflags |= NHRT_MFLAG_VERBALIZE;
	}
	if (attr & ATR_NOHISTORY) {
		mflags |= NHRT_MFLAG_NOHISTORY;
	} else {
		push_history_locked(str);
	}
	int16_t sx = -1;
	int16_t sy = -1;
	char spk[48];
	spk[0] = '\0';
	if ((mflags & NHRT_MFLAG_VERBALIZE) != 0) {
		resolve_visible_speaker_readonly(&sx, &sy, spk, sizeof(spk));
	}
	uint32_t seq = ++G.msg_seq;
	int32_t slot;
	if (G.message_count < NHRT_MAX_MSG_LINES) {
		slot = G.message_count++;
	} else {
		memmove(G.messages[0], G.messages[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * NHRT_LINE_BUF);
		memmove(&G.message_flags[0], &G.message_flags[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(G.message_flags[0]));
		memmove(&G.message_seqs[0], &G.message_seqs[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(G.message_seqs[0]));
		memmove(&G.message_sx[0], &G.message_sx[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(G.message_sx[0]));
		memmove(&G.message_sy[0], &G.message_sy[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(G.message_sy[0]));
		memmove(G.message_speaker[0], G.message_speaker[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(G.message_speaker[0]));
		slot = NHRT_MAX_MSG_LINES - 1;
	}
	copy_utf8_clean(G.messages[slot], NHRT_LINE_BUF, str);
	G.message_flags[slot] = mflags;
	G.message_seqs[slot] = seq;
	G.message_sx[slot] = sx;
	G.message_sy[slot] = sy;
	copy_str(G.message_speaker[slot], sizeof(G.message_speaker[slot]), spk);
	G.generation++;
}

static void sync_dir_keys_locked(void) {
	if (!gc.Cmd.dirchars) return;
	uint32_t cur = (uint32_t)gc.Cmd.serialno;
	if (G.dir_inited && G.dir_serial == cur) return;
	for (int d = 0; d < NHRT_N_DIRS; d++) {
		unsigned char w = (unsigned char)cmd_from_dir(d, MV_WALK);
		if (!w) w = (unsigned char)gc.Cmd.dirchars[d];
		unsigned char r = (unsigned char)cmd_from_dir(d, MV_RUN);
		G.dir_walk[d] = w;
		G.dir_run[d] = r ? r : w;
	}
	G.dir_serial = cur;
	G.dir_inited = 1;
}

static void wait_for_reply_locked(int32_t kind) {
	commit_status_locked();
	capture_world_locked();
	sync_dir_keys_locked();
	G.prompt_kind = kind;
	int32_t istate = (int32_t)program_state.input_state;
	uint8_t erase_key = 0;
	if (kind == NHRT_PROMPT_POSKEY && istate == NHRT_INPUT_COMMAND) {
		/* First commandInp after moveloop_core()'s get_nh_event() is an idle top-level
		 * command; subsequent commandInp reads in the same turn are count or g/G/m/F prefixes. */
		if (G.turn_cmd_read) {
			istate = NHRT_INPUT_COMMAND_PREFIX;
		}
		if (G.count_active) {
			erase_key = (G.count_val > 0L)
				? (uint8_t)'\b'
				: (uint8_t)(unsigned char)gc.Cmd.spkeys[NHKF_ESC];
		}
		G.turn_cmd_read = 1;
	} else {
		G.count_active = 0;
		G.count_val = 0;
	}
	G.prompt_input_state = istate;
	G.prompt_erase_key = erase_key;
	G.reply.ready = 0;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	while (!G.reply.ready && !G.stopping) {
		nh_cond_wait(&G.cv, &G.mu);
	}
	int abort_now = G.stopping;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.prompt_win = 0;
	G.prompt_input_state = NHRT_INPUT_OTHER;
	G.prompt_erase_key = 0;
	G.generation++;
	if (abort_now) {
		nh_mutex_unlock(&G.mu);
		clearlocks();
		nh_terminate(EXIT_SUCCESS);
	}
}

static const struct ext_func_tab *g_ec_therecmdmenu = NULL;
static const struct ext_func_tab *g_ec_retravel = NULL;

static void init_mouse_extcmds(void) {
	if (g_ec_therecmdmenu && g_ec_retravel) return;
	for (const struct ext_func_tab *e = extcmdlist; e->ef_txt; e++) {
		if (!strcmp(e->ef_txt, "therecmdmenu")) {
			g_ec_therecmdmenu = e;
		} else if (!strcmp(e->ef_txt, "retravel")) {
			g_ec_retravel = e;
		}
		if (g_ec_therecmdmenu && g_ec_retravel) break;
	}
}

static void nhw_exit_nhwindows(const char *str);

static void nhw_init_nhwindows(int *argcp, char **argv) {
	(void)argcp;
	(void)argv;
	init_mouse_extcmds();
	iflags.window_inited = TRUE;
	iflags.toptenwin = TRUE;
	windowprocs.wincap2 |= WC2_FLUSH_STATUS;
	nh_mutex_lock(&G.mu);
	clear_map_locked();
	G.generation++;
	nh_mutex_unlock(&G.mu);
}

static void nhw_player_selection(void) {
	if (!genl_player_setup(20)) {
		clearlocks();
		nhw_exit_nhwindows("Cancelled.");
		nh_terminate(EXIT_SUCCESS);
	}
}

static void nhw_askname(void) {
	char buf[BUFSZ];
	buf[0] = '\0';
	getlin("Who are you?", buf);
	if (buf[0] == '\033' || buf[0] == '\0') {
		clearlocks();
		nhw_exit_nhwindows("Cancelled.");
		nh_terminate(EXIT_SUCCESS);
	}
	copy_str(svp.plname, PL_NSIZ, buf);
}

static void nhw_get_nh_event(void) {
	G.turn_cmd_read = 0;
	G.count_active = 0;
	G.count_val = 0;
	if (!G.in_game) {
		nh_mutex_lock(&G.mu);
		if (!G.in_game) {
			G.in_game = 1;
			G.generation++;
			nh_cond_broadcast(&G.cv);
		}
		nh_mutex_unlock(&G.mu);
	}
}

static void nhw_exit_nhwindows(const char *str) {
	nh_mutex_lock(&G.mu);
	copy_str(G.exit_msg, NHRT_LINE_BUF, str ? str : "Game ended.");
	if (program_state.savefile_completed > 0) {
		G.exit_saved = 1;
	}
	nh_mutex_unlock(&G.mu);
	/* Return cleanly so save.c / end.c proceeds into nh_terminate() to run
	 * freedynamicdata(), dlb_cleanup(), and l_nhcore_done() before unwinding. */
}

static void nhw_suspend_nhwindows(const char *str) { (void)str; }
static void nhw_resume_nhwindows(void) { }

static winid nhw_create_nhwindow(int type) {
	nh_mutex_lock(&G.mu);
	winid assigned = WIN_ERR;
	for (int i = 1; i < MAX_WINDOWS; i++) {
		if (!G.windows[i].active) {
			G.windows[i].active = 1;
			G.windows[i].type = type;
			assigned = i;
			break;
		}
	}
	if (assigned != WIN_ERR) {
		if (type == NHW_MESSAGE && G.win_message == 0) G.win_message = assigned;
		else if (type == NHW_STATUS && G.win_status == 0) G.win_status = assigned;
		else if (type == NHW_MAP && G.win_map == 0) G.win_map = assigned;
		else if (type == NHW_PERMINVENT) G.win_perminv = assigned;
	}
	nh_mutex_unlock(&G.mu);
	return assigned;
}

static void nhw_clear_nhwindow(winid w) {
	nh_mutex_lock(&G.mu);
	if (w == G.win_map || w == WIN_MAP) {
		clear_map_locked();
	} else if (w == G.win_message || w == WIN_MESSAGE) {
		/* Keep recent messages visible as a rolling log across 2 Hz turns. */
		G.clear_msgs_on_next = 0;
	} else if (w == G.win_status || w == WIN_STATUS) {
		memset(G.status_buf, 0, sizeof(G.status_buf));
		G.status_buf_rows = 0;
		G.status_curs_y = 0;
		G.status_buf_dirty = 1;
		nh_mutex_unlock(&G.mu);
		return;
	} else {
		win_clear_contents(get_win_locked(w));
	}
	G.generation++;
	nh_mutex_unlock(&G.mu);
}

static void nhw_display_nhwindow(winid w, boolean blocking) {
	nh_mutex_lock(&G.mu);
	struct nh_window *win = get_win_locked(w);
	int is_modal = (win && (win->type == NHW_TEXT || win->type == NHW_MENU));
	if (is_modal && (blocking || win->line_count > 0)) {
		if (!blocking && win->type == NHW_MENU && win->text_kind == NHRT_TEXT_DEFAULT && G.in_whatis_lookup) {
			win->text_kind = NHRT_TEXT_ENCYCLOPEDIA;
			copy_str(win->text_tag, sizeof(win->text_tag), "data");
		}
		G.prompt_win = w;
		G.prompt_how = PICK_NONE;
		copy_str(G.prompt_query, NHRT_LINE_BUF, win->prompt[0] ? win->prompt : "");
		wait_for_reply_locked(NHRT_PROMPT_TEXT);
	} else if (blocking && (w == G.win_map || w == WIN_MAP)) {
		G.prompt_win = w;
		wait_for_reply_locked(NHRT_PROMPT_KEY);
	} else if (w == G.win_status || w == WIN_STATUS) {
		if (G.status_buf_dirty) {
			commit_status_locked();
			G.generation++;
		}
	} else {
		G.generation++;
	}
	nh_mutex_unlock(&G.mu);
}

static void nhw_destroy_nhwindow(winid w) {
	nh_mutex_lock(&G.mu);
	if (w > 0 && w < MAX_WINDOWS) {
		win_free(&G.windows[w]);
		if (w == G.win_message) G.win_message = 0;
		if (w == G.win_status) G.win_status = 0;
		if (w == G.win_map) G.win_map = 0;
		if (w == G.win_perminv) G.win_perminv = 0;
	}
	G.generation++;
	nh_mutex_unlock(&G.mu);
}

static void nhw_curs(winid w, int x, int y) {
	nh_mutex_lock(&G.mu);
	if (w == G.win_map || w == WIN_MAP) {
		record_hero_step_locked(0);
		G.curs_x = x;
		G.curs_y = y;
	} else if (w == G.win_status || w == WIN_STATUS) {
		G.status_curs_y = y;
	} else {
		struct nh_window *win = get_win_locked(w);
		if (win) {
			win->curs_x = x;
			win->curs_y = y;
		}
	}
	G.generation++;
	nh_mutex_unlock(&G.mu);
}

static void nhw_putstr(winid w, int attr, const char *str) {
	nh_mutex_lock(&G.mu);
	if (w == G.win_message || w == WIN_MESSAGE) {
		push_message_locked(attr, str);
	} else if (w == G.win_status || w == WIN_STATUS) {
		int row = G.status_curs_y;
		if (row >= 0 && row < NHRT_STATUS_ROWS) {
			copy_utf8_clean(G.status_buf[row], NHRT_LINE_BUF, str);
			if (row + 1 > G.status_buf_rows) G.status_buf_rows = row + 1;
			G.status_curs_y = row + 1;
			G.status_buf_dirty = 1;
		}
	} else if (w == G.win_map || w == WIN_MAP) {
		int y = G.curs_y;
		int x = G.curs_x;
		if (str && y >= 0 && y < NHRT_ROWS) {
			for (const char *p = str; *p && x < NHRT_COLS; p++, x++) {
				if (x >= 0) {
					struct nhrt_cell *c = &G.cells[y][x];
					c->ch = (unsigned char)*p;
					c->color = NO_COLOR;
					c->flags = 0;
					c->utf8[0] = *p;
					c->utf8[1] = '\0';
				}
			}
			G.curs_x = x;
		}
		G.generation++;
	} else {
		struct nh_window *win = get_win_locked(w);
		if (win) {
			win_append_line_locked(win, attr, str);
			G.generation++;
		}
	}
	nh_mutex_unlock(&G.mu);
}

static int32_t classify_display_file_kind(const char *fname) {
	if (!fname || !*fname) return NHRT_TEXT_SCROLL;
	const char *base = fname;
	for (const char *p = fname; *p; p++) {
		if (*p == '/' || *p == '\\') base = p + 1;
	}
	if (strcmpi(base, "help") == 0
		|| strcmpi(base, "hh") == 0
		|| strcmpi(base, "cmdhelp") == 0
		|| strcmpi(base, "opthelp") == 0
		|| strcmpi(base, "optmenuhelp") == 0
		|| strcmpi(base, "wizhelp") == 0
		|| strcmpi(base, "usage") == 0
		|| strcmpi(base, "license") == 0) {
		return NHRT_TEXT_HELP;
	}
	return NHRT_TEXT_SCROLL;
}

static void tag_text_window(winid w, int32_t kind, const char *tag) {
	nh_mutex_lock(&G.mu);
	struct nh_window *win = get_win_locked(w);
	if (win) {
		win->text_kind = kind;
		copy_str(win->text_tag, sizeof(win->text_tag), tag ? tag : "");
	}
	nh_mutex_unlock(&G.mu);
}

static void nhw_display_file(const char *fname, boolean complain) {
	dlb *fp = fname ? dlb_fopen(fname, RDTMODE) : NULL;
	if (!fp) {
		if (complain) {
			pline("Cannot open %s.", fname ? fname : "(null)");
		}
		return;
	}
	winid tw = create_nhwindow(NHW_TEXT);
	tag_text_window(tw, classify_display_file_kind(fname), fname);
	char line[BUFSZ];
	while (dlb_fgets(line, (int)sizeof(line), fp) != NULL) {
		size_t len = strlen(line);
		while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
			line[--len] = '\0';
		}
		putstr(tw, ATR_NONE, line);
	}
	dlb_fclose(fp);
	display_nhwindow(tw, TRUE);
	destroy_nhwindow(tw);
}

static void nhw_outrip(winid tmpwin, int how, time_t when) {
	tag_text_window(tmpwin, NHRT_TEXT_TOMBSTONE, "outrip");
	genl_outrip(tmpwin, how, when);
}

static void nhw_start_menu(winid w, unsigned long mbehavior) {
	nh_mutex_lock(&G.mu);
	struct nh_window *win = get_win_locked(w);
	if (win) {
		win_clear_contents(win);
		win->mbehavior = mbehavior;
	}
	nh_mutex_unlock(&G.mu);
}

static void nhw_add_menu(winid w, const glyph_info *g, const ANY_P *id,
                         char ch, char gch, int attr, int clr,
                         const char *str, unsigned int itemflags) {
	nh_mutex_lock(&G.mu);
	struct nh_window *win = get_win_locked(w);
	if (win) {
		win_append_item_locked(win, g, id, ch, gch, attr, clr, str, itemflags);
	}
	nh_mutex_unlock(&G.mu);
}

static void nhw_end_menu(winid w, const char *prompt) {
	nh_mutex_lock(&G.mu);
	struct nh_window *win = get_win_locked(w);
	if (win) {
		copy_str(win->prompt, NHRT_LINE_BUF, prompt);
		int next_let = 0;
		for (int32_t i = 0; i < win->item_count; i++) {
			struct nh_menu_entry *e = &win->items[i];
			if (e->selectable && e->ch == 0) {
				if (next_let < 26) e->ch = (char)('a' + next_let);
				else if (next_let < 52) e->ch = (char)('A' + (next_let - 26));
				next_let++;
			}
		}
		G.generation++;
	}
	nh_mutex_unlock(&G.mu);
}

static int nhw_select_menu(winid w, int how, MENU_ITEM_P **menu_list) {
	int ret = 0;
	if (menu_list) *menu_list = NULL;
	nh_mutex_lock(&G.mu);
	struct nh_window *win = get_win_locked(w);
	if (win) {
		if (strncmp(win->prompt, "What do you want to look at:", 28) == 0) {
			G.in_whatis_lookup = 1;
		}
		G.prompt_win = w;
		G.prompt_how = how;
		copy_str(G.prompt_query, NHRT_LINE_BUF, win->prompt);
		wait_for_reply_locked(NHRT_PROMPT_MENU);
		if (G.stopping || G.reply.cancelled) {
			ret = -1;
		} else if (how == PICK_NONE || G.reply.menu_count <= 0) {
			ret = 0;
		} else {
			int32_t valid = 0;
			for (int32_t i = 0; i < G.reply.menu_count; i++) {
				int32_t idx = G.reply.menu_indices[i];
				if (idx >= 0 && idx < win->item_count && win->items[idx].selectable) {
					valid++;
				}
			}
			if (valid > 0 && menu_list) {
				MENU_ITEM_P *out = (MENU_ITEM_P *)alloc((size_t)valid * sizeof(MENU_ITEM_P));
				int32_t pos = 0;
				for (int32_t i = 0; i < G.reply.menu_count; i++) {
					int32_t idx = G.reply.menu_indices[i];
					if (idx >= 0 && idx < win->item_count && win->items[idx].selectable) {
						out[pos].item = win->items[idx].identifier;
						out[pos].count = (long)G.reply.menu_counts[i];
						out[pos].itemflags = win->items[idx].itemflags;
						pos++;
					}
				}
				*menu_list = out;
				ret = valid;
			}
		}
	}
	nh_mutex_unlock(&G.mu);
	return ret;
}

static char nhw_message_menu(char let, int how, const char *mesg) {
	/* Match tty_message_menu (3rd/nh/win/tty/wintty.c:2861): PICK_NONE only displays
	 * the single-item line in the message feed and returns 0 without blocking. */
	if (how == PICK_NONE) {
		if (mesg && mesg[0]) {
			nhw_putstr(WIN_MESSAGE, 0, mesg);
		}
		return 0;
	}
	char ans = 0;
	nh_mutex_lock(&G.mu);
	copy_str(G.prompt_query, NHRT_LINE_BUF, mesg);
	G.prompt_resp[0] = '\0';
	G.prompt_how = how;
	G.prompt_def = let;
	wait_for_reply_locked(NHRT_PROMPT_MSGMENU);
	if (!G.stopping) {
		int k = G.reply.key;
		if (k == '\033') {
			ans = '\033';
		} else if (how == PICK_ONE && let != 0 && k == (unsigned char)let) {
			ans = let;
		} else {
			ans = 0;
		}
	}
	nh_mutex_unlock(&G.mu);
	return ans;
}

static void nhw_mark_synch(void) {
	nh_mutex_lock(&G.mu);
	commit_status_locked();
	capture_world_locked();
	G.generation++;
	nh_mutex_unlock(&G.mu);
}

static void nhw_wait_synch(void) {
	nhw_mark_synch();
}

#ifdef CLIPPING
static void nhw_cliparound(int x, int y) {
	nh_mutex_lock(&G.mu);
	record_hero_step_locked(
		(x == (int)u.ux && y == (int)u.uy && u.umoved && !gv.vision_full_recalc) ? 1 : 0);
	nh_mutex_unlock(&G.mu);
}
#endif
#ifdef POSITIONBAR
static void nhw_update_positionbar(char *posbar) { (void)posbar; }
#endif

static void nhw_print_glyph(winid w, coordxy x, coordxy y,
                            const glyph_info *g, const glyph_info *bg) {
	(void)bg;
	if ((w == G.win_map || w == WIN_MAP) && g && x >= 0 && x < NHRT_COLS && y >= 0 && y < NHRT_ROWS) {
		nh_mutex_lock(&G.mu);
		G.map_drawn = 1;
		record_hero_step_locked(0);
		struct nhrt_cell *c = &G.cells[y][x];
		c->glyph = g->glyph;
		c->ch = g->ttychar;
		c->color = g->gm.sym.color;
		c->flags = g->gm.glyphflags;
#ifdef ENHANCED_SYMBOLS
		if (g->gm.u && g->gm.u->utf8str && g->gm.u->utf8str[0]) {
			copy_str(c->utf8, sizeof(c->utf8), (const char *)g->gm.u->utf8str);
		} else
#endif
		{
			int ch = g->ttychar;
			if (ch >= 32 && ch < 127) {
				c->utf8[0] = (char)ch;
				c->utf8[1] = '\0';
			} else {
				c->utf8[0] = ' ';
				c->utf8[1] = '\0';
			}
		}
		G.generation++;
		nh_mutex_unlock(&G.mu);
	}
}

static void nhw_raw_print(const char *str) {
	if (str && *str) {
		fprintf(stderr, "[nh] %s\n", str);
		nh_mutex_lock(&G.mu);
		push_message_locked(ATR_NONE, str);
		nh_mutex_unlock(&G.mu);
	}
}

static void nhw_raw_print_bold(const char *str) {
	nhw_raw_print(str);
}

static int nhw_nhgetch(void) {
	int ch = '\033';
	nh_mutex_lock(&G.mu);
	wait_for_reply_locked(NHRT_PROMPT_KEY);
	if (!G.stopping) ch = G.reply.key;
	nh_mutex_unlock(&G.mu);
	return ch;
}

static int find_ext_cmd_by_fn(int (*fn)(void)) {
	if (!fn) return -1;
	const struct ext_func_tab *ec = ext_func_tab_from_func(fn);
	return ec ? (int)(ec - extcmdlist) : -1;
}

static int find_ext_cmd_by_name(const char *name) {
	if (!name) return -1;
	for (int i = 0; extcmdlist[i].ef_txt != NULL; i++) {
		if (strcmp(extcmdlist[i].ef_txt, name) == 0) {
			return i;
		}
	}
	return -1;
}

static const char *DIR_MOVE_CMD[8] = {
	"movewest",
	"movenorthwest",
	"movenorth",
	"movenortheast",
	"moveeast",
	"movesoutheast",
	"movesouth",
	"movesouthwest",
};

static int dispatch_tile_action(int32_t act, coordxy tx, coordxy ty) {
	if (!isok(tx, ty)) return 0;
	int dx = (int)tx - (int)u.ux;
	int dy = (int)ty - (int)u.uy;
	int adj = next2u(tx, ty) ? 1 : 0;
	int on_self = u_at(tx, ty) ? 1 : 0;

	int ext_idx = -1;
	int push_dir = 0;
	schar dir_dz = 0;
	char push_key = 0;
	int set_clicklook = 0;

	switch (act) {
	case NHRT_TACT_OPEN:
		if (!adj) return 0;
		ext_idx = find_ext_cmd_by_fn(doopen);
		push_dir = 1;
		break;
	case NHRT_TACT_CLOSE:
		if (!adj) return 0;
		ext_idx = find_ext_cmd_by_fn(doclose);
		push_dir = 1;
		break;
	case NHRT_TACT_KICK:
		if (!adj) return 0;
		ext_idx = find_ext_cmd_by_fn(dokick);
		push_dir = 1;
		break;
	case NHRT_TACT_UNLOCK: {
		if (!adj) return 0;
		struct obj *tool = carrying(SKELETON_KEY);
		if (!tool) tool = carrying(LOCK_PICK);
		if (!tool) tool = carrying(CREDIT_CARD);
		if (!tool) return 0;
		ext_idx = find_ext_cmd_by_fn(doapply);
		push_key = tool->invlet;
		push_dir = 1;
		break;
	}
	case NHRT_TACT_UNTRAP:
		if (!adj && !on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dountrap);
		push_dir = 1;
		dir_dz = on_self ? 1 : 0;
		break;
	case NHRT_TACT_CHAT:
		if (!adj) return 0;
		ext_idx = find_ext_cmd_by_fn(dotalk);
		if (!u.uswallow && !Underwater && !Strangled && !is_silent(gy.youmonst.data)) {
			push_dir = 1;
		}
		break;
	case NHRT_TACT_IDTRAP:
		if (!adj) return 0;
		ext_idx = find_ext_cmd_by_fn(doidtrap);
		push_dir = 1;
		break;
	case NHRT_TACT_LOOK:
		ext_idx = find_ext_cmd_by_name("clicklook");
		set_clicklook = 1;
		break;
	case NHRT_TACT_MOVE: {
		if (!adj) return 0;
		int d = xytodir((schar)dx, (schar)dy);
		if (d < 0 || d >= 8) return 0;
		/* Prefer NetHack's native bound movement key (respects vi keys, number_pad, and
		 * custom bindings) before falling back to #move* extended commands. */
		unsigned char mk = (unsigned char)cmd_from_dir(d, MV_WALK);
		if (mk != 0
			&& mk != 0377
			&& mk != (unsigned char)'\b'
			&& mk != (unsigned char)'\177'
			&& mk != (unsigned char)'\033'
			&& mk != (unsigned char)gc.Cmd.spkeys[NHKF_ESC]
			&& (!gc.Cmd.num_pad || mk != (unsigned char)gc.Cmd.spkeys[NHKF_COUNT])) {
			cmdq_clear(CQ_CANNED);
			G.auto_ext_plus1 = 0;
			return (int)mk;
		}
		ext_idx = find_ext_cmd_by_name(DIR_MOVE_CMD[d]);
		break;
	}
	case NHRT_TACT_LOOT:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(doloot);
		break;
	case NHRT_TACT_TIP:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dotip);
		break;
	case NHRT_TACT_DRINK:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dodrink);
		break;
	case NHRT_TACT_DIP:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dodip);
		break;
	case NHRT_TACT_OFFER:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dosacrifice);
		break;
	case NHRT_TACT_PRAY:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dopray);
		break;
	case NHRT_TACT_SIT:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dosit);
		break;
	case NHRT_TACT_UP:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(doup);
		break;
	case NHRT_TACT_DOWN:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dodown);
		break;
	case NHRT_TACT_PICKUP:
		if (!on_self) return 0;
		ext_idx = find_ext_cmd_by_fn(dopickup);
		break;
	default:
		return 0;
	}
	if (ext_idx < 0) return 0;

	unsigned char ek = (unsigned char)cmd_from_func(doextcmd);
	if (ek == 0 || ek == 0377) ek = '#';
	cmdq_clear(CQ_CANNED);
	if (set_clicklook) {
		gc.clicklook_cc.x = tx;
		gc.clicklook_cc.y = ty;
	}
	if (!u.uburied) {
		if (push_key) {
			cmdq_add_key(CQ_CANNED, push_key);
		}
		if (push_dir) {
			cmdq_add_dir(CQ_CANNED, (schar)dx, (schar)dy, dir_dz);
		}
	}
	G.auto_ext_plus1 = ext_idx + 1;
	return (int)ek;
}

static int nhw_nh_poskey(coordxy *px, coordxy *py, int *pmod) {
	int ret = 0;
	int was_cmd = (program_state.input_state == commandInp);
	int top_cmd = (was_cmd && !G.turn_cmd_read);
	int is_pos = 0;
	int32_t tile_act = NHRT_TACT_NONE;
	coordxy tx = 0;
	coordxy ty = 0;
	int mod = 0;
	if (top_cmd) {
		G.auto_ext_plus1 = 0;
		G.in_whatis_lookup = 0;
	}
	nh_mutex_lock(&G.mu);
	if (top_cmd) {
		G.prompt_query[0] = '\0';
	}
	wait_for_reply_locked(NHRT_PROMPT_POSKEY);
	if (G.stopping) {
		G.count_active = 0;
		G.count_val = 0;
		ret = '\033';
	} else if (G.reply.tile_act != NHRT_TACT_NONE) {
		tile_act = G.reply.tile_act;
		tx = (coordxy)G.reply.pos_x;
		ty = (coordxy)G.reply.pos_y;
		G.reply.tile_act = NHRT_TACT_NONE;
		G.count_active = 0;
		G.count_val = 0;
		ret = 0;
	} else if (G.reply.is_pos) {
		is_pos = 1;
		tx = (coordxy)G.reply.pos_x;
		ty = (coordxy)G.reply.pos_y;
		mod = G.reply.pos_mod;
		G.count_active = 0;
		G.count_val = 0;
		ret = 0;
	} else {
		ret = G.reply.key;
		if (was_cmd) {
			/* Track get_count() positive vs zero value only to choose safe Backspace ('\b' vs ESC). */
			int key = (unsigned char)ret;
			if (!G.count_active && gc.Cmd.num_pad) {
				if (key == (unsigned char)gc.Cmd.spkeys[NHKF_COUNT]) {
					G.count_active = 1;
					G.count_val = 0;
				}
			} else if (digit(key)) {
				long dgt = (long)(key - '0');
				if (G.count_val > (LARGEST_INT - dgt) / 10L) {
					G.count_val = LARGEST_INT;
				} else {
					G.count_val = G.count_val * 10L + dgt;
				}
				G.count_active = 1;
			} else if ((key == '\b' || key == '\177') && G.count_active && G.count_val > 0L) {
				G.count_val /= 10L;
			} else {
				G.count_active = 0;
				G.count_val = 0;
			}
		}
	}
	nh_mutex_unlock(&G.mu);
	if (tile_act != NHRT_TACT_NONE) {
		if (top_cmd) {
			int ek = dispatch_tile_action(tile_act, tx, ty);
			if (ek != 0) {
				return ek;
			}
		}
		return '\033';
	}
	if (is_pos) {
		/* Distant left-click in top-level command mode: travel directly via native #retravel
		 * without invoking click_to_cmd(), preserving near/self menus and leaving no stale
		 * iflags.getdir_click / clicklook_cc state for later commands. */
		if (top_cmd
			&& mod == CLICK_1
			&& flags.travelcmd
			&& isok(tx, ty)
			&& !next2u(tx, ty)
			&& g_ec_therecmdmenu
			&& g_ec_retravel
			&& gc.Cmd.mousebtn[0] == g_ec_therecmdmenu) {
			unsigned char uk = (unsigned char)cmd_from_func(g_ec_retravel->ef_funct);
			if (uk != 0
				&& uk != 0377
				&& uk != (unsigned char)'\b'
				&& uk != (unsigned char)'\177'
				&& uk != (unsigned char)'\033'
				&& uk != (unsigned char)gc.Cmd.spkeys[NHKF_ESC]
				&& (!gc.Cmd.num_pad || uk != (unsigned char)gc.Cmd.spkeys[NHKF_COUNT])) {
				iflags.getdir_click = 0;
				gc.clicklook_cc.x = gc.clicklook_cc.y = -1;
				iflags.travelcc.x = u.tx = tx;
				iflags.travelcc.y = u.ty = ty;
				return (int)uk;
			}
		}
		if (px) *px = tx;
		if (py) *py = ty;
		if (pmod) *pmod = mod;
	}
	return ret;
}

static void nhw_nhbell(void) {
	nh_mutex_lock(&G.mu);
	G.bell_count++;
	G.generation++;
	nh_mutex_unlock(&G.mu);
}

static int nhw_doprev_message(void) {
	winid tw = create_nhwindow(NHW_TEXT);
	tag_text_window(tw, NHRT_TEXT_HISTORY, "history");
	nh_mutex_lock(&G.mu);
	int32_t count = G.history_count;
	int32_t head = G.history_head;
	char copy_hist[NHRT_MAX_HISTORY][NHRT_LINE_BUF];
	for (int32_t i = 0; i < count; i++) {
		copy_str(copy_hist[i], NHRT_LINE_BUF, G.history[(head + i) % NHRT_MAX_HISTORY]);
	}
	nh_mutex_unlock(&G.mu);
	if (count == 0) {
		putstr(tw, ATR_NONE, "No previous messages.");
	} else {
		for (int32_t i = 0; i < count; i++) {
			putstr(tw, ATR_NONE, copy_hist[i]);
		}
	}
	display_nhwindow(tw, TRUE);
	destroy_nhwindow(tw);
	return 0;
}

static char nhw_yn_function(const char *query, const char *resp, char def) {
	char ans = def ? def : 'n';
	nh_mutex_lock(&G.mu);
	if (query && strncmp(query, "More info about \"", 17) == 0) {
		G.in_whatis_lookup = 1;
	}
	copy_str(G.prompt_query, NHRT_LINE_BUF, query);
	copy_str(G.prompt_resp, sizeof(G.prompt_resp), resp);
	G.prompt_def = def;
	for (;;) {
		wait_for_reply_locked(NHRT_PROMPT_YN);
		if (G.stopping) {
			ans = def ? def : '\033';
			break;
		}
		int k = G.reply.key;
		if (k == '\r' || k == '\n' || k == ' ') {
			if (def) {
				ans = def;
				break;
			}
			if (!resp || !*resp) {
				ans = (char)k;
				break;
			}
			continue;
		}
		if (k == '\033') {
			if (!resp || !*resp) {
				ans = '\033';
				break;
			}
			if (strchr(resp, 'q')) { ans = 'q'; break; }
			if (strchr(resp, 'n')) { ans = 'n'; break; }
			if (def) { ans = def; break; }
			ans = '\033';
			break;
		}
		if (!resp || !*resp) {
			ans = (char)k;
			break;
		}
		char c = (char)k;
		if (strchr(resp, c)) {
			ans = c;
			break;
		}
		if (c >= 'A' && c <= 'Z' && strchr(resp, c + 32)) {
			ans = (char)(c + 32);
			break;
		}
		if (c == '#') {
			continue;
		}
	}
	nh_mutex_unlock(&G.mu);
	return ans;
}

static void nhw_getlin(const char *query, char *bufp) {
	nh_mutex_lock(&G.mu);
	if (query && strncmp(query, "Specify what?", 13) == 0) {
		G.in_whatis_lookup = 1;
	}
	copy_str(G.prompt_query, NHRT_LINE_BUF, query);
	wait_for_reply_locked(NHRT_PROMPT_LINE);
	if (bufp) {
		if (G.stopping || G.reply.cancelled) {
			bufp[0] = '\033';
			bufp[1] = '\0';
		} else {
			copy_str(bufp, BUFSZ, G.reply.line);
		}
	}
	nh_mutex_unlock(&G.mu);
}

static int nhw_get_ext_cmd(void) {
	if (G.auto_ext_plus1 > 0) {
		int auto_idx = G.auto_ext_plus1 - 1;
		G.auto_ext_plus1 = 0;
		return auto_idx;
	}
	int idx = -1;
	nh_mutex_lock(&G.mu);
	copy_str(G.prompt_query, NHRT_LINE_BUF, "#");
	wait_for_reply_locked(NHRT_PROMPT_EXTCMD);
	if (!G.stopping && !G.reply.cancelled) {
		idx = G.reply.ext_cmd_index;
	}
	nh_mutex_unlock(&G.mu);
	return idx;
}

static void nhw_number_pad(int state) { (void)state; }
static void nhw_delay_output(void) { nh_sleep_ms(40); }
#ifdef CHANGE_COLOR
static void nhw_change_color(int color, long rgb, int reverse) { (void)color; (void)rgb; (void)reverse; }
#ifdef MAC68K
static void nhw_change_background(int white_or_black) { (void)white_or_black; }
static short nhw_set_font_name(winid w, char *name) { (void)w; (void)name; return 0; }
#endif
static char *nhw_get_color_string(void) { return NULL; }
#endif

static void nhw_preference_update(const char *pref) { (void)pref; }

static char *nhw_getmsghistory(boolean init) {
	char *res = NULL;
	nh_mutex_lock(&G.mu);
	if (init) G.history_iter = 0;
	if (G.history_iter < G.history_count) {
		int32_t slot = (G.history_head + G.history_iter) % NHRT_MAX_HISTORY;
		G.history_iter++;
		res = G.history[slot];
	}
	nh_mutex_unlock(&G.mu);
	return res;
}

static void nhw_putmsghistory(const char *msg, boolean restoring) {
	(void)restoring;
	nh_mutex_lock(&G.mu);
	push_history_locked(msg);
	nh_mutex_unlock(&G.mu);
}

static void nhw_status_update(int idx, genericptr_t ptr, int chg, int percent,
                              int color, unsigned long *colormasks) {
	if (idx == BL_CONDITION) {
		unsigned long *condptr = (unsigned long *)ptr;
		uint32_t cond = condptr ? (uint32_t)(*condptr) : 0u;
		nh_mutex_lock(&G.mu);
		G.cond_mask = cond;
		nh_mutex_unlock(&G.mu);
	}
	genl_status_update(idx, ptr, chg, percent, color, colormasks);
}

static void nhw_update_inventory(int unused) {
	(void)unused;
	nh_mutex_lock(&G.mu);
	G.generation++;
	nh_mutex_unlock(&G.mu);
}

static win_request_info *nhw_ctrl_nhwindow(winid w, int request, win_request_info *wri) {
	(void)w; (void)request; (void)wri;
	return NULL;
}

struct window_procs shim_procs = {
	WPID(shim),
	(0 | WC_ASCII_MAP | WC_MOUSE_SUPPORT | WC_COLOR | WC_HILITE_PET | WC_INVERSE | WC_EIGHT_BIT_IN),
	(0
#if defined(SELECTSAVED)
	 | WC2_SELECTSAVED
#endif
#if defined(STATUS_HILITES)
	 | WC2_HILITE_STATUS | WC2_HITPOINTBAR | WC2_FLUSH_STATUS | WC2_RESET_STATUS
#endif
	 | WC2_DARKGRAY | WC2_SUPPRESS_HIST | WC2_STATUSLINES | WC2_URGENT_MESG),
	{ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 },
	nhw_init_nhwindows,
	nhw_player_selection,
	nhw_askname,
	nhw_get_nh_event,
	nhw_exit_nhwindows,
	nhw_suspend_nhwindows,
	nhw_resume_nhwindows,
	nhw_create_nhwindow,
	nhw_clear_nhwindow,
	nhw_display_nhwindow,
	nhw_destroy_nhwindow,
	nhw_curs,
	nhw_putstr,
	genl_putmixed,
	nhw_display_file,
	nhw_start_menu,
	nhw_add_menu,
	nhw_end_menu,
	nhw_select_menu,
	nhw_message_menu,
	nhw_mark_synch,
	nhw_wait_synch,
#ifdef CLIPPING
	nhw_cliparound,
#endif
#ifdef POSITIONBAR
	nhw_update_positionbar,
#endif
	nhw_print_glyph,
	nhw_raw_print,
	nhw_raw_print_bold,
	nhw_nhgetch,
	nhw_nh_poskey,
	nhw_nhbell,
	nhw_doprev_message,
	nhw_yn_function,
	nhw_getlin,
	nhw_get_ext_cmd,
	nhw_number_pad,
	nhw_delay_output,
#ifdef CHANGE_COLOR
	nhw_change_color,
#ifdef MAC68K
	nhw_change_background,
	nhw_set_font_name,
#endif
	nhw_get_color_string,
#endif
	nhw_outrip,
	nhw_preference_update,
	nhw_getmsghistory,
	nhw_putmsghistory,
	genl_status_init,
	genl_status_finish,
	genl_status_enablefield,
	nhw_status_update,
	genl_can_suspend_yes,
	nhw_update_inventory,
	nhw_ctrl_nhwindow,
};

#if defined(ZLIB_COMP) && !defined(COMPRESS_EXTENSION)
#define NHRT_COMP_EXT ".gz"
#elif defined(COMPRESS_EXTENSION)
#define NHRT_COMP_EXT COMPRESS_EXTENSION
#endif

static int file_nonempty(const char *path) {
	if (!path || !path[0]) return 0;
#ifdef _WIN32
	int wlen = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
	if (wlen > 0) {
		wchar_t *wpath = (wchar_t *)malloc((size_t)wlen * sizeof(wchar_t));
		if (wpath) {
			int ok = 0;
			if (MultiByteToWideChar(CP_UTF8, 0, path, -1, wpath, wlen) > 0) {
				struct _stat st;
				ok = (_wstat(wpath, &st) == 0 && (st.st_mode & _S_IFREG) && st.st_size > 0);
			}
			free(wpath);
			return ok;
		}
	}
	struct _stat st;
	return (_stat(path, &st) == 0 && (st.st_mode & _S_IFREG) && st.st_size > 0);
#else
	struct stat st;
	return (stat(path, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0);
#endif
}

/* Capture the exact save filename produced by this NetHack session while CWD is playground_dir. */
static void record_saved_file(char *out, size_t cap) {
	out[0] = '\0';
	if (program_state.savefile_completed <= 0 || !gs.SAVEF[0]) return;
	const char *fq = fqname(gs.SAVEF, SAVEPREFIX, 1);
	const char *base = (fq && fq[0]) ? fq : gs.SAVEF;
	char cand[NHRT_LINE_BUF + 32];
#ifdef NHRT_COMP_EXT
	if (strlen(base) + strlen(NHRT_COMP_EXT) < sizeof(cand)) {
		snprintf(cand, sizeof(cand), "%s%s", base, NHRT_COMP_EXT);
		if (file_nonempty(cand)) {
			base = cand;
		}
	}
#endif
	if (!file_nonempty(base)) return;
	const char *slash = strrchr(base, '/');
	const char *bslash = strrchr(base, '\\');
	if (bslash && (!slash || bslash > slash)) slash = bslash;
	copy_str(out, cap, slash ? (slash + 1) : base);
}

#ifdef _WIN32
static DWORD WINAPI nh_thread_entry(LPVOID unused) {
	(void)unused;
	void (*prev_sigint)(int) = signal(SIGINT, SIG_DFL);
	(void)signal(SIGINT, prev_sigint);
	G.orig_cwd[0] = '\0';
	(void)_getcwd(G.orig_cwd, (int)sizeof(G.orig_cwd));
	if (G.playground_dir[0]) (void)_chdir(G.playground_dir);
	G.exit_jmp_armed = 1;
	if (setjmp(G.exit_jmp) == 0) {
		nhmain(G.argc, G.argv);
	}
	G.exit_jmp_armed = 0;
	char saved_file[NHRT_LINE_BUF];
	record_saved_file(saved_file, sizeof(saved_file));
	(void)signal(SIGINT, prev_sigint);
	if (G.orig_cwd[0]) (void)_chdir(G.orig_cwd);
	nh_mutex_lock(&G.mu);
	if (program_state.savefile_completed > 0) {
		G.exit_saved = 1;
		copy_str(G.save_file, sizeof(G.save_file), saved_file);
	}
	if (!G.exit_msg[0]) {
		copy_str(G.exit_msg, NHRT_LINE_BUF, "Game ended.");
	}
	G.running = 0;
	G.exited = 1;
	G.prompt_kind = NHRT_PROMPT_EXITED;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 0;
}
#else
static void *nh_thread_entry(void *unused) {
	(void)unused;
#ifndef __EMSCRIPTEN__
	static const int k_sigs[] = {
		SIGINT, SIGQUIT, SIGHUP,
#ifdef SIGXCPU
		SIGXCPU,
#endif
#ifdef SIGTSTP
		SIGTSTP,
#endif
#ifdef SIGILL
		SIGILL,
#endif
#ifdef SIGTRAP
		SIGTRAP,
#endif
#ifdef SIGABRT
		SIGABRT,
#endif
#if defined(SIGIOT) && (!defined(SIGABRT) || SIGIOT != SIGABRT)
		SIGIOT,
#endif
#ifdef SIGBUS
		SIGBUS,
#endif
#ifdef SIGFPE
		SIGFPE,
#endif
#ifdef SIGSEGV
		SIGSEGV,
#endif
#ifdef SIGSTKFLT
		SIGSTKFLT,
#endif
#ifdef SIGSYS
		SIGSYS,
#endif
#ifdef SIGEMT
		SIGEMT,
#endif
	};
	struct sigaction saved_acts[sizeof(k_sigs) / sizeof(k_sigs[0])];
	int saved_ok[sizeof(k_sigs) / sizeof(k_sigs[0])];
	for (size_t i = 0; i < sizeof(k_sigs) / sizeof(k_sigs[0]); i++) {
		saved_ok[i] = (sigaction(k_sigs[i], NULL, &saved_acts[i]) == 0);
	}
#endif
	mode_t saved_umask = umask(0);
	(void)umask(saved_umask);
	G.orig_cwd[0] = '\0';
	(void)getcwd(G.orig_cwd, sizeof(G.orig_cwd));
	if (G.playground_dir[0]) (void)chdir(G.playground_dir);
	G.worker_pid = getpid();
	G.exit_jmp_armed = 1;
	if (setjmp(G.exit_jmp) == 0) {
		nhmain(G.argc, G.argv);
	}
	G.exit_jmp_armed = 0;
	char saved_file[NHRT_LINE_BUF];
	record_saved_file(saved_file, sizeof(saved_file));
#ifndef __EMSCRIPTEN__
	for (size_t i = 0; i < sizeof(k_sigs) / sizeof(k_sigs[0]); i++) {
		if (saved_ok[i]) {
			(void)sigaction(k_sigs[i], &saved_acts[i], NULL);
		}
	}
#endif
	(void)umask(saved_umask);
	if (G.orig_cwd[0]) (void)chdir(G.orig_cwd);
	nh_mutex_lock(&G.mu);
	if (program_state.savefile_completed > 0) {
		G.exit_saved = 1;
		copy_str(G.save_file, sizeof(G.save_file), saved_file);
	}
	if (!G.exit_msg[0]) {
		copy_str(G.exit_msg, NHRT_LINE_BUF, "Game ended.");
	}
	G.running = 0;
	G.exited = 1;
	G.prompt_kind = NHRT_PROMPT_EXITED;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return NULL;
}
#endif

static void free_start_argv_locked(void) {
	if (!G.argv) return;
	for (int i = 0; i < G.argc; i++) {
		free(G.argv[i]);
	}
	free(G.argv);
	G.argv = NULL;
	G.argc = 0;
}

static void join_and_cleanup_session(void) {
	if (!G_ptr || !G.initialized) return;
	nh_mutex_lock(&G.mu);
	G.stopping = 1;
	G.reply.ready = 1;
	G.reply.cancelled = 1;
	G.reply.key = '\033';
	nh_cond_broadcast(&G.cv);
	int joinable = G.thread_joinable;
	G.thread_joinable = 0;
	nh_thread_t th = G.thread;
	nh_mutex_unlock(&G.mu);
	if (joinable) {
#ifdef _WIN32
		WaitForSingleObject(th, INFINITE);
		CloseHandle(th);
#else
		pthread_join(th, NULL);
#endif
	}
	nh_mutex_lock(&G.mu);
	for (int i = 0; i < MAX_WINDOWS; i++) {
		win_free(&G.windows[i]);
	}
	free_start_argv_locked();
	nh_mutex_unlock(&G.mu);
}

#ifdef __EMSCRIPTEN__
extern char __memory_base[];
static void *g_wasm_snap = NULL;
static size_t g_wasm_mem_size = 0;

static uint32_t read_uleb32(const uint8_t *buf, size_t len, size_t *pos) {
	uint32_t val = 0;
	unsigned shift = 0;
	while (*pos < len) {
		uint8_t b = buf[(*pos)++];
		val |= (uint32_t)(b & 0x7fu) << shift;
		if ((b & 0x80u) == 0) return val;
		shift += 7;
		if (shift >= 35) break;
	}
	return 0;
}

static size_t parse_wasm_dylink_mem_size(const char *path) {
	FILE *fp = fopen(path, "rb");
	if (!fp) return 0;
	uint8_t hdr[256];
	size_t n = fread(hdr, 1, sizeof(hdr), fp);
	fclose(fp);
	if (n < 16 || hdr[0] != 0x00 || hdr[1] != 0x61 || hdr[2] != 0x73 || hdr[3] != 0x6d) {
		return 0;
	}
	size_t pos = 8;
	while (pos < n) {
		uint8_t sid = hdr[pos++];
		uint32_t sz = read_uleb32(hdr, n, &pos);
		size_t end = pos + (size_t)sz;
		if (end > n) end = n;
		if (sid == 0) {
			uint32_t nlen = read_uleb32(hdr, end, &pos);
			if (pos + nlen <= end && nlen == 8 && memcmp(hdr + pos, "dylink.0", 8) == 0) {
				pos += nlen;
				while (pos < end) {
					uint8_t sub = hdr[pos++];
					uint32_t sub_sz = read_uleb32(hdr, end, &pos);
					size_t sub_end = pos + (size_t)sub_sz;
					if (sub_end > end) sub_end = end;
					if (sub == 1) {
						return (size_t)read_uleb32(hdr, sub_end, &pos);
					}
					pos = sub_end;
				}
			}
		}
		pos = end;
	}
	return 0;
}

NHRT_API int nhrt_wasm_capture_snapshot(const char *wasm_path) {
	if (!ensure_state()) return -1;
	if (g_wasm_snap && g_wasm_mem_size > 0) return 0;
	if (!wasm_path || !wasm_path[0]) return -2;
	size_t sz = parse_wasm_dylink_mem_size(wasm_path);
	if (sz == 0) return -2;
	void *buf = malloc(sz);
	if (!buf) return -3;
	g_wasm_mem_size = sz;
	g_wasm_snap = buf;
	memcpy(buf, (const void *)__memory_base, sz);
	return 0;
}

NHRT_API void nhrt_reset(void) {
	if (!G_ptr || !G.initialized) return;
	join_and_cleanup_session();
	struct nhrt_state *saved_g = G_ptr;
	void *saved_snap = g_wasm_snap;
	size_t saved_sz = g_wasm_mem_size;
	if (saved_snap && saved_sz > 0) {
		memcpy((void *)__memory_base, saved_snap, saved_sz);
	}
	G_ptr = saved_g;
	g_wasm_snap = saved_snap;
	g_wasm_mem_size = saved_sz;
	nh_mutex_lock(&G.mu);
	memset((char *)&G.thread, 0, sizeof(struct nhrt_state) - offsetof(struct nhrt_state, thread));
	nh_mutex_unlock(&G.mu);
}
#endif

NHRT_API void nhrt_shutdown(void) {
	if (!G_ptr) return;
	if (G.initialized) {
		join_and_cleanup_session();
		nh_cond_destroy(&G.cv);
		nh_mutex_destroy(&G.mu);
		G.initialized = 0;
	}
	free(G_ptr);
	G_ptr = NULL;
}

NHRT_API int nhrt_start(const char *playground_dir, int argc, const char **argv, const char *options) {
	if (!ensure_state()) return -2;
#ifdef __EMSCRIPTEN__
	if (!g_wasm_snap || g_wasm_mem_size == 0) return -4;
#endif
	nh_mutex_lock(&G.mu);
	if (G.started) {
		nh_mutex_unlock(&G.mu);
		return -1;
	}

	const char *pdir = (playground_dir && playground_dir[0]) ? playground_dir : ".";

	clear_map_locked();
	memset(&G.world, 0, sizeof(G.world));
	memset(G.door_mem, 0, sizeof(G.door_mem));
	G.door_dnum = -1;
	G.door_dlevel = -1;
	G.hero_track_valid = 0;
	G.hero_track_dnum = -1;
	G.hero_track_dlevel = -1;
	G.hero_track_x = 0;
	G.hero_track_y = 0;
	G.hero_step_seq = 0;
	G.hero_snap_seq++;
	memset(G.hero_step_x, 0, sizeof(G.hero_step_x));
	memset(G.hero_step_y, 0, sizeof(G.hero_step_y));
	memset(G.hero_step_vis, 0, sizeof(G.hero_step_vis));
	memset(G.hero_step_vis_seq, 0, sizeof(G.hero_step_vis_seq));
	G.hero_step_vis_pending = 0;
	memset(G.status, 0, sizeof(G.status));
	G.status_rows = 0;
	memset(G.status_buf, 0, sizeof(G.status_buf));
	G.status_buf_rows = 0;
	G.status_buf_dirty = 0;
	G.status_curs_y = 0;
	G.cond_mask = 0;
	G.last_terrain_hash = 0;
	G.last_vis_hash = 0;
	G.last_dnum = -1;
	G.last_dlevel = -1;
	memset(G.message_flags, 0, sizeof(G.message_flags));
	memset(G.message_seqs, 0, sizeof(G.message_seqs));
	G.msg_seq = 0;
	G.message_count = 0;
	G.clear_msgs_on_next = 0;
	G.turn_cmd_read = 0;
	G.in_whatis_lookup = 0;
	G.count_active = 0;
	G.count_val = 0;
	G.dir_serial = 0;
	G.dir_inited = 0;
	memset(G.dir_walk, 0, sizeof(G.dir_walk));
	memset(G.dir_run, 0, sizeof(G.dir_run));
	G.started = 1;
	G.running = 1;
	G.in_game = 0;
	G.stopping = 0;
	G.exited = 0;
	G.exit_saved = 0;
	G.save_file[0] = '\0';
	G.exit_msg[0] = '\0';
	G.generation = 1;
	copy_str(G.playground_dir, sizeof(G.playground_dir), pdir);
	copy_str(G.options, sizeof(G.options), options ? options : "");

	int total_args = 1 + (argc > 0 ? argc : 0);
	G.argv = (char **)calloc((size_t)(total_args + 1), sizeof(char *));
	G.argv[0] = dup_cstr("nethack");
	for (int i = 0; i < argc; i++) {
		G.argv[1 + i] = dup_cstr(argv[i]);
	}
	G.argc = total_args;

#ifdef _WIN32
	_putenv_s("NETHACKDIR", G.playground_dir);
	if (G.options[0]) _putenv_s("NETHACKOPTIONS", G.options);
#else
	setenv("NETHACKDIR", G.playground_dir, 1);
	if (G.options[0]) setenv("NETHACKOPTIONS", G.options, 1);
#endif

#ifdef _WIN32
	G.thread = CreateThread(NULL, 0, nh_thread_entry, NULL, 0, NULL);
	if (!G.thread) {
		free_start_argv_locked();
		G.started = 0;
		G.running = 0;
		nh_mutex_unlock(&G.mu);
		return -2;
	}
	G.thread_joinable = 1;
#else
	{
		pthread_attr_t attr;
		pthread_attr_init(&attr);
		pthread_attr_setstacksize(&attr, 2 * 1024 * 1024);
		int perr = pthread_create(&G.thread, &attr, nh_thread_entry, NULL);
		pthread_attr_destroy(&attr);
		if (perr != 0) {
			fprintf(stderr, "nhrt_start: pthread_create failed (err=%d)\n", perr);
			free_start_argv_locked();
			G.started = 0;
			G.running = 0;
			nh_mutex_unlock(&G.mu);
			return -2;
		}
		G.thread_joinable = 1;
	}
#endif

	nh_mutex_unlock(&G.mu);
	return 0;
}

NHRT_API void nhrt_stop(void) {
	if (!G_ptr || !G.initialized) return;
	nh_mutex_lock(&G.mu);
	G.stopping = 1;
	G.reply.ready = 1;
	G.reply.cancelled = 1;
	G.reply.key = '\033';
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
}

NHRT_API uint64_t nhrt_generation(void) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	uint64_t g = G.generation;
	nh_mutex_unlock(&G.mu);
	return g;
}

NHRT_API void nhrt_get_snapshot(struct nhrt_snapshot *out) {
	if (!out) return;
	memset(out, 0, sizeof(*out));
	if (!G_ptr || !G.initialized) return;
	nh_mutex_lock(&G.mu);
	out->generation = G.generation;
	out->running = G.running;
	out->in_game = G.in_game;
	out->exited = G.exited;
	out->exit_saved = G.exit_saved;
	out->curs_x = G.curs_x;
	out->curs_y = G.curs_y;
	out->bell_count = G.bell_count;
	out->prompt_kind = G.prompt_kind;
	out->prompt_win = G.prompt_win;
	out->prompt_how = G.prompt_how;
	out->prompt_input_state = G.prompt_input_state;
	out->prompt_erase_key = G.prompt_erase_key;
	out->prompt_inspect = (G.prompt_kind == NHRT_PROMPT_POSKEY
		&& G.prompt_input_state == NHRT_INPUT_GETPOS
		&& G.in_whatis_lookup) ? 1 : 0;
	out->dir_serial = G.dir_serial;
	memcpy(out->dir_walk, G.dir_walk, sizeof(G.dir_walk));
	memcpy(out->dir_run, G.dir_run, sizeof(G.dir_run));
	copy_str(out->prompt_query, NHRT_LINE_BUF, G.prompt_query);
	copy_str(out->prompt_resp, sizeof(out->prompt_resp), G.prompt_resp);
	out->prompt_def = G.prompt_def;
	copy_str(out->exit_msg, NHRT_LINE_BUF, G.exit_msg);
	copy_str(out->save_file, NHRT_LINE_BUF, G.save_file);
	memcpy(out->status, G.status, sizeof(G.status));
	out->status_rows = G.status_rows;
	memcpy(out->messages, G.messages, sizeof(G.messages));
	memcpy(out->message_flags, G.message_flags, sizeof(G.message_flags));
	memcpy(out->message_seqs, G.message_seqs, sizeof(G.message_seqs));
	memcpy(out->message_sx, G.message_sx, sizeof(G.message_sx));
	memcpy(out->message_sy, G.message_sy, sizeof(G.message_sy));
	memcpy(out->message_speaker, G.message_speaker, sizeof(G.message_speaker));
	out->msg_seq = G.msg_seq;
	out->message_count = G.message_count;
	struct nh_window *w = get_win_locked(G.prompt_win);
	if (w) {
		copy_str(out->modal_prompt, NHRT_LINE_BUF, w->prompt);
		out->modal_text_kind = w->text_kind;
		copy_str(out->modal_text_tag, sizeof(out->modal_text_tag), w->text_tag);
	}
	out->world = G.world;
	nh_mutex_unlock(&G.mu);
}

NHRT_API int nhrt_copy_step_vis(uint32_t seq, uint8_t *out_vis) {
	if (!out_vis || !G_ptr || !G.initialized || seq == 0) return 0;
	uint8_t packed[NHRT_VIS_PACKED];
	nh_mutex_lock(&G.mu);
	uint32_t slot = seq & (NHRT_HERO_STEP_RING - 1);
	int ok = (G.hero_step_vis_seq[slot] == seq);
	if (ok) {
		memcpy(packed, G.hero_step_vis[slot], NHRT_VIS_PACKED);
	}
	nh_mutex_unlock(&G.mu);
	if (!ok) return 0;
	for (int i = 0; i < NHRT_ROWS * NHRT_COLS; i++) {
		out_vis[i] = (uint8_t)((packed[i >> 2] >> ((i & 3) * 2)) & 3u);
	}
	return 1;
}

NHRT_API int32_t nhrt_visit_modal_text(int32_t wid, nhrt_text_line_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	struct nh_window *w = get_win_locked(wid);
	int32_t n = w ? w->line_count : 0;
	if (w && cb) {
		for (int32_t i = 0; i < w->line_count; i++) {
			cb(i, w->lines[i].attr, w->lines[i].text ? w->lines[i].text : "", ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API int32_t nhrt_visit_modal_menu(int32_t wid, nhrt_menu_item_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	struct nh_window *w = get_win_locked(wid);
	int32_t n = w ? w->item_count : 0;
	if (w && cb) {
		for (int32_t i = 0; i < w->item_count; i++) {
			struct nh_menu_entry *e = &w->items[i];
			struct nhrt_menu_item_view v;
			v.index = i;
			v.glyph = e->glyph;
			v.ch = e->ch;
			v.gch = e->gch;
			v.attr = e->attr;
			v.color = e->color;
			v.itemflags = e->itemflags;
			v.selectable = e->selectable;
			v.preselected = e->preselected;
			v.text = e->text ? e->text : "";
			cb(&v, ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API int32_t nhrt_visit_ext_cmds(nhrt_ext_cmd_cb cb, void *ud) {
	int32_t count = 0;
	for (int i = 0; extcmdlist[i].ef_txt != NULL; i++) {
		unsigned fl = extcmdlist[i].flags;
		if (fl & (INTERNALCMD | CMD_NOT_AVAILABLE)) continue;
		if ((fl & WIZMODECMD) && !wizard) continue;
		if (cb) {
			struct nhrt_ext_cmd c;
			c.index = i;
			c.name = extcmdlist[i].ef_txt;
			c.desc = extcmdlist[i].ef_desc ? extcmdlist[i].ef_desc : "";
			c.flags = fl;
			cb(&c, ud);
		}
		count++;
	}
	return count;
}

NHRT_API void nhrt_get_creation_info(struct nhrt_creation_info *out) {
	if (!out) return;
	memset(out, 0, sizeof(*out));
	out->race_mask = (uint32_t)(uint16_t)ROLE_RACEMASK;
	out->gend_mask = (uint32_t)(uint16_t)ROLE_GENDMASK;
	out->align_mask = (uint32_t)(uint16_t)ROLE_ALIGNMASK;

	int32_t n = 0;
	for (int i = 0; i < NUM_ROLES && n < 16 && roles[i].name.m != NULL; i++) {
		struct nhrt_role_info *r = &out->roles[n++];
		r->code = roles[i].filecode ? roles[i].filecode : "";
		r->name_m = roles[i].name.m ? roles[i].name.m : "";
		r->allow = (uint32_t)(uint16_t)roles[i].allow;
	}
	out->role_count = n;

	n = 0;
	for (int i = 0; i < NUM_RACES && n < 8 && races[i].noun != NULL; i++) {
		struct nhrt_race_info *rc = &out->races[n++];
		rc->code = races[i].filecode ? races[i].filecode : "";
		rc->noun = races[i].noun ? races[i].noun : "";
		rc->allow = (uint32_t)(uint16_t)races[i].allow;
	}
	out->race_count = n;

	n = 0;
	for (int i = 0; i < ROLE_GENDERS && n < 4; i++) {
		struct nhrt_gend_info *gd = &out->gends[n++];
		gd->adj = genders[i].adj ? genders[i].adj : "";
		gd->allow = (uint32_t)(uint16_t)genders[i].allow;
	}
	out->gend_count = n;

	n = 0;
	for (int i = 0; i < ROLE_ALIGNS && n < 4; i++) {
		struct nhrt_align_info *al = &out->aligns[n++];
		al->code = aligns[i].filecode ? aligns[i].filecode : "";
		al->adj = aligns[i].adj ? aligns[i].adj : "";
		al->allow = (uint32_t)(uint16_t)aligns[i].allow;
	}
	out->align_count = n;
}

static int valid_nh_player_chars(const char *s) {
	if (!s || !s[0]) return 0;
	for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
		if (*p < 32 || *p == 127 || *p == '-' || *p == ',' || *p == '/' || *p == '\\') {
			return 0;
		}
	}
	return 1;
}

#ifdef _WIN32
static int ascii_tolower(unsigned char c) {
	return (c >= 'A' && c <= 'Z') ? (int)(c + ('a' - 'A')) : (int)c;
}

static const char *active_save_ext(void) {
#ifdef SAVE_EXTENSION
	return SAVE_EXTENSION;
#else
	return ".NetHack-saved-game";
#endif
}

static const char WIN_SAVE_OKCHARS[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_-.";

static int is_win_reserved_device_stem(const char *enc) {
	if (!enc || !enc[0]) return 0;
	size_t n = 0;
	while (enc[n] && enc[n] != '.') n++;
	if (n == 3) {
		int c0 = ascii_tolower((unsigned char)enc[0]);
		int c1 = ascii_tolower((unsigned char)enc[1]);
		int c2 = ascii_tolower((unsigned char)enc[2]);
		if ((c0 == 'c' && c1 == 'o' && c2 == 'n')
			|| (c0 == 'p' && c1 == 'r' && c2 == 'n')
			|| (c0 == 'a' && c1 == 'u' && c2 == 'x')
			|| (c0 == 'n' && c1 == 'u' && c2 == 'l')) {
			return 1;
		}
	} else if (n == 4) {
		int c0 = ascii_tolower((unsigned char)enc[0]);
		int c1 = ascii_tolower((unsigned char)enc[1]);
		int c2 = ascii_tolower((unsigned char)enc[2]);
		char c3 = enc[3];
		if (c3 >= '1' && c3 <= '9') {
			if ((c0 == 'c' && c1 == 'o' && c2 == 'm')
				|| (c0 == 'l' && c1 == 'p' && c2 == 't')) {
				return 1;
			}
		}
	}
	return 0;
}

static int32_t win_max_encoded_len(void) {
	size_t ext_len = strlen(active_save_ext());
	if (SAVESIZE <= ext_len + 2) return 0;
	return (int32_t)(SAVESIZE - 2 - ext_len);
}

static int32_t win_encode_player(const char *player_name) {
	int32_t max_enc = win_max_encoded_len();
	if (!player_name || !player_name[0]) return NHRT_NAME_EMPTY;
	size_t raw_len = strlen(player_name);
	if (raw_len >= PL_NSIZ) return NHRT_NAME_TOO_LONG;
	if (!valid_nh_player_chars(player_name)) return NHRT_NAME_INVALID;
	char name_copy[PL_NSIZ];
	char enc[256];
	char dec[PL_NSIZ * 2];
	copy_str(name_copy, sizeof(name_copy), player_name);
	(void)fname_encode(WIN_SAVE_OKCHARS, '%', name_copy, enc, (int)sizeof(enc));
	size_t enc_len = strlen(enc);
	if (enc_len == 0) return NHRT_NAME_INVALID;
	if ((int32_t)enc_len > max_enc) return NHRT_NAME_TOO_LONG;
	if (is_win_reserved_device_stem(enc)) return NHRT_NAME_INVALID;
	(void)fname_decode('%', enc, dec, (int)sizeof(dec));
	if (strcmp(dec, player_name) != 0) return NHRT_NAME_INVALID;
	return NHRT_NAME_OK;
}
#endif

NHRT_API int32_t nhrt_validate_player_name(const char *player_name) {
#ifdef _WIN32
	return win_encode_player(player_name);
#else
	if (!player_name || !player_name[0]) return NHRT_NAME_EMPTY;
	if (strlen(player_name) >= PL_NSIZ) return NHRT_NAME_TOO_LONG;
	if (!valid_nh_player_chars(player_name)) return NHRT_NAME_INVALID;
	return NHRT_NAME_OK;
#endif
}

NHRT_API int nhrt_send_key(int32_t key) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_KEY
		&& G.prompt_kind != NHRT_PROMPT_POSKEY
		&& G.prompt_kind != NHRT_PROMPT_YN
		&& G.prompt_kind != NHRT_PROMPT_TEXT
		&& G.prompt_kind != NHRT_PROMPT_MSGMENU) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.key = key;
	G.reply.is_pos = 0;
	G.reply.tile_act = NHRT_TACT_NONE;
	G.reply.cancelled = (key == '\033');
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_send_pos(int32_t x, int32_t y, int32_t mod) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.is_pos = 1;
	G.reply.tile_act = NHRT_TACT_NONE;
	G.reply.pos_x = x;
	G.reply.pos_y = y;
	G.reply.pos_mod = mod;
	G.reply.key = 0;
	G.reply.cancelled = 0;
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_send_line(const char *line, int32_t cancelled) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_LINE) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.cancelled = cancelled ? 1 : 0;
	copy_str(G.reply.line, sizeof(G.reply.line), line ? line : "");
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_send_menu(int32_t cancelled, int32_t count, const int32_t *indices, const int64_t *counts) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_MENU) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.cancelled = cancelled ? 1 : 0;
	if (!cancelled && count > 0 && indices) {
		if (count > MAX_SELECTED) count = MAX_SELECTED;
		G.reply.menu_count = count;
		for (int32_t i = 0; i < count; i++) {
			G.reply.menu_indices[i] = indices[i];
			G.reply.menu_counts[i] = counts ? counts[i] : -1;
		}
	} else {
		G.reply.menu_count = 0;
	}
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_send_ext_cmd(int32_t index) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_EXTCMD) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.cancelled = (index < 0) ? 1 : 0;
	G.reply.ext_cmd_index = index;
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_send_tile_action(int32_t action, int32_t x, int32_t y) {
	if (!G_ptr || !G.initialized) return -1;
	if (action <= NHRT_TACT_NONE || action > NHRT_TACT_PICKUP) return 0;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY || G.prompt_input_state != NHRT_INPUT_COMMAND) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.is_pos = 0;
	G.reply.tile_act = action;
	G.reply.pos_x = x;
	G.reply.pos_y = y;
	G.reply.pos_mod = 0;
	G.reply.key = 0;
	G.reply.cancelled = 0;
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}
