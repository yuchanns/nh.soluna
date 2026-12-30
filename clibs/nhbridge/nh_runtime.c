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
static void nh_cond_timedwait_ms(nh_cond_t *c, nh_mutex_t *m, unsigned ms) { SleepConditionVariableCS(c, m, ms); }
static void nh_cond_broadcast(nh_cond_t *c) { WakeAllConditionVariable(c); }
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
static int nh_cond_timedwait_until(nh_cond_t *c, nh_mutex_t *m, const struct timespec *abs_ts) {
	return pthread_cond_timedwait(c, m, abs_ts);
}
static void nh_cond_broadcast(nh_cond_t *c) { pthread_cond_broadcast(c); }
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
	int32_t max_count;
	int32_t bill_price;
	char *text;
};

struct nh_window {
	int active;
	int type;
	int curs_x;
	int curs_y;
	unsigned long mbehavior;
	char prompt[NHRT_LINE_BUF];
	int32_t is_bill;
	int32_t shop_credit;
	int32_t is_prevmsg;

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
	int32_t act_kind;   /* 0=none, 1=inv, 2=spell, 3=tile */
	uint32_t act_oid;
	int32_t act_code;
	int32_t act_count;
	int32_t act_x;
	int32_t act_y;
};

struct nh_restore_hist_entry {
	char text[NHRT_LINE_BUF];
	int32_t turn;
	uint32_t flags;
	char custom_names[64];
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

	/* Current turn messages + persistent history ring */
	char messages[NHRT_MAX_MSG_LINES][NHRT_LINE_BUF];
	uint32_t msg_seqs[NHRT_MAX_MSG_LINES];
	uint32_t msg_flags[NHRT_MAX_MSG_LINES];
	int16_t msg_x[NHRT_MAX_MSG_LINES];
	int16_t msg_y[NHRT_MAX_MSG_LINES];
	int32_t msg_turn[NHRT_MAX_MSG_LINES];
	char msg_custom_names[NHRT_MAX_MSG_LINES][64];
	uint32_t msg_seq;
	int32_t message_count;
	int32_t clear_msgs_on_next;

	char history[NHRT_MAX_HISTORY][NHRT_LINE_BUF];
	int32_t history_turn[NHRT_MAX_HISTORY];
	uint32_t history_flags[NHRT_MAX_HISTORY];
	char history_names[NHRT_MAX_HISTORY][64];
	int32_t history_count;
	int32_t history_head; /* oldest index when full */
	int32_t history_iter;
	uint32_t hist_ver;
	struct nh_restore_hist_entry *restore_hist;
	int32_t restore_hist_count;
	int32_t restore_hist_pos;

	/* Authoritative status fields captured via nhw_status_update */
	uint32_t status_cond_mask;
	char status_level_desc[48];
	int32_t status_cond_valid;

	/* Cached read-only inventory, spellbook, and char sheet (worker-thread captured under G.mu) */
	struct nhrt_inv_item inv_items[NHRT_MAX_INV];
	int32_t inv_count;
	uint32_t last_inv_hash;

	struct nhrt_spell_info spells[NHRT_MAX_SPELLS];
	int32_t spell_count;
	uint32_t last_spell_hash;

	struct nhrt_char_sheet char_sheet;
	struct nhrt_named_count *vanq_items;
	int32_t vanq_count;
	int32_t vanq_cap;
	char (*geno_names)[48];
	int32_t geno_count;
	int32_t geno_cap;
	struct nhrt_named_count *disc_items;
	int32_t disc_count;
	int32_t disc_cap;
	int32_t sheet_list_valid;
	uint32_t last_sheet_hash;
	uint32_t last_sheet_list_hash;

	/* Option mirror & display/endgame metadata */
	uint32_t option_flags;
	char pickup_types[20];
	char disp_file[64];
	int32_t in_endgame;
	int32_t endgame_how_hint;
	int32_t outrip_seen;
	int32_t outrip_how;
	int32_t outrip_year;
	int32_t outrip_dlevel;
	int64_t outrip_score;
	int64_t outrip_gold;
	char outrip_killer[NHRT_LINE_BUF];
	char outrip_level_desc[48];

	/* Worker-thread atomic command/occupation helpers (interrupt_occ guarded by G.mu) */
	int interrupt_occ;
	int occ_paced;
	int32_t canned_ext_idx;
	uint8_t canned_keys[16];
	int32_t canned_key_pos;
	int32_t canned_key_len;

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
	uint8_t count_prefix;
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

/* Pure read-only FNV-1a helper */
static inline uint32_t fnv_u32(uint32_t h, uint32_t v) {
	h ^= v;
	return h * 16777619u;
}
static inline uint32_t fnv_str(uint32_t h, const char *s) {
	if (!s) return h;
	for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
		h ^= (uint32_t)*p;
		h *= 16777619u;
	}
	return h;
}

/* 100% pure read-only object formatter: takes const struct obj* and NEVER calls
 * cxname/doname/xname_flags/obj_typename or mutates dknown/oc_encountered/obuf. */
static void format_obj_readonly(const struct obj *o, char *out, size_t cap,
                                char *base_out, size_t base_cap) {
	if (out && cap > 0) out[0] = '\0';
	if (base_out && base_cap > 0) base_out[0] = '\0';
	if (!o || o->otyp < 0 || o->otyp >= NUM_OBJECTS) return;

	int otyp = o->otyp;
	const struct objclass *ocl = &objects[otyp];
	const char *aname = OBJ_NAME(*ocl);
	const char *descr = OBJ_DESCR(*ocl);
	const char *uname = ocl->oc_uname;
	int nknown = ocl->oc_name_known != 0;
	int dknown = o->dknown != 0;

	char base[96];
	base[0] = '\0';

	if (o->oartifact > 0 && dknown) {
		const char *art = artiname(o->oartifact);
		if (art && art[0]) {
			copy_str(base, sizeof(base), art);
		}
	}
	if (!base[0]) {
		if ((otyp == CORPSE || otyp == STATUE) && ismnum(o->corpsenm)) {
			const char *mname = obj_pmname((struct obj *)o);
			snprintf(base, sizeof(base), "%s %s",
				(mname && mname[0]) ? mname : "monster",
				otyp == CORPSE ? "corpse" : "statue");
		} else if (o->oclass == COIN_CLASS) {
			copy_str(base, sizeof(base), "gold piece");
		} else if (o->oclass == POTION_CLASS) {
			if (nknown && aname) snprintf(base, sizeof(base), "potion of %s", aname);
			else if (dknown && descr) snprintf(base, sizeof(base), "%s potion", descr);
			else copy_str(base, sizeof(base), "potion");
		} else if (o->oclass == SCROLL_CLASS) {
			if (nknown && aname) snprintf(base, sizeof(base), "scroll of %s", aname);
			else if (dknown && descr) snprintf(base, sizeof(base), "scroll labeled %s", descr);
			else copy_str(base, sizeof(base), "scroll");
		} else if (o->oclass == WAND_CLASS) {
			if (nknown && aname) snprintf(base, sizeof(base), "wand of %s", aname);
			else if (dknown && descr) snprintf(base, sizeof(base), "%s wand", descr);
			else copy_str(base, sizeof(base), "wand");
		} else if (o->oclass == SPBOOK_CLASS) {
			if (otyp == SPE_NOVEL) copy_str(base, sizeof(base), nknown ? "novel" : "book");
			else if (nknown && aname) {
				if (ocl->oc_unique) copy_str(base, sizeof(base), aname);
				else snprintf(base, sizeof(base), "spellbook of %s", aname);
			} else if (dknown && descr) snprintf(base, sizeof(base), "%s spellbook", descr);
			else copy_str(base, sizeof(base), "spellbook");
		} else if (o->oclass == RING_CLASS) {
			if (nknown && aname) snprintf(base, sizeof(base), "ring of %s", aname);
			else if (dknown && descr) snprintf(base, sizeof(base), "%s ring", descr);
			else copy_str(base, sizeof(base), "ring");
		} else if (o->oclass == AMULET_CLASS) {
			if (nknown && aname) copy_str(base, sizeof(base), aname);
			else if (dknown && descr) snprintf(base, sizeof(base), "%s amulet", descr);
			else copy_str(base, sizeof(base), "amulet");
		} else if (o->oclass == GEM_CLASS) {
			if (nknown && aname) copy_str(base, sizeof(base), aname);
			else if (dknown && descr) snprintf(base, sizeof(base), "%s %s", descr,
				ocl->oc_material == MINERAL ? "stone" : "gem");
			else copy_str(base, sizeof(base), "gem");
		} else {
			if (nknown && aname) copy_str(base, sizeof(base), aname);
			else if (dknown && descr) copy_str(base, sizeof(base), descr);
			else if (aname) copy_str(base, sizeof(base), aname);
			else copy_str(base, sizeof(base), "item");
		}
	}

	if (base_out && base_cap > 0) {
		copy_utf8_clean(base_out, base_cap, base);
	}
	if (!out || cap == 0) return;

	char full[160];
	size_t pos = 0;
	full[0] = '\0';

	if (o->bknown) {
		const char *buc = o->blessed ? "blessed " : (o->cursed ? "cursed " : "");
		if (buc[0]) pos += (size_t)snprintf(full + pos, sizeof(full) - pos, "%s", buc);
	}
	if (o->known && (o->oclass == WEAPON_CLASS || o->oclass == ARMOR_CLASS || is_weptool(o) ||
		(o->oclass == RING_CLASS && ocl->oc_charged))) {
		pos += (size_t)snprintf(full + pos, sizeof(full) - pos, "%+d ", (int)o->spe);
	}
	struct obj *mo = (struct obj *)o;
	if (is_damageable(mo)) {
		if (o->oeroded > 0) {
			const char *deg = (o->oeroded >= 3) ? "thoroughly " : ((o->oeroded == 2) ? "very " : "");
			const char *kind = is_rustprone(mo) ? "rusty "
				: (is_crackable(mo) ? "cracked " : "burnt ");
			pos += (size_t)snprintf(full + pos, sizeof(full) - pos, "%s%s", deg, kind);
		}
		if (o->oeroded2 > 0) {
			const char *deg = (o->oeroded2 >= 3) ? "thoroughly " : ((o->oeroded2 == 2) ? "very " : "");
			const char *kind = is_corrodeable(mo) ? "corroded " : "rotted ";
			pos += (size_t)snprintf(full + pos, sizeof(full) - pos, "%s%s", deg, kind);
		}
	}
	if ((o->oclass == WEAPON_CLASS || o->oclass == ARMOR_CLASS || is_weptool(o)) && o->opoisoned) {
		pos += (size_t)snprintf(full + pos, sizeof(full) - pos, "poisoned ");
	}
	pos += (size_t)snprintf(full + pos, sizeof(full) - pos, "%s", base);
	if (uname && uname[0] && !nknown) {
		pos += (size_t)snprintf(full + pos, sizeof(full) - pos, " called %s", uname);
	}
	if (has_oname(o) && ONAME(o)[0] && !(o->oartifact > 0 && dknown)) {
		pos += (size_t)snprintf(full + pos, sizeof(full) - pos, " named %s", ONAME(o));
	}
	if (o->known && (o->oclass == WAND_CLASS || (o->oclass == TOOL_CLASS && ocl->oc_charged))) {
		pos += (size_t)snprintf(full + pos, sizeof(full) - pos, " (%d:%d)", (int)o->recharged, (int)o->spe);
	}
	if (o->quan > 1 && o->oclass != COIN_CLASS) {
		pos += (size_t)snprintf(full + pos, sizeof(full) - pos, " x%ld", o->quan);
	}
	(void)pos;
	copy_utf8_clean(out, cap, full);
}

static uint32_t obj_worn_bits_readonly(const struct obj *o) {
	uint32_t m = 0;
	if (!o) return 0;
	if (o == uwep)     m |= 1u << 0;
	if (o == uswapwep) m |= 1u << 1;
	if (o == uquiver)  m |= 1u << 2;
	if (o == uarms)    m |= 1u << 3;
	if (o == uarmh)    m |= 1u << 4;
	if (o == uarmc)    m |= 1u << 5;
	if (o == uarm)     m |= 1u << 6;
	if (o == uarmu)    m |= 1u << 7;
	if (o == uarmg)    m |= 1u << 8;
	if (o == uarmf)    m |= 1u << 9;
	if (o == uamul)    m |= 1u << 10;
	if (o == uleft)    m |= 1u << 11;
	if (o == uright)   m |= 1u << 12;
	if (o == ublindf)  m |= 1u << 13;
	if (o == uball)    m |= 1u << 14;
	if (o == uchain)   m |= 1u << 15;
	return m;
}

static uint32_t obj_actions_mask_readonly(const struct obj *o) {
	if (!o) return 0;
	struct obj *mo = (struct obj *)o;
	uint32_t m = 0;
	int worn_arm = (o->owornmask & (W_ARMOR | W_ACCESSORY)) != 0;
	int is_wep_slot = (o == uwep || o == uswapwep || o == uquiver);

	if (is_wep_slot) m |= 1u << NHRT_IACT_UNWIELD;
	if (o == uquiver) m |= 1u << NHRT_IACT_FIRE;
	if (o == uwep || o == uswapwep) m |= 1u << NHRT_IACT_SWAP;
#define NHRT_MAYBETWOWEAP(obj) \
	((((obj)->oclass == WEAPON_CLASS) \
	  ? !(is_launcher(obj) || is_ammo(obj) || is_missile(obj)) \
	  : is_weptool(obj)) \
	 && !bimanual(obj))
	if ((o == uwep || o == uswapwep)
	    && (u.twoweap
	        || (could_twoweap(gy.youmonst.data) && !uarms
	            && uwep && NHRT_MAYBETWOWEAP(uwep)
	            && uswapwep && NHRT_MAYBETWOWEAP(uswapwep)))) {
		m |= 1u << NHRT_IACT_TWOWEAP;
	}
#undef NHRT_MAYBETWOWEAP

	/* Match 3rd/nh/src/iactions.c & apply.c without leaking unidentified item types. */
	if (o != uwep && !cantwield(gy.youmonst.data)
	    && (o->oclass == WEAPON_CLASS || is_weptool(mo) || is_wet_towel(mo)
	        || o->otyp == HEAVY_IRON_BALL || o->otyp == TIN_OPENER || !worn_arm)) {
		m |= 1u << NHRT_IACT_WIELD;
	}
	if (!worn_arm) m |= 1u << NHRT_IACT_THROW;
	if (o->otyp == TIN || is_edible(mo)) m |= 1u << NHRT_IACT_EAT;

	switch (o->oclass) {
	case WEAPON_CLASS:
		if (o != uquiver) m |= 1u << NHRT_IACT_QUIVER;
		if (is_pick(mo) || is_axe(mo) || is_pole(mo) || o->otyp == BULLWHIP) {
			m |= 1u << NHRT_IACT_APPLY;
		}
		m |= 1u << NHRT_IACT_ENGRAVE;
		break;
	case ARMOR_CLASS:
		if (worn_arm) m |= 1u << NHRT_IACT_TAKEOFF;
		else m |= 1u << NHRT_IACT_WEAR;
		if (o->otyp == T_SHIRT || o->otyp == ALCHEMY_SMOCK || o->otyp == HAWAIIAN_SHIRT) {
			m |= 1u << NHRT_IACT_READ;
		}
		break;
	case RING_CLASS:
		if (worn_arm) m |= 1u << NHRT_IACT_REMOVE;
		else m |= 1u << NHRT_IACT_PUTON;
		m |= 1u << NHRT_IACT_ENGRAVE;
		break;
	case AMULET_CLASS:
		if (worn_arm) m |= 1u << NHRT_IACT_REMOVE;
		else m |= 1u << NHRT_IACT_PUTON;
		break;
	case POTION_CLASS:
		m |= (1u << NHRT_IACT_QUAFF) | (1u << NHRT_IACT_DIP);
		if (o->otyp == POT_OIL && objects[o->otyp].oc_name_known) {
			m |= 1u << NHRT_IACT_APPLY;
		}
		break;
	case SCROLL_CLASS:
		m |= 1u << NHRT_IACT_READ;
		break;
	case SPBOOK_CLASS:
		m |= 1u << NHRT_IACT_READ;
		break;
	case FOOD_CLASS:
		if (o->otyp == FORTUNE_COOKIE) m |= 1u << NHRT_IACT_READ;
		if (o->otyp == CREAM_PIE || o->otyp == EUCALYPTUS_LEAF) m |= 1u << NHRT_IACT_APPLY;
		if (o->otyp == LUMP_OF_ROYAL_JELLY) m |= 1u << NHRT_IACT_RUB;
		if (o->otyp == MEAT_RING) {
			if (worn_arm) m |= 1u << NHRT_IACT_REMOVE;
			else m |= 1u << NHRT_IACT_PUTON;
		}
		break;
	case WAND_CLASS:
		m |= (1u << NHRT_IACT_ZAP) | (1u << NHRT_IACT_ENGRAVE) | (1u << NHRT_IACT_APPLY);
		break;
	case TOOL_CLASS:
		if (o->otyp != BLINDFOLD && o->otyp != LENSES) {
			m |= 1u << NHRT_IACT_APPLY;
		}
		if (o->otyp == BLINDFOLD || o->otyp == TOWEL || o->otyp == LENSES) {
			if (worn_arm) m |= 1u << NHRT_IACT_REMOVE;
			else m |= 1u << NHRT_IACT_PUTON;
		}
		if (o->otyp == TOWEL || o->otyp == MAGIC_MARKER) m |= 1u << NHRT_IACT_ENGRAVE;
		if ((Is_container(o) && (Has_contents(o) || !o->cknown))
		    || (o->otyp == HORN_OF_PLENTY && (o->spe > 0 || !o->known))) {
			m |= 1u << NHRT_IACT_TIP;
		}
		if (o->otyp == OIL_LAMP || o->otyp == MAGIC_LAMP || o->otyp == BRASS_LANTERN) {
			m |= 1u << NHRT_IACT_RUB;
		}
		break;
	case GEM_CLASS:
		m |= 1u << NHRT_IACT_ENGRAVE;
		if (o != uquiver) m |= 1u << NHRT_IACT_QUIVER;
		if (is_graystone(mo)) m |= 1u << NHRT_IACT_RUB;
		break;
	case COIN_CLASS:
		m |= 1u << NHRT_IACT_APPLY;
		break;
	default:
		break;
	}
	if ((o->otyp == FAKE_AMULET_OF_YENDOR && !o->known)
	    || (o->oartifact > 0 && o->dknown)
	    || objects[o->otyp].oc_unique
	    || o->otyp == CRYSTAL_BALL) {
		m |= 1u << NHRT_IACT_INVOKE;
	}
	if (o->unpaid) {
		struct monst *shkp = shop_keeper(*in_rooms(u.ux, u.uy, SHOPBASE));
		if (shkp && inhishop(shkp)) {
			m |= 1u << NHRT_IACT_PAY;
		}
	}
	if (!worn_arm) m |= 1u << NHRT_IACT_DROP;
	if (o->oclass != COIN_CLASS) {
		if (name_ok(mo) == GETOBJ_SUGGEST) m |= 1u << NHRT_IACT_NAME;
		if (call_ok(mo) == GETOBJ_SUGGEST) m |= 1u << NHRT_IACT_CALL;
		m |= 1u << NHRT_IACT_WHATIS;
	}
	if (o->quan > 1 && o->oclass != COIN_CLASS) m |= 1u << NHRT_IACT_SPLIT;
	if (IS_ALTAR(levl[u.ux][u.uy].typ) && !u.uswallow &&
	    (o->otyp == CORPSE || o->otyp == AMULET_OF_YENDOR || o->otyp == FAKE_AMULET_OF_YENDOR)) {
		m |= 1u << NHRT_IACT_OFFER;
	}
	return m;
}

static uint8_t classify_mon_archetype(char mlet) {
	switch (mlet) {
	case 'f': return 1;
	case 'd': return 2;
	case 'u': return 3;
	case '@': return 6;
	case 'Z': case 'M': case 'V': case 'W': case 'L': case ' ': return 7;
	case 'D': return 8;
	case '&': case 'i': return 9;
	case 'a': case 's': case 'x': case 'w': return 10;
	case 'b': case 'j': case 'P': case 'e': case 'F': return 11;
	case 'r': case 'B': case 'S': case ':': return 12;
	default: return 0;
	}
}

static uint8_t calc_spell_fail_readonly(int spell) {
	int spid = svs.spl_book[spell].sp_id;
	if (spid <= 0 || spid >= NUM_OBJECTS) return 100;
	int slev = svs.spl_book[spell].sp_lev;
	if (slev <= 0) slev = 1;
	int skilltype = spell_skilltype(spid);
	boolean paladin_bonus = (Role_if(PM_KNIGHT) && skilltype == P_CLERIC_SPELL);

	int splcaster = gu.urole.spelbase;
	int special = gu.urole.spelheal;
	int statused = ACURR(gu.urole.spelstat);

	if (uarm && is_metallic(uarm) && !paladin_bonus)
		splcaster += (uarmc && uarmc->otyp == ROBE) ? gu.urole.spelarmr / 2 : gu.urole.spelarmr;
	else if (uarmc && uarmc->otyp == ROBE)
		splcaster -= gu.urole.spelarmr;
	if (uarms) splcaster += gu.urole.spelshld;
	if (uwep && uwep->otyp == QUARTERSTAFF) splcaster -= 3;
	if (!paladin_bonus) {
		if (uarmh && is_metallic(uarmh)) splcaster += 4;
		if (uarmg && is_metallic(uarmg)) splcaster += 6;
		if (uarmf && is_metallic(uarmf)) splcaster += 2;
	}
	if (spid == gu.urole.spelspec) splcaster += gu.urole.spelsbon;
	if (spid == SPE_HEALING || spid == SPE_EXTRA_HEALING || spid == SPE_CURE_BLINDNESS ||
		spid == SPE_CURE_SICKNESS || spid == SPE_RESTORE_ABILITY || spid == SPE_REMOVE_CURSE)
		splcaster += special;
	if (splcaster > 20) splcaster = 20;

	int chance = 11 * statused / 2;
	int skill = P_SKILL(skilltype);
	if (skill < P_UNSKILLED) skill = P_UNSKILLED;
	skill -= 1;
	int difficulty = (slev - 1) * 4 - ((skill * 6) + (u.ulevel / 3) + 1);
	if (difficulty > 0) {
		chance -= isqrt(900 * difficulty + 2000);
	} else {
		int learning = 15 * -difficulty / slev;
		chance += learning > 20 ? 20 : learning;
	}
	if (chance < 0) chance = 0;
	if (chance > 120) chance = 120;
	if (uarms && weight(uarms) > (int)objects[SMALL_SHIELD].oc_weight) {
		chance /= (spid == gu.urole.spelspec) ? 2 : 4;
	}
	chance = chance * (20 - splcaster) / 15 - splcaster;
	if (chance > 100) chance = 100;
	if (chance < 0) chance = 0;
	return (uint8_t)(100 - chance);
}

static uint32_t build_resists_mask_readonly(void) {
	uint32_t r = 0;
	if (Fire_resistance)   r |= 1u << 0;
	if (Cold_resistance)   r |= 1u << 1;
	if (Sleep_resistance)  r |= 1u << 2;
	if (Disint_resistance) r |= 1u << 3;
	if (Shock_resistance)  r |= 1u << 4;
	if (Poison_resistance) r |= 1u << 5;
	if (Acid_resistance)   r |= 1u << 6;
	if (Drain_resistance)  r |= 1u << 7;
	if (Antimagic)         r |= 1u << 8;
	if (Unblind_telepat || Blind_telepat) r |= 1u << 9;
	if (See_invisible)     r |= 1u << 10;
	if (Infravision)       r |= 1u << 11;
	if (Stealth)           r |= 1u << 12;
	if (Searching)         r |= 1u << 13;
	if (Fast)              r |= 1u << 14;
	if (Teleportation)     r |= 1u << 15;
	if (Teleport_control)  r |= 1u << 16;
	if (Warning)           r |= 1u << 17;
	if (u.uspellprot > 0 || u.ublessed > 0) r |= 1u << 18;
	if (Halluc_resistance) r |= 1u << 19;
	return r;
}

static int64_t calc_score_readonly(void) {
#ifdef SCORE_ON_BOTL
	return (int64_t)botl_score();
#else
	int64_t sc = (int64_t)u.urexp;
	for (const struct obj *o = gi.invent; o; o = o->nobj) {
		if (o->oclass == COIN_CLASS)
			sc += (int64_t)o->quan;
	}
	int deepest = (int)deepest_lev_reached(FALSE);
	if (deepest > 1)
		sc += 50LL * (int64_t)(deepest - 1);
	return sc;
#endif
}

static uint32_t read_option_flags_readonly(void) {
	uint32_t oflags = 0;
	if (flags.pickup)       oflags |= NHRT_OPT_AUTOPICKUP;
	if (flags.autodig)      oflags |= NHRT_OPT_AUTODIG;
	if (flags.autoopen)     oflags |= NHRT_OPT_AUTOOPEN;
	if (flags.confirm)      oflags |= NHRT_OPT_CONFIRM;
	if (flags.safe_dog)     oflags |= NHRT_OPT_SAFE_PET;
	if (flags.sparkle)      oflags |= NHRT_OPT_SPARKLE;
	if (flags.lit_corridor) oflags |= NHRT_OPT_LIT_CORRIDOR;
	if (flags.showexp)      oflags |= NHRT_OPT_SHOWEXP;
	if (flags.time)         oflags |= NHRT_OPT_TIME;
	if (ParanoidQuit)       oflags |= NHRT_OPT_PARANOID_QUIT;
	return oflags;
}

static void sync_pickup_types_str_locked(void) {
	char pbuf[MAXOCLASSES + 2];
	pbuf[0] = '\0';
	oc_to_str(flags.pickup_types, pbuf);
	copy_str(G.pickup_types, sizeof(G.pickup_types), pbuf);
}

static int parse_endgame_how_from_line(const char *str) {
	static const char *const k_ends[16] = {
		"died.", "choked.", "were poisoned.",
		"starved.", "drowned.", "burned.",
		"dissolved in the lava.",
		"were crushed.", "turned to stone.",
		"turned into slime.", "were genocided.",
		"panicked.", "were tricked.", "quit.",
		"escaped.", "ascended."
	};
	if (!str) return -1;
	const char *p = strstr(str, "when you ");
	if (!p) return -1;
	p += 9;
	for (int i = 0; i < 16; i++) {
		if (strcmp(p, k_ends[i]) == 0) {
			return i;
		}
	}
	return -1;
}

static void strip_endgame_killer_suffix(const char *src, char *dst, size_t dst_sz) {
	if (!dst || dst_sz == 0) return;
	dst[0] = '\0';
	if (!src || !src[0]) return;
	copy_str(dst, dst_sz, src);
	static const char *const k_tags[] = {
		" (with the Amulet)",
		" (with a fake Amulet)",
		" (in celestial disgrace)",
	};
	for (size_t i = 0; i < sizeof(k_tags) / sizeof(k_tags[0]); i++) {
		size_t blen = strlen(dst);
		size_t tlen = strlen(k_tags[i]);
		if (blen >= tlen && strcmp(dst + blen - tlen, k_tags[i]) == 0) {
			dst[blen - tlen] = '\0';
			break;
		}
	}
}

static int infer_endgame_how_readonly(void) {
	/* 1. Direct engine how captured by nhw_outrip() (0..9) or summary line */
	if (G.endgame_how_hint >= 0 && G.endgame_how_hint <= ASCENDED) {
		return (int)G.endgame_how_hint;
	}
	/* 2. Engine-authoritative achievements & grave markers independent of disclosure/stopprint */
	for (int i = 0; i < N_ACH && u.uachieved[i]; i++) {
		if (u.uachieved[i] == ACH_UWIN) return ASCENDED;
	}
	if (u.ugrave_arise == (NON_PM - 3) || program_state.panicking) return PANICKED;
	if (u.ugrave_arise == LEAVESTATUE) return STONING;
	if (u.ugrave_arise == PM_GREEN_SLIME) return TURNED_SLIME;
	/* 3. Strip end.c:1411-1419 Amulet/disgrace tags before matching deaths[how] */
	char base[BUFSZ];
	strip_endgame_killer_suffix(svk.killer.name, base, sizeof(base));
	if (base[0]) {
		if (svk.killer.format == NO_KILLER_PREFIX) {
			if (strcmp(base, "ascended") == 0) return ASCENDED;
			if (strcmp(base, "escaped") == 0) return ESCAPED;
			if (strcmp(base, "quit") == 0) return QUIT;
			if (strcmp(base, "panic") == 0) return PANICKED;
		}
		if (strcmp(base, "ascended") == 0) return ASCENDED;
		if (strcmp(base, "escaped") == 0) return ESCAPED;
		if (strcmp(base, "quit") == 0) return QUIT;
		if (strcmp(base, "trickery") == 0) return TRICKED;
		if (strcmp(base, "panic") == 0) return PANICKED;
		if (strcmp(base, "genocided") == 0 || strstr(base, "genocid")) return GENOCIDED;
		if (strstr(base, "turned into slime")) return TURNED_SLIME;
		if (strstr(base, "turned to stone")) return STONING;
		if (strstr(base, "crushed")) return CRUSHING;
		if (strstr(base, "dissolving") || (u.ugrave_arise == (NON_PM - 2) && strstr(base, "lava"))) return DISSOLVED;
		if (strstr(base, "burning") || u.ugrave_arise == (NON_PM - 2)) return BURNING;
		if (strstr(base, "drowning")) return DROWNING;
		if (strstr(base, "starvation")) return STARVING;
		if (strstr(base, "poisoned")) return POISONING;
		if (strstr(base, "choked")) return CHOKING;
	}
	return DIED;
}

static void capture_outrip_level_desc_locked(void) {
	char tmp[48];
	tmp[0] = '\0';
	if (u.uz.dlevel > 0) {
		(void)describe_level(tmp, 0);
	}
	size_t n = strlen(tmp);
	while (n > 0 && (tmp[n - 1] == ' ' || tmp[n - 1] == '\t')) tmp[--n] = '\0';
	if (tmp[0]) {
		copy_utf8_clean(G.outrip_level_desc, sizeof(G.outrip_level_desc), tmp);
	} else if (G.status_level_desc[0]) {
		copy_str(G.outrip_level_desc, sizeof(G.outrip_level_desc), G.status_level_desc);
	} else {
		G.outrip_level_desc[0] = '\0';
	}
}

static void capture_endgame_outcome_locked(void) {
	if (!program_state.gameover) return;
	int how = infer_endgame_how_readonly();
	G.outrip_seen = 1;
	G.outrip_how = how;
	G.outrip_year = getyear();
	G.outrip_dlevel = (int32_t)depth(&u.uz);
	G.outrip_score = (int64_t)u.urexp;
	G.outrip_gold = (int64_t)gd.done_money;
	copy_utf8_clean(G.outrip_killer, sizeof(G.outrip_killer), svk.killer.name);
	capture_outrip_level_desc_locked();
	G.in_endgame = 1;
	G.generation++;
}

static uint32_t build_conducts_mask_readonly(void) {
	uint32_t c = 0;
	if (!u.uconduct.food)         c |= 1u << 0;
	if (!u.uconduct.unvegan)      c |= 1u << 1;
	if (!u.uconduct.unvegetarian) c |= 1u << 2;
	if (!u.uconduct.gnostic)      c |= 1u << 3;
	if (!u.uconduct.weaphit)      c |= 1u << 4;
	if (!u.uconduct.killer)       c |= 1u << 5;
	if (!u.uconduct.literate)     c |= 1u << 6;
	if (!u.uconduct.polypiles)    c |= 1u << 7;
	if (!u.uconduct.polyselfs)    c |= 1u << 8;
	if (!u.uconduct.wishes)       c |= 1u << 9;
	if (!u.uconduct.wisharti)     c |= 1u << 10;
	if (!u.uconduct.pets)         c |= 1u << 11;
	int any_geno = 0;
	for (int m = LOW_PM; m < NUMMONS; m++) {
		if (svm.mvitals[m].mvflags & G_GENOD) { any_geno = 1; break; }
	}
	if (!any_geno) c |= 1u << 12;
	return c;
}

/* Read-only world capture executed synchronously on the NetHack worker thread
 * while holding G.mu (never mutates NetHack engine state). */
static inline void push_entity_locked(struct nhrt_world *w, int32_t *ent_n,
                                      int x, int y, uint8_t kind, const struct nhrt_cell *mc,
                                      uint8_t oclass, uint8_t eflags, uint8_t count) {
	if (*ent_n < NHRT_MAX_ENTITIES) {
		struct nhrt_entity *e = &w->entities[(*ent_n)++];
		e->x = (int16_t)x;
		e->y = (int16_t)y;
		e->kind = kind;
		e->ch = (uint8_t)(mc->ch & 0xff);
		e->color = (uint8_t)(mc->color & 0xff);
		e->oclass = oclass;
		e->flags = eflags;
		e->count = count;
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

static int msg_contains_name(const char *msg, const char *gn) {
	size_t glen = strlen(gn);
	if (glen == 0) return 0;
	if (strstr(msg, gn) != NULL) return 1;
	/* Sentence-start Monnam() capitalizes the first ASCII letter of a lowercase given name. */
	if (gn[0] >= 'a' && gn[0] <= 'z') {
		char cap = (char)(gn[0] - 'a' + 'A');
		const char *p = msg;
		while ((p = strchr(p, cap)) != NULL) {
			if (glen == 1 || strncmp(p + 1, gn + 1, glen - 1) == 0) return 1;
			p++;
		}
	}
	return 0;
}

/* Message-first single-pass O(N) fmon filter: only candidates whose name actually
 * appears in msg are collected, so unrelated floor pets never crowd out real matches
 * and the 99% of messages with no custom names do zero extra work. */
static void match_msg_custom_names(const char *msg, char *out, size_t out_sz) {
	out[0] = '\0';
	if (!msg || !msg[0] || !fmon) return;
	const char *uniques[16];
	const char *cands[16];
	int n_uniq = 0, n_cand = 0;
	for (const struct monst *mt = fmon; mt; mt = mt->nmon) {
		if (!mt->data) continue;
		if (type_is_pname(mt->data)) {
			if (n_uniq < 16) {
				const char *pn = mon_pmname((struct monst *)mt);
				if (pn && pn[0] && msg_contains_name(msg, pn)) {
					uniques[n_uniq++] = pn;
				}
			}
			continue;
		}
		if (mt->isshk || mt->ispriest || !has_mgivenname(mt)) continue;
		const char *gn = MGIVENNAME(mt);
		if (!gn || !gn[0] || !msg_contains_name(msg, gn)) continue;
		int dup = 0;
		for (int j = 0; j < n_cand; j++) {
			if (!strcmp(cands[j], gn)) { dup = 1; break; }
		}
		if (!dup && n_cand < 16) cands[n_cand++] = gn;
	}
	if (n_cand == 0) return;
	size_t pos = 0;
	for (int i = 0; i < n_cand; i++) {
		const char *gn = cands[i];
		int skip = 0;
		for (int j = 0; j < n_uniq; j++) {
			if (!strcmpi(uniques[j], gn)) { skip = 1; break; }
		}
		if (skip) continue;
		size_t glen = strlen(gn);
		if (pos + glen + (pos ? 1u : 0u) + 1u > out_sz) continue;
		if (pos > 0) out[pos++] = '\n';
		memcpy(out + pos, gn, glen);
		pos += glen;
		out[pos] = '\0';
	}
}

/* Single-pass O(N) floor snapshot of alive custom-named non-M2_PNAME monsters
 * excluding names colliding with an alive real M2_PNAME unique on the same floor. */
static void capture_world_named_mons(struct nhrt_world *w) {
	w->named_mons[0] = '\0';
	if (!fmon) return;
	const char *uniques[32];
	const char *cands[64];
	int n_uniq = 0, n_cand = 0;
	for (const struct monst *mt = fmon; mt; mt = mt->nmon) {
		if (!mt->data || DEADMONSTER(mt)) continue;
		if (type_is_pname(mt->data)) {
			const char *pn = mon_pmname((struct monst *)mt);
			if (pn && pn[0] && n_uniq < 32) uniques[n_uniq++] = pn;
			continue;
		}
		if (mt->isshk || mt->ispriest || !has_mgivenname(mt)) continue;
		const char *gn = MGIVENNAME(mt);
		if (gn && gn[0] && n_cand < 64) cands[n_cand++] = gn;
	}
	if (n_cand == 0) return;
	const char *kept[32];
	int n_kept = 0;
	size_t pos = 0;
	for (int i = 0; i < n_cand && n_kept < 32; i++) {
		const char *gn = cands[i];
		int skip = 0;
		for (int j = 0; j < n_uniq; j++) {
			if (!strcmpi(uniques[j], gn)) { skip = 1; break; }
		}
		if (skip) continue;
		for (int j = 0; j < n_kept; j++) {
			if (!strcmp(kept[j], gn)) { skip = 1; break; }
		}
		if (skip) continue;
		kept[n_kept++] = gn;
		size_t glen = strlen(gn);
		if (pos + glen + (pos ? 1u : 0u) + 1u > sizeof(w->named_mons)) continue;
		if (pos > 0) w->named_mons[pos++] = '\n';
		memcpy(w->named_mons + pos, gn, glen);
		pos += glen;
		w->named_mons[pos] = '\0';
	}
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
	w->encumb = (int32_t)near_capacity();
	w->exp = (int32_t)u.uexp;
	w->score = (int32_t)calc_score_readonly();
	w->align = (int32_t)u.ualign.type;
	w->align_record = (int32_t)u.ualign.record;
	for (int a = 0; a < 6; a++) {
		w->stats[a] = (int32_t)ACURR(a);
		w->stats_max[a] = (int32_t)AMAX(a);
	}
	w->str_ex = (ACURR(A_STR) > 18) ? (int32_t)(ACURR(A_STR) - 18) : 0;
	{
		long hms = hhmmss(0);
		w->cal_hour = (int32_t)(hms / 10000L);
		w->cal_min = (int32_t)((hms / 100L) % 100L);
	}
	copy_str(w->role_code, sizeof(w->role_code), gu.urole.filecode ? gu.urole.filecode : "Wiz");
	if (G.status_level_desc[0]) {
		copy_str(w->level_desc, sizeof(w->level_desc), G.status_level_desc);
	} else if (u.uz.dnum >= 0 && u.uz.dnum < svn.n_dgns && svd.dungeons[u.uz.dnum].dname[0]) {
		copy_str(w->level_desc, sizeof(w->level_desc), svd.dungeons[u.uz.dnum].dname);
	} else {
		snprintf(w->level_desc, sizeof(w->level_desc), "Dlvl:%d", (int)u.uz.dlevel);
	}

	uint32_t cmask = G.status_cond_valid ? G.status_cond_mask : 0u;
	if (!G.status_cond_valid) {
		if (Blind) cmask |= BL_MASK_BLIND;
		if (Confusion) cmask |= BL_MASK_CONF;
		if (Stunned) cmask |= BL_MASK_STUN;
		if (Hallucination) cmask |= BL_MASK_HALLU;
		if (Deaf) cmask |= BL_MASK_DEAF;
		if (Stoned) cmask |= BL_MASK_STONE;
		if (Slimed) cmask |= BL_MASK_SLIME;
		if (Strangled) cmask |= BL_MASK_STRNGL;
		if (Sick && (u.usick_type & SICK_VOMITABLE)) cmask |= BL_MASK_FOODPOIS;
		if (Sick && (u.usick_type & SICK_NONVOMITABLE)) cmask |= BL_MASK_TERMILL;
		if (Levitation) cmask |= BL_MASK_LEV;
		if (Flying) cmask |= BL_MASK_FLY;
		if (u.usteed) cmask |= BL_MASK_RIDE;
		if (u.uinwater) cmask |= BL_MASK_SUBMERGED;
	}
	if (go.occupation != NULL) cmask |= BL_MASK_BUSY;
	w->cond_mask = cmask;

	uint32_t sflags = 0;
	if (u.twoweap) sflags |= NHRT_SFLAG_TWOWEAP;
	if (u.usteed) {
		sflags |= NHRT_SFLAG_RIDING;
		const char *sn = u.usteed->data ? mon_pmname(u.usteed) : NULL;
		copy_utf8_clean(w->steed_name, sizeof(w->steed_name), (sn && sn[0]) ? sn : "steed");
		w->steed_hp = (int32_t)u.usteed->mhp;
		w->steed_hpmax = (int32_t)u.usteed->mhpmax;
	} else {
		w->steed_name[0] = '\0';
		w->steed_hp = 0;
		w->steed_hpmax = 0;
	}
	if (Upolyd) {
		sflags |= NHRT_SFLAG_POLYD;
		const char *pn = ismnum(u.umonnum) ? pmname(&mons[u.umonnum], u.mfemale ? FEMALE : MALE) : NULL;
		copy_utf8_clean(w->poly_name, sizeof(w->poly_name), (pn && pn[0]) ? pn : "monster");
	} else {
		w->poly_name[0] = '\0';
	}
	if (u.uswallow) sflags |= NHRT_SFLAG_SWALLOWED;
	if (u.ustuck) {
		sflags |= NHRT_SFLAG_GRABBED;
		const char *kn = u.ustuck->data ? mon_pmname(u.ustuck) : NULL;
		copy_utf8_clean(w->stuck_name, sizeof(w->stuck_name), (kn && kn[0]) ? kn : "monster");
	} else {
		w->stuck_name[0] = '\0';
	}
	if (u.uinwater) sflags |= NHRT_SFLAG_UNDERWATER;
	if (levl[u.ux][u.uy].typ == LAVAPOOL || levl[u.ux][u.uy].typ == LAVAWALL) sflags |= NHRT_SFLAG_INLAVA;
	if (in_rooms(u.ux, u.uy, SHOPBASE)[0] != 0) sflags |= NHRT_SFLAG_IN_SHOP;
	if (uball || uchain) sflags |= NHRT_SFLAG_BALL_CHAIN;
	if (go.occupation != NULL) {
		sflags |= NHRT_SFLAG_OCC_ACTIVE;
		copy_utf8_clean(w->occ_text, sizeof(w->occ_text), go.occtxt ? go.occtxt : "busy");
	} else {
		w->occ_text[0] = '\0';
	}
	if ((cmask & (BL_MASK_PARLYZ | BL_MASK_SLEEPING | BL_MASK_UNCONSC)) != 0 || gm.multi < 0) {
		sflags |= NHRT_SFLAG_INCAPACITATED;
	}

	w->main_wep[0] = '\0';
	w->swap_wep[0] = '\0';
	if (uwep) format_obj_readonly(uwep, w->main_wep, sizeof(w->main_wep), NULL, 0);
	if (uswapwep) format_obj_readonly(uswapwep, w->swap_wep, sizeof(w->swap_wep), NULL, 0);

	int32_t carry_wt = 0;
	int32_t inv_n = 0;
	int has_unpaid = 0;
	uint32_t inv_h = 2166136261u;
	for (const struct obj *o = gi.invent; o; o = o->nobj) {
		if (o->oclass == COIN_CLASS)
			carry_wt += (int32_t)(((long)o->quan + 50L) / 100L);
		else if (o->otyp != BOULDER || !throws_rocks(gy.youmonst.data))
			carry_wt += (int32_t)o->owt;
		if (o->unpaid) has_unpaid = 1;
		if (inv_n < NHRT_MAX_INV) {
			struct nhrt_inv_item *it = &G.inv_items[inv_n++];
			memset(it, 0, sizeof(*it));
			it->o_id = (uint32_t)o->o_id;
			it->invlet = o->invlet;
			it->oclass = (uint8_t)o->oclass;
			it->armcat = (o->oclass == ARMOR_CLASS) ? (uint8_t)objects[o->otyp].oc_armcat : 0;
			it->color = (uint8_t)objects[o->otyp].oc_color;
			it->otyp = (int16_t)o->otyp;
			it->spe = (int16_t)o->spe;
			it->quan = (int32_t)o->quan;
			it->buc = o->bknown ? (o->blessed ? 1 : (o->cursed ? -1 : 0)) : 2;
			it->known = o->known ? 1 : 0;
			it->dknown = o->dknown ? 1 : 0;
			it->bknown = o->bknown ? 1 : 0;
			it->erode1 = (uint8_t)o->oeroded;
			it->erode2 = (uint8_t)o->oeroded2;
			uint8_t ifl = 0;
			if (o->oerodeproof) ifl |= 1u << 0;
			if (o->opoisoned)   ifl |= 1u << 1;
			if (o->lamplit)     ifl |= 1u << 2;
			if (o->unpaid)      ifl |= 1u << 3;
			if (Is_container(o)) ifl |= 1u << 4;
			if (o->olocked)     ifl |= 1u << 5;
			if (o->otrapped && o->tknown) ifl |= 1u << 6;
			if (o->greased)     ifl |= 1u << 7;
			it->flags = ifl;
			it->recharged = (uint8_t)o->recharged;
			if (Is_container(o) && o->cknown) {
				uint16_t cc = 0;
				for (const struct obj *co = o->cobj; co; co = co->nobj) cc++;
				it->contained_count = cc;
			}
			it->weight = (uint16_t)(o->owt > 65535 ? 65535 : o->owt);
			it->worn_mask = obj_worn_bits_readonly(o);
			it->actions_mask = obj_actions_mask_readonly(o);
			format_obj_readonly(o, it->name, sizeof(it->name), it->raw_base, sizeof(it->raw_base));

			inv_h = fnv_u32(inv_h, it->o_id);
			inv_h = fnv_u32(inv_h, ((uint32_t)(uint8_t)it->invlet) | ((uint32_t)it->quan << 8));
			inv_h = fnv_u32(inv_h, it->worn_mask ^ it->actions_mask ^ ((uint32_t)it->flags << 16));
			inv_h = fnv_u32(inv_h, ((uint32_t)it->contained_count) | (((uint32_t)it->weight) << 16));
			inv_h = fnv_u32(inv_h, ((uint32_t)(uint8_t)it->buc) | (((uint32_t)(uint16_t)it->spe) << 8)
				| (((uint32_t)it->erode1) << 24) | (((uint32_t)it->erode2) << 28));
			inv_h = fnv_u32(inv_h, ((uint32_t)it->known) | (((uint32_t)it->bknown) << 1)
				| (((uint32_t)it->dknown) << 2) | (((uint32_t)it->recharged) << 8));
			inv_h = fnv_str(inv_h, it->name);
		}
	}
	G.inv_count = inv_n;
	w->carry_wt = carry_wt;
	w->carry_max = (int32_t)weight_cap();
	if (has_unpaid) sflags |= NHRT_SFLAG_HAS_UNPAID;
	if (inv_h != G.last_inv_hash) {
		G.last_inv_hash = inv_h;
		w->inv_ver++;
	}

	int32_t sp_n = 0;
	uint32_t sp_h = 2166136261u;
	for (int i = 0; i < MAXSPELL && sp_n < NHRT_MAX_SPELLS; i++) {
		int spid = svs.spl_book[i].sp_id;
		if (spid == NO_SPELL) break;
		if (spid <= 0 || spid >= NUM_OBJECTS) continue;
		struct nhrt_spell_info *sp = &G.spells[sp_n++];
		memset(sp, 0, sizeof(*sp));
		sp->idx = i;
		sp->sp_id = (int16_t)spid;
		sp->letter = (char)(i < 26 ? ('a' + i) : ('A' + i - 26));
		sp->level = (uint8_t)svs.spl_book[i].sp_lev;
		sp->cost = (uint8_t)SPELL_LEV_PW(sp->level);
		sp->fail_pct = calc_spell_fail_readonly(i);
		sp->dir_type = (uint8_t)objects[spid].oc_dir;
		sp->school = (uint8_t)spell_skilltype(spid);
		sp->know = (int32_t)svs.spl_book[i].sp_know;
		const char *sname = OBJ_NAME(objects[spid]);
		copy_utf8_clean(sp->name, sizeof(sp->name), sname ? sname : "spell");
		uint32_t bar_px = (sp->know <= 0) ? 0u : (sp->know >= 20000 ? 118u : (uint32_t)((sp->know * 118 + 10000) / 20000));
		sp_h = fnv_u32(sp_h, (uint32_t)spid | ((uint32_t)sp->fail_pct << 16) | ((uint32_t)sp->cost << 24));
		sp_h = fnv_u32(sp_h, ((uint32_t)(sp->know > 0 ? 1u : 0u)) | (bar_px << 1) | (((uint32_t)(uint8_t)sp->letter) << 24));
	}
	G.spell_count = sp_n;
	if (sp_h != G.last_spell_hash) {
		G.last_spell_hash = sp_h;
		w->spell_ver++;
	}

	int can_enh = 0;
	{
		struct nhrt_char_sheet *cs = &G.char_sheet;
		memset(cs, 0, sizeof(*cs));
		cs->ready = 1;
		for (int a = 0; a < 6; a++) {
			cs->stats[a] = w->stats[a];
			cs->stats_max[a] = w->stats_max[a];
		}
		cs->str_ex = w->str_ex;
		cs->hp = w->hp; cs->hpmax = w->hpmax;
		cs->pw = w->pw; cs->pwmax = w->pwmax;
		cs->ac = w->ac; cs->xl = w->xl;
		cs->exp = w->exp; cs->score = w->score;
		cs->gold = w->gold;
		cs->align = w->align; cs->align_record = w->align_record;
		cs->luck = (int32_t)Luck;
		cs->moves = w->moves;
		cs->resists_mask = build_resists_mask_readonly();
		cs->conducts_mask = build_conducts_mask_readonly();
		int32_t sk_n = 0;
		for (int sk = 1; sk < P_NUM_SKILLS && sk_n < NHRT_MAX_SKILLS; sk++) {
			int cur = P_SKILL(sk);
			int mx = P_MAX_SKILL(sk);
			int adv = can_advance(sk, FALSE) ? 1 : 0;
			if (adv) can_enh++;
			if (cur > P_ISRESTRICTED || adv) {
				struct nhrt_skill_info *si = &cs->skills[sk_n++];
				si->skill_id = (int16_t)sk;
				si->level = (uint8_t)cur;
				si->max_level = (uint8_t)mx;
				si->can_advance = (uint8_t)adv;
				const char *sn = skill_name(sk);
				copy_utf8_clean(si->name, sizeof(si->name), sn ? sn : "");
			}
		}
		cs->skill_count = sk_n;
		cs->can_enhance_count = can_enh;
		int32_t total_v = 0, vn = 0, gn = 0, dn = 0;
		uint32_t list_h = 2166136261u;
		for (int m = LOW_PM; m < NUMMONS; m++) {
			int32_t died = (int32_t)svm.mvitals[m].died;
			int geno = (svm.mvitals[m].mvflags & G_GENOD) ? 1 : 0;
			if (died > 0) {
				total_v += died;
				vn++;
				list_h = fnv_u32(list_h, (uint32_t)m ^ ((uint32_t)died << 12) ^ ((uint32_t)geno << 31));
			}
			if (geno) {
				gn++;
				list_h = fnv_u32(list_h, (uint32_t)m ^ 0x5a5a0000u);
			}
		}
		for (int oi = FIRST_OBJECT; oi < NUM_OBJECTS; oi++) {
			const struct objclass *ocl = &objects[oi];
			if ((ocl->oc_name_known || (ocl->oc_uname && ocl->oc_uname[0]))
				&& OBJ_DESCR(*ocl) && OBJ_NAME(*ocl)) {
				dn++;
				list_h = fnv_u32(list_h, (uint32_t)oi ^ (ocl->oc_name_known ? 0x80000000u : 0u));
				if (!ocl->oc_name_known && ocl->oc_uname) {
					list_h = fnv_str(list_h, ocl->oc_uname);
				}
			}
		}
		int need_list_rebuild = !G.sheet_list_valid
			|| (list_h != G.last_sheet_list_hash)
			|| (vn != G.vanq_count) || (gn != G.geno_count) || (dn != G.disc_count)
			|| (vn > 0 && !G.vanq_items) || (gn > 0 && !G.geno_names) || (dn > 0 && !G.disc_items);
		if (need_list_rebuild) {
			int32_t out_vn = 0, out_gn = 0, out_dn = 0;
			if (vn > G.vanq_cap) {
				int32_t ncap = vn < 32 ? 32 : vn;
				struct nhrt_named_count *nb = (struct nhrt_named_count *)realloc(G.vanq_items, (size_t)ncap * sizeof(*nb));
				if (nb) { G.vanq_items = nb; G.vanq_cap = ncap; }
			}
			if (gn > G.geno_cap) {
				int32_t ncap = gn < 32 ? 32 : gn;
				char (*nb)[48] = (char (*)[48])realloc(G.geno_names, (size_t)ncap * sizeof(*nb));
				if (nb) { G.geno_names = nb; G.geno_cap = ncap; }
			}
			if (dn > G.disc_cap) {
				int32_t ncap = dn < 64 ? 64 : dn;
				struct nhrt_named_count *nb = (struct nhrt_named_count *)realloc(G.disc_items, (size_t)ncap * sizeof(*nb));
				if (nb) { G.disc_items = nb; G.disc_cap = ncap; }
			}
			for (int m = LOW_PM; m < NUMMONS; m++) {
				int32_t died = (int32_t)svm.mvitals[m].died;
				int geno = (svm.mvitals[m].mvflags & G_GENOD) ? 1 : 0;
				if (died <= 0 && !geno) continue;
				const char *pmn = pmname(&mons[m], NEUTRAL);
				if (!pmn || !pmn[0]) continue;
				if (died > 0 && out_vn < G.vanq_cap) {
					G.vanq_items[out_vn].count = died;
					G.vanq_items[out_vn].flags = geno;
					copy_utf8_clean(G.vanq_items[out_vn].name, sizeof(G.vanq_items[out_vn].name), pmn);
					out_vn++;
				}
				if (geno && out_gn < G.geno_cap) {
					copy_utf8_clean(G.geno_names[out_gn], sizeof(G.geno_names[out_gn]), pmn);
					out_gn++;
				}
			}
			for (int oi = FIRST_OBJECT; oi < NUM_OBJECTS && out_dn < G.disc_cap; oi++) {
				const struct objclass *ocl = &objects[oi];
				if ((ocl->oc_name_known || (ocl->oc_uname && ocl->oc_uname[0]))
					&& OBJ_DESCR(*ocl) && OBJ_NAME(*ocl)) {
					G.disc_items[out_dn].count = (int32_t)ocl->oc_class;
					G.disc_items[out_dn].flags = ocl->oc_name_known ? 1 : 0;
					if (ocl->oc_name_known)
						copy_utf8_clean(G.disc_items[out_dn].name, sizeof(G.disc_items[out_dn].name), OBJ_NAME(*ocl));
					else
						snprintf(G.disc_items[out_dn].name, sizeof(G.disc_items[out_dn].name), "%s (%s)",
							OBJ_DESCR(*ocl), ocl->oc_uname);
					out_dn++;
				}
			}
			G.vanq_count = out_vn;
			G.geno_count = out_gn;
			G.disc_count = out_dn;
			G.last_sheet_list_hash = list_h;
			G.sheet_list_valid = (out_vn == vn && out_gn == gn && out_dn == dn) ? 1 : 0;
		}
		cs->vanq_count = G.vanq_count;
		cs->geno_count = G.geno_count;
		cs->disc_count = G.disc_count;
		cs->total_vanquished = total_v;

		uint32_t sh_h = fnv_u32(2166136261u, cs->resists_mask);
		sh_h = fnv_u32(sh_h, cs->conducts_mask);
		for (int a = 0; a < 6; a++) {
			sh_h = fnv_u32(sh_h, ((uint32_t)(uint16_t)cs->stats[a]) | (((uint32_t)(uint16_t)cs->stats_max[a]) << 16));
		}
		sh_h = fnv_u32(sh_h, (uint32_t)cs->str_ex ^ ((uint32_t)cs->luck << 16));
		sh_h = fnv_u32(sh_h, ((uint32_t)(uint16_t)cs->hp) | (((uint32_t)(uint16_t)cs->hpmax) << 16));
		sh_h = fnv_u32(sh_h, ((uint32_t)(uint16_t)cs->pw) | (((uint32_t)(uint16_t)cs->pwmax) << 16));
		sh_h = fnv_u32(sh_h, ((uint32_t)(uint16_t)cs->ac) | (((uint32_t)(uint16_t)cs->xl) << 16));
		sh_h = fnv_u32(sh_h, (uint32_t)cs->exp ^ (uint32_t)cs->score ^ (uint32_t)cs->gold);
		sh_h = fnv_u32(sh_h, ((uint32_t)(uint16_t)cs->align) | (((uint32_t)(uint16_t)cs->align_record) << 16));
		sh_h = fnv_u32(sh_h, (uint32_t)total_v ^ ((uint32_t)cs->geno_count << 12) ^ ((uint32_t)cs->disc_count << 22));
		sh_h = fnv_u32(sh_h, list_h);
		sh_h = fnv_u32(sh_h, (uint32_t)can_enh | ((uint32_t)sk_n << 8));
		for (int si_i = 0; si_i < sk_n; si_i++) {
			sh_h = fnv_u32(sh_h, ((uint32_t)cs->skills[si_i].skill_id) | ((uint32_t)cs->skills[si_i].level << 16) | ((uint32_t)cs->skills[si_i].can_advance << 24));
		}
		if (sh_h != G.last_sheet_hash) {
			G.last_sheet_hash = sh_h;
			w->sheet_ver++;
		}
	}
	if (can_enh > 0) sflags |= NHRT_SFLAG_CAN_ENHANCE;
	w->state_flags = sflags;

	capture_world_named_mons(w);

	w->underfoot_kind = NHRT_UF_NONE;
	w->underfoot_count = 0;
	w->underfoot_label[0] = '\0';
	if (!u.uswallow) {
		const struct rm *uloc = &levl[u.ux][u.uy];
		const struct obj *floor_obj = svl.level.objects[u.ux][u.uy];
		if (has_unpaid && (sflags & NHRT_SFLAG_IN_SHOP)) {
			w->underfoot_kind = NHRT_UF_UNPAID;
		} else if (floor_obj && !Levitation) {
			int cnt = 0;
			int is_cont = 0;
			for (const struct obj *fo = floor_obj; fo; fo = fo->nexthere) {
				cnt++;
				if (Is_container(fo)) is_cont = 1;
			}
			w->underfoot_count = cnt;
			if (is_cont && cnt == 1) {
				w->underfoot_kind = NHRT_UF_CHEST;
			} else {
				w->underfoot_kind = NHRT_UF_ITEM;
			}
			if (!Blind && !Hallucination) {
				format_obj_readonly(floor_obj, w->underfoot_label, sizeof(w->underfoot_label), NULL, 0);
			}
		} else if (uloc->typ == STAIRS || uloc->typ == LADDER) {
			w->underfoot_kind = (uloc->ladder & LA_DOWN) ? NHRT_UF_STAIRS_DOWN : NHRT_UF_STAIRS_UP;
		} else if (uloc->typ == FOUNTAIN) {
			w->underfoot_kind = NHRT_UF_FOUNTAIN;
		} else if (uloc->typ == ALTAR) {
			w->underfoot_kind = NHRT_UF_ALTAR;
		} else if (uloc->typ == SINK) {
			w->underfoot_kind = NHRT_UF_SINK;
		} else if (uloc->typ == THRONE) {
			w->underfoot_kind = NHRT_UF_THRONE;
		} else if (uloc->typ == GRAVE) {
			w->underfoot_kind = NHRT_UF_GRAVE;
		} else if (engr_at(u.ux, u.uy) != NULL) {
			w->underfoot_kind = NHRT_UF_ENGRAVING;
		}
	}

	G.option_flags = read_option_flags_readonly();
	sync_pickup_types_str_locked();
	G.in_endgame = program_state.gameover ? 1 : 0;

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
				uint8_t eflags = (vis == NHRT_VIS_VISIBLE) ? NHRT_EFLAG_VISIBLE : 0;
				if (glyph_is_monster(mc->glyph)
					|| glyph_is_warning(mc->glyph)
					|| glyph_is_invisible(mc->glyph)) {
					if (!is_hero) {
						int is_pet = glyph_is_pet(mc->glyph) != 0;
						uint8_t ekind = is_pet ? NHRT_ENT_PET : NHRT_ENT_MONSTER;
						uint8_t arch = 0;
						if (glyph_is_warning(mc->glyph) || glyph_is_invisible(mc->glyph)) {
							ekind = NHRT_ENT_UNKNOWN;
							eflags |= NHRT_EFLAG_DETECTED;
						} else {
							int mnum = glyph_to_mon(mc->glyph);
							if (mnum >= LOW_PM && mnum < NUMMONS) {
								arch = classify_mon_archetype(mons[mnum].mlet);
							}
							if (glyph_is_detected_monster(mc->glyph)) {
								eflags |= NHRT_EFLAG_DETECTED;
							}
							if (vis == NHRT_VIS_VISIBLE && !Blind && !Hallucination) {
								const struct monst *mt = m_at(x, y);
								if (mt) {
									if (mt->isshk) { eflags |= NHRT_EFLAG_SHOPKEEPER; arch = 4; }
									else if (mt->ispriest) { arch = 5; }
									if (mt->mpeaceful && !is_pet) {
										eflags |= NHRT_EFLAG_PEACEFUL;
										ekind = NHRT_ENT_NPC;
									}
								}
							}
						}
						cflags |= is_pet ? NHRT_WFLAG_PET : NHRT_WFLAG_MON;
						push_entity_locked(w, &ent_n, x, y, ekind, mc, arch, eflags, 1);
					}
				} else if (glyph_is_object(mc->glyph)) {
					cflags |= NHRT_WFLAG_OBJ;
					uint8_t ocls = 0;
					uint8_t cnt = 1;
					if (glyph_is_body(mc->glyph)) {
						ocls = FOOD_CLASS;
						eflags |= NHRT_EFLAG_CORPSE;
						if (glyph_is_body_piletop(mc->glyph)) eflags |= NHRT_EFLAG_PILE;
					} else if (glyph_is_statue(mc->glyph)) {
						ocls = ROCK_CLASS;
						eflags |= NHRT_EFLAG_STATUE;
						if (glyph_is_male_statue_piletop(mc->glyph) || glyph_is_fem_statue_piletop(mc->glyph))
							eflags |= NHRT_EFLAG_PILE;
					} else {
						int g = mc->glyph;
						int otyp = 0;
						if (g >= GLYPH_OBJ_PILETOP_OFF && g < GLYPH_OBJ_PILETOP_OFF + NUM_OBJECTS) {
							otyp = g - GLYPH_OBJ_PILETOP_OFF;
							eflags |= NHRT_EFLAG_PILE;
						} else if (g >= GLYPH_OBJ_OFF && g < GLYPH_OBJ_OFF + NUM_OBJECTS) {
							otyp = g - GLYPH_OBJ_OFF;
						}
						if (otyp > 0 && otyp < NUM_OBJECTS) {
							ocls = (uint8_t)objects[otyp].oc_class;
							if (otyp >= LARGE_BOX && otyp <= BAG_OF_TRICKS) eflags |= NHRT_EFLAG_CONTAINER;
						}
					}
					if (ocls == 0) {
						switch (mc->ch) {
						case ')': ocls = WEAPON_CLASS; break;
						case '[': ocls = ARMOR_CLASS; break;
						case '=': ocls = RING_CLASS; break;
						case '"': ocls = AMULET_CLASS; break;
						case '(': ocls = TOOL_CLASS; break;
						case '%': ocls = FOOD_CLASS; break;
						case '!': ocls = POTION_CLASS; break;
						case '?': ocls = SCROLL_CLASS; break;
						case '+': ocls = SPBOOK_CLASS; break;
						case '/': ocls = WAND_CLASS; break;
						case '$': ocls = COIN_CLASS; break;
						case '*': ocls = GEM_CLASS; break;
						case '`': ocls = ROCK_CLASS; break;
						case '0': ocls = BALL_CLASS; break;
						case '_': ocls = CHAIN_CLASS; break;
						default: ocls = TOOL_CLASS; break;
						}
					}
					if (vis == NHRT_VIS_VISIBLE && !Blind && !Hallucination) {
						const struct obj *fo = svl.level.objects[x][y];
						if (fo) {
							int total_c = 0;
							for (const struct obj *p = fo; p; p = p->nexthere) {
								total_c += (p->oclass == COIN_CLASS) ? 1 : (int)(p->quan > 99 ? 99 : p->quan);
								if (total_c > 99) { total_c = 99; break; }
							}
							if (total_c > 0) cnt = (uint8_t)total_c;
							if (fo->nexthere) eflags |= NHRT_EFLAG_PILE;
							if (Is_container(fo)) eflags |= NHRT_EFLAG_CONTAINER;
						}
					}
					push_entity_locked(w, &ent_n, x, y, NHRT_ENT_ITEM, mc, ocls, eflags, cnt);
				} else if (glyph_is_trap(mc->glyph)) {
					cflags |= NHRT_WFLAG_TRAP;
					uint8_t ttyp = (uint8_t)(glyph_to_trap(mc->glyph) & 0xff);
					push_entity_locked(w, &ent_n, x, y, NHRT_ENT_TRAP, mc, ttyp, eflags, 1);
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
	w->is_bill = 0;
	w->shop_credit = 0;
	w->is_prevmsg = 0;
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
	e->max_count = 0;
	e->text = dup_utf8_clean(str);
}

static void push_history_locked(const char *msg, int32_t turn, uint32_t mflags, const char *cnames) {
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
	G.history_turn[slot] = turn;
	G.history_flags[slot] = mflags;
	copy_str(G.history_names[slot], sizeof(G.history_names[slot]), cnames ? cnames : "");
	G.hist_ver++;
}

static void push_message_locked(int32_t attr, const char *str) {
	if (!str || !*str) return;
	uint32_t mflags = 0;
	if (attr & ATR_URGENT) mflags |= NHRT_MFLAG_URGENT;
	if (attr & ATR_NOHISTORY) mflags |= NHRT_MFLAG_NOHISTORY;
	if ((gp.pline_flags & (PLINE_VERBALIZE | PLINE_SPEECH)) != 0) mflags |= NHRT_MFLAG_VERBALIZE;
	int16_t mx = 0, my = 0;
	if (a11y.msg_loc.x > 0 && a11y.msg_loc.x < NHRT_COLS && a11y.msg_loc.y >= 0 && a11y.msg_loc.y < NHRT_ROWS) {
		mx = (int16_t)a11y.msg_loc.x;
		my = (int16_t)a11y.msg_loc.y;
		mflags |= NHRT_MFLAG_HAS_LOC;
	}
	int32_t turn = (int32_t)svm.moves;
	uint32_t seq = ++G.msg_seq;
	char cnames[64];
	match_msg_custom_names(str, cnames, sizeof(cnames));
	if (!(attr & ATR_NOHISTORY)) {
		push_history_locked(str, turn, mflags, cnames);
	}
	int32_t dst_idx;
	if (G.message_count < NHRT_MAX_MSG_LINES) {
		dst_idx = G.message_count++;
	} else {
		memmove(G.messages[0], G.messages[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * NHRT_LINE_BUF);
		memmove(&G.msg_seqs[0], &G.msg_seqs[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(uint32_t));
		memmove(&G.msg_flags[0], &G.msg_flags[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(uint32_t));
		memmove(&G.msg_x[0], &G.msg_x[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(int16_t));
		memmove(&G.msg_y[0], &G.msg_y[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(int16_t));
		memmove(&G.msg_turn[0], &G.msg_turn[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(int32_t));
		memmove(G.msg_custom_names[0], G.msg_custom_names[1], (size_t)(NHRT_MAX_MSG_LINES - 1) * sizeof(G.msg_custom_names[0]));
		dst_idx = NHRT_MAX_MSG_LINES - 1;
	}
	copy_utf8_clean(G.messages[dst_idx], NHRT_LINE_BUF, str);
	G.msg_seqs[dst_idx] = seq;
	G.msg_flags[dst_idx] = mflags;
	G.msg_x[dst_idx] = mx;
	G.msg_y[dst_idx] = my;
	G.msg_turn[dst_idx] = turn;
	copy_str(G.msg_custom_names[dst_idx], sizeof(G.msg_custom_names[dst_idx]), cnames);
	G.generation++;
}

static void sync_dir_keys_locked(void) {
	if (!gc.Cmd.dirchars) return;
	uint32_t cur = (uint32_t)gc.Cmd.serialno;
	uint8_t count_pfx = gc.Cmd.num_pad ? (uint8_t)(unsigned char)gc.Cmd.spkeys[NHKF_COUNT] : 0;
	if (G.dir_inited && G.dir_serial == cur && G.count_prefix == count_pfx) return;
	for (int d = 0; d < NHRT_N_DIRS; d++) {
		unsigned char w = (unsigned char)cmd_from_dir(d, MV_WALK);
		if (!w) w = (unsigned char)gc.Cmd.dirchars[d];
		unsigned char r = (unsigned char)cmd_from_dir(d, MV_RUN);
		G.dir_walk[d] = w;
		G.dir_run[d] = r ? r : w;
	}
	G.count_prefix = count_pfx;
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
		if (!G.turn_cmd_read) {
			G.interrupt_occ = 0;
		}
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
	windowprocs.wincap2 |= WC2_FLUSH_STATUS | WC2_URGENT_MESG;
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

static void wait_interruptible_ms_locked(unsigned ms, int check_occ_interrupt) {
#ifdef _WIN32
	ULONGLONG end_t = GetTickCount64() + (ULONGLONG)ms;
	while (!G.stopping && !(check_occ_interrupt && G.interrupt_occ)) {
		ULONGLONG now = GetTickCount64();
		if (now >= end_t) break;
		nh_cond_timedwait_ms(&G.cv, &G.mu, (unsigned)(end_t - now));
	}
#else
	struct timespec ts;
	clock_gettime(CLOCK_REALTIME, &ts);
	ts.tv_sec += (time_t)(ms / 1000u);
	ts.tv_nsec += (long)(ms % 1000u) * 1000000L;
	if (ts.tv_nsec >= 1000000000L) {
		ts.tv_sec += 1;
		ts.tv_nsec -= 1000000000L;
	}
	while (!G.stopping && !(check_occ_interrupt && G.interrupt_occ)) {
		if (nh_cond_timedwait_until(&G.cv, &G.mu, &ts) == ETIMEDOUT) {
			break;
		}
	}
#endif
}

static void publish_world_locked(void) {
	commit_status_locked();
	capture_world_locked();
	G.generation++;
	nh_cond_broadcast(&G.cv);
}

static void nhw_get_nh_event(void) {
	G.turn_cmd_read = 0;
	G.count_active = 0;
	G.count_val = 0;
	G.occ_paced = 0;
	if (!G.in_game) {
		nh_mutex_lock(&G.mu);
		if (!G.in_game) {
			G.in_game = 1;
			G.generation++;
			nh_cond_broadcast(&G.cv);
		}
		nh_mutex_unlock(&G.mu);
	}
	if (go.occupation != NULL) {
		int do_stop = 0;
		nh_mutex_lock(&G.mu);
		if (G.interrupt_occ) {
			G.interrupt_occ = 0;
			do_stop = 1;
		} else {
			publish_world_locked();
			wait_interruptible_ms_locked(55u, 1);
			G.occ_paced = 1;
			if (G.interrupt_occ) {
				G.interrupt_occ = 0;
				do_stop = 1;
			}
		}
		nh_mutex_unlock(&G.mu);
		if (do_stop) {
			stop_occupation();
			nh_mutex_lock(&G.mu);
			publish_world_locked();
			nh_mutex_unlock(&G.mu);
		}
	} else if (gm.multi < 0) {
		nh_mutex_lock(&G.mu);
		G.interrupt_occ = 0;
		publish_world_locked();
		wait_interruptible_ms_locked(35u, 0);
		G.occ_paced = 1;
		nh_mutex_unlock(&G.mu);
	}
}

static void nhw_exit_nhwindows(const char *str) {
	nh_mutex_lock(&G.mu);
	copy_str(G.exit_msg, NHRT_LINE_BUF, str ? str : "Game ended.");
	if (program_state.savefile_completed > 0) {
		G.exit_saved = 1;
	}
	if (program_state.gameover) {
		capture_endgame_outcome_locked();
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
	int is_modal = (win && w != G.win_perminv && (win->type == NHW_TEXT || win->type == NHW_MENU));
	if (is_modal && (blocking || win->line_count > 0 || win->item_count > 0)) {
		G.prompt_win = w;
		G.prompt_how = PICK_NONE;
		copy_str(G.prompt_query, NHRT_LINE_BUF, win->prompt[0] ? win->prompt : "");
		if (win->line_count == 0 && win->item_count > 0) {
			wait_for_reply_locked(NHRT_PROMPT_MENU);
		} else {
			wait_for_reply_locked(NHRT_PROMPT_TEXT);
		}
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
			if (program_state.gameover && str) {
				int hint = parse_endgame_how_from_line(str);
				if (hint >= 0) {
					G.endgame_how_hint = hint;
				}
			}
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
	nh_mutex_lock(&G.mu);
	copy_str(G.disp_file, sizeof(G.disp_file), fname ? fname : "");
	nh_mutex_unlock(&G.mu);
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
	nh_mutex_lock(&G.mu);
	G.disp_file[0] = '\0';
	nh_mutex_unlock(&G.mu);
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

/* Upstream shk.c:1806,1902,1978 only lets the resident shopkeeper of the player's
 * current shop room reach menu_pick_pay_items("Pay for which items?"). */
static int32_t active_bill_shop_credit_readonly(void) {
	if (!*u.ushops) return 0;
	for (struct monst *shkp = fmon; shkp; shkp = shkp->nmon) {
		if (DEADMONSTER(shkp) || !shkp->isshk || !ESHK(shkp)) continue;
		if (inhishop(shkp) && (*u.ushops == ESHK(shkp)->shoproom)) {
			long c = ESHK(shkp)->credit;
			if (c <= 0) return 0;
			return (c > 2000000000L) ? 2000000000 : (int32_t)c;
		}
	}
	return 0;
}

static int32_t parse_item_max_count(const char *str) {
	if (!str) return 0;
	const char *p = str;
	while (*p == ' ') p++;
	if (*p < '1' || *p > '9') return 0;
	long long val = 0;
	while (*p >= '0' && *p <= '9') {
		val = val * 10 + (*p - '0');
		if (val > 2000000000LL) val = 2000000000LL;
		p++;
	}
	return (*p == ' ' && val > 1) ? (int32_t)val : 0;
}

static int32_t parse_zm_price_and_strip(char *str) {
	if (!str) return 0;
	char *p = str;
	while (*p == ' ') p++;
	if (*p < '0' || *p > '9') return 0;
	long long val = 0;
	while (*p >= '0' && *p <= '9') {
		val = val * 10 + (*p - '0');
		if (val > 2000000000LL) val = 2000000000LL;
		p++;
	}
	if (strncmp(p, " Zm,", 4) == 0) {
		p += 4;
		while (*p == ' ') p++;
		memmove(str, p, strlen(p) + 1);
		return (int32_t)val;
	}
	return 0;
}

static void nhw_end_menu(winid w, const char *prompt) {
	nh_mutex_lock(&G.mu);
	struct nh_window *win = get_win_locked(w);
	if (win) {
		copy_str(win->prompt, NHRT_LINE_BUF, prompt);
		int is_bill = (prompt && strcmp(prompt, "Pay for which items?") == 0);
		win->is_bill = is_bill;
		win->shop_credit = is_bill ? active_bill_shop_credit_readonly() : 0;
		int next_let = 0;
		for (int32_t i = 0; i < win->item_count; i++) {
			struct nh_menu_entry *e = &win->items[i];
			if (is_bill) {
				e->max_count = 0;
				e->bill_price = e->selectable ? parse_zm_price_and_strip(e->text) : 0;
			} else {
				e->bill_price = 0;
				e->max_count = (e->selectable && e->glyph != NO_GLYPH && glyph_is_object(e->glyph))
					? parse_item_max_count(e->text) : 0;
			}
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
	if (G.message_count > 0) {
		copy_str(G.prompt_query, NHRT_LINE_BUF, G.messages[G.message_count - 1]);
	} else {
		G.prompt_query[0] = '\0';
	}
	wait_for_reply_locked(NHRT_PROMPT_KEY);
	if (!G.stopping) ch = G.reply.key;
	nh_mutex_unlock(&G.mu);
	return ch;
}

static int find_extcmd_idx_by_name(const char *name) {
	if (!name || !name[0]) return -1;
	for (int i = 0; extcmdlist[i].ef_txt != NULL; i++) {
		if (strcmp(extcmdlist[i].ef_txt, name) == 0) {
			return i;
		}
	}
	return -1;
}

static int dispatch_ext_by_name(const char *name) {
	int idx = find_extcmd_idx_by_name(name);
	if (idx < 0) return '\033';
	unsigned char k = (unsigned char)cmd_from_func(extcmdlist[idx].ef_funct);
	if (k != 0 && k != 0377 && k != '\033') {
		return (int)k;
	}
	G.canned_ext_idx = idx;
	return (int)(unsigned char)cmd_from_func(doextcmd);
}

static int dispatch_inv_action_worker(uint32_t o_id, int32_t action, int32_t count) {
	struct obj *otmp = NULL;
	for (struct obj *o = gi.invent; o; o = o->nobj) {
		if ((uint32_t)o->o_id == o_id) {
			otmp = o;
			break;
		}
	}
	if (!otmp) return '\033';

	switch (action) {
	case NHRT_IACT_WIELD:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dowield);
	case NHRT_IACT_UNWIELD:
		if (otmp == uwep) {
			cmdq_add_key(CQ_CANNED, HANDS_SYM);
			return (int)(unsigned char)cmd_from_func(dowield);
		} else if (otmp == uquiver) {
			cmdq_add_key(CQ_CANNED, HANDS_SYM);
			return (int)(unsigned char)cmd_from_func(dowieldquiver);
		} else if (otmp == uswapwep) {
			cmdq_add_key(CQ_CANNED, HANDS_SYM);
			return dispatch_ext_by_name("altunwield");
		}
		return '\033';
	case NHRT_IACT_SWAP:
		return (int)(unsigned char)cmd_from_func(doswapweapon);
	case NHRT_IACT_TWOWEAP:
		return dispatch_ext_by_name("twoweapon");
	case NHRT_IACT_WEAR:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dowear);
	case NHRT_IACT_TAKEOFF:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return dispatch_ext_by_name("alttakeoff");
	case NHRT_IACT_PUTON:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(doputon);
	case NHRT_IACT_REMOVE:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(doremring);
	case NHRT_IACT_QUAFF:
		cmdq_add_ec(CQ_CANNED, dodrink);
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(do_reqmenu);
	case NHRT_IACT_READ:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(doread);
	case NHRT_IACT_EAT:
		cmdq_add_ec(CQ_CANNED, doeat);
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(do_reqmenu);
	case NHRT_IACT_ZAP:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dozap);
	case NHRT_IACT_APPLY:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(doapply);
	case NHRT_IACT_THROW:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dothrow);
	case NHRT_IACT_FIRE:
		return (int)(unsigned char)cmd_from_func(dofire);
	case NHRT_IACT_QUIVER:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dowieldquiver);
	case NHRT_IACT_DIP:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return dispatch_ext_by_name("altdip");
	case NHRT_IACT_DROP:
		if (count > 0 && count < (int32_t)otmp->quan) {
			cmdq_add_int(CQ_CANNED, (int)count);
		}
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dodrop);
	case NHRT_IACT_TIP:
		cmdq_add_ec(CQ_CANNED, dotip);
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(do_reqmenu);
	case NHRT_IACT_RUB:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return dispatch_ext_by_name("rub");
	case NHRT_IACT_INVOKE:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return dispatch_ext_by_name("invoke");
	case NHRT_IACT_ENGRAVE:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(doengrave);
	case NHRT_IACT_PAY:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dopay);
	case NHRT_IACT_NAME:
		cmdq_add_key(CQ_CANNED, 'i');
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(docallcmd);
	case NHRT_IACT_CALL:
		cmdq_add_key(CQ_CANNED, 'o');
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(docallcmd);
	case NHRT_IACT_OFFER:
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return dispatch_ext_by_name("offer");
	case NHRT_IACT_WHATIS:
		cmdq_add_key(CQ_CANNED, 'i');
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return (int)(unsigned char)cmd_from_func(dowhatis);
	case NHRT_IACT_SPLIT:
		if (count > 0 && count < (int32_t)otmp->quan) {
			/* doorganize() (#adjust) calls getobj(..., GETOBJ_ALLOWCNT) which pops
			 * CMDQ_INT + invlet, splits off exact `count`, and opens destination slot prompt directly. */
			cmdq_add_int(CQ_CANNED, (int)count);
			cmdq_add_key(CQ_CANNED, otmp->invlet);
			return dispatch_ext_by_name("adjust");
		}
		cmdq_add_key(CQ_CANNED, otmp->invlet);
		return dispatch_ext_by_name("altadjust");
	default:
		return '\033';
	}
}

static int dispatch_spell_worker(int32_t spell_idx) {
	if (spell_idx < 0 || spell_idx >= MAXSPELL || svs.spl_book[spell_idx].sp_id == NO_SPELL) {
		return '\033';
	}
	char let = (char)(spell_idx < 26 ? ('a' + spell_idx) : ('A' + spell_idx - 26));
	cmdq_add_key(CQ_CANNED, let);
	return (int)(unsigned char)cmd_from_func(docast);
}

static int dispatch_tile_action_worker(int32_t tx, int32_t ty, int32_t action, uint32_t o_id) {
	int dx = tx - (int)u.ux;
	int dy = ty - (int)u.uy;
	schar sdx = (schar)(dx < 0 ? -1 : (dx > 0 ? 1 : 0));
	schar sdy = (schar)(dy < 0 ? -1 : (dy > 0 ? 1 : 0));
	switch (action) {
	case NHRT_TACT_OPEN:
		if (sdx == 0 && sdy == 0) return '\033';
		cmdq_add_dir(CQ_CANNED, sdx, sdy, 0);
		return (int)(unsigned char)cmd_from_func(doopen);
	case NHRT_TACT_CLOSE:
		if (sdx == 0 && sdy == 0) return '\033';
		cmdq_add_dir(CQ_CANNED, sdx, sdy, 0);
		return (int)(unsigned char)cmd_from_func(doclose);
	case NHRT_TACT_KICK:
		if (sdx == 0 && sdy == 0) return '\033';
		cmdq_add_dir(CQ_CANNED, sdx, sdy, 0);
		return (int)(unsigned char)cmd_from_func(dokick);
	case NHRT_TACT_CHAT:
		if (sdx == 0 && sdy == 0) return '\033';
		cmdq_add_dir(CQ_CANNED, sdx, sdy, 0);
		return dispatch_ext_by_name("chat");
	case NHRT_TACT_UNTRAP:
		cmdq_add_dir(CQ_CANNED, sdx, sdy, (sdx == 0 && sdy == 0) ? 1 : 0);
		return dispatch_ext_by_name("untrap");
	case NHRT_TACT_LOOT:
		return dispatch_ext_by_name("loot");
	case NHRT_TACT_FORCE:
		return dispatch_ext_by_name("force");
	case NHRT_TACT_DRINK:
		return (int)(unsigned char)cmd_from_func(dodrink);
	case NHRT_TACT_DIP:
		return dispatch_ext_by_name("dip");
	case NHRT_TACT_PRAY:
		return dispatch_ext_by_name("pray");
	case NHRT_TACT_OFFER:
		return dispatch_ext_by_name("offer");
	case NHRT_TACT_SIT:
		return dispatch_ext_by_name("sit");
	case NHRT_TACT_PAY:
		return (int)(unsigned char)cmd_from_func(dopay);
	case NHRT_TACT_UNLOCK: {
		struct obj *kobj = NULL;
		for (struct obj *o = gi.invent; o; o = o->nobj) {
			if ((uint32_t)o->o_id == o_id) { kobj = o; break; }
		}
		if (!kobj) return '\033';
		cmdq_add_key(CQ_CANNED, kobj->invlet);
		cmdq_add_dir(CQ_CANNED, sdx, sdy, (sdx == 0 && sdy == 0) ? 1 : 0);
		return (int)(unsigned char)cmd_from_func(doapply);
	}
	case NHRT_TACT_RIDE:
		if (sdx != 0 || sdy != 0) cmdq_add_dir(CQ_CANNED, sdx, sdy, 0);
		return dispatch_ext_by_name("ride");
	case NHRT_TACT_PICKUP:
		return (int)(unsigned char)cmd_from_func(dopickup);
	case NHRT_TACT_STAIRS_D:
		return (int)(unsigned char)cmd_from_func(dodown);
	case NHRT_TACT_STAIRS_U:
		return (int)(unsigned char)cmd_from_func(doup);
	case NHRT_TACT_LOOK:
		if (dx == 0 && dy == 0) {
			return (int)(unsigned char)cmd_from_func(dolook);
		}
		if (!isok(tx, ty)) return '\033';
		gc.clicklook_cc.x = (coordxy)tx;
		gc.clicklook_cc.y = (coordxy)ty;
		return dispatch_ext_by_name("clicklook");
	case NHRT_TACT_ATTACK:
		if (sdx != 0 || sdy != 0) {
			int d = xytodir(sdx, sdy);
			if (d >= 0 && d < NHRT_N_DIRS) {
				unsigned char wk = (unsigned char)cmd_from_dir(d, MV_WALK);
				if (wk) return (int)wk;
			}
		}
		return '\033';
	case NHRT_TACT_TRAVEL:
		if (!isok(tx, ty)) return '\033';
		if (dx == 0 && dy == 0) return '\033';
		if (next2u(tx, ty)) {
			int d = xytodir(sdx, sdy);
			if (d >= 0 && d < NHRT_N_DIRS) {
				unsigned char wk = (unsigned char)cmd_from_dir(d, MV_WALK);
				if (wk) return (int)wk;
			}
			return '\033';
		}
		if (flags.travelcmd && g_ec_retravel) {
			iflags.getdir_click = 0;
			gc.clicklook_cc.x = gc.clicklook_cc.y = -1;
			iflags.travelcc.x = u.tx = (coordxy)tx;
			iflags.travelcc.y = u.ty = (coordxy)ty;
			unsigned char uk = (unsigned char)cmd_from_func(g_ec_retravel->ef_funct);
			if (uk != 0 && uk != 0377 && uk != '\033') {
				return (int)uk;
			}
			return dispatch_ext_by_name("retravel");
		}
		return '\033';
	default:
		return '\033';
	}
}

static int nhw_nh_poskey(coordxy *px, coordxy *py, int *pmod) {
	if (G.canned_key_pos < G.canned_key_len) {
		int k = (int)G.canned_keys[G.canned_key_pos++];
		if (G.canned_key_pos >= G.canned_key_len) {
			G.canned_key_pos = 0;
			G.canned_key_len = 0;
		}
		return k;
	}
	int ret = 0;
	int was_cmd = (program_state.input_state == commandInp);
	int top_cmd = (was_cmd && !G.turn_cmd_read);
	int is_pos = 0;
	int act_kind = 0;
	uint32_t act_oid = 0;
	int32_t act_code = 0;
	int32_t act_count = 0;
	int32_t act_x = 0;
	int32_t act_y = 0;
	coordxy tx = 0;
	coordxy ty = 0;
	int mod = 0;
	nh_mutex_lock(&G.mu);
	int is_count = (!was_cmd && G.message_count > 0
		&& strncmp(G.messages[G.message_count - 1], "Count:", 6) == 0);
	if (is_count) {
		copy_str(G.prompt_query, NHRT_LINE_BUF, G.messages[G.message_count - 1]);
		wait_for_reply_locked(NHRT_PROMPT_KEY);
		G.prompt_query[0] = '\0';
	} else {
		wait_for_reply_locked(NHRT_PROMPT_POSKEY);
	}
	if (G.stopping) {
		G.count_active = 0;
		G.count_val = 0;
		ret = '\033';
	} else if (G.reply.act_kind != 0) {
		act_kind = G.reply.act_kind;
		act_oid = G.reply.act_oid;
		act_code = G.reply.act_code;
		act_count = G.reply.act_count;
		act_x = G.reply.act_x;
		act_y = G.reply.act_y;
		G.reply.act_kind = 0;
		G.count_active = 0;
		G.count_val = 0;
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
	if (act_kind == 1) {
		return dispatch_inv_action_worker(act_oid, act_code, act_count);
	} else if (act_kind == 2) {
		return dispatch_spell_worker(act_code);
	} else if (act_kind == 3) {
		return dispatch_tile_action_worker(act_x, act_y, act_code, act_oid);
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

static void free_restore_hist_locked(void) {
	free(G.restore_hist);
	G.restore_hist = NULL;
	G.restore_hist_count = 0;
	G.restore_hist_pos = 0;
}

static int nhw_doprev_message(void) {
	winid tw = create_nhwindow(NHW_TEXT);
	nh_mutex_lock(&G.mu);
	struct nh_window *w = get_win_locked(tw);
	if (w) w->is_prevmsg = 1;
	nh_mutex_unlock(&G.mu);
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
	if (G.canned_ext_idx >= 0) {
		int c = G.canned_ext_idx;
		G.canned_ext_idx = -1;
		return c;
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
static void nhw_delay_output(void) {
	int do_stop = 0;
	nh_mutex_lock(&G.mu);
	if (G.interrupt_occ && go.occupation != NULL) {
		G.interrupt_occ = 0;
		do_stop = 1;
	} else if (G.occ_paced) {
		G.occ_paced = 0;
	} else {
		wait_interruptible_ms_locked(40u, go.occupation != NULL);
		if (G.interrupt_occ && go.occupation != NULL) {
			G.interrupt_occ = 0;
			do_stop = 1;
		}
	}
	nh_mutex_unlock(&G.mu);
	if (do_stop) {
		stop_occupation();
		nh_mutex_lock(&G.mu);
		publish_world_locked();
		nh_mutex_unlock(&G.mu);
	}
}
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
	if (!msg || !*msg) {
		if (restoring) {
			nh_mutex_lock(&G.mu);
			free_restore_hist_locked();
			nh_mutex_unlock(&G.mu);
		}
		return;
	}
	nh_mutex_lock(&G.mu);
	if (restoring) {
		int32_t matched = -1;
		if (G.restore_hist && G.restore_hist_pos < G.restore_hist_count) {
			if (strcmp(G.restore_hist[G.restore_hist_pos].text, msg) == 0) {
				matched = G.restore_hist_pos;
				G.restore_hist_pos++;
			} else {
				for (int32_t j = G.restore_hist_pos + 1; j < G.restore_hist_count; j++) {
					if (strcmp(G.restore_hist[j].text, msg) == 0) {
						matched = j;
						G.restore_hist_pos = j + 1;
						break;
					}
				}
			}
		}
		if (matched >= 0) {
			push_history_locked(msg,
				G.restore_hist[matched].turn,
				G.restore_hist[matched].flags,
				G.restore_hist[matched].custom_names);
		} else {
			/* Legacy save without reliable metadata: avoid stamping current turn or guessing floor pet names. */
			push_history_locked(msg, -1, 0, "");
		}
	} else {
		char cnames[64];
		match_msg_custom_names(msg, cnames, sizeof(cnames));
		push_history_locked(msg, (int32_t)svm.moves, 0, cnames);
	}
	nh_mutex_unlock(&G.mu);
}

static void nhw_status_update(int idx, genericptr_t ptr, int chg, int percent,
                              int color, unsigned long *colormasks) {
	if (idx == BL_CONDITION && ptr) {
		nh_mutex_lock(&G.mu);
		G.status_cond_mask = (uint32_t)(*(long *)ptr);
		G.status_cond_valid = 1;
		nh_mutex_unlock(&G.mu);
	} else if (idx == BL_LEVELDESC && ptr) {
		nh_mutex_lock(&G.mu);
		copy_utf8_clean(G.status_level_desc, sizeof(G.status_level_desc), (const char *)ptr);
		nh_mutex_unlock(&G.mu);
	}
	genl_status_update(idx, ptr, chg, percent, color, colormasks);
}

static void nhw_outrip(winid w, int how, time_t endtime) {
	nh_mutex_lock(&G.mu);
	G.endgame_how_hint = how;
	G.outrip_seen = 1;
	G.outrip_how = how;
	G.outrip_year = getyear();
	G.outrip_dlevel = (int32_t)depth(&u.uz);
	G.outrip_score = (int64_t)u.urexp;
	G.outrip_gold = (int64_t)gd.done_money;
	copy_utf8_clean(G.outrip_killer, sizeof(G.outrip_killer), svk.killer.name);
	capture_outrip_level_desc_locked();
	G.generation++;
	nh_mutex_unlock(&G.mu);
	genl_outrip(w, how, endtime);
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
	if (program_state.gameover && !G.outrip_seen) {
		capture_endgame_outcome_locked();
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
	if (program_state.gameover && !G.outrip_seen) {
		capture_endgame_outcome_locked();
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
	free(G.vanq_items);
	G.vanq_items = NULL;
	G.vanq_count = 0;
	G.vanq_cap = 0;
	free(G.geno_names);
	G.geno_names = NULL;
	G.geno_count = 0;
	G.geno_cap = 0;
	free(G.disc_items);
	G.disc_items = NULL;
	G.disc_count = 0;
	G.disc_cap = 0;
	G.sheet_list_valid = 0;
	G.last_sheet_list_hash = 0;
	free_restore_hist_locked();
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
	G.last_terrain_hash = 0;
	G.last_vis_hash = 0;
	G.last_dnum = -1;
	G.last_dlevel = -1;
	G.message_count = 0;
	G.msg_seq = 0;
	G.history_count = 0;
	G.history_head = 0;
	G.hist_ver = 0;
	G.status_cond_mask = 0;
	G.status_cond_valid = 0;
	G.status_level_desc[0] = '\0';
	G.inv_count = 0;
	G.last_inv_hash = 0;
	G.spell_count = 0;
	G.last_spell_hash = 0;
	memset(&G.char_sheet, 0, sizeof(G.char_sheet));
	G.last_sheet_hash = 0;
	G.last_sheet_list_hash = 0;
	G.sheet_list_valid = 0;
	G.vanq_count = 0;
	G.geno_count = 0;
	G.disc_count = 0;
	G.option_flags = 0;
	G.pickup_types[0] = '\0';
	G.disp_file[0] = '\0';
	G.in_endgame = 0;
	G.endgame_how_hint = -1;
	G.outrip_seen = 0;
	G.outrip_how = 0;
	G.outrip_year = 0;
	G.outrip_dlevel = 0;
	G.outrip_score = 0;
	G.outrip_gold = 0;
	G.outrip_killer[0] = '\0';
	G.outrip_level_desc[0] = '\0';
	G.interrupt_occ = 0;
	G.canned_ext_idx = -1;
	G.canned_key_pos = 0;
	G.canned_key_len = 0;
	G.clear_msgs_on_next = 0;
	G.turn_cmd_read = 0;
	G.count_active = 0;
	G.count_val = 0;
	G.dir_serial = 0;
	G.dir_inited = 0;
	memset(G.dir_walk, 0, sizeof(G.dir_walk));
	memset(G.dir_run, 0, sizeof(G.dir_run));
	G.count_prefix = 0;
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
	out->dir_serial = G.dir_serial;
	memcpy(out->dir_walk, G.dir_walk, sizeof(G.dir_walk));
	memcpy(out->dir_run, G.dir_run, sizeof(G.dir_run));
	out->count_prefix = G.count_prefix;
	copy_str(out->prompt_query, NHRT_LINE_BUF, G.prompt_query);
	copy_str(out->prompt_resp, sizeof(out->prompt_resp), G.prompt_resp);
	out->prompt_def = G.prompt_def;
	copy_str(out->exit_msg, NHRT_LINE_BUF, G.exit_msg);
	copy_str(out->save_file, NHRT_LINE_BUF, G.save_file);
	memcpy(out->status, G.status, sizeof(G.status));
	out->status_rows = G.status_rows;
	memcpy(out->messages, G.messages, sizeof(G.messages));
	memcpy(out->msg_seqs, G.msg_seqs, sizeof(out->msg_seqs));
	memcpy(out->msg_flags, G.msg_flags, sizeof(out->msg_flags));
	memcpy(out->msg_x, G.msg_x, sizeof(out->msg_x));
	memcpy(out->msg_y, G.msg_y, sizeof(out->msg_y));
	memcpy(out->msg_turn, G.msg_turn, sizeof(out->msg_turn));
	memcpy(out->msg_custom_names, G.msg_custom_names, sizeof(out->msg_custom_names));
	out->msg_seq = G.msg_seq;
	out->message_count = G.message_count;
	out->hist_ver = G.hist_ver;
	out->option_flags = G.option_flags;
	copy_str(out->pickup_types, sizeof(out->pickup_types), G.pickup_types);
	copy_str(out->disp_file, sizeof(out->disp_file), G.disp_file);
	out->in_endgame = G.in_endgame;
	out->outrip_seen = G.outrip_seen;
	out->outrip_how = G.outrip_how;
	out->outrip_year = G.outrip_year;
	out->outrip_dlevel = G.outrip_dlevel;
	out->outrip_score = G.outrip_score;
	out->outrip_gold = G.outrip_gold;
	copy_str(out->outrip_killer, sizeof(out->outrip_killer), G.outrip_killer);
	copy_str(out->outrip_level_desc, sizeof(out->outrip_level_desc), G.outrip_level_desc);
	struct nh_window *w = get_win_locked(G.prompt_win);
	if (w) {
		copy_str(out->modal_prompt, NHRT_LINE_BUF, w->prompt);
		out->modal_is_bill = w->is_bill;
		out->modal_shop_credit = w->shop_credit;
		out->modal_is_prevmsg = w->is_prevmsg;
	} else {
		out->modal_is_bill = 0;
		out->modal_shop_credit = 0;
		out->modal_is_prevmsg = 0;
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
	int32_t n = 0;
	if (w && w->is_prevmsg) {
		if (G.history_count == 0) {
			n = 1;
			if (cb) cb(0, 0, "No previous messages.", ud);
		} else {
			n = G.history_count;
			if (cb) {
				int32_t head = G.history_head;
				for (int32_t i = 0; i < n; i++) {
					int32_t slot = (head + i) % NHRT_MAX_HISTORY;
					cb(i, 0, G.history[slot], ud);
				}
			}
		}
	} else if (w) {
		n = w->line_count;
		if (cb) {
			for (int32_t i = 0; i < w->line_count; i++) {
				cb(i, w->lines[i].attr, w->lines[i].text ? w->lines[i].text : "", ud);
			}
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
			v.max_count = e->max_count;
			v.bill_price = e->bill_price;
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

NHRT_API int32_t nhrt_visit_inventory(nhrt_inv_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	int32_t n = G.inv_count;
	if (cb) {
		for (int32_t i = 0; i < n; i++) {
			cb(&G.inv_items[i], ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API int32_t nhrt_visit_spells(nhrt_spell_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	int32_t n = G.spell_count;
	if (cb) {
		for (int32_t i = 0; i < n; i++) {
			cb(&G.spells[i], ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API void nhrt_set_restore_history(int32_t count, const struct nhrt_history_item *items) {
	if (!ensure_state()) return;
	nh_mutex_lock(&G.mu);
	free_restore_hist_locked();
	if (count > 0 && items) {
		if (count > NHRT_MAX_HISTORY) count = NHRT_MAX_HISTORY;
		struct nh_restore_hist_entry *buf = (struct nh_restore_hist_entry *)calloc((size_t)count, sizeof(*buf));
		if (buf) {
			int32_t out_n = 0;
			for (int32_t i = 0; i < count; i++) {
				if (!items[i].text || !items[i].text[0]) continue;
				copy_utf8_clean(buf[out_n].text, sizeof(buf[out_n].text), items[i].text);
				buf[out_n].turn = items[i].turn;
				buf[out_n].flags = items[i].flags;
				copy_str(buf[out_n].custom_names, sizeof(buf[out_n].custom_names),
					items[i].custom_names ? items[i].custom_names : "");
				out_n++;
			}
			if (out_n > 0) {
				G.restore_hist = buf;
				G.restore_hist_count = out_n;
				G.restore_hist_pos = 0;
			} else {
				free(buf);
			}
		}
	}
	nh_mutex_unlock(&G.mu);
}

NHRT_API int32_t nhrt_visit_history(nhrt_history_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	int32_t n = G.history_count;
	int32_t head = G.history_head;
	if (cb) {
		for (int32_t i = 0; i < n; i++) {
			int32_t slot = (head + i) % NHRT_MAX_HISTORY;
			struct nhrt_history_item hi;
			hi.index = i;
			hi.turn = G.history_turn[slot];
			hi.flags = G.history_flags[slot];
			hi.text = G.history[slot];
			hi.custom_names = G.history_names[slot][0] ? G.history_names[slot] : NULL;
			cb(&hi, ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API void nhrt_get_char_sheet(struct nhrt_char_sheet *out) {
	if (!out) return;
	memset(out, 0, sizeof(*out));
	if (!G_ptr || !G.initialized) return;
	nh_mutex_lock(&G.mu);
	*out = G.char_sheet;
	nh_mutex_unlock(&G.mu);
}

NHRT_API int32_t nhrt_visit_vanquished(nhrt_named_count_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	int32_t n = G.char_sheet.vanq_count;
	if (cb && G.vanq_items) {
		for (int32_t i = 0; i < n; i++) {
			cb(&G.vanq_items[i], ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API int32_t nhrt_visit_genocided(nhrt_str_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	int32_t n = G.char_sheet.geno_count;
	if (cb && G.geno_names) {
		for (int32_t i = 0; i < n; i++) {
			cb(G.geno_names[i], ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API int32_t nhrt_visit_discoveries(nhrt_named_count_cb cb, void *ud) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	int32_t n = G.char_sheet.disc_count;
	if (cb && G.disc_items) {
		for (int32_t i = 0; i < n; i++) {
			cb(&G.disc_items[i], ud);
		}
	}
	nh_mutex_unlock(&G.mu);
	return n;
}

NHRT_API void nhrt_inspect_tile(int32_t x, int32_t y, struct nhrt_tile_info *out) {
	if (!out) return;
	memset(out, 0, sizeof(*out));
	if (!G_ptr || !G.initialized || x <= 0 || x >= NHRT_COLS || y < 0 || y >= NHRT_ROWS) return;
	nh_mutex_lock(&G.mu);
	if (!G.world.ready) {
		nh_mutex_unlock(&G.mu);
		return;
	}
	const struct nhrt_world_cell *wc = &G.world.cells[y][x];
	out->valid = 1;
	out->x = x;
	out->y = y;
	out->vis = wc->vis;
	out->terrain = wc->terrain;
	if (wc->terrain == NHRT_TERRAIN_OPEN_DOOR) out->door_state = 1;
	else if (wc->terrain == NHRT_TERRAIN_CLOSED_DOOR) out->door_state = 2;
	else if (wc->terrain == NHRT_TERRAIN_BROKEN_DOOR) out->door_state = 4;

	if (G.prompt_kind != NHRT_PROMPT_NONE && !G.reply.ready && !G.stopping && G.in_game) {
		const struct rm *loc = &levl[x][y];
		if (wc->vis == NHRT_VIS_VISIBLE) {
			if (loc->typ == DOOR) {
				if (loc->doormask & D_ISOPEN) out->door_state = 1;
				else if (loc->doormask & D_LOCKED) out->door_state = 3;
				else if (loc->doormask & D_CLOSED) out->door_state = 2;
				else if (loc->doormask & D_BROKEN) out->door_state = 4;
			}
			const struct trap *tr = t_at(x, y);
			if (tr && tr->tseen) {
				out->trap_known = 1;
				const char *tn = trapname(tr->ttyp, FALSE);
				copy_utf8_clean(out->trap_name, sizeof(out->trap_name), tn ? tn : "trap");
			}
			if (!Blind && !Hallucination) {
				const struct monst *mt = m_at(x, y);
				if (mt && mt->data && (!mt->minvis || See_invisible)) {
					out->has_mon = 1;
					out->mon_peaceful = mt->mpeaceful ? 1 : 0;
					out->mon_tame = mt->mtame ? 1 : 0;
					out->mon_shk = mt->isshk ? 1 : 0;
					out->mon_priest = mt->ispriest ? 1 : 0;
					int saddled = 0;
					for (const struct obj *mo = mt->minvent; mo; mo = mo->nobj) {
						if (mo->owornmask & W_SADDLE) {
							saddled = 1;
							break;
						}
					}
					out->mon_can_ride = (mt->mtame && saddled && !u.usteed) ? 1 : 0;
					out->mon_hp = (int32_t)mt->mhp;
					out->mon_hpmax = (int32_t)mt->mhpmax;
					const char *mn = mon_pmname((struct monst *)mt);
					copy_utf8_clean(out->mon_name, sizeof(out->mon_name), (mn && mn[0]) ? mn : "monster");
				}
				int total = 0, shown = 0;
				for (const struct obj *fo = svl.level.objects[x][y]; fo; fo = fo->nexthere) {
					total++;
					if (Is_container(fo)) out->has_container = 1;
					if (Is_box(fo)) {
						uint8_t bs = !fo->lknown ? 1 : (fo->obroken ? 4 : (fo->olocked ? 2 : 3));
						if (out->box_state == 0 || bs == 2 || (bs == 1 && out->box_state > 2)) {
							out->box_state = bs;
						}
					}
					if (shown < NHRT_MAX_TILE_OBJS) {
						format_obj_readonly(fo, out->obj_names[shown], sizeof(out->obj_names[shown]), NULL, 0);
						out->obj_counts[shown] = (int32_t)fo->quan;
						out->obj_classes[shown] = (uint8_t)fo->oclass;
						shown++;
					}
				}
				out->obj_total = total;
				out->obj_shown = shown;
			}
		}
		for (const struct obj *ko = gi.invent; ko; ko = ko->nobj) {
			if (ko->otyp == SKELETON_KEY || ko->otyp == LOCK_PICK || ko->otyp == CREDIT_CARD) {
				int can_lock = (ko->otyp != CREDIT_CARD) ? 1 : 0;
				if (!out->has_key_tool || (can_lock && !out->key_can_lock)) {
					out->has_key_tool = 1;
					out->key_can_lock = (uint8_t)can_lock;
					out->key_o_id = (uint32_t)ko->o_id;
				}
				if (out->key_can_lock) break;
			}
		}
	}
	nh_mutex_unlock(&G.mu);
}

NHRT_API int nhrt_do_inv_action(uint32_t o_id, int32_t action, int32_t count) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY || G.prompt_input_state != NHRT_INPUT_COMMAND) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.act_kind = 1;
	G.reply.act_oid = o_id;
	G.reply.act_code = action;
	G.reply.act_count = count;
	G.reply.is_pos = 0;
	G.reply.cancelled = 0;
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_cast_spell(int32_t spell_idx) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY || G.prompt_input_state != NHRT_INPUT_COMMAND) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.act_kind = 2;
	G.reply.act_code = spell_idx;
	G.reply.is_pos = 0;
	G.reply.cancelled = 0;
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_do_tile_action(int32_t x, int32_t y, int32_t action, uint32_t o_id) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY || G.prompt_input_state != NHRT_INPUT_COMMAND) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.reply.act_kind = 3;
	G.reply.act_x = x;
	G.reply.act_y = y;
	G.reply.act_code = action;
	G.reply.act_oid = o_id;
	G.reply.is_pos = 0;
	G.reply.cancelled = 0;
	G.reply.ready = 1;
	G.prompt_kind = NHRT_PROMPT_NONE;
	G.generation++;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_interrupt_occupation(void) {
	if (!G_ptr || !G.initialized) return 0;
	nh_mutex_lock(&G.mu);
	G.interrupt_occ = 1;
	nh_cond_broadcast(&G.cv);
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_set_option_bool(int32_t opt_id, int32_t val) {
	if (!G_ptr || !G.initialized) return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY || G.reply.ready || G.stopping) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	boolean on = val ? TRUE : FALSE;
	switch (opt_id) {
	case NHRT_OPTID_AUTOPICKUP:
		flags.pickup = on;
		break;
	case NHRT_OPTID_AUTODIG:
		flags.autodig = on;
		break;
	case NHRT_OPTID_AUTOOPEN:
		flags.autoopen = on;
		break;
	case NHRT_OPTID_CONFIRM:
		flags.confirm = on;
		break;
	case NHRT_OPTID_SAFE_PET:
		flags.safe_dog = on;
		break;
	case NHRT_OPTID_SPARKLE:
		flags.sparkle = on;
		break;
	case NHRT_OPTID_LIT_CORRIDOR:
		flags.lit_corridor = on;
		break;
	case NHRT_OPTID_SHOWEXP:
		flags.showexp = on;
		break;
	case NHRT_OPTID_TIME:
		flags.time = on;
		break;
	case NHRT_OPTID_PARANOID_QUIT:
		if (on) flags.paranoia_bits |= PARANOID_QUIT;
		else flags.paranoia_bits &= ~PARANOID_QUIT;
		break;
	default:
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	G.option_flags = read_option_flags_readonly();
	G.generation++;
	nh_mutex_unlock(&G.mu);
	return 1;
}

NHRT_API int nhrt_toggle_pickup_type(char sym) {
	if (!G_ptr || !G.initialized || sym == '\0') return -1;
	nh_mutex_lock(&G.mu);
	if (G.prompt_kind != NHRT_PROMPT_POSKEY || G.reply.ready || G.stopping) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	int oc = def_char_to_objclass(sym);
	if (oc <= ILLOBJ_CLASS || oc >= MAXOCLASSES) {
		nh_mutex_unlock(&G.mu);
		return 0;
	}
	char oc_ch = (char)oc;
	if (flags.pickup_types[0] == '\0') {
		/* Currently "all" (options.c:3388 / pickup.c:976): expand across ALL valid NetHack
		 * object classes (WEAPON_CLASS..VENOM_CLASS, 2..MAXOCLASSES-1) except the toggled one
		 * so ROCK/BALL/CHAIN/VENOM are preserved faithfully. */
		size_t out_n = 0;
		for (int c = ILLOBJ_CLASS + 1; c < MAXOCLASSES; c++) {
			if ((char)c != oc_ch && out_n + 1 < sizeof(flags.pickup_types)) {
				flags.pickup_types[out_n++] = (char)c;
			}
		}
		flags.pickup_types[out_n] = '\0';
	} else {
		char *p = strchr(flags.pickup_types, oc_ch);
		if (p) {
			memmove(p, p + 1, strlen(p + 1) + 1);
			if (flags.pickup_types[0] == '\0') {
				/* All classes unchecked -> disable autopickup rather than silently flipping back to "all" */
				flags.pickup = FALSE;
			}
		} else {
			size_t n = strlen(flags.pickup_types);
			if (n + 1 < sizeof(flags.pickup_types)) {
				flags.pickup_types[n] = oc_ch;
				flags.pickup_types[n + 1] = '\0';
			}
			/* Only collapse back to "" ("all") when EVERY valid object class is enabled */
			int all_present = 1;
			for (int c = ILLOBJ_CLASS + 1; c < MAXOCLASSES; c++) {
				if (!strchr(flags.pickup_types, (char)c)) {
					all_present = 0;
					break;
				}
			}
			if (all_present) {
				flags.pickup_types[0] = '\0';
			}
		}
	}
	G.option_flags = read_option_flags_readonly();
	sync_pickup_types_str_locked();
	G.generation++;
	nh_mutex_unlock(&G.mu);
	return 1;
}
