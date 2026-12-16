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
	int32_t exited;
	int32_t curs_x;
	int32_t curs_y;
	int32_t bell_count;

	int32_t prompt_kind;
	int32_t prompt_win;
	int32_t prompt_how;
	char prompt_query[NHRT_LINE_BUF];
	char prompt_resp[64];
	char prompt_def;
	char exit_msg[NHRT_LINE_BUF];

	struct nhrt_cell cells[NHRT_ROWS][NHRT_COLS];

	char status[NHRT_STATUS_ROWS][NHRT_LINE_BUF];
	int32_t status_rows;

	char messages[NHRT_MAX_MSG_LINES][NHRT_LINE_BUF];
	int32_t message_count;

	/* Modal window text or menu views (valid while locked or copied out) */
	char modal_prompt[NHRT_LINE_BUF];
};

/* Start NetHack in a dedicated thread.
 * playground_dir: directory containing nhdat, symbols, sysconf (and save/).
 * argv: optional extra NetHack CLI args (e.g. "-u", "player", "-@", etc.). */
NHRT_API int nhrt_start(const char *playground_dir, int argc, const char **argv, const char *options);

/* Request clean shutdown / unblock any waiting input callback. */
NHRT_API void nhrt_stop(void);

/* Acknowledge game exit so nh_terminate can proceed (or stop waiting). */
NHRT_API void nhrt_ack_exit(void);

/* Check current generation cheaply without copying the grid. */
NHRT_API uint64_t nhrt_generation(void);

/* Snapshot core state (map, status, messages, active prompt). */
NHRT_API void nhrt_get_snapshot(struct nhrt_snapshot *out);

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

/* Reply functions matching active prompt kinds. */
NHRT_API int nhrt_send_key(int32_t key);
NHRT_API int nhrt_send_pos(int32_t x, int32_t y, int32_t mod);
NHRT_API int nhrt_send_line(const char *line, int32_t cancelled);
NHRT_API int nhrt_send_menu(int32_t cancelled, int32_t count, const int32_t *indices, const int64_t *counts);
NHRT_API int nhrt_send_ext_cmd(int32_t index);

#endif /* NH_RUNTIME_H */
