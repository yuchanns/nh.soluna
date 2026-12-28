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
#define NHRT_MAX_INV 56
#define NHRT_MAX_SPELLS 52
#define NHRT_MAX_TRAITS 48
#define NHRT_MAX_CONDUCTS 24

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

enum nhrt_item_act {
	NHRT_IACT_NONE = 0,
	NHRT_IACT_UNWIELD = 1,
	NHRT_IACT_APPLY = 2,
	NHRT_IACT_DIP = 3,
	NHRT_IACT_NAME_ITEM = 4,
	NHRT_IACT_NAME_TYPE = 5,
	NHRT_IACT_DROP = 6,
	NHRT_IACT_EAT = 7,
	NHRT_IACT_ENGRAVE = 8,
	NHRT_IACT_FIRE = 9,
	NHRT_IACT_ADJUST = 10,
	NHRT_IACT_SPLIT = 11,
	NHRT_IACT_OFFER = 12,
	NHRT_IACT_BUY = 13,
	NHRT_IACT_PUTON = 14,
	NHRT_IACT_QUAFF = 15,
	NHRT_IACT_QUIVER = 16,
	NHRT_IACT_READ = 17,
	NHRT_IACT_REMOVE = 18,
	NHRT_IACT_RUB = 19,
	NHRT_IACT_TAKEOFF = 20,
	NHRT_IACT_THROW = 21,
	NHRT_IACT_TIP = 22,
	NHRT_IACT_INVOKE = 23,
	NHRT_IACT_WIELD = 24,
	NHRT_IACT_WEAR = 25,
	NHRT_IACT_SWAPWEP = 26,
	NHRT_IACT_TWOWEP = 27,
	NHRT_IACT_ZAP = 28,
	NHRT_IACT_WHATIS = 29,
};

enum nhrt_inv_cat {
	NHRT_ICAT_ALL = 0,
	NHRT_ICAT_WEAPON = 1,
	NHRT_ICAT_ARMOR = 2,
	NHRT_ICAT_POTION = 3,
	NHRT_ICAT_SCROLL = 4,
	NHRT_ICAT_WAND = 5,
	NHRT_ICAT_FOOD = 6,
	NHRT_ICAT_TOOL = 7,
};

enum nhrt_worn_flag {
	NHRT_WORN_WEP     = 1u << 0,
	NHRT_WORN_SWAP    = 1u << 1,
	NHRT_WORN_QUIVER  = 1u << 2,
	NHRT_WORN_ARMOR   = 1u << 3,
	NHRT_WORN_LEFT    = 1u << 4,
	NHRT_WORN_RIGHT   = 1u << 5,
	NHRT_WORN_AMUL    = 1u << 6,
	NHRT_WORN_EYES    = 1u << 7,
	NHRT_WORN_TWOWEP  = 1u << 8,
	NHRT_WORN_UNPAID  = 1u << 9,
	NHRT_WORN_LIT     = 1u << 10,
	NHRT_WORN_GREASED = 1u << 11,
	NHRT_WORN_PROOF   = 1u << 12,
	NHRT_WORN_ERODED  = 1u << 13,
	NHRT_WORN_CHAINED = 1u << 14,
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
	uint32_t inv_ver;
	uint32_t spell_ver;
	uint32_t sheet_ver;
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
	int32_t inv_weight;
	int32_t inv_cap;
	uint8_t weight_known;
	uint32_t hero_flags;
	uint32_t cond_mask;
	uint8_t twoweap;
	uint8_t has_spells;
	uint8_t autopickup;
	uint8_t has_lock_tool;
	uint8_t underfoot_kind;
	uint16_t underfoot_count;
	char quiver_letter;
	char hero_name[48];
	char role_code[8];
	char level_desc[64];
	char wep_name[64];
	char quiver_label[64];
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

struct nhrt_inv_item {
	uint32_t o_id;
	char invlet;
	uint8_t oclass;
	uint8_t category;
	uint8_t ch;
	uint8_t color;
	int8_t buc;        /* 0=unknown, 1=blessed, 2=uncursed, 3=cursed (strictly requires bknown) */
	int8_t ench_known; /* 1 iff obj->known and displays enchantment/charges */
	uint8_t is_charges;
	int8_t recharged;
	int16_t ench;
	uint16_t worn_flags;
	uint8_t primary_action;
	uint8_t quickbar_ok;
	int32_t quan;
	int32_t weight;
	uint32_t actions_mask;
	char name[128];
};

struct nhrt_inv_list {
	uint32_t ver;
	int32_t count;
	int32_t total_weight;
	int32_t weight_cap;
	uint8_t weight_known;
	uint8_t item_weight_known;
	struct nhrt_inv_item items[NHRT_MAX_INV];
};

struct nhrt_spell_entry {
	int32_t sp_id;
	char letter;
	uint8_t level;
	uint8_t cost;
	uint8_t success;
	uint8_t skill_cat;
	uint8_t gone;
	char name[64];
	char school[24];
	char retention[24];
};

struct nhrt_spell_list {
	uint32_t ver;
	int32_t count;
	int32_t pw;
	int32_t pwmax;
	struct nhrt_spell_entry spells[NHRT_MAX_SPELLS];
};

struct nhrt_stat_entry {
	int32_t current;
	int32_t base;
	int32_t peak;
	int32_t limit;
	uint8_t hide_innate;
	char cur_str[12];
	char base_str[12];
	char peak_str[12];
	char limit_str[12];
};

struct nhrt_sheet_item {
	uint8_t kind; /* 0=status, 1=resistance, 2=intrinsic, 3=conduct_kept, 4=conduct_broken, 5=info */
	uint8_t tone; /* 0=neutral, 1=jade, 2=amber, 3=crimson, 4=cyan, 5=violet */
	char text[96];
};

struct nhrt_char_sheet {
	uint32_t ver;
	int32_t ready;
	char name[48];
	char rank[48];
	char role_code[8];
	char race[32];
	char gender[16];
	char align[16];
	char orig_align[16];
	char deity[48];
	char location[96];
	char wep_summary[96];
	char wep_skill[64];
	char armor_note[96];
	int32_t hp;
	int32_t hpmax;
	int32_t pw;
	int32_t pwmax;
	int32_t ac;
	int32_t xl;
	int32_t gold;
	int32_t hidden_gold;
	int32_t moves;
	int32_t hungry;
	int32_t encumbrance;
	int32_t inv_weight;
	int32_t weight_cap;
	int64_t exp;
	int64_t exp_next;
	uint8_t weight_known;
	uint8_t magic_enlight;
	uint8_t wizard_mode;
	struct nhrt_stat_entry stats[6];
	int32_t status_count;
	int32_t magic_count;
	int32_t conduct_count;
	struct nhrt_sheet_item statuses[NHRT_MAX_TRAITS];
	struct nhrt_sheet_item magics[NHRT_MAX_TRAITS];
	struct nhrt_sheet_item conducts[NHRT_MAX_CONDUCTS];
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
NHRT_API int nhrt_send_inv_action(int32_t action, int32_t invlet, int32_t count);
NHRT_API int nhrt_send_cast_spell(int32_t letter);

/* Read-only structured HUD queries (captured safely on the worker thread). */
NHRT_API void nhrt_get_inventory(struct nhrt_inv_list *out);
NHRT_API void nhrt_get_spells(struct nhrt_spell_list *out);
NHRT_API void nhrt_get_char_sheet(struct nhrt_char_sheet *out);

#endif /* NH_RUNTIME_H */
