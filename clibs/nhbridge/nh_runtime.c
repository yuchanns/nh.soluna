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
#include <sys/stat.h>
#include <io.h>
#endif

#include "hack.h"
#include "dlb.h"
#include "func_tab.h"
#include "nh_runtime.h"

#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
typedef CRITICAL_SECTION nh_mutex_t;
typedef CONDITION_VARIABLE nh_cond_t;
typedef HANDLE nh_thread_t;
static void nh_mutex_init(nh_mutex_t *m) { InitializeCriticalSection(m); }
static void nh_mutex_lock(nh_mutex_t *m) { EnterCriticalSection(m); }
static void nh_mutex_unlock(nh_mutex_t *m) { LeaveCriticalSection(m); }
static void nh_cond_init(nh_cond_t *c) { InitializeConditionVariable(c); }
static void nh_cond_wait(nh_cond_t *c, nh_mutex_t *m) { SleepConditionVariableCS(c, m, INFINITE); }
static void nh_cond_broadcast(nh_cond_t *c) { WakeAllConditionVariable(c); }
static void nh_sleep_ms(int ms) { Sleep((DWORD)ms); }
#else
#include <pthread.h>
#include <unistd.h>
#include <time.h>
#include <dirent.h>
#include <sys/stat.h>
typedef pthread_mutex_t nh_mutex_t;
typedef pthread_cond_t nh_cond_t;
typedef pthread_t nh_thread_t;
static void nh_mutex_init(nh_mutex_t *m) { pthread_mutex_init(m, NULL); }
static void nh_mutex_lock(nh_mutex_t *m) { pthread_mutex_lock(m); }
static void nh_mutex_unlock(nh_mutex_t *m) { pthread_mutex_unlock(m); }
static void nh_cond_init(nh_cond_t *c) { pthread_cond_init(c, NULL); }
static void nh_cond_wait(nh_cond_t *c, nh_mutex_t *m) { pthread_cond_wait(c, m); }
static void nh_cond_broadcast(nh_cond_t *c) { pthread_cond_broadcast(c); }
static void nh_sleep_ms(int ms) {
	struct timespec ts;
	ts.tv_sec = ms / 1000;
	ts.tv_nsec = (long)(ms % 1000) * 1000000L;
	nanosleep(&ts, NULL);
}
#endif

extern int nhmain(int argc, char **argv);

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
	int32_t cancelled;
	char line[BUFSZ];
	int32_t menu_count;
	int32_t menu_indices[MAX_SELECTED];
	int64_t menu_counts[MAX_SELECTED];
	int32_t ext_cmd_index;
};

static struct {
	int initialized;
	nh_mutex_t mu;
	nh_cond_t cv;
	nh_thread_t thread;

	int started;
	int running;
	volatile int in_game;
	int stopping;
	int exited;
	int exit_acked;
	uint64_t generation;
	int32_t bell_count;

	/* Transactional overwrite backup: parked before worker launch, deleted only
	 * after nhw_get_nh_event() confirms gameplay entry, restored on early exit. */
	volatile int pending_bak_active;
	int atexit_registered;
	char pending_bak_dir[1024];
	char pending_bak_name[160];
	char pending_orig_name[160];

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

	/* Double-buffered status lines (staging buffer prevents blank mid-turn flashes) */
	char status[NHRT_STATUS_ROWS][NHRT_LINE_BUF];
	int32_t status_rows;
	char status_buf[NHRT_STATUS_ROWS][NHRT_LINE_BUF];
	int32_t status_buf_rows;
	int32_t status_buf_dirty;
	int32_t status_curs_y;

	/* Current turn messages + persistent history ring */
	char messages[NHRT_MAX_MSG_LINES][NHRT_LINE_BUF];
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
} G;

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
                                      int x, int y, uint8_t kind, const struct nhrt_cell *mc) {
	if (*ent_n < NHRT_MAX_ENTITIES) {
		struct nhrt_entity *e = &w->entities[(*ent_n)++];
		e->x = (int16_t)x;
		e->y = (int16_t)y;
		e->kind = kind;
		e->ch = (uint8_t)(mc->ch & 0xff);
		e->color = (uint8_t)(mc->color & 0xff);
		e->pad = 0;
	}
}

static void record_hero_step_locked(void) {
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
		return;
	}
	int32_t dx = hx - G.hero_track_x;
	int32_t dy = hy - G.hero_track_y;
	if (dx == 0 && dy == 0) {
		return;
	}
	G.hero_track_x = hx;
	G.hero_track_y = hy;
	if (dx >= -1 && dx <= 1 && dy >= -1 && dy <= 1) {
		uint32_t seq = ++G.hero_step_seq;
		uint32_t slot = seq & (NHRT_HERO_STEP_RING - 1);
		G.hero_step_x[slot] = (int16_t)hx;
		G.hero_step_y[slot] = (int16_t)hy;
	} else {
		G.hero_snap_seq++;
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

static void capture_world_locked(void) {
	struct nhrt_world *w = &G.world;
	if (!G.map_drawn || u.uz.dlevel <= 0 || !isok(u.ux, u.uy)) {
		w->ready = 0;
		return;
	}
	record_hero_step_locked();
	w->hero_step_seq = G.hero_step_seq;
	w->hero_snap_seq = G.hero_snap_seq;
	memcpy(w->hero_step_x, G.hero_step_x, sizeof(w->hero_step_x));
	memcpy(w->hero_step_y, G.hero_step_y, sizeof(w->hero_step_y));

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

	uint32_t hflags = 0;
	if (Blind) hflags |= NHRT_HFLAG_BLIND;
	if (Confusion) hflags |= NHRT_HFLAG_CONFUSED;
	if (Stunned) hflags |= NHRT_HFLAG_STUNNED;
	if (Hallucination) hflags |= NHRT_HFLAG_HALLU;
	if (wizard) hflags |= NHRT_HFLAG_WIZARD;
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
						cflags |= is_pet ? NHRT_WFLAG_PET : NHRT_WFLAG_MON;
						push_entity_locked(w, &ent_n, x, y,
							is_pet ? NHRT_ENT_PET : NHRT_ENT_MONSTER, mc);
					}
				} else if (glyph_is_object(mc->glyph)) {
					cflags |= NHRT_WFLAG_OBJ;
					push_entity_locked(w, &ent_n, x, y, NHRT_ENT_ITEM, mc);
				} else if (glyph_is_trap(mc->glyph)) {
					cflags |= NHRT_WFLAG_TRAP;
					push_entity_locked(w, &ent_n, x, y, NHRT_ENT_TRAP, mc);
				}
			}

			wc->terrain = terrain;
			wc->orient = orient;
			wc->room = (int8_t)room_idx;
			wc->vis = vis;
			wc->flags = cflags;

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

static void push_message_locked(int32_t attr, const char *str) {
	if (!str || !*str) return;
	if (!(attr & ATR_NOHISTORY)) {
		push_history_locked(str);
	}
	if (G.message_count < NHRT_MAX_MSG_LINES) {
		copy_utf8_clean(G.messages[G.message_count++], NHRT_LINE_BUF, str);
	} else {
		memmove(G.messages[0], G.messages[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * NHRT_LINE_BUF);
		copy_utf8_clean(G.messages[NHRT_MAX_MSG_LINES - 1], NHRT_LINE_BUF, str);
	}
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
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.prompt_win = 0;
	G.prompt_input_state = NHRT_INPUT_OTHER;
	G.prompt_erase_key = 0;
	G.generation++;
}

static void nhw_exit_nhwindows(const char *str);

static void nhw_init_nhwindows(int *argcp, char **argv) {
	(void)argcp;
	(void)argv;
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
	}
}

static void nhw_askname(void) {
	char buf[BUFSZ];
	buf[0] = '\0';
	getlin("Who are you?", buf);
	if (buf[0] == '\033' || buf[0] == '\0') {
		clearlocks();
		nhw_exit_nhwindows("Cancelled.");
		return;
	}
	copy_str(svp.plname, PL_NSIZ, buf);
}

static int valid_save_leaf(const char *name);
static int is_temp_or_error_save(const char *name);
static int build_save_path(char *dst, size_t cap, const char *playground_dir, const char *leaf);
static int save_file_exists(const char *path);
static int commit_pending_backup_locked(void);
static int restore_pending_backup_locked(void);
static void nhrt_atexit_restore_backup(void);

static void nhw_get_nh_event(void) {
	G.turn_cmd_read = 0;
	G.count_active = 0;
	G.count_val = 0;
	if (!G.in_game) {
		int committed = 0;
		nh_mutex_lock(&G.mu);
		if (!G.in_game) {
			G.in_game = 1;
			if (G.pending_bak_active) {
				if (commit_pending_backup_locked() == 0) {
					committed = 1;
				}
			}
			G.generation++;
			nh_cond_broadcast(&G.cv);
		}
		nh_mutex_unlock(&G.mu);
#ifdef __EMSCRIPTEN__
		if (committed) {
			fprintf(stdout, "[NH-FLUSH]\n");
			fflush(stdout);
		}
#else
		(void)committed;
#endif
	}
}

static void nhw_exit_nhwindows(const char *str) {
	nh_mutex_lock(&G.mu);
	if (G.pending_bak_active && !G.in_game) {
		(void)restore_pending_backup_locked();
	}
	G.exited = 1;
	G.running = 0;
	copy_str(G.exit_msg, NHRT_LINE_BUF, str ? str : "Game ended.");
	G.prompt_kind = NHRT_PROMPT_EXITED;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	/* Notify Web shell (if any) to flush IDBFS saves AFTER any rollback completes. */
	fprintf(stdout, "[NH-EXIT]\n");
	fflush(stdout);
	/* Terminate only the NetHack worker thread; returning would invoke exit() and kill Soluna/WASM. */
#ifdef _WIN32
	ExitThread(0);
#else
	pthread_exit(NULL);
#endif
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
	if (blocking && is_modal) {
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
		record_hero_step_locked();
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

static void nhw_display_file(const char *fname, boolean complain) {
	dlb *fp = fname ? dlb_fopen(fname, RDTMODE) : NULL;
	if (!fp) {
		if (complain) {
			pline("Cannot open %s.", fname ? fname : "(null)");
		}
		return;
	}
	winid tw = create_nhwindow(NHW_TEXT);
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
	(void)x;
	(void)y;
	nh_mutex_lock(&G.mu);
	record_hero_step_locked();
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
		record_hero_step_locked();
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

static int nhw_nh_poskey(coordxy *px, coordxy *py, int *pmod) {
	int ret = 0;
	int was_cmd = (program_state.input_state == commandInp);
	nh_mutex_lock(&G.mu);
	wait_for_reply_locked(NHRT_PROMPT_POSKEY);
	if (G.stopping) {
		G.count_active = 0;
		G.count_val = 0;
		ret = '\033';
	} else if (G.reply.is_pos) {
		if (px) *px = (coordxy)G.reply.pos_x;
		if (py) *py = (coordxy)G.reply.pos_y;
		if (pmod) *pmod = G.reply.pos_mod;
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
	 | WC2_DARKGRAY | WC2_SUPPRESS_HIST | WC2_STATUSLINES),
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
	genl_outrip,
	nhw_preference_update,
	nhw_getmsghistory,
	nhw_putmsghistory,
	genl_status_init,
	genl_status_finish,
	genl_status_enablefield,
	genl_status_update,
	genl_can_suspend_yes,
	nhw_update_inventory,
	nhw_ctrl_nhwindow,
};

#ifdef _WIN32
#include <direct.h>
static DWORD WINAPI nh_thread_entry(LPVOID unused) {
	(void)unused;
	if (G.playground_dir[0]) (void)_chdir(G.playground_dir);
	nhmain(G.argc, G.argv);
	nh_mutex_lock(&G.mu);
	if (G.pending_bak_active && !G.in_game) {
		(void)restore_pending_backup_locked();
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
	if (G.playground_dir[0]) (void)chdir(G.playground_dir);
	nhmain(G.argc, G.argv);
	nh_mutex_lock(&G.mu);
	if (G.pending_bak_active && !G.in_game) {
		(void)restore_pending_backup_locked();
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

static int check_overwrite_save_safe(const char *playground_dir, const char *overwrite_save);

NHRT_API int nhrt_start(const char *playground_dir, int argc, const char **argv, const char *options, const char *overwrite_save) {
	if (!G.initialized) {
		nh_mutex_init(&G.mu);
		nh_cond_init(&G.cv);
		G.initialized = 1;
	}
	nh_mutex_lock(&G.mu);
	if (G.started) {
		nh_mutex_unlock(&G.mu);
		return -1;
	}

	const char *pdir = (playground_dir && playground_dir[0]) ? playground_dir : ".";
	G.pending_bak_active = 0;
	G.pending_bak_dir[0] = '\0';
	G.pending_bak_name[0] = '\0';
	G.pending_orig_name[0] = '\0';
	if (overwrite_save && overwrite_save[0]) {
		if (!check_overwrite_save_safe(pdir, overwrite_save)) {
			nh_mutex_unlock(&G.mu);
			return -3;
		}
		char bak_leaf[160];
		int blen = snprintf(bak_leaf, sizeof(bak_leaf), "%s.nhbak", overwrite_save);
		if (blen <= 0 || (size_t)blen >= sizeof(bak_leaf)) {
			nh_mutex_unlock(&G.mu);
			return -3;
		}
		char src[1536], dst[1536];
		if (build_save_path(src, sizeof(src), pdir, overwrite_save) != 0
			|| build_save_path(dst, sizeof(dst), pdir, bak_leaf) != 0) {
			nh_mutex_unlock(&G.mu);
			return -3;
		}
#ifdef _WIN32
		if (save_file_exists(dst)) (void)_unlink(dst);
#endif
		if (rename(src, dst) != 0) {
			nh_mutex_unlock(&G.mu);
			return -3;
		}
		copy_str(G.pending_bak_dir, sizeof(G.pending_bak_dir), pdir);
		copy_str(G.pending_bak_name, sizeof(G.pending_bak_name), bak_leaf);
		copy_str(G.pending_orig_name, sizeof(G.pending_orig_name), overwrite_save);
		G.pending_bak_active = 1;
		if (!G.atexit_registered) {
			if (atexit(nhrt_atexit_restore_backup) == 0) {
				G.atexit_registered = 1;
			}
		}
	}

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
	memset(G.status, 0, sizeof(G.status));
	G.status_rows = 0;
	memset(G.status_buf, 0, sizeof(G.status_buf));
	G.status_buf_rows = 0;
	G.status_buf_dirty = 0;
	G.status_curs_y = 0;
	G.last_terrain_hash = 0;
	G.last_vis_hash = 0;
	G.last_dnum = -1;
	G.last_dlevel = -1;
	G.message_count = 0;
	G.clear_msgs_on_next = 0;
	G.turn_cmd_read = 0;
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
	G.exit_acked = 0;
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
		if (G.pending_bak_active) (void)restore_pending_backup_locked();
		free_start_argv_locked();
		G.started = 0;
		G.running = 0;
		nh_mutex_unlock(&G.mu);
		return -2;
	}
#else
	{
		pthread_attr_t attr;
		pthread_attr_init(&attr);
		pthread_attr_setstacksize(&attr, 2 * 1024 * 1024);
		int perr = pthread_create(&G.thread, &attr, nh_thread_entry, NULL);
		pthread_attr_destroy(&attr);
		if (perr != 0) {
			fprintf(stderr, "nhrt_start: pthread_create failed (err=%d)\n", perr);
			if (G.pending_bak_active) (void)restore_pending_backup_locked();
			free_start_argv_locked();
			G.started = 0;
			G.running = 0;
			nh_mutex_unlock(&G.mu);
			return -2;
		}
	}
	pthread_detach(G.thread);
#endif

	nh_mutex_unlock(&G.mu);
	return 0;
}

NHRT_API void nhrt_stop(void) {
	if (!G.initialized) return;
	nh_mutex_lock(&G.mu);
	G.stopping = 1;
	G.exit_acked = 1;
	G.reply.ready = 1;
	G.reply.cancelled = 1;
	G.reply.key = '\033';
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
}

NHRT_API void nhrt_ack_exit(void) {
	if (!G.initialized) return;
	nh_mutex_lock(&G.mu);
	G.exit_acked = 1;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
}

NHRT_API uint64_t nhrt_generation(void) {
	if (!G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	uint64_t g = G.generation;
	nh_mutex_unlock(&G.mu);
	return g;
}

NHRT_API void nhrt_get_snapshot(struct nhrt_snapshot *out) {
	if (!out) return;
	memset(out, 0, sizeof(*out));
	if (!G.initialized) return;
	nh_mutex_lock(&G.mu);
	out->generation = G.generation;
	out->running = G.running;
	out->in_game = G.in_game;
	out->exited = G.exited;
	out->curs_x = G.curs_x;
	out->curs_y = G.curs_y;
	out->bell_count = G.bell_count;
	out->prompt_kind = G.prompt_kind;
	out->prompt_win = G.prompt_win;
	out->prompt_how = G.prompt_how;
	out->prompt_input_state = G.prompt_input_state;
	out->prompt_erase_key = G.prompt_erase_key;
	out->dir_serial = G.dir_serial;
	memcpy(out->dir_walk, G.dir_walk, sizeof(G.dir_walk));
	memcpy(out->dir_run, G.dir_run, sizeof(G.dir_run));
	copy_str(out->prompt_query, NHRT_LINE_BUF, G.prompt_query);
	copy_str(out->prompt_resp, sizeof(out->prompt_resp), G.prompt_resp);
	out->prompt_def = G.prompt_def;
	copy_str(out->exit_msg, NHRT_LINE_BUF, G.exit_msg);
	memcpy(out->status, G.status, sizeof(G.status));
	out->status_rows = G.status_rows;
	memcpy(out->messages, G.messages, sizeof(G.messages));
	out->message_count = G.message_count;
	struct nh_window *w = get_win_locked(G.prompt_win);
	if (w) {
		copy_str(out->modal_prompt, NHRT_LINE_BUF, w->prompt);
	}
	out->world = G.world;
	nh_mutex_unlock(&G.mu);
}

NHRT_API int32_t nhrt_visit_modal_text(int32_t wid, nhrt_text_line_cb cb, void *ud) {
	if (!G.initialized) return 0;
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
	if (!G.initialized) return 0;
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

static int valid_save_leaf(const char *name) {
	if (!name || !name[0]) return 0;
	if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) return 0;
	for (const char *p = name; *p; p++) {
		if (*p == '/' || *p == '\\') return 0;
	}
	return 1;
}

static int is_temp_or_error_save(const char *name) {
	size_t len = strlen(name);
	if (len > 4 && strcmp(name + len - 4, ".tmp") == 0) return 1;
	if (len > 2 && strcmp(name + len - 2, ".e") == 0) return 1;
	if (len > 6 && strcmp(name + len - 6, ".nhbak") == 0) return 1;
	return 0;
}

static int save_entry_newer(const struct nhrt_save_entry *a, const struct nhrt_save_entry *b) {
	if (a->mtime != b->mtime) return a->mtime > b->mtime;
	if (a->mtime_ns != b->mtime_ns) return a->mtime_ns > b->mtime_ns;
	return strcmp(a->filename, b->filename) > 0;
}

static int build_save_dir(char *dst, size_t cap, const char *playground_dir) {
#ifdef _WIN32
	int n = snprintf(dst, cap, "%s", playground_dir);
#else
	int n = snprintf(dst, cap, "%s/save", playground_dir);
#endif
	return (n > 0 && (size_t)n < cap) ? 0 : -1;
}

static int build_save_path(char *dst, size_t cap, const char *playground_dir, const char *leaf) {
#ifdef _WIN32
	int n = snprintf(dst, cap, "%s/%s", playground_dir, leaf);
#else
	int n = snprintf(dst, cap, "%s/save/%s", playground_dir, leaf);
#endif
	return (n > 0 && (size_t)n < cap) ? 0 : -1;
}

static int save_file_exists(const char *path) {
	struct stat st;
	return stat(path, &st) == 0;
}

static int commit_pending_backup_locked(void) {
	if (!G.pending_bak_active) return 0;
	char full[1536];
	int ok = 0;
	if (build_save_path(full, sizeof(full), G.pending_bak_dir, G.pending_bak_name) == 0) {
#ifdef _WIN32
		if (_unlink(full) == 0 || errno == ENOENT) ok = 1;
#else
		if (unlink(full) == 0 || errno == ENOENT) ok = 1;
#endif
	}
	/* Once the new game has entered moveloop, never restore the old backup on exit. */
	G.pending_bak_active = 0;
	G.pending_bak_dir[0] = '\0';
	G.pending_bak_name[0] = '\0';
	G.pending_orig_name[0] = '\0';
	return ok ? 0 : -1;
}

static int restore_pending_backup_paths(void) {
	char src[1536], dst[1536];
	if (build_save_path(src, sizeof(src), G.pending_bak_dir, G.pending_bak_name) != 0
		|| build_save_path(dst, sizeof(dst), G.pending_bak_dir, G.pending_orig_name) != 0) {
		return -1;
	}
	if (save_file_exists(dst) || !save_file_exists(src)) {
		return -1;
	}
	if (rename(src, dst) != 0) {
		return -1;
	}
	G.pending_bak_active = 0;
	G.pending_bak_dir[0] = '\0';
	G.pending_bak_name[0] = '\0';
	G.pending_orig_name[0] = '\0';
	return 0;
}

static int restore_pending_backup_locked(void) {
	if (!G.pending_bak_active) return 0;
	return restore_pending_backup_paths();
}

static void nhrt_atexit_restore_backup(void) {
	if (!G.pending_bak_active || G.in_game) return;
	(void)restore_pending_backup_paths();
}

static int ascii_tolower(unsigned char c) {
	return (c >= 'A' && c <= 'Z') ? (int)(c + ('a' - 'A')) : (int)c;
}

static int str_eq_ci(const char *a, const char *b) {
	while (*a && *b) {
		if (ascii_tolower((unsigned char)*a) != ascii_tolower((unsigned char)*b))
			return 0;
		a++;
		b++;
	}
	return *a == *b;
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

static const char *active_save_ext(void) {
#ifdef SAVE_EXTENSION
	return SAVE_EXTENSION;
#elif defined(_WIN32)
	return ".NetHack-saved-game";
#else
	return "";
#endif
}

static const char *compiled_compress_ext(void) {
#if (defined(COMPRESS) || defined(ZLIB_COMP)) && defined(COMPRESS_EXTENSION)
	return (COMPRESS_EXTENSION[0] != '\0') ? COMPRESS_EXTENSION : NULL;
#else
	return NULL;
#endif
}

static int check_compress_tool(int *cache) {
#if defined(COMPRESS) && !defined(ZLIB_COMP) && !defined(_WIN32)
	if (cache && *cache >= 0) return *cache;
	int ok = (access(COMPRESS, X_OK) == 0) ? 1 : 0;
	if (cache) *cache = ok;
	return ok;
#else
	if (cache) *cache = 1;
	return 1;
#endif
}

static int save_slot_has_sibling(const char *save_dir, const char *base_leaf,
                                 const char *comp_ext, int had_comp) {
	if (!comp_ext || !comp_ext[0]) return 0;
	char other[1536];
	int n;
	if (had_comp) {
		n = snprintf(other, sizeof(other), "%s/%s", save_dir, base_leaf);
	} else {
		n = snprintf(other, sizeof(other), "%s/%s%s", save_dir, base_leaf, comp_ext);
	}
	if (n <= 0 || (size_t)n >= sizeof(other)) return 0;
	return save_file_exists(other);
}

static int save_slot_occupied(const char *save_dir, const char *base_leaf, const char *comp_ext) {
	char raw_p[1536];
	int n = snprintf(raw_p, sizeof(raw_p), "%s/%s", save_dir, base_leaf);
	if (n <= 0 || (size_t)n >= sizeof(raw_p)) return 1;
	if (save_file_exists(raw_p)) return 1;
	if (comp_ext && comp_ext[0]) {
		char comp_p[1536];
		int cn = snprintf(comp_p, sizeof(comp_p), "%s/%s%s", save_dir, base_leaf, comp_ext);
		if (cn <= 0 || (size_t)cn >= sizeof(comp_p)) return 1;
		if (save_file_exists(comp_p)) return 1;
	}
	return 0;
}

#ifdef _WIN32
static const char WIN_SAVE_OKCHARS[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_-.";

static int str_eq_win(const char *a, const char *b) {
	return str_eq_ci(a, b);
}

static int strip_win_suffix(char *buf, const char *ext) {
	if (!ext || !ext[0]) return 0;
	size_t len = strlen(buf);
	size_t el = strlen(ext);
	if (len <= el) return 0;
	if (str_eq_win(buf + len - el, ext)) {
		buf[len - el] = '\0';
		return 1;
	}
	return 0;
}

/* Rejects Win32 reserved DOS device names (CON, PRN, AUX, NUL, COM1-9, LPT1-9,
 * case-insensitive) appearing before the first '.' of the encoded save filename. */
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
	/* set_savefile_name() requires strlen(encoded) + strlen(SAVE_EXTENSION) < SAVESIZE - 1 */
	if (SAVESIZE <= ext_len + 2) return 0;
	return (int32_t)(SAVESIZE - 2 - ext_len);
}

/* Single authoritative Win32 encoder + validator: checks PL_NSIZ, disallowed NetHack
 * delimiters, SAVESIZE encoded length limit, Win32 reserved DOS device names before
 * the first '.', and exact fname_encode/fname_decode round-trip. */
static int32_t win_encode_player(const char *player_name, char *enc_out, size_t enc_cap) {
	int32_t max_enc = win_max_encoded_len();
	if (enc_out && enc_cap > 0) enc_out[0] = '\0';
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
	if (enc_out && enc_cap > 0) copy_str(enc_out, enc_cap, enc);
	return NHRT_NAME_OK;
}

/* Parses a candidate Win32 save filename and verifies exact round-trip reconstruction
 * under THIS build's compiled SAVE_EXTENSION and COMPRESS/ZLIB_COMP settings. */
static int parse_win_save_filename(const char *name, const char *comp_ext,
                                   char *player_out, size_t player_cap,
                                   char *enc_out, size_t enc_cap,
                                   char *base_leaf_out, size_t base_leaf_cap,
                                   int *had_comp_out) {
	if (!valid_save_leaf(name) || is_temp_or_error_save(name)) return 0;
	const char *save_ext = active_save_ext();
	char stem[128];
	copy_str(stem, sizeof(stem), name);
	int had_comp = 0;
	if (comp_ext && strip_win_suffix(stem, comp_ext)) {
		had_comp = 1;
	}
	if (save_ext[0] != '\0') {
		if (!strip_win_suffix(stem, save_ext)) return 0;
	}
	if (!stem[0]) return 0;
	char player[64];
	memset(player, 0, sizeof(player));
	(void)fname_decode('%', stem, player, (int)sizeof(player));
	char reenc[256];
	if (win_encode_player(player, reenc, sizeof(reenc)) != NHRT_NAME_OK) return 0;
	char base_leaf[256];
	int bn = snprintf(base_leaf, sizeof(base_leaf), "%s%s", reenc, save_ext);
	if (bn <= 0 || (size_t)bn >= sizeof(base_leaf)) return 0;
	char expected[256];
	int n = snprintf(expected, sizeof(expected), "%s%s",
		base_leaf, had_comp ? comp_ext : "");
	if (n <= 0 || (size_t)n >= sizeof(expected)) return 0;
	if (!str_eq_win(expected, name)) return 0;
	if (player_out && player_cap > 0) copy_str(player_out, player_cap, player);
	if (enc_out && enc_cap > 0) copy_str(enc_out, enc_cap, reenc);
	if (base_leaf_out && base_leaf_cap > 0) copy_str(base_leaf_out, base_leaf_cap, base_leaf);
	if (had_comp_out) *had_comp_out = had_comp;
	return 1;
}

static void recover_orphan_backups(const char *save_dir, const char *comp_ext) {
	char pattern[1200];
	int pat_len = snprintf(pattern, sizeof(pattern), "%s/*", save_dir);
	if (pat_len <= 0 || (size_t)pat_len >= sizeof(pattern)) return;
	WIN32_FIND_DATAA fd;
	HANDLE h = FindFirstFileA(pattern, &fd);
	if (h == INVALID_HANDLE_VALUE) return;
	do {
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
		const char *name = fd.cFileName;
		size_t nlen = strlen(name);
		if (!valid_save_leaf(name) || nlen <= 6 || !str_eq_win(name + nlen - 6, ".nhbak")) continue;
		int64_t sz = ((int64_t)fd.nFileSizeHigh << 32) | (int64_t)fd.nFileSizeLow;
		if (sz <= 0) continue;
		char orig[128];
		size_t olen = nlen - 6;
		if (olen == 0 || olen >= sizeof(orig)) continue;
		memcpy(orig, name, olen);
		orig[olen] = '\0';
		char base_leaf[256];
		if (!parse_win_save_filename(orig, comp_ext, NULL, 0, NULL, 0, base_leaf, sizeof(base_leaf), NULL)) continue;
		if (save_slot_occupied(save_dir, base_leaf, comp_ext)) continue;
		char src[1536], dst[1536];
		int slen = snprintf(src, sizeof(src), "%s/%s", save_dir, name);
		int dlen = snprintf(dst, sizeof(dst), "%s/%s", save_dir, orig);
		if (slen <= 0 || (size_t)slen >= sizeof(src) || dlen <= 0 || (size_t)dlen >= sizeof(dst)) continue;
		(void)rename(src, dst);
	} while (FindNextFileA(h, &fd));
	FindClose(h);
}
#else
static int str_eq_unix(const char *a, const char *b, int case_insensitive) {
	return case_insensitive ? str_eq_ci(a, b) : (strcmp(a, b) == 0);
}

static int strip_unix_suffix(char *buf, const char *ext, int case_insensitive) {
	if (!ext || !ext[0]) return 0;
	size_t len = strlen(buf);
	size_t el = strlen(ext);
	if (len <= el) return 0;
	if (str_eq_unix(buf + len - el, ext, case_insensitive)) {
		buf[len - el] = '\0';
		return 1;
	}
	return 0;
}

/* Reconstructs the exact uncompressed save leaf filename produced by NetHack's
 * Unix set_savefile_name(TRUE): "<uid><regularized_plname><SAVE_EXTENSION>"
 * inside "save/", enforcing PL_NSIZ and SAVESIZE bounds. */
static int unix_build_save_leaf(const char *uid_prefix, const char *player_name,
                                char *leaf_out, size_t leaf_cap) {
	if (!uid_prefix || !player_name || !player_name[0]) return 0;
	if (strlen(player_name) >= PL_NSIZ) return 0;
	if (!valid_nh_player_chars(player_name)) return 0;
	const char *save_ext = active_save_ext();
	char buf[128];
	int n = snprintf(buf, sizeof(buf), "%s%s", uid_prefix, player_name);
	if (n <= 0 || (size_t)n >= sizeof(buf)) return 0;
	for (char *p = buf; *p; p++) {
		if (*p == '.' || *p == '/' || *p == ' ') *p = '_';
	}
	size_t blen = strlen(buf);
	size_t elen = strlen(save_ext);
	/* set_savefile_name() requires strlen("save/" + buf) + elen < SAVESIZE - 1 */
	if (5 + blen + elen >= (size_t)(SAVESIZE - 1)) return 0;
	if (blen + elen >= sizeof(buf)) return 0;
	if (elen > 0) {
		memcpy(buf + blen, save_ext, elen + 1);
	}
	if (leaf_out && leaf_cap > 0) {
		if (blen + elen >= leaf_cap) return 0;
		copy_str(leaf_out, leaf_cap, buf);
	}
	return 1;
}

/* Single authoritative Unix candidate-save parser used by probe_saves,
 * recover_orphan_backups, and overwrite staging: extracts the player name and
 * verifies exact round-trip reconstruction under THIS build's compiled rules. */
static int parse_unix_save_filename(const char *name, const char *uid_prefix, size_t uid_len,
                                    int case_insensitive, const char *comp_ext,
                                    char *player_out, size_t player_cap,
                                    char *leaf_out, size_t leaf_cap, int *had_comp_out) {
	if (!valid_save_leaf(name) || is_temp_or_error_save(name)) return 0;
	if (strncmp(name, uid_prefix, uid_len) != 0 || name[uid_len] == '\0') return 0;
	const char *save_ext = active_save_ext();
	char stem[128];
	copy_str(stem, sizeof(stem), name + uid_len);
	int had_comp = 0;
	if (comp_ext && strip_unix_suffix(stem, comp_ext, case_insensitive)) {
		had_comp = 1;
	}
	if (save_ext[0] != '\0') {
		if (!strip_unix_suffix(stem, save_ext, case_insensitive)) return 0;
	}
	if (!stem[0] || is_temp_or_error_save(stem)) return 0;
	char base_leaf[128];
	if (!unix_build_save_leaf(uid_prefix, stem, base_leaf, sizeof(base_leaf))) return 0;
	char expected[160];
	int n = snprintf(expected, sizeof(expected), "%s%s",
		base_leaf, had_comp ? comp_ext : "");
	if (n <= 0 || (size_t)n >= sizeof(expected)) return 0;
	if (!str_eq_unix(expected, name, case_insensitive)) return 0;
	if (player_out && player_cap > 0) copy_str(player_out, player_cap, stem);
	if (leaf_out && leaf_cap > 0) copy_str(leaf_out, leaf_cap, base_leaf);
	if (had_comp_out) *had_comp_out = had_comp;
	return 1;
}

static int recover_orphan_backups(const char *save_dir, const char *uid_prefix, size_t uid_len,
                                  int case_insensitive, const char *comp_ext) {
	DIR *dir = opendir(save_dir);
	if (!dir) return 0;
	int recovered = 0;
	struct dirent *de;
	while ((de = readdir(dir)) != NULL) {
		const char *name = de->d_name;
		size_t nlen = strlen(name);
		if (!valid_save_leaf(name) || nlen <= 6 || !str_eq_unix(name + nlen - 6, ".nhbak", case_insensitive)) continue;
		char orig[128];
		size_t olen = nlen - 6;
		if (olen == 0 || olen >= sizeof(orig)) continue;
		memcpy(orig, name, olen);
		orig[olen] = '\0';
		char base_leaf[128];
		if (!parse_unix_save_filename(orig, uid_prefix, uid_len, case_insensitive, comp_ext,
		                              NULL, 0, base_leaf, sizeof(base_leaf), NULL)) continue;
		if (save_slot_occupied(save_dir, base_leaf, comp_ext)) continue;
		char src[1536], dst[1536];
		int slen = snprintf(src, sizeof(src), "%s/%s", save_dir, name);
		int dlen = snprintf(dst, sizeof(dst), "%s/%s", save_dir, orig);
		if (slen <= 0 || (size_t)slen >= sizeof(src) || dlen <= 0 || (size_t)dlen >= sizeof(dst)) continue;
		struct stat st;
		if (stat(src, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) continue;
		if (rename(src, dst) == 0) {
			recovered = 1;
		}
	}
	closedir(dir);
	return recovered;
}
#endif

static int check_overwrite_save_safe(const char *playground_dir, const char *overwrite_save) {
	if (!valid_save_leaf(overwrite_save) || is_temp_or_error_save(overwrite_save)) return 0;
	char save_dir[1152];
	if (build_save_dir(save_dir, sizeof(save_dir), playground_dir) != 0) return 0;
	const char *comp_ext = compiled_compress_ext();
	int had_comp = 0;
#ifdef _WIN32
	char base_leaf[256];
	if (!parse_win_save_filename(overwrite_save, comp_ext, NULL, 0, NULL, 0,
	                             base_leaf, sizeof(base_leaf), &had_comp)) return 0;
#else
	char uid_prefix[32];
	snprintf(uid_prefix, sizeof(uid_prefix), "%d", (int)getuid());
	size_t uid_len = strlen(uid_prefix);
	int case_insensitive = 0;
#if defined(__APPLE__) && defined(_PC_CASE_SENSITIVE)
	if (pathconf(save_dir, _PC_CASE_SENSITIVE) == 0) {
		case_insensitive = 1;
	}
#endif
	char base_leaf[128];
	if (!parse_unix_save_filename(overwrite_save, uid_prefix, uid_len, case_insensitive, comp_ext,
	                              NULL, 0, base_leaf, sizeof(base_leaf), &had_comp)) return 0;
#endif
	if (save_slot_has_sibling(save_dir, base_leaf, comp_ext, had_comp)) return 0;
	if (had_comp && !check_compress_tool(NULL)) return 0;
	return 1;
}

NHRT_API int32_t nhrt_validate_player_name(const char *player_name) {
#ifdef _WIN32
	return win_encode_player(player_name, NULL, 0);
#else
	if (!player_name || !player_name[0]) return NHRT_NAME_EMPTY;
	if (strlen(player_name) >= PL_NSIZ) return NHRT_NAME_TOO_LONG;
	if (!valid_nh_player_chars(player_name)) return NHRT_NAME_INVALID;
	return NHRT_NAME_OK;
#endif
}

NHRT_API void nhrt_probe_saves(const char *playground_dir, const char *match_player, struct nhrt_save_probe *out) {
	if (!out) return;
	memset(out, 0, sizeof(*out));
	if (!playground_dir || !playground_dir[0]) return;

	char save_dir[1152];
	if (build_save_dir(save_dir, sizeof(save_dir), playground_dir) != 0) return;

	int can_recover = 1;
	if (G.initialized) {
		nh_mutex_lock(&G.mu);
		can_recover = (!G.started && !G.pending_bak_active);
		nh_mutex_unlock(&G.mu);
	}

	int check_match = (match_player && match_player[0] != '\0');
	const char *comp_ext = compiled_compress_ext();
	int comp_tool_ok = -1;

#ifdef _WIN32
	if (can_recover) {
		recover_orphan_backups(save_dir, comp_ext);
	}
	char enc_match[256];
	enc_match[0] = '\0';
	if (check_match && win_encode_player(match_player, enc_match, sizeof(enc_match)) != NHRT_NAME_OK) {
		enc_match[0] = '\0';
	}
	char pattern[1200];
	int pat_len = snprintf(pattern, sizeof(pattern), "%s/*", save_dir);
	if (pat_len <= 0 || (size_t)pat_len >= sizeof(pattern)) return;
	WIN32_FIND_DATAA fd;
	HANDLE h = FindFirstFileA(pattern, &fd);
	if (h == INVALID_HANDLE_VALUE) return;
	do {
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
		const char *name = fd.cFileName;
		int64_t sz = ((int64_t)fd.nFileSizeHigh << 32) | (int64_t)fd.nFileSizeLow;
		struct nhrt_save_entry e;
		memset(&e, 0, sizeof(e));
		char enc_entry[256];
		char base_leaf[256];
		int had_comp = 0;
		if (!parse_win_save_filename(name, comp_ext, e.player, sizeof(e.player),
		                             enc_entry, sizeof(enc_entry),
		                             base_leaf, sizeof(base_leaf), &had_comp)) continue;
		int is_match = (check_match && enc_match[0] && str_eq_win(enc_entry, enc_match));
		if (save_slot_has_sibling(save_dir, base_leaf, comp_ext, had_comp)) {
			if (is_match) {
				out->match_issue = NHRT_SAVE_DUPLICATE;
				out->has_conflict = 0;
			}
			continue;
		}
		if (had_comp && !check_compress_tool(&comp_tool_ok)) {
			if (is_match && out->match_issue == NHRT_SAVE_OK) {
				out->match_issue = NHRT_SAVE_NO_COMPRESS;
				out->has_conflict = 0;
			}
			continue;
		}
		if (sz <= 0) continue;
		copy_str(e.filename, sizeof(e.filename), name);
		ULARGE_INTEGER ull;
		ull.LowPart = fd.ftLastWriteTime.dwLowDateTime;
		ull.HighPart = fd.ftLastWriteTime.dwHighDateTime;
		e.mtime = (int64_t)(ull.QuadPart / 10000000ULL);
		e.mtime_ns = (int64_t)((ull.QuadPart % 10000000ULL) * 100ULL);
		e.size = sz;
		if (!out->has_latest || save_entry_newer(&e, &out->latest)) {
			out->latest = e;
			out->has_latest = 1;
		}
		if (is_match && out->match_issue == NHRT_SAVE_OK) {
			if (!out->has_conflict || save_entry_newer(&e, &out->conflict)) {
				out->conflict = e;
				out->has_conflict = 1;
			}
		}
	} while (FindNextFileA(h, &fd));
	FindClose(h);
#else
	char uid_prefix[32];
	snprintf(uid_prefix, sizeof(uid_prefix), "%d", (int)getuid());
	size_t uid_len = strlen(uid_prefix);
	int case_insensitive = 0;
#if defined(__APPLE__) && defined(_PC_CASE_SENSITIVE)
	if (pathconf(save_dir, _PC_CASE_SENSITIVE) == 0) {
		case_insensitive = 1;
	}
#endif
	if (can_recover) {
		int recovered = recover_orphan_backups(save_dir, uid_prefix, uid_len, case_insensitive, comp_ext);
#ifdef __EMSCRIPTEN__
		if (recovered) {
			fprintf(stdout, "[NH-FLUSH]\n");
			fflush(stdout);
		}
#else
		(void)recovered;
#endif
	}

	char match_leaf[128];
	match_leaf[0] = '\0';
	if (check_match && !unix_build_save_leaf(uid_prefix, match_player, match_leaf, sizeof(match_leaf))) {
		match_leaf[0] = '\0';
	}

	DIR *dir = opendir(save_dir);
	if (!dir) return;
	struct dirent *de;
	while ((de = readdir(dir)) != NULL) {
		const char *name = de->d_name;
		struct nhrt_save_entry e;
		memset(&e, 0, sizeof(e));
		char entry_leaf[128];
		int had_comp = 0;
		if (!parse_unix_save_filename(name, uid_prefix, uid_len, case_insensitive, comp_ext,
		                              e.player, sizeof(e.player), entry_leaf, sizeof(entry_leaf), &had_comp)) {
			continue;
		}
		char full[1536];
		int flen = snprintf(full, sizeof(full), "%s/%s", save_dir, name);
		if (flen <= 0 || (size_t)flen >= sizeof(full)) continue;
		struct stat st;
		if (stat(full, &st) != 0 || !S_ISREG(st.st_mode)) continue;
		int is_match = (check_match && match_leaf[0] && str_eq_unix(entry_leaf, match_leaf, case_insensitive));
		if (save_slot_has_sibling(save_dir, entry_leaf, comp_ext, had_comp)) {
			if (is_match) {
				out->match_issue = NHRT_SAVE_DUPLICATE;
				out->has_conflict = 0;
			}
			continue;
		}
		if (had_comp && !check_compress_tool(&comp_tool_ok)) {
			if (is_match && out->match_issue == NHRT_SAVE_OK) {
				out->match_issue = NHRT_SAVE_NO_COMPRESS;
				out->has_conflict = 0;
			}
			continue;
		}
		if (st.st_size <= 0) continue;
		copy_str(e.filename, sizeof(e.filename), name);
		e.mtime = (int64_t)st.st_mtime;
#if defined(__APPLE__)
		e.mtime_ns = (int64_t)st.st_mtimespec.tv_nsec;
#elif defined(_POSIX_C_SOURCE) || defined(__linux__) || defined(__EMSCRIPTEN__)
		e.mtime_ns = (int64_t)st.st_mtim.tv_nsec;
#else
		e.mtime_ns = 0;
#endif
		e.size = (int64_t)st.st_size;
		if (!out->has_latest || save_entry_newer(&e, &out->latest)) {
			out->latest = e;
			out->has_latest = 1;
		}
		if (is_match && out->match_issue == NHRT_SAVE_OK) {
			if (!out->has_conflict || save_entry_newer(&e, &out->conflict)) {
				out->conflict = e;
				out->has_conflict = 1;
			}
		}
	}
	closedir(dir);
#endif
}

NHRT_API int nhrt_send_key(int32_t key) {
	if (!G.initialized) return -1;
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
	G.reply.cancelled = (key == '\033');
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_send_pos(int32_t x, int32_t y, int32_t mod) {
	if (!G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.is_pos = 1;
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
	if (!G.initialized) return -1;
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
	if (!G.initialized) return -1;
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
	if (!G.initialized) return -1;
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
