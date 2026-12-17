/* Thin Soluna extlua Lua 5.5 binding for libnhcore (nh_runtime.h).
 * Contains ZERO NetHack headers and links only against libnhcore so
 * Soluna's Lua 5.5 extlua trampolines never collide with NetHack's internal Lua 5.4.
 */
#include <lua.h>
#include <lauxlib.h>
#include <stdlib.h>
#include <string.h>
#if defined(_WIN32)
#include <windows.h>
#elif defined(__APPLE__)
#include <CoreFoundation/CoreFoundation.h>
#endif

#include "nh_runtime.h"

LUA_API void luaapi_init(lua_State *L);

#if defined(_WIN32)
#define EXTLUA_EXPORT __declspec(dllexport)
#else
#define EXTLUA_EXPORT __attribute__((visibility("default")))
#endif

static const char *prompt_kind_name(int32_t kind) {
	switch (kind) {
	case NHRT_PROMPT_NONE:    return "none";
	case NHRT_PROMPT_KEY:     return "key";
	case NHRT_PROMPT_POSKEY:  return "poskey";
	case NHRT_PROMPT_YN:      return "yn";
	case NHRT_PROMPT_LINE:    return "line";
	case NHRT_PROMPT_MENU:    return "menu";
	case NHRT_PROMPT_TEXT:    return "text";
	case NHRT_PROMPT_EXTCMD:  return "extcmd";
	case NHRT_PROMPT_MSGMENU: return "msgmenu";
	case NHRT_PROMPT_EXITED:  return "exited";
	default:                  return "none";
	}
}

static int lstart(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	lua_getfield(L, 1, "dir");
	const char *dir = luaL_optstring(L, -1, ".");
	lua_getfield(L, 1, "options");
	const char *opts = luaL_optstring(L, -1, "");
	lua_getfield(L, 1, "overwrite_save");
	const char *overwrite_save = luaL_optstring(L, -1, NULL);

	const char *args_buf[32];
	int argc = 0;
	lua_getfield(L, 1, "args");
	if (lua_istable(L, -1)) {
		lua_Integer n = luaL_len(L, -1);
		if (n > 32) n = 32;
		for (lua_Integer i = 1; i <= n; i++) {
			lua_geti(L, -1, i);
			if (lua_isstring(L, -1)) {
				args_buf[argc++] = lua_tostring(L, -1);
			}
			lua_pop(L, 1);
		}
	}
	int rc = nhrt_start(dir, argc, args_buf, opts, overwrite_save);
	lua_pop(L, 4);
	lua_pushboolean(L, rc == 0);
	lua_pushinteger(L, rc);
	return 2;
}

static int lstop(lua_State *L) {
	(void)L;
	nhrt_stop();
	return 0;
}

static int lack_exit(lua_State *L) {
	(void)L;
	nhrt_ack_exit();
	return 0;
}

static int lgeneration(lua_State *L) {
	lua_pushinteger(L, (lua_Integer)nhrt_generation());
	return 1;
}

struct text_cb_ctx {
	lua_State *L;
	int tbl_idx;
};

static void push_text_line_cb(int32_t idx, int32_t attr, const char *text, void *ud) {
	struct text_cb_ctx *ctx = (struct text_cb_ctx *)ud;
	lua_State *L = ctx->L;
	lua_createtable(L, 0, 2);
	lua_pushinteger(L, attr);
	lua_setfield(L, -2, "attr");
	lua_pushstring(L, text);
	lua_setfield(L, -2, "text");
	lua_rawseti(L, ctx->tbl_idx, idx + 1);
}

static void push_menu_item_cb(const struct nhrt_menu_item_view *item, void *ud) {
	struct text_cb_ctx *ctx = (struct text_cb_ctx *)ud;
	lua_State *L = ctx->L;
	lua_createtable(L, 0, 9);
	lua_pushinteger(L, item->index);
	lua_setfield(L, -2, "index");
	lua_pushinteger(L, item->glyph);
	lua_setfield(L, -2, "glyph");
	if (item->ch != 0) {
		lua_pushlstring(L, &item->ch, 1);
	} else {
		lua_pushliteral(L, "");
	}
	lua_setfield(L, -2, "ch");
	if (item->gch != 0) {
		lua_pushlstring(L, &item->gch, 1);
	} else {
		lua_pushliteral(L, "");
	}
	lua_setfield(L, -2, "gch");
	lua_pushinteger(L, item->attr);
	lua_setfield(L, -2, "attr");
	lua_pushinteger(L, item->color);
	lua_setfield(L, -2, "color");
	lua_pushboolean(L, item->selectable != 0);
	lua_setfield(L, -2, "selectable");
	lua_pushboolean(L, item->preselected != 0);
	lua_setfield(L, -2, "selected");
	lua_pushstring(L, item->text);
	lua_setfield(L, -2, "text");
	lua_rawseti(L, ctx->tbl_idx, item->index + 1);
}

struct lsnap_ud {
	struct nhrt_snapshot snap;
	uint32_t last_step_seq;
	uint32_t last_snap_seq;
	uint32_t overflow_snaps;
};

static int lsnapshot(lua_State *L) {
	struct lsnap_ud *ud = (struct lsnap_ud *)lua_touserdata(L, lua_upvalueindex(1));
	if (!ud) return luaL_error(L, "snapshot buffer unavailable");
	struct nhrt_snapshot *snap = &ud->snap;
	nhrt_get_snapshot(snap);

	lua_createtable(L, 0, 17);

	lua_pushinteger(L, (lua_Integer)snap->generation);
	lua_setfield(L, -2, "generation");
	lua_pushboolean(L, snap->running != 0);
	lua_setfield(L, -2, "running");
	lua_pushboolean(L, snap->exited != 0);
	lua_setfield(L, -2, "exited");
	lua_pushinteger(L, snap->curs_x);
	lua_setfield(L, -2, "curs_x");
	lua_pushinteger(L, snap->curs_y);
	lua_setfield(L, -2, "curs_y");
	lua_pushinteger(L, snap->bell_count);
	lua_setfield(L, -2, "bell_count");
	lua_pushstring(L, snap->exit_msg);
	lua_setfield(L, -2, "exit_msg");
	if (snap->dir_walk[0] != 0) {
		lua_pushinteger(L, (lua_Integer)snap->dir_serial);
		lua_setfield(L, -2, "dir_serial");
		lua_pushlstring(L, (const char *)snap->dir_walk, NHRT_N_DIRS);
		lua_setfield(L, -2, "dir_walk");
		lua_pushlstring(L, (const char *)snap->dir_run, NHRT_N_DIRS);
		lua_setfield(L, -2, "dir_run");
	}

	/* Prompt descriptor */
	lua_createtable(L, 0, 13);
	lua_pushstring(L, prompt_kind_name(snap->prompt_kind));
	lua_setfield(L, -2, "kind");
	lua_pushinteger(L, snap->prompt_win);
	lua_setfield(L, -2, "win");
	lua_pushinteger(L, snap->prompt_how);
	lua_setfield(L, -2, "how");
	lua_pushboolean(L, snap->prompt_kind == NHRT_PROMPT_POSKEY
		&& snap->prompt_input_state == NHRT_INPUT_COMMAND);
	lua_setfield(L, -2, "command");
	lua_pushboolean(L, snap->prompt_kind == NHRT_PROMPT_POSKEY
		&& snap->prompt_input_state == NHRT_INPUT_COMMAND_PREFIX);
	lua_setfield(L, -2, "prefix");
	lua_pushboolean(L, snap->prompt_kind == NHRT_PROMPT_POSKEY
		&& snap->prompt_input_state == NHRT_INPUT_GETPOS);
	lua_setfield(L, -2, "targeting");
	lua_pushboolean(L, snap->prompt_kind == NHRT_PROMPT_YN
		&& snap->prompt_input_state == NHRT_INPUT_GETDIR);
	lua_setfield(L, -2, "dir");
	if (snap->prompt_erase_key != 0) {
		lua_pushinteger(L, (lua_Integer)snap->prompt_erase_key);
		lua_setfield(L, -2, "erase_key");
	}
	lua_pushstring(L, snap->prompt_query);
	lua_setfield(L, -2, "query");
	lua_pushstring(L, snap->prompt_resp);
	lua_setfield(L, -2, "resp");
	if (snap->prompt_def != 0) {
		lua_pushlstring(L, &snap->prompt_def, 1);
	} else {
		lua_pushliteral(L, "");
	}
	lua_setfield(L, -2, "def");
	lua_pushstring(L, snap->modal_prompt);
	lua_setfield(L, -2, "modal_prompt");

	if (snap->prompt_kind == NHRT_PROMPT_TEXT && snap->prompt_win > 0) {
		lua_newtable(L);
		struct text_cb_ctx ctx = { L, lua_gettop(L) };
		nhrt_visit_modal_text(snap->prompt_win, push_text_line_cb, &ctx);
		lua_setfield(L, -2, "lines");
	} else if (snap->prompt_kind == NHRT_PROMPT_MENU && snap->prompt_win > 0) {
		lua_newtable(L);
		struct text_cb_ctx ctx = { L, lua_gettop(L) };
		nhrt_visit_modal_menu(snap->prompt_win, push_menu_item_cb, &ctx);
		lua_setfield(L, -2, "items");
	}
	lua_setfield(L, -2, "prompt");

	/* Status lines */
	lua_createtable(L, snap->status_rows, 0);
	for (int i = 0; i < snap->status_rows; i++) {
		lua_pushstring(L, snap->status[i]);
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "status");

	/* Messages */
	lua_createtable(L, snap->message_count, 0);
	for (int i = 0; i < snap->message_count; i++) {
		lua_pushstring(L, snap->messages[i]);
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "messages");

	/* Structured read-only world snapshot (when level is active) */
	if (snap->world.ready) {
		const struct nhrt_world *w = &snap->world;
		lua_createtable(L, 0, 10);
		lua_pushboolean(L, 1);
		lua_setfield(L, -2, "ready");
		lua_pushinteger(L, (lua_Integer)w->terrain_ver);
		lua_setfield(L, -2, "terrain_ver");
		lua_pushinteger(L, (lua_Integer)w->vis_ver);
		lua_setfield(L, -2, "vis_ver");
		lua_pushinteger(L, (lua_Integer)w->level_seed);
		lua_setfield(L, -2, "seed");
		lua_pushinteger(L, (lua_Integer)w->dnum);
		lua_setfield(L, -2, "dnum");
		lua_pushinteger(L, (lua_Integer)w->dlevel);
		lua_setfield(L, -2, "dlevel");

		/* Hero state */
		lua_createtable(L, 0, 15);
		lua_pushinteger(L, w->hero_x); lua_setfield(L, -2, "x");
		lua_pushinteger(L, w->hero_y); lua_setfield(L, -2, "y");
		lua_pushinteger(L, w->hp); lua_setfield(L, -2, "hp");
		lua_pushinteger(L, w->hpmax); lua_setfield(L, -2, "hpmax");
		lua_pushinteger(L, w->pw); lua_setfield(L, -2, "pw");
		lua_pushinteger(L, w->pwmax); lua_setfield(L, -2, "pwmax");
		lua_pushinteger(L, w->ac); lua_setfield(L, -2, "ac");
		lua_pushinteger(L, w->xl); lua_setfield(L, -2, "xl");
		lua_pushinteger(L, w->gold); lua_setfield(L, -2, "gold");
		lua_pushinteger(L, w->moves); lua_setfield(L, -2, "moves");
		lua_pushinteger(L, w->hungry); lua_setfield(L, -2, "hungry");
		lua_pushinteger(L, (lua_Integer)w->hero_flags); lua_setfield(L, -2, "flags");
		lua_pushinteger(L, (lua_Integer)w->hero_step_seq); lua_setfield(L, -2, "step_seq");
		if (w->hero_snap_seq != ud->last_snap_seq || w->hero_step_seq < ud->last_step_seq) {
			ud->last_snap_seq = w->hero_snap_seq;
			ud->last_step_seq = w->hero_step_seq;
		} else if (w->hero_step_seq > ud->last_step_seq) {
			uint32_t delta = w->hero_step_seq - ud->last_step_seq;
			if (delta > NHRT_HERO_STEP_RING) {
				ud->overflow_snaps++;
			} else if (delta >= 2) {
				lua_createtable(L, (int)(delta * 2), 0);
				int out_i = 1;
				for (uint32_t seq = ud->last_step_seq + 1; seq <= w->hero_step_seq; seq++) {
					uint32_t slot = seq & (NHRT_HERO_STEP_RING - 1);
					lua_pushinteger(L, w->hero_step_x[slot]);
					lua_rawseti(L, -2, out_i++);
					lua_pushinteger(L, w->hero_step_y[slot]);
					lua_rawseti(L, -2, out_i++);
				}
				lua_setfield(L, -2, "steps");
			}
			ud->last_step_seq = w->hero_step_seq;
		}
		lua_pushinteger(L, (lua_Integer)(w->hero_snap_seq + ud->overflow_snaps)); lua_setfield(L, -2, "snap_seq");
		lua_setfield(L, -2, "hero");

		/* Flat 1680-int packed terrain & visibility arrays (1-indexed: y * 80 + x + 1) */
		lua_createtable(L, NHRT_ROWS * NHRT_COLS, 0);
		lua_createtable(L, NHRT_ROWS * NHRT_COLS, 0);
		int idx = 1;
		for (int y = 0; y < NHRT_ROWS; y++) {
			for (int x = 0; x < NHRT_COLS; x++) {
				const struct nhrt_world_cell *wc = &w->cells[y][x];
				lua_Integer packed = ((lua_Integer)wc->terrain)
					| (((lua_Integer)wc->orient) << 8)
					| (((lua_Integer)(uint8_t)(wc->room + 1)) << 16)
					| (((lua_Integer)wc->flags) << 24);
				lua_pushinteger(L, packed);
				lua_rawseti(L, -3, idx);
				lua_pushinteger(L, (lua_Integer)wc->vis);
				lua_rawseti(L, -2, idx);
				idx++;
			}
		}
		lua_setfield(L, -3, "vis");
		lua_setfield(L, -2, "terrain");

		/* Visible/remembered entities (monsters, pets, items) */
		lua_createtable(L, w->entity_count, 0);
		for (int i = 0; i < w->entity_count; i++) {
			const struct nhrt_entity *e = &w->entities[i];
			lua_createtable(L, 0, 5);
			lua_pushinteger(L, e->x); lua_setfield(L, -2, "x");
			lua_pushinteger(L, e->y); lua_setfield(L, -2, "y");
			lua_pushinteger(L, e->kind); lua_setfield(L, -2, "kind");
			lua_pushinteger(L, e->ch); lua_setfield(L, -2, "ch");
			lua_pushinteger(L, e->color); lua_setfield(L, -2, "color");
			lua_rawseti(L, -2, i + 1);
		}
		lua_setfield(L, -2, "entities");

		lua_setfield(L, -2, "world");
	}

	return 1;
}

struct ext_cb_ctx {
	lua_State *L;
	int tbl_idx;
	int count;
};

static void push_ext_cmd_cb(const struct nhrt_ext_cmd *cmd, void *ud) {
	struct ext_cb_ctx *ctx = (struct ext_cb_ctx *)ud;
	lua_State *L = ctx->L;
	ctx->count++;
	lua_createtable(L, 0, 3);
	lua_pushinteger(L, cmd->index);
	lua_setfield(L, -2, "index");
	lua_pushstring(L, cmd->name);
	lua_setfield(L, -2, "name");
	lua_pushstring(L, cmd->desc);
	lua_setfield(L, -2, "desc");
	lua_rawseti(L, ctx->tbl_idx, ctx->count);
}

static int lext_cmds(lua_State *L) {
	lua_newtable(L);
	struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
	nhrt_visit_ext_cmds(push_ext_cmd_cb, &ctx);
	return 1;
}

static int lcreation_info(lua_State *L) {
	struct nhrt_creation_info info;
	nhrt_get_creation_info(&info);

	lua_createtable(L, 0, 5);

	lua_createtable(L, info.role_count, 0);
	for (int32_t i = 0; i < info.role_count; i++) {
		const struct nhrt_role_info *r = &info.roles[i];
		lua_createtable(L, 0, 3);
		lua_pushstring(L, r->code); lua_setfield(L, -2, "code");
		lua_pushstring(L, r->name_m); lua_setfield(L, -2, "name_m");
		lua_pushinteger(L, (lua_Integer)r->allow); lua_setfield(L, -2, "allow");
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "roles");

	lua_createtable(L, info.race_count, 0);
	for (int32_t i = 0; i < info.race_count; i++) {
		const struct nhrt_race_info *rc = &info.races[i];
		lua_createtable(L, 0, 3);
		lua_pushstring(L, rc->code); lua_setfield(L, -2, "code");
		lua_pushstring(L, rc->noun); lua_setfield(L, -2, "noun");
		lua_pushinteger(L, (lua_Integer)rc->allow); lua_setfield(L, -2, "allow");
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "races");

	lua_createtable(L, info.gend_count, 0);
	for (int32_t i = 0; i < info.gend_count; i++) {
		const struct nhrt_gend_info *gd = &info.gends[i];
		lua_createtable(L, 0, 2);
		lua_pushstring(L, gd->adj); lua_setfield(L, -2, "adj");
		lua_pushinteger(L, (lua_Integer)gd->allow); lua_setfield(L, -2, "allow");
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "gends");

	lua_createtable(L, info.align_count, 0);
	for (int32_t i = 0; i < info.align_count; i++) {
		const struct nhrt_align_info *al = &info.aligns[i];
		lua_createtable(L, 0, 3);
		lua_pushstring(L, al->code); lua_setfield(L, -2, "code");
		lua_pushstring(L, al->adj); lua_setfield(L, -2, "adj");
		lua_pushinteger(L, (lua_Integer)al->allow); lua_setfield(L, -2, "allow");
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "aligns");

	lua_createtable(L, 0, 3);
	lua_pushinteger(L, (lua_Integer)info.race_mask); lua_setfield(L, -2, "race");
	lua_pushinteger(L, (lua_Integer)info.gend_mask); lua_setfield(L, -2, "gend");
	lua_pushinteger(L, (lua_Integer)info.align_mask); lua_setfield(L, -2, "align");
	lua_setfield(L, -2, "masks");

	return 1;
}

static void push_save_entry(lua_State *L, const struct nhrt_save_entry *entry) {
	lua_createtable(L, 0, 5);
	lua_pushstring(L, entry->filename); lua_setfield(L, -2, "filename");
	lua_pushstring(L, entry->player); lua_setfield(L, -2, "player");
	lua_pushinteger(L, (lua_Integer)entry->mtime); lua_setfield(L, -2, "mtime");
	lua_pushinteger(L, (lua_Integer)entry->mtime_ns); lua_setfield(L, -2, "mtime_ns");
	lua_pushinteger(L, (lua_Integer)entry->size); lua_setfield(L, -2, "size");
}

static int lprobe_saves(lua_State *L) {
	const char *dir = luaL_checkstring(L, 1);
	const char *match_player = luaL_optstring(L, 2, NULL);
	struct nhrt_save_probe probe;
	nhrt_probe_saves(dir, match_player, &probe);
	if (probe.has_latest) {
		push_save_entry(L, &probe.latest);
	} else {
		lua_pushnil(L);
	}
	if (probe.has_conflict) {
		push_save_entry(L, &probe.conflict);
	} else {
		lua_pushnil(L);
	}
	if (probe.match_issue == NHRT_SAVE_DUPLICATE) {
		lua_pushliteral(L, "duplicate");
	} else if (probe.match_issue == NHRT_SAVE_NO_COMPRESS) {
		lua_pushliteral(L, "no_compress");
	} else {
		lua_pushnil(L);
	}
	return 3;
}

static int lvalidate_name(lua_State *L) {
	const char *name = luaL_optstring(L, 1, "");
	int32_t st = nhrt_validate_player_name(name);
	lua_pushboolean(L, st == NHRT_NAME_OK);
	if (st == NHRT_NAME_OK) {
		lua_pushnil(L);
	} else if (st == NHRT_NAME_EMPTY) {
		lua_pushliteral(L, "empty");
	} else if (st == NHRT_NAME_TOO_LONG) {
		lua_pushliteral(L, "too_long");
	} else {
		lua_pushliteral(L, "invalid");
	}
	return 2;
}

static int lsend_key(lua_State *L) {
	int32_t key = (int32_t)luaL_checkinteger(L, 1);
	lua_pushboolean(L, nhrt_send_key(key) > 0);
	return 1;
}

static int lsend_pos(lua_State *L) {
	int32_t x = (int32_t)luaL_checkinteger(L, 1);
	int32_t y = (int32_t)luaL_checkinteger(L, 2);
	int32_t mod = (int32_t)luaL_optinteger(L, 3, 1);
	lua_pushboolean(L, nhrt_send_pos(x, y, mod) > 0);
	return 1;
}

static int lsend_line(lua_State *L) {
	if (lua_isnoneornil(L, 1)) {
		lua_pushboolean(L, nhrt_send_line(NULL, 1) > 0);
		return 1;
	}
	const char *s = luaL_checkstring(L, 1);
	lua_pushboolean(L, nhrt_send_line(s, 0) > 0);
	return 1;
}

static int lsend_menu(lua_State *L) {
	if (lua_isnoneornil(L, 1)) {
		lua_pushboolean(L, nhrt_send_menu(1, 0, NULL, NULL) > 0);
		return 1;
	}
	luaL_checktype(L, 1, LUA_TTABLE);
	lua_Integer n = luaL_len(L, 1);
	if (n <= 0) {
		lua_pushboolean(L, nhrt_send_menu(0, 0, NULL, NULL) > 0);
		return 1;
	}
	int32_t *indices = (int32_t *)malloc((size_t)n * sizeof(int32_t));
	int64_t *counts = (int64_t *)malloc((size_t)n * sizeof(int64_t));
	if (!indices || !counts) {
		free(indices);
		free(counts);
		return luaL_error(L, "out of memory");
	}
	int32_t out_n = 0;
	for (lua_Integer i = 1; i <= n; i++) {
		lua_geti(L, 1, i);
		if (lua_isinteger(L, -1)) {
			indices[out_n] = (int32_t)lua_tointeger(L, -1);
			counts[out_n] = -1;
			out_n++;
		} else if (lua_istable(L, -1)) {
			lua_getfield(L, -1, "index");
			int32_t idx = (int32_t)luaL_checkinteger(L, -1);
			lua_pop(L, 1);
			lua_getfield(L, -1, "count");
			int64_t cnt = (int64_t)luaL_optinteger(L, -1, -1);
			lua_pop(L, 1);
			indices[out_n] = idx;
			counts[out_n] = cnt;
			out_n++;
		}
		lua_pop(L, 1);
	}
	int rc = nhrt_send_menu(0, out_n, indices, counts);
	free(indices);
	free(counts);
	lua_pushboolean(L, rc > 0);
	return 1;
}

static int lsystem_locale(lua_State *L) {
#if defined(_WIN32)
	wchar_t wbuf[85];
	int n = GetUserDefaultLocaleName(wbuf, 85);
	if (n > 1) {
		char out[128];
		int len = WideCharToMultiByte(CP_UTF8, 0, wbuf, n - 1, out, (int)sizeof(out) - 1, NULL, NULL);
		if (len > 0) {
			out[len] = '\0';
			lua_pushlstring(L, out, (size_t)len);
			return 1;
		}
	}
	lua_pushnil(L);
	return 1;
#elif defined(__APPLE__)
	CFArrayRef arr = CFLocaleCopyPreferredLanguages();
	if (!arr) {
		lua_pushnil(L);
		return 1;
	}
	CFIndex cnt = CFArrayGetCount(arr);
	luaL_Buffer b;
	luaL_buffinit(L, &b);
	int wrote = 0;
	for (CFIndex i = 0; i < cnt; i++) {
		CFStringRef s = (CFStringRef)CFArrayGetValueAtIndex(arr, i);
		if (!s) continue;
		const char *fast = CFStringGetCStringPtr(s, kCFStringEncodingUTF8);
		if (fast && fast[0] != '\0') {
			if (wrote) luaL_addchar(&b, ',');
			luaL_addstring(&b, fast);
			wrote = 1;
		} else {
			CFIndex len = CFStringGetLength(s);
			if (len <= 0) continue;
			CFIndex max_sz = CFStringGetMaximumSizeForEncoding(len, kCFStringEncodingUTF8) + 1;
			char *buf = luaL_prepbuffsize(&b, (size_t)max_sz + (wrote ? 1 : 0));
			char *dst = wrote ? (buf + 1) : buf;
			if (CFStringGetCString(s, dst, max_sz, kCFStringEncodingUTF8) && dst[0] != '\0') {
				if (wrote) buf[0] = ',';
				luaL_addsize(&b, (size_t)(wrote ? 1 : 0) + strlen(dst));
				wrote = 1;
			}
		}
	}
	CFRelease(arr);
	luaL_pushresult(&b);
	if (!wrote) {
		lua_pop(L, 1);
		lua_pushnil(L);
	}
	return 1;
#else
	lua_pushnil(L);
	return 1;
#endif
}

static int lsend_ext_cmd(lua_State *L) {
	int32_t idx = (int32_t)luaL_optinteger(L, 1, -1);
	lua_pushboolean(L, nhrt_send_ext_cmd(idx) > 0);
	return 1;
}

static int luaopen_ext_nh(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "start", lstart },
		{ "stop", lstop },
		{ "ack_exit", lack_exit },
		{ "generation", lgeneration },
		{ "ext_cmds", lext_cmds },
		{ "creation_info", lcreation_info },
		{ "probe_saves", lprobe_saves },
		{ "validate_name", lvalidate_name },
		{ "system_locale", lsystem_locale },
		{ "send_key", lsend_key },
		{ "send_pos", lsend_pos },
		{ "send_line", lsend_line },
		{ "send_menu", lsend_menu },
		{ "send_ext_cmd", lsend_ext_cmd },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	void *snap_ud = lua_newuserdatauv(L, sizeof(struct lsnap_ud), 0);
	memset(snap_ud, 0, sizeof(struct lsnap_ud));
	lua_pushcclosure(L, lsnapshot, 1);
	lua_setfield(L, -2, "snapshot");
	lua_pushinteger(L, NHRT_COLS);
	lua_setfield(L, -2, "COLS");
	lua_pushinteger(L, NHRT_ROWS);
	lua_setfield(L, -2, "ROWS");
	return 1;
}

EXTLUA_EXPORT int
extlua_init(lua_State *L) {
	luaapi_init(L);
	luaL_Reg l[] = {
		{ "ext.nh", luaopen_ext_nh },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	return 1;
}
