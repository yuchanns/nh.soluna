#ifndef NH_RUNTIME_H
#define NH_RUNTIME_H

#include <stdint.h>
#include <stddef.h>

#if defined(_WIN32)
#define NHRT_API __declspec(dllexport)
#else
#define NHRT_API __attribute__((visibility("default")))
#endif

#define NHRT_COLS 80
#define NHRT_ROWS 21
#define NHRT_STATUS_ROWS 4
#define NHRT_MAX_MSG_LINES 32
#define NHRT_MAX_HISTORY 256
#define NHRT_LINE_BUF 256
#define NHRT_MAX_ENTITIES (NHRT_ROWS * NHRT_COLS)
#define NHRT_N_DIRS 8
#define NHRT_HERO_STEP_RING 128
#define NHRT_VIS_PACKED ((NHRT_ROWS * NHRT_COLS + 3) / 4)

enum nhrt_terrain {
	NHRT_TERRAIN_STONE = 0,
	NHRT_TERRAIN_WALL = 1,
	NHRT_TERRAIN_ROOM_LIT = 2,
	NHRT_TERRAIN_ROOM_DARK = 3,
	NHRT_TERRAIN_CORRIDOR = 4,
	NHRT_TERRAIN_DOORWAY = 5,
	NHRT_TERRAIN_OPEN_DOOR = 6,
	NHRT_TERRAIN_CLOSED_DOOR = 7,
	NHRT_TERRAIN_BROKEN_DOOR = 8,
	NHRT_TERRAIN_STAIRS_UP = 9,
	NHRT_TERRAIN_STAIRS_DOWN = 10,
	NHRT_TERRAIN_FOUNTAIN = 11,
	NHRT_TERRAIN_ALTAR = 12,
	NHRT_TERRAIN_SINK = 13,
	NHRT_TERRAIN_THRONE = 14,
	NHRT_TERRAIN_POOL = 15,
	NHRT_TERRAIN_LAVA = 16,
	NHRT_TERRAIN_ICE = 17,
	NHRT_TERRAIN_GRAVE = 18,
	NHRT_TERRAIN_TREE = 19,
	NHRT_TERRAIN_IRONBARS = 20,
	NHRT_TERRAIN_DRAWBRIDGE = 21,
};

enum nhrt_orient {
	NHRT_ORIENT_NONE = 0,
	NHRT_ORIENT_NS = 1,
	NHRT_ORIENT_EW = 2,
	NHRT_ORIENT_ES = 3,
	NHRT_ORIENT_WS = 4,
	NHRT_ORIENT_EN = 5,
	NHRT_ORIENT_WN = 6,
	NHRT_ORIENT_NESW = 7,
	NHRT_ORIENT_NEW = 8,
	NHRT_ORIENT_SEW = 9,
	NHRT_ORIENT_NSW = 10,
	NHRT_ORIENT_NSE = 11,
};

enum nhrt_vis {
	NHRT_VIS_UNEXPLORED = 0,
	NHRT_VIS_EXPLORED = 1,
	NHRT_VIS_VISIBLE = 2,
};

enum nhrt_wflag {
	NHRT_WFLAG_LIT = 1u << 0,
	NHRT_WFLAG_TRAP = 1u << 1,
	NHRT_WFLAG_OBJ = 1u << 2,
	NHRT_WFLAG_MON = 1u << 3,
	NHRT_WFLAG_PET = 1u << 4,
	NHRT_WFLAG_HERO = 1u << 5,
};

enum nhrt_entity_kind {
	NHRT_ENT_MONSTER = 1,
	NHRT_ENT_PET = 2,
	NHRT_ENT_ITEM = 3,
	NHRT_ENT_TRAP = 4,
};

enum nhrt_entity_flag {
	NHRT_EFLAG_PEACEFUL = 1u << 0,
	NHRT_EFLAG_CONTAINER = 1u << 1,
};

enum nhrt_text_kind {
	NHRT_TEXT_DEFAULT = 0,
	NHRT_TEXT_HISTORY = 1,
	NHRT_TEXT_HELP = 2,
	NHRT_TEXT_SCROLL = 3,
	NHRT_TEXT_TOMBSTONE = 4,
	NHRT_TEXT_ENCYCLOPEDIA = 5,
};

enum nhrt_tile_action {
	NHRT_TACT_NONE = 0,
	NHRT_TACT_OPEN = 1,
	NHRT_TACT_CLOSE = 2,
	NHRT_TACT_KICK = 3,
	NHRT_TACT_UNLOCK = 4,
	NHRT_TACT_UNTRAP = 5,
	NHRT_TACT_CHAT = 6,
	NHRT_TACT_IDTRAP = 7,
	NHRT_TACT_LOOK = 8,
	NHRT_TACT_MOVE = 9,
	NHRT_TACT_LOOT = 10,
	NHRT_TACT_TIP = 11,
	NHRT_TACT_DRINK = 12,
	NHRT_TACT_DIP = 13,
	NHRT_TACT_OFFER = 14,
	NHRT_TACT_PRAY = 15,
	NHRT_TACT_SIT = 16,
	NHRT_TACT_UP = 17,
	NHRT_TACT_DOWN = 18,
	NHRT_TACT_PICKUP = 19,
};

enum nhrt_input_state {
	NHRT_INPUT_OTHER = 0,
	NHRT_INPUT_COMMAND = 1,
	NHRT_INPUT_GETPOS = 2,
	NHRT_INPUT_GETDIR = 3,
	NHRT_INPUT_COMMAND_PREFIX = 4,
};

enum nhrt_hero_flag {
	NHRT_HFLAG_BLIND = 1u << 0,
	NHRT_HFLAG_CONFUSED = 1u << 1,
	NHRT_HFLAG_STUNNED = 1u << 2,
	NHRT_HFLAG_HALLU = 1u << 3,
	NHRT_HFLAG_WIZARD = 1u << 4,
	NHRT_HFLAG_TUTORIAL = 1u << 5,
};

enum nhrt_msg_flag {
	NHRT_MFLAG_URGENT = 1u << 0,
	NHRT_MFLAG_VERBALIZE = 1u << 1,
	NHRT_MFLAG_NOHISTORY = 1u << 2,
};

enum nhrt_underfoot {
	NHRT_UNDERFOOT_NONE = 0,
	NHRT_UNDERFOOT_ITEM = 1,
	NHRT_UNDERFOOT_CONTAINER = 2,
	NHRT_UNDERFOOT_STAIRS_UP = 3,
	NHRT_UNDERFOOT_STAIRS_DOWN = 4,
	NHRT_UNDERFOOT_SHOP_PAY = 5,
	NHRT_UNDERFOOT_FOUNTAIN = 6,
	NHRT_UNDERFOOT_ALTAR = 7,
	NHRT_UNDERFOOT_SINK = 8,
	NHRT_UNDERFOOT_THRONE = 9,
	NHRT_UNDERFOOT_TRAP = 10,
};

enum nhrt_prompt_kind {
	NHRT_PROMPT_NONE = 0,
	NHRT_PROMPT_KEY = 1,
	NHRT_PROMPT_POSKEY = 2,
	NHRT_PROMPT_YN = 3,
	NHRT_PROMPT_LINE = 4,
	NHRT_PROMPT_MENU = 5,
	NHRT_PROMPT_TEXT = 6,
	NHRT_PROMPT_EXTCMD = 7,
	NHRT_PROMPT_MSGMENU = 8,
	NHRT_PROMPT_EXITED = 9,
};

struct nhrt_cell {
	int32_t glyph;
	int32_t ch;
	int32_t color;
	uint32_t flags;
	char utf8[8];
};

struct nhrt_world_cell {
	uint8_t terrain;
	uint8_t orient;
	int8_t room;
	uint8_t vis;
	uint8_t flags;
};

struct nhrt_entity {
	int16_t x;
	int16_t y;
	uint8_t kind;
	uint8_t ch;
	uint8_t color;
	uint8_t flags;
};

struct nhrt_world {
	int32_t ready;
	uint32_t terrain_ver;
	uint32_t vis_ver;
	uint32_t level_seed;
	int32_t dnum;
	int32_t dlevel;
	int32_t hero_x;
	int32_t hero_y;
	int32_t hp;
	int32_t hpmax;
	int32_t pw;
	int32_t pwmax;
	int32_t ac;
	int32_t xl;
	int32_t gold;
	int32_t moves;
	int32_t hungry;
	int32_t encumbrance;
	uint32_t hero_flags;
	uint32_t cond_mask;
	uint8_t twoweap;
	uint8_t has_spells;
	uint8_t autopickup;
	uint8_t has_lock_tool;
	uint8_t underfoot_kind;
	uint16_t underfoot_count;
	char hero_name[48];
	char role_code[8];
	char level_desc[64];
	char wep_name[64];
	char underfoot_label[64];
	uint32_t hero_step_seq;
	uint32_t hero_snap_seq;
	int16_t hero_step_x[NHRT_HERO_STEP_RING];
	int16_t hero_step_y[NHRT_HERO_STEP_RING];
	struct nhrt_world_cell cells[NHRT_ROWS][NHRT_COLS];
	struct nhrt_entity entities[NHRT_MAX_ENTITIES];
	int32_t entity_count;
};

struct nhrt_text_line {
	int32_t attr;
	const char *text;
};

struct nhrt_menu_item_view {
	int32_t index;
	int32_t glyph;
	char ch;
	char gch;
	int32_t attr;
	int32_t color;
	uint32_t itemflags;
	int32_t selectable;
	int32_t preselected;
	const char *text;
};

struct nhrt_ext_cmd {
	int32_t index;
	const char *name;
	const char *desc;
	uint32_t flags;
};

struct nhrt_snapshot {
	uint64_t generation;
	int32_t running;
	int32_t in_game;
	int32_t exited;
	int32_t exit_saved;
	int32_t curs_x;
	int32_t curs_y;
	int32_t bell_count;

	int32_t prompt_kind;
	int32_t prompt_win;
	int32_t prompt_how;
	int32_t prompt_input_state;
	uint8_t prompt_erase_key;
	uint8_t prompt_inspect;
	uint32_t dir_serial;
	uint8_t dir_walk[NHRT_N_DIRS];
	uint8_t dir_run[NHRT_N_DIRS];
	char prompt_query[NHRT_LINE_BUF];
	char prompt_resp[64];
	char prompt_def;
	char exit_msg[NHRT_LINE_BUF];
	char save_file[NHRT_LINE_BUF];

	char status[NHRT_STATUS_ROWS][NHRT_LINE_BUF];
	int32_t status_rows;

	char messages[NHRT_MAX_MSG_LINES][NHRT_LINE_BUF];
	uint8_t message_flags[NHRT_MAX_MSG_LINES];
	uint32_t message_seqs[NHRT_MAX_MSG_LINES];
	int16_t message_sx[NHRT_MAX_MSG_LINES];
	int16_t message_sy[NHRT_MAX_MSG_LINES];
	char message_speaker[NHRT_MAX_MSG_LINES][48];
	uint32_t msg_seq;
	int32_t message_count;

	/* Modal window text or menu views (valid while locked or copied out) */
	char modal_prompt[NHRT_LINE_BUF];
	int32_t modal_text_kind;
	char modal_text_tag[48];

	/* Structured read-only world snapshot (terrain, 3-state visibility, entities, hero, inv) */
	struct nhrt_world world;
};

/* Start NetHack in a dedicated joinable worker thread.
 * playground_dir: directory containing nhdat, symbols, sysconf (and save/).
 * argv: optional extra NetHack CLI args (e.g. "-u", "player", "-D"). */
NHRT_API int nhrt_start(const char *playground_dir, int argc, const char **argv, const char *options);

/* Request clean shutdown / unblock any waiting input callback. */
NHRT_API void nhrt_stop(void);

/* Join the worker thread and release all bridge resources (called before dlclose on native). */
NHRT_API void nhrt_shutdown(void);

#ifdef __EMSCRIPTEN__
/* Snapshot virgin SIDE_MODULE static memory (parsed from dylink.0) after extlua_init(). */
NHRT_API int nhrt_wasm_capture_snapshot(const char *wasm_path);
/* Join worker thread and restore virgin static memory for next session. */
NHRT_API void nhrt_reset(void);
#endif

/* Check current generation cheaply without copying the grid. */
NHRT_API uint64_t nhrt_generation(void);

/* Snapshot core state (map, status, messages, active prompt). */
NHRT_API void nhrt_get_snapshot(struct nhrt_snapshot *out);

/* Copy unpacked visibility array (NHRT_ROWS * NHRT_COLS bytes of 0/1/2) for a recorded hero step.
 * Returns 1 if the step sequence is still present in the ring, 0 otherwise. */
NHRT_API int nhrt_copy_step_vis(uint32_t seq, uint8_t *out_vis);

/* Read text lines of the currently active modal window (TEXT / MENU).
 * Caller passes callback receiving each line while locked. */
typedef void (*nhrt_text_line_cb)(int32_t idx, int32_t attr, const char *text, void *ud);
NHRT_API int32_t nhrt_visit_modal_text(int32_t winid, nhrt_text_line_cb cb, void *ud);

/* Read menu items of the currently active MENU window. */
typedef void (*nhrt_menu_item_cb)(const struct nhrt_menu_item_view *item, void *ud);
NHRT_API int32_t nhrt_visit_modal_menu(int32_t winid, nhrt_menu_item_cb cb, void *ud);

/* Enumerate extended commands (#...) available in NetHack. */
typedef void (*nhrt_ext_cmd_cb)(const struct nhrt_ext_cmd *cmd, void *ud);
NHRT_API int32_t nhrt_visit_ext_cmds(nhrt_ext_cmd_cb cb, void *ud);

/* Read-only character creation metadata directly from NetHack's role.c tables. */
struct nhrt_role_info {
	const char *code;
	const char *name_m;
	uint32_t allow;
};

struct nhrt_race_info {
	const char *code;
	const char *noun;
	uint32_t allow;
};

struct nhrt_gend_info {
	const char *adj;
	uint32_t allow;
};

struct nhrt_align_info {
	const char *code;
	const char *adj;
	uint32_t allow;
};

struct nhrt_creation_info {
	int32_t role_count;
	int32_t race_count;
	int32_t gend_count;
	int32_t align_count;
	uint32_t race_mask;
	uint32_t gend_mask;
	uint32_t align_mask;
	struct nhrt_role_info roles[16];
	struct nhrt_race_info races[8];
	struct nhrt_gend_info gends[4];
	struct nhrt_align_info aligns[4];
};

enum nhrt_name_status {
	NHRT_NAME_OK = 0,
	NHRT_NAME_EMPTY = 1,
	NHRT_NAME_TOO_LONG = 2,
	NHRT_NAME_INVALID = 3,
};

NHRT_API void nhrt_get_creation_info(struct nhrt_creation_info *out);
NHRT_API int32_t nhrt_validate_player_name(const char *player_name);

/* Reply functions matching active prompt kinds. */
NHRT_API int nhrt_send_key(int32_t key);
NHRT_API int nhrt_send_pos(int32_t x, int32_t y, int32_t mod);
NHRT_API int nhrt_send_line(const char *line, int32_t cancelled);
NHRT_API int nhrt_send_menu(int32_t cancelled, int32_t count, const int32_t *indices, const int64_t *counts);
NHRT_API int nhrt_send_ext_cmd(int32_t index);
NHRT_API int nhrt_send_tile_action(int32_t action, int32_t x, int32_t y);

#endif /* NH_RUNTIME_H */
