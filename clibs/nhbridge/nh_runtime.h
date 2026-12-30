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
#define NHRT_MAX_INV 52
#define NHRT_MAX_SPELLS 52
#define NHRT_MAX_SKILLS 40
#define NHRT_MAX_TILE_OBJS 8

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
	NHRT_ENT_NPC = 5,
	NHRT_ENT_UNKNOWN = 6,
};

enum nhrt_entity_flag {
	NHRT_EFLAG_VISIBLE    = 1u << 0,
	NHRT_EFLAG_PILE       = 1u << 1,
	NHRT_EFLAG_CONTAINER  = 1u << 2,
	NHRT_EFLAG_CORPSE     = 1u << 3,
	NHRT_EFLAG_STATUE     = 1u << 4,
	NHRT_EFLAG_SHOPKEEPER = 1u << 5,
	NHRT_EFLAG_PEACEFUL   = 1u << 6,
	NHRT_EFLAG_DETECTED   = 1u << 7,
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

enum nhrt_state_flag {
	NHRT_SFLAG_TWOWEAP      = 1u << 0,
	NHRT_SFLAG_RIDING       = 1u << 1,
	NHRT_SFLAG_POLYD        = 1u << 2,
	NHRT_SFLAG_SWALLOWED    = 1u << 3,
	NHRT_SFLAG_GRABBED      = 1u << 4,
	NHRT_SFLAG_UNDERWATER   = 1u << 5,
	NHRT_SFLAG_INLAVA       = 1u << 6,
	NHRT_SFLAG_IN_SHOP      = 1u << 7,
	NHRT_SFLAG_HAS_UNPAID   = 1u << 8,
	NHRT_SFLAG_BALL_CHAIN   = 1u << 9,
	NHRT_SFLAG_CAN_ENHANCE  = 1u << 10,
	NHRT_SFLAG_OCC_ACTIVE   = 1u << 11,
	NHRT_SFLAG_INCAPACITATED = 1u << 12,
};

enum nhrt_underfoot_kind {
	NHRT_UF_NONE = 0,
	NHRT_UF_ITEM = 1,
	NHRT_UF_STAIRS_DOWN = 2,
	NHRT_UF_STAIRS_UP = 3,
	NHRT_UF_FOUNTAIN = 4,
	NHRT_UF_ALTAR = 5,
	NHRT_UF_SINK = 6,
	NHRT_UF_THRONE = 7,
	NHRT_UF_CHEST = 8,
	NHRT_UF_UNPAID = 9,
	NHRT_UF_GRAVE = 10,
	NHRT_UF_ENGRAVING = 11,
};

enum nhrt_msg_flag {
	NHRT_MFLAG_URGENT    = 1u << 0,
	NHRT_MFLAG_VERBALIZE = 1u << 1,
	NHRT_MFLAG_NOHISTORY = 1u << 2,
	NHRT_MFLAG_HAS_LOC   = 1u << 3,
};

enum nhrt_opt_flag {
	NHRT_OPT_AUTOPICKUP    = 1u << 0,
	NHRT_OPT_AUTODIG       = 1u << 1,
	NHRT_OPT_AUTOOPEN      = 1u << 2,
	NHRT_OPT_CONFIRM       = 1u << 3,
	NHRT_OPT_SAFE_PET      = 1u << 4,
	NHRT_OPT_SPARKLE       = 1u << 5,
	NHRT_OPT_LIT_CORRIDOR  = 1u << 6,
	NHRT_OPT_SHOWEXP       = 1u << 7,
	NHRT_OPT_TIME          = 1u << 8,
	NHRT_OPT_PARANOID_QUIT = 1u << 9,
};

enum nhrt_opt_id {
	NHRT_OPTID_AUTOPICKUP    = 0,
	NHRT_OPTID_AUTODIG       = 1,
	NHRT_OPTID_AUTOOPEN      = 2,
	NHRT_OPTID_CONFIRM       = 3,
	NHRT_OPTID_SAFE_PET      = 4,
	NHRT_OPTID_SPARKLE       = 5,
	NHRT_OPTID_LIT_CORRIDOR  = 6,
	NHRT_OPTID_SHOWEXP       = 7,
	NHRT_OPTID_TIME          = 8,
	NHRT_OPTID_PARANOID_QUIT = 9,
};

enum nhrt_inv_act {
	NHRT_IACT_WIELD    = 1,
	NHRT_IACT_UNWIELD  = 2,
	NHRT_IACT_WEAR     = 3,
	NHRT_IACT_TAKEOFF  = 4,
	NHRT_IACT_PUTON    = 5,
	NHRT_IACT_REMOVE   = 6,
	NHRT_IACT_QUAFF    = 7,
	NHRT_IACT_READ     = 8,
	NHRT_IACT_EAT      = 9,
	NHRT_IACT_ZAP      = 10,
	NHRT_IACT_APPLY    = 11,
	NHRT_IACT_THROW    = 12,
	NHRT_IACT_FIRE     = 13,
	NHRT_IACT_QUIVER   = 14,
	NHRT_IACT_DIP      = 15,
	NHRT_IACT_DROP     = 16,
	NHRT_IACT_TIP      = 17,
	NHRT_IACT_RUB      = 18,
	NHRT_IACT_INVOKE   = 19,
	NHRT_IACT_ENGRAVE  = 20,
	NHRT_IACT_PAY      = 21,
	NHRT_IACT_NAME     = 22,
	NHRT_IACT_CALL     = 23,
	NHRT_IACT_SWAP     = 24,
	NHRT_IACT_TWOWEAP  = 25,
	NHRT_IACT_OFFER    = 26,
	NHRT_IACT_WHATIS   = 27,
	NHRT_IACT_SPLIT    = 28,
};

enum nhrt_tile_act {
	NHRT_TACT_OPEN     = 1,
	NHRT_TACT_CLOSE    = 2,
	NHRT_TACT_KICK     = 3,
	NHRT_TACT_CHAT     = 4,
	NHRT_TACT_UNTRAP   = 5,
	NHRT_TACT_LOOT     = 6,
	NHRT_TACT_FORCE    = 7,
	NHRT_TACT_DRINK    = 8,
	NHRT_TACT_DIP      = 9,
	NHRT_TACT_PRAY     = 10,
	NHRT_TACT_OFFER    = 11,
	NHRT_TACT_SIT      = 12,
	NHRT_TACT_PAY      = 13,
	NHRT_TACT_UNLOCK   = 14, /* applies item o_id in direction (x-ux, y-uy) */
	NHRT_TACT_RIDE     = 15,
	NHRT_TACT_PICKUP   = 16,
	NHRT_TACT_STAIRS_D = 17,
	NHRT_TACT_STAIRS_U = 18,
	NHRT_TACT_LOOK     = 19,
	NHRT_TACT_ATTACK   = 20,
	NHRT_TACT_TRAVEL   = 21,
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
	uint8_t oclass;
	uint8_t flags;
	uint8_t count;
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
	int32_t encumb;
	int32_t carry_wt;
	int32_t carry_max;
	int32_t exp;
	int32_t score;
	int32_t align;
	int32_t align_record;
	int32_t stats[6];
	int32_t stats_max[6];
	int32_t str_ex;
	uint32_t hero_flags;
	uint32_t cond_mask;
	uint32_t state_flags;
	int32_t steed_hp;
	int32_t steed_hpmax;
	int32_t underfoot_kind;
	int32_t underfoot_count;
	int32_t cal_hour;
	int32_t cal_min;
	char level_desc[48];
	char role_code[8];
	char poly_name[48];
	char steed_name[48];
	char stuck_name[48];
	char occ_text[64];
	char main_wep[64];
	char swap_wep[64];
	char underfoot_label[64];
	char named_mons[512];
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
	int32_t max_count;
	int32_t bill_price;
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
	uint8_t armcat;
	uint8_t color;
	int16_t otyp;
	int16_t spe;
	int32_t quan;
	int8_t buc;          /* -1=cursed, 0=uncursed, 1=blessed, 2=unknown */
	uint8_t known;
	uint8_t dknown;
	uint8_t bknown;
	uint8_t erode1;
	uint8_t erode2;
	uint8_t flags;       /* bit0=erodeproof, bit1=poisoned, bit2=lamplit, bit3=unpaid, bit4=container, bit5=locked, bit6=trapped, bit7=greased */
	uint8_t recharged;
	uint16_t contained_count;
	uint16_t weight;
	uint32_t worn_mask;  /* bit0..15 matching worn.c 14 standard slots + ball + chain */
	uint32_t actions_mask;
	char name[128];
	char raw_base[64];
};

struct nhrt_spell_info {
	int32_t idx;
	int16_t sp_id;
	char letter;
	uint8_t level;
	uint8_t cost;
	uint8_t fail_pct;
	uint8_t dir_type;
	uint8_t school;
	int32_t know;        /* 0..20000 */
	char name[64];
};

struct nhrt_history_item {
	int32_t index;
	int32_t turn;
	uint32_t flags;
	const char *text;
	const char *custom_names;
};

struct nhrt_skill_info {
	int16_t skill_id;
	uint8_t level;
	uint8_t max_level;
	uint8_t can_advance;
	char name[32];
};

struct nhrt_named_count {
	int32_t count;
	uint8_t flags;
	char name[64];
};

struct nhrt_char_sheet {
	int32_t ready;
	int32_t stats[6];
	int32_t stats_max[6];
	int32_t str_ex;
	int32_t hp;
	int32_t hpmax;
	int32_t pw;
	int32_t pwmax;
	int32_t ac;
	int32_t xl;
	int32_t exp;
	int32_t score;
	int32_t gold;
	int32_t align;
	int32_t align_record;
	int32_t luck;
	int32_t moves;
	uint32_t resists_mask;
	uint32_t conducts_mask;
	int32_t can_enhance_count;
	int32_t skill_count;
	struct nhrt_skill_info skills[NHRT_MAX_SKILLS];
	int32_t total_vanquished;
	int32_t vanq_count;
	int32_t geno_count;
	int32_t disc_count;
};

struct nhrt_tile_info {
	int32_t valid;
	int32_t x;
	int32_t y;
	uint8_t vis;
	uint8_t terrain;
	uint8_t door_state;  /* 0=none, 1=open, 2=closed, 3=locked, 4=broken */
	uint8_t trap_known;
	uint8_t has_mon;
	uint8_t mon_peaceful;
	uint8_t mon_tame;
	uint8_t mon_shk;
	uint8_t mon_priest;
	uint8_t mon_can_ride;
	uint8_t has_container;
	uint8_t box_state;   /* 0=none, 1=unknown box, 2=locked box, 3=unlocked box, 4=broken box */
	uint8_t has_key_tool;
	uint8_t key_can_lock;
	uint32_t key_o_id;
	int32_t mon_hp;
	int32_t mon_hpmax;
	int32_t obj_total;
	int32_t obj_shown;
	char mon_name[64];
	char trap_name[48];
	char obj_names[NHRT_MAX_TILE_OBJS][64];
	int32_t obj_counts[NHRT_MAX_TILE_OBJS];
	uint8_t obj_classes[NHRT_MAX_TILE_OBJS];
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
	uint32_t dir_serial;
	uint8_t dir_walk[NHRT_N_DIRS];
	uint8_t dir_run[NHRT_N_DIRS];
	uint8_t count_prefix;
	char prompt_query[NHRT_LINE_BUF];
	char prompt_resp[64];
	char prompt_def;
	char exit_msg[NHRT_LINE_BUF];
	char save_file[NHRT_LINE_BUF];

	char status[NHRT_STATUS_ROWS][NHRT_LINE_BUF];
	int32_t status_rows;

	char messages[NHRT_MAX_MSG_LINES][NHRT_LINE_BUF];
	uint32_t msg_seqs[NHRT_MAX_MSG_LINES];
	uint32_t msg_flags[NHRT_MAX_MSG_LINES];
	int16_t msg_x[NHRT_MAX_MSG_LINES];
	int16_t msg_y[NHRT_MAX_MSG_LINES];
	int32_t msg_turn[NHRT_MAX_MSG_LINES];
	char msg_custom_names[NHRT_MAX_MSG_LINES][64];
	uint32_t msg_seq;
	int32_t message_count;
	uint32_t hist_ver;

	uint32_t option_flags;
	char pickup_types[20];
	char disp_file[64];

	int32_t in_endgame;
	int32_t outrip_seen;
	int32_t outrip_how;
	int32_t outrip_year;
	int32_t outrip_dlevel;
	int64_t outrip_score;
	int64_t outrip_gold;
	char outrip_killer[NHRT_LINE_BUF];
	char outrip_level_desc[48];

	/* Modal window text or menu views (valid while locked or copied out) */
	char modal_prompt[NHRT_LINE_BUF];
	int32_t modal_is_bill;
	int32_t modal_shop_credit;
	int32_t modal_is_prevmsg;

	/* Structured read-only world snapshot (terrain, 3-state visibility, entities, hero) */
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

/* Read text lines of the currently active modal window (TEXT / MENU). */
typedef void (*nhrt_text_line_cb)(int32_t idx, int32_t attr, const char *text, void *ud);
NHRT_API int32_t nhrt_visit_modal_text(int32_t winid, nhrt_text_line_cb cb, void *ud);

/* Read menu items of the currently active MENU window. */
typedef void (*nhrt_menu_item_cb)(const struct nhrt_menu_item_view *item, void *ud);
NHRT_API int32_t nhrt_visit_modal_menu(int32_t winid, nhrt_menu_item_cb cb, void *ud);

/* Enumerate extended commands (#...) available in NetHack. */
typedef void (*nhrt_ext_cmd_cb)(const struct nhrt_ext_cmd *cmd, void *ud);
NHRT_API int32_t nhrt_visit_ext_cmds(nhrt_ext_cmd_cb cb, void *ud);

/* Read-only cached inventory, spellbook, message history, char sheet, and tile inspector. */
typedef void (*nhrt_inv_cb)(const struct nhrt_inv_item *item, void *ud);
NHRT_API int32_t nhrt_visit_inventory(nhrt_inv_cb cb, void *ud);

typedef void (*nhrt_spell_cb)(const struct nhrt_spell_info *sp, void *ud);
NHRT_API int32_t nhrt_visit_spells(nhrt_spell_cb cb, void *ud);

typedef void (*nhrt_history_cb)(const struct nhrt_history_item *h, void *ud);
NHRT_API int32_t nhrt_visit_history(nhrt_history_cb cb, void *ud);
NHRT_API void nhrt_set_restore_history(int32_t count, const struct nhrt_history_item *items);

typedef void (*nhrt_named_count_cb)(const struct nhrt_named_count *item, void *ud);
typedef void (*nhrt_str_cb)(const char *str, void *ud);

NHRT_API void nhrt_get_char_sheet(struct nhrt_char_sheet *out);
NHRT_API int32_t nhrt_visit_vanquished(nhrt_named_count_cb cb, void *ud);
NHRT_API int32_t nhrt_visit_genocided(nhrt_str_cb cb, void *ud);
NHRT_API int32_t nhrt_visit_discoveries(nhrt_named_count_cb cb, void *ud);
NHRT_API void nhrt_inspect_tile(int32_t x, int32_t y, struct nhrt_tile_info *out);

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

/* Reply and action dispatch functions. */
NHRT_API int nhrt_send_key(int32_t key);
NHRT_API int nhrt_send_pos(int32_t x, int32_t y, int32_t mod);
NHRT_API int nhrt_send_line(const char *line, int32_t cancelled);
NHRT_API int nhrt_send_menu(int32_t cancelled, int32_t count, const int32_t *indices, const int64_t *counts);
NHRT_API int nhrt_send_ext_cmd(int32_t index);
NHRT_API int nhrt_do_inv_action(uint32_t o_id, int32_t action, int32_t count);
NHRT_API int nhrt_cast_spell(int32_t spell_idx);
NHRT_API int nhrt_do_tile_action(int32_t x, int32_t y, int32_t action, uint32_t o_id);
NHRT_API int nhrt_interrupt_occupation(void);
NHRT_API int nhrt_set_option_bool(int32_t opt_id, int32_t val);
NHRT_API int nhrt_toggle_pickup_type(char sym);

#endif /* NH_RUNTIME_H */
