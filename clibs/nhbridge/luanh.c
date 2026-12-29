/* Thin Soluna extlua Lua 5.5 binding for nh_core (nh_runtime.h).
 * Contains ZERO NetHack headers and links only against nh_runtime.h so
 * Soluna's Lua 5.5 extlua trampolines never collide with NetHack's internal Lua 5.4.
 *
 * On native platforms (NH_DYNAMIC_CORE), nh_core.{so,dll} is loaded via dlopen/LoadLibrary
 * and unloaded via dlclose/FreeLibrary on reset() so every session starts with clean NetHack
 * static state. On WebAssembly (__EMSCRIPTEN__), nh_runtime.c restores its static snapshot.
 */
#if !defined(_WIN32) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#include <lua.h>
#include <lauxlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#if defined(_WIN32)
#include <windows.h>
#include <direct.h>
#else
#include <unistd.h>
#if defined(NH_DYNAMIC_CORE)
#include <dlfcn.h>
#endif
#if defined(__APPLE__)
#include <CoreFoundation/CoreFoundation.h>
#endif
#endif

#include "nh_runtime.h"

LUA_API void luaapi_init(lua_State *L);

#if defined(_WIN32)
#define EXTLUA_EXPORT __declspec(dllexport)
#else
#define EXTLUA_EXPORT __attribute__((visibility("default")))
#endif

#ifdef NH_DYNAMIC_CORE
struct nh_core_api {
	int (*start)(const char *, int, const char **, const char *);
	void (*stop)(void);
	void (*shutdown)(void);
	uint64_t (*generation)(void);
	void (*get_snapshot)(struct nhrt_snapshot *);
	int (*copy_step_vis)(uint32_t, uint8_t *);
	int32_t (*visit_modal_text)(int32_t, nhrt_text_line_cb, void *);
	int32_t (*visit_modal_menu)(int32_t, nhrt_menu_item_cb, void *);
	int32_t (*visit_ext_cmds)(nhrt_ext_cmd_cb, void *);
	int32_t (*visit_inventory)(nhrt_inv_cb, void *);
	int32_t (*visit_spells)(nhrt_spell_cb, void *);
	int32_t (*visit_history)(nhrt_history_cb, void *);
	void (*set_restore_history)(int32_t, const struct nhrt_history_item *);
	void (*get_char_sheet)(struct nhrt_char_sheet *);
	int32_t (*visit_vanquished)(nhrt_named_count_cb, void *);
	int32_t (*visit_genocided)(nhrt_str_cb, void *);
	int32_t (*visit_discoveries)(nhrt_named_count_cb, void *);
	void (*inspect_tile)(int32_t, int32_t, struct nhrt_tile_info *);
	void (*get_creation_info)(struct nhrt_creation_info *);
	int32_t (*validate_player_name)(const char *);
	int (*send_key)(int32_t);
	int (*send_pos)(int32_t, int32_t, int32_t);
	int (*send_line)(const char *, int32_t);
	int (*send_menu)(int32_t, int32_t, const int32_t *, const int64_t *);
	int (*send_ext_cmd)(int32_t);
	int (*do_inv_action)(uint32_t, int32_t, int32_t);
	int (*cast_spell)(int32_t);
	int (*do_tile_action)(int32_t, int32_t, int32_t, uint32_t);
	int (*interrupt_occupation)(void);
	int (*set_option_bool)(int32_t, int32_t);
	int (*toggle_pickup_type)(char);
};

#ifdef _WIN32
static HMODULE g_core_handle = NULL;
#else
static void *g_core_handle = NULL;
#endif
static struct nh_core_api g_core;

static void unload_core(void) {
	if (!g_core_handle) return;
	if (g_core.shutdown) {
		g_core.shutdown();
	}
#ifdef _WIN32
	FreeLibrary(g_core_handle);
#else
	dlclose(g_core_handle);
#endif
	g_core_handle = NULL;
	memset(&g_core, 0, sizeof(g_core));
}

static int ensure_core(lua_State *L) {
	if (g_core_handle) return 1;
#ifdef _WIN32
	HMODULE self_mod = NULL;
	if (!GetModuleHandleExA(
			GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
			(LPCSTR)&ensure_core, &self_mod)) {
		return luaL_error(L, "nh_core: failed locating extlua_nh module");
	}
	wchar_t wpath[MAX_PATH + 64];
	DWORD n = GetModuleFileNameW(self_mod, wpath, MAX_PATH);
	if (n == 0 || n >= MAX_PATH) {
		return luaL_error(L, "nh_core: failed reading module path");
	}
	wchar_t *slash = wcsrchr(wpath, L'\\');
	wchar_t *fslash = wcsrchr(wpath, L'/');
	if (fslash && (!slash || fslash > slash)) slash = fslash;
	if (slash) {
		wcscpy(slash + 1, L"nh_core.dll");
	} else {
		wcscpy(wpath, L"nh_core.dll");
	}
	HMODULE h = LoadLibraryW(wpath);
	if (!h) {
		return luaL_error(L, "nh_core: LoadLibraryW failed (err=%lu)", (unsigned long)GetLastError());
	}
#define LOAD_SYM(field, sym) do { \
	*(FARPROC *)&g_core.field = GetProcAddress(h, sym); \
	if (!g_core.field) { FreeLibrary(h); memset(&g_core, 0, sizeof(g_core)); return luaL_error(L, "nh_core: missing symbol %s", sym); } \
} while (0)
#else
	Dl_info info;
	char path[1536];
	if (dladdr((const void *)&ensure_core, &info) && info.dli_fname && info.dli_fname[0]) {
		const char *slash = strrchr(info.dli_fname, '/');
		if (slash) {
			size_t dlen = (size_t)(slash - info.dli_fname + 1);
			if (dlen + 12 >= sizeof(path)) {
				return luaL_error(L, "nh_core: module directory path too long");
			}
			memcpy(path, info.dli_fname, dlen);
			memcpy(path + dlen, "nh_core.so", 11);
		} else {
			snprintf(path, sizeof(path), "nh_core.so");
		}
	} else {
		snprintf(path, sizeof(path), "nh_core.so");
	}
	void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
	if (!h) {
		const char *err = dlerror();
		return luaL_error(L, "nh_core: dlopen(%s) failed: %s", path, err ? err : "unknown");
	}
#define LOAD_SYM(field, sym) do { \
	*(void **)&g_core.field = dlsym(h, sym); \
	if (!g_core.field) { dlclose(h); memset(&g_core, 0, sizeof(g_core)); return luaL_error(L, "nh_core: missing symbol %s", sym); } \
} while (0)
#endif
	LOAD_SYM(start, "nhrt_start");
	LOAD_SYM(stop, "nhrt_stop");
	LOAD_SYM(shutdown, "nhrt_shutdown");
	LOAD_SYM(generation, "nhrt_generation");
	LOAD_SYM(get_snapshot, "nhrt_get_snapshot");
	LOAD_SYM(copy_step_vis, "nhrt_copy_step_vis");
	LOAD_SYM(visit_modal_text, "nhrt_visit_modal_text");
	LOAD_SYM(visit_modal_menu, "nhrt_visit_modal_menu");
	LOAD_SYM(visit_ext_cmds, "nhrt_visit_ext_cmds");
	LOAD_SYM(visit_inventory, "nhrt_visit_inventory");
	LOAD_SYM(visit_spells, "nhrt_visit_spells");
	LOAD_SYM(visit_history, "nhrt_visit_history");
	LOAD_SYM(set_restore_history, "nhrt_set_restore_history");
	LOAD_SYM(get_char_sheet, "nhrt_get_char_sheet");
	LOAD_SYM(visit_vanquished, "nhrt_visit_vanquished");
	LOAD_SYM(visit_genocided, "nhrt_visit_genocided");
	LOAD_SYM(visit_discoveries, "nhrt_visit_discoveries");
	LOAD_SYM(inspect_tile, "nhrt_inspect_tile");
	LOAD_SYM(get_creation_info, "nhrt_get_creation_info");
	LOAD_SYM(validate_player_name, "nhrt_validate_player_name");
	LOAD_SYM(send_key, "nhrt_send_key");
	LOAD_SYM(send_pos, "nhrt_send_pos");
	LOAD_SYM(send_line, "nhrt_send_line");
	LOAD_SYM(send_menu, "nhrt_send_menu");
	LOAD_SYM(send_ext_cmd, "nhrt_send_ext_cmd");
	LOAD_SYM(do_inv_action, "nhrt_do_inv_action");
	LOAD_SYM(cast_spell, "nhrt_cast_spell");
	LOAD_SYM(do_tile_action, "nhrt_do_tile_action");
	LOAD_SYM(interrupt_occupation, "nhrt_interrupt_occupation");
	LOAD_SYM(set_option_bool, "nhrt_set_option_bool");
	LOAD_SYM(toggle_pickup_type, "nhrt_toggle_pickup_type");
#undef LOAD_SYM
	g_core_handle = h;
	return 1;
}

#define CORE_CALL(fn) (g_core.fn)
#else
static int ensure_core(lua_State *L) { (void)L; return 1; }
static void unload_core(void) {
#ifdef __EMSCRIPTEN__
	nhrt_reset();
#else
	nhrt_shutdown();
#endif
}
#define CORE_CALL(fn) (nhrt_##fn)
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

struct lsnap_ud {
	struct nhrt_snapshot snap;
	uint32_t last_step_seq;
	uint32_t last_snap_seq;
	uint32_t overflow_snaps;
	uint8_t last_vis[NHRT_ROWS * NHRT_COLS];
	int last_vis_valid;
};

static int lstart(lua_State *L) {
	ensure_core(L);
	luaL_checktype(L, 1, LUA_TTABLE);
	lua_getfield(L, 1, "dir");
	const char *dir = luaL_optstring(L, -1, ".");
	lua_getfield(L, 1, "options");
	const char *opts = luaL_optstring(L, -1, "");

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
	lua_getfield(L, 1, "hist_meta");
	if (lua_istable(L, -1)) {
		lua_Integer hn = luaL_len(L, -1);
		if (hn > NHRT_MAX_HISTORY) hn = NHRT_MAX_HISTORY;
		if (hn > 0) {
			struct nhrt_history_item *hitems = (struct nhrt_history_item *)calloc((size_t)hn, sizeof(*hitems));
			if (hitems) {
				int32_t valid = 0;
				for (lua_Integer i = 1; i <= hn; i++) {
					lua_geti(L, -1, i);
					if (lua_istable(L, -1)) {
						lua_getfield(L, -1, "m");
						const char *txt = lua_tostring(L, -1);
						lua_pop(L, 1);
						if (txt && txt[0]) {
							lua_getfield(L, -1, "t");
							int32_t turn = lua_isinteger(L, -1) ? (int32_t)lua_tointeger(L, -1) : -1;
							lua_pop(L, 1);
							lua_getfield(L, -1, "f");
							uint32_t flags = lua_isinteger(L, -1) ? (uint32_t)lua_tointeger(L, -1) : 0u;
							lua_pop(L, 1);
							lua_getfield(L, -1, "n");
							const char *cn = lua_isstring(L, -1) ? lua_tostring(L, -1) : NULL;
							lua_pop(L, 1);
							hitems[valid].index = valid;
							hitems[valid].turn = turn;
							hitems[valid].flags = flags;
							hitems[valid].text = txt;
							hitems[valid].custom_names = cn;
							valid++;
						}
					}
					lua_pop(L, 1);
				}
				CORE_CALL(set_restore_history)(valid, valid > 0 ? hitems : NULL);
				free(hitems);
			}
		} else {
			CORE_CALL(set_restore_history)(0, NULL);
		}
	} else {
		CORE_CALL(set_restore_history)(0, NULL);
	}
	lua_pop(L, 1);

	int rc = CORE_CALL(start)(dir, argc, args_buf, opts);
	lua_pop(L, 3);
	lua_pushboolean(L, rc == 0);
	lua_pushinteger(L, rc);
	return 2;
}

static int lstop(lua_State *L) {
	(void)L;
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) return 0;
#endif
	CORE_CALL(stop)();
	return 0;
}

static int lreset(lua_State *L) {
	struct lsnap_ud *ud = (struct lsnap_ud *)lua_touserdata(L, lua_upvalueindex(1));
	unload_core();
	if (ud) {
		memset(ud, 0, sizeof(*ud));
	}
	return 0;
}

static int linit_snapshot(lua_State *L) {
#ifdef __EMSCRIPTEN__
	const char *path = luaL_checkstring(L, 1);
	int rc = nhrt_wasm_capture_snapshot(path);
	lua_pushboolean(L, rc == 0);
	return 1;
#else
	(void)L;
	lua_pushboolean(L, 1);
	return 1;
#endif
}

static int lgeneration(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) {
		lua_pushinteger(L, 0);
		return 1;
	}
#endif
	lua_pushinteger(L, (lua_Integer)CORE_CALL(generation)());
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
	lua_createtable(L, 0, 11);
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
	lua_pushinteger(L, item->max_count);
	lua_setfield(L, -2, "max_count");
	if (item->bill_price > 0) {
		lua_pushinteger(L, item->bill_price);
		lua_setfield(L, -2, "bill_price");
	}
	lua_pushstring(L, item->text);
	lua_setfield(L, -2, "text");
	lua_rawseti(L, ctx->tbl_idx, item->index + 1);
}

static int lsnapshot(lua_State *L) {
	struct lsnap_ud *ud = (struct lsnap_ud *)lua_touserdata(L, lua_upvalueindex(1));
	if (!ud) return luaL_error(L, "snapshot buffer unavailable");
	struct nhrt_snapshot *snap = &ud->snap;
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) {
		memset(snap, 0, sizeof(*snap));
	} else {
		CORE_CALL(get_snapshot)(snap);
	}
#else
	CORE_CALL(get_snapshot)(snap);
#endif

	lua_createtable(L, 0, 20);

	lua_pushinteger(L, (lua_Integer)snap->generation);
	lua_setfield(L, -2, "generation");
	lua_pushboolean(L, snap->running != 0);
	lua_setfield(L, -2, "running");
	lua_pushboolean(L, snap->in_game != 0);
	lua_setfield(L, -2, "in_game");
	lua_pushboolean(L, snap->exited != 0);
	lua_setfield(L, -2, "exited");
	lua_pushboolean(L, snap->exit_saved != 0);
	lua_setfield(L, -2, "saved");
	if (snap->save_file[0]) {
		lua_pushstring(L, snap->save_file);
		lua_setfield(L, -2, "save_file");
	}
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
		lua_pushinteger(L, (lua_Integer)snap->count_prefix);
		lua_setfield(L, -2, "count_prefix");
	}

	/* Prompt descriptor */
	lua_createtable(L, 0, 15);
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
	if (snap->modal_is_bill) {
		lua_pushboolean(L, 1);
		lua_setfield(L, -2, "is_bill");
		lua_pushinteger(L, snap->modal_shop_credit);
		lua_setfield(L, -2, "shop_credit");
	}
	if (snap->modal_is_prevmsg) {
		lua_pushboolean(L, 1);
		lua_setfield(L, -2, "is_prevmsg");
	}

	if (snap->prompt_kind == NHRT_PROMPT_TEXT && snap->prompt_win > 0 && !snap->modal_is_prevmsg) {
		lua_newtable(L);
		struct text_cb_ctx ctx = { L, lua_gettop(L) };
		CORE_CALL(visit_modal_text)(snap->prompt_win, push_text_line_cb, &ctx);
		lua_setfield(L, -2, "lines");
	} else if (snap->prompt_kind == NHRT_PROMPT_MENU && snap->prompt_win > 0) {
		lua_newtable(L);
		struct text_cb_ctx ctx = { L, lua_gettop(L) };
		CORE_CALL(visit_modal_menu)(snap->prompt_win, push_menu_item_cb, &ctx);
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

	/* Messages + rich per-message metadata */
	lua_createtable(L, snap->message_count, 0);
	for (int i = 0; i < snap->message_count; i++) {
		lua_pushstring(L, snap->messages[i]);
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "messages");

	lua_createtable(L, snap->message_count, 0);
	for (int i = 0; i < snap->message_count; i++) {
		int has_cn = snap->msg_custom_names[i][0] != '\0';
		lua_createtable(L, 0, has_cn ? 6 : 5);
		lua_pushinteger(L, (lua_Integer)snap->msg_seqs[i]); lua_setfield(L, -2, "seq");
		lua_pushinteger(L, (lua_Integer)snap->msg_flags[i]); lua_setfield(L, -2, "flags");
		lua_pushinteger(L, snap->msg_x[i]); lua_setfield(L, -2, "x");
		lua_pushinteger(L, snap->msg_y[i]); lua_setfield(L, -2, "y");
		lua_pushinteger(L, snap->msg_turn[i]); lua_setfield(L, -2, "turn");
		if (has_cn) {
			lua_pushstring(L, snap->msg_custom_names[i]); lua_setfield(L, -2, "custom_names");
		}
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "msg_meta");
	lua_pushinteger(L, (lua_Integer)snap->msg_seq); lua_setfield(L, -2, "msg_seq");
	lua_pushinteger(L, (lua_Integer)snap->hist_ver); lua_setfield(L, -2, "hist_ver");
	lua_pushinteger(L, (lua_Integer)snap->option_flags); lua_setfield(L, -2, "option_flags");
	lua_pushstring(L, snap->pickup_types); lua_setfield(L, -2, "pickup_types");
	if (snap->disp_file[0]) {
		lua_pushstring(L, snap->disp_file); lua_setfield(L, -2, "display_file");
	}
	lua_pushboolean(L, snap->in_endgame != 0); lua_setfield(L, -2, "in_endgame");
	if (snap->outrip_seen) {
		lua_createtable(L, 0, 8);
		lua_pushinteger(L, snap->outrip_how); lua_setfield(L, -2, "how");
		lua_pushinteger(L, snap->outrip_year); lua_setfield(L, -2, "year");
		lua_pushinteger(L, snap->outrip_dlevel); lua_setfield(L, -2, "dlevel");
		lua_pushinteger(L, (lua_Integer)snap->outrip_score); lua_setfield(L, -2, "score");
		lua_pushinteger(L, (lua_Integer)snap->outrip_gold); lua_setfield(L, -2, "gold");
		lua_pushstring(L, snap->outrip_killer); lua_setfield(L, -2, "killer");
		lua_pushstring(L, snap->outrip_level_desc); lua_setfield(L, -2, "level_desc");
		lua_setfield(L, -2, "outrip");
	}

	/* Structured read-only world snapshot (when level is active) */
	if (snap->world.ready) {
		const struct nhrt_world *w = &snap->world;
		lua_createtable(L, 0, 16);
		int world_idx = lua_gettop(L);
		lua_pushboolean(L, 1);
		lua_setfield(L, world_idx, "ready");
		lua_pushboolean(L, (w->hero_flags & NHRT_HFLAG_TUTORIAL) != 0);
		lua_setfield(L, world_idx, "tutorial");
		lua_pushinteger(L, (lua_Integer)w->terrain_ver);
		lua_setfield(L, world_idx, "terrain_ver");
		lua_pushinteger(L, (lua_Integer)w->vis_ver);
		lua_setfield(L, world_idx, "vis_ver");
		lua_pushinteger(L, (lua_Integer)w->inv_ver);
		lua_setfield(L, world_idx, "inv_ver");
		lua_pushinteger(L, (lua_Integer)w->spell_ver);
		lua_setfield(L, world_idx, "spell_ver");
		lua_pushinteger(L, (lua_Integer)w->sheet_ver);
		lua_setfield(L, world_idx, "sheet_ver");
		lua_pushinteger(L, (lua_Integer)w->level_seed);
		lua_setfield(L, world_idx, "seed");
		lua_pushinteger(L, (lua_Integer)w->dnum);
		lua_setfield(L, world_idx, "dnum");
		lua_pushinteger(L, (lua_Integer)w->dlevel);
		lua_setfield(L, world_idx, "dlevel");
		lua_pushstring(L, w->level_desc);
		lua_setfield(L, world_idx, "level_desc");
		lua_pushinteger(L, w->cal_hour);
		lua_setfield(L, world_idx, "cal_hour");
		lua_pushinteger(L, w->cal_min);
		lua_setfield(L, world_idx, "cal_min");
		if (w->named_mons[0]) {
			lua_pushstring(L, w->named_mons);
			lua_setfield(L, world_idx, "named_mons");
		}

		/* Hero state */
		lua_createtable(L, 0, 36);
		int hero_idx = lua_gettop(L);
		int step_vis_idx = 0;
		int last_str_idx = 0;
		uint32_t step_vis_delta = 0;
		const uint8_t *last_emitted_vis = NULL;
		lua_pushinteger(L, w->hero_x); lua_setfield(L, hero_idx, "x");
		lua_pushinteger(L, w->hero_y); lua_setfield(L, hero_idx, "y");
		lua_pushinteger(L, w->hp); lua_setfield(L, hero_idx, "hp");
		lua_pushinteger(L, w->hpmax); lua_setfield(L, hero_idx, "hpmax");
		lua_pushinteger(L, w->pw); lua_setfield(L, hero_idx, "pw");
		lua_pushinteger(L, w->pwmax); lua_setfield(L, hero_idx, "pwmax");
		lua_pushinteger(L, w->ac); lua_setfield(L, hero_idx, "ac");
		lua_pushinteger(L, w->xl); lua_setfield(L, hero_idx, "xl");
		lua_pushinteger(L, w->gold); lua_setfield(L, hero_idx, "gold");
		lua_pushinteger(L, w->moves); lua_setfield(L, hero_idx, "moves");
		lua_pushinteger(L, w->hungry); lua_setfield(L, hero_idx, "hungry");
		lua_pushinteger(L, w->encumb); lua_setfield(L, hero_idx, "encumb");
		lua_pushinteger(L, w->carry_wt); lua_setfield(L, hero_idx, "carry_wt");
		lua_pushinteger(L, w->carry_max); lua_setfield(L, hero_idx, "carry_max");
		lua_pushinteger(L, w->exp); lua_setfield(L, hero_idx, "exp");
		lua_pushinteger(L, w->score); lua_setfield(L, hero_idx, "score");
		lua_pushinteger(L, w->align); lua_setfield(L, hero_idx, "align");
		lua_pushinteger(L, (lua_Integer)w->hero_flags); lua_setfield(L, hero_idx, "flags");
		lua_pushinteger(L, (lua_Integer)w->cond_mask); lua_setfield(L, hero_idx, "cond_mask");
		lua_pushinteger(L, (lua_Integer)w->state_flags); lua_setfield(L, hero_idx, "state_flags");
		lua_pushstring(L, w->role_code); lua_setfield(L, hero_idx, "role_code");
		lua_pushstring(L, w->main_wep); lua_setfield(L, hero_idx, "main_wep");
		lua_pushstring(L, w->swap_wep); lua_setfield(L, hero_idx, "swap_wep");
		lua_pushstring(L, w->occ_text); lua_setfield(L, hero_idx, "occ_text");
		if (w->poly_name[0]) { lua_pushstring(L, w->poly_name); lua_setfield(L, hero_idx, "poly_name"); }
		if (w->steed_name[0]) {
			lua_pushstring(L, w->steed_name); lua_setfield(L, hero_idx, "steed_name");
			lua_pushinteger(L, w->steed_hp); lua_setfield(L, hero_idx, "steed_hp");
			lua_pushinteger(L, w->steed_hpmax); lua_setfield(L, hero_idx, "steed_hpmax");
		}
		if (w->stuck_name[0]) { lua_pushstring(L, w->stuck_name); lua_setfield(L, hero_idx, "stuck_name"); }
		lua_pushinteger(L, w->underfoot_kind); lua_setfield(L, hero_idx, "uf_kind");
		lua_pushinteger(L, w->underfoot_count); lua_setfield(L, hero_idx, "uf_count");
		lua_pushstring(L, w->underfoot_label); lua_setfield(L, hero_idx, "uf_label");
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
				lua_setfield(L, hero_idx, "steps");

				uint8_t step_vis_buf[NHRT_ROWS * NHRT_COLS];
				const uint8_t *prev_vis = ud->last_vis_valid ? ud->last_vis : NULL;
				int vis_i = 1;
				for (uint32_t seq = ud->last_step_seq + 1; seq < w->hero_step_seq; seq++) {
					if (CORE_CALL(copy_step_vis)(seq, step_vis_buf)) {
						if (!prev_vis || memcmp(step_vis_buf, prev_vis, sizeof(step_vis_buf)) != 0) {
							if (!step_vis_idx) {
								lua_createtable(L, (int)delta, 0);
								step_vis_idx = lua_gettop(L);
							}
							const char *s = lua_pushlstring(L, (const char *)step_vis_buf, sizeof(step_vis_buf));
							lua_pushvalue(L, -1);
							lua_rawseti(L, step_vis_idx, vis_i);
							if (last_str_idx) {
								lua_replace(L, last_str_idx);
							} else {
								last_str_idx = lua_gettop(L);
							}
							prev_vis = (const uint8_t *)s;
						}
					}
					vis_i++;
				}
				if (step_vis_idx) {
					last_emitted_vis = prev_vis;
					step_vis_delta = delta;
					lua_pushvalue(L, step_vis_idx);
					lua_setfield(L, hero_idx, "step_vis");
				}
			}
			ud->last_step_seq = w->hero_step_seq;
		}
		lua_pushinteger(L, (lua_Integer)(w->hero_snap_seq + ud->overflow_snaps));
		lua_setfield(L, hero_idx, "snap_seq");
		lua_pushvalue(L, hero_idx);
		lua_setfield(L, world_idx, "hero");

		/* Flat 1680-int packed terrain & visibility arrays (1-indexed: y * 80 + x + 1) */
		lua_createtable(L, NHRT_ROWS * NHRT_COLS, 0);
		int terr_idx = lua_gettop(L);
		lua_createtable(L, NHRT_ROWS * NHRT_COLS, 0);
		int vis_idx = lua_gettop(L);
		int idx = 1;
		for (int y = 0; y < NHRT_ROWS; y++) {
			for (int x = 0; x < NHRT_COLS; x++) {
				const struct nhrt_world_cell *wc = &w->cells[y][x];
				lua_Integer packed = ((lua_Integer)wc->terrain)
					| (((lua_Integer)wc->orient) << 8)
					| (((lua_Integer)(uint8_t)(wc->room + 1)) << 16)
					| (((lua_Integer)wc->flags) << 24);
				lua_pushinteger(L, packed);
				lua_rawseti(L, terr_idx, idx);
				lua_pushinteger(L, (lua_Integer)wc->vis);
				lua_rawseti(L, vis_idx, idx);
				ud->last_vis[idx - 1] = wc->vis;
				idx++;
			}
		}
		ud->last_vis_valid = 1;
		if (step_vis_idx && memcmp(ud->last_vis, last_emitted_vis, sizeof(ud->last_vis)) != 0) {
			lua_pushvalue(L, vis_idx);
			lua_rawseti(L, step_vis_idx, (lua_Integer)step_vis_delta);
		}
		lua_pushvalue(L, vis_idx);
		lua_setfield(L, world_idx, "vis");
		lua_pushvalue(L, terr_idx);
		lua_setfield(L, world_idx, "terrain");
		lua_settop(L, world_idx);

		/* Visible/remembered entities (monsters, pets, NPCs, items, traps) */
		lua_createtable(L, w->entity_count, 0);
		for (int i = 0; i < w->entity_count; i++) {
			const struct nhrt_entity *e = &w->entities[i];
			lua_createtable(L, 0, 8);
			lua_pushinteger(L, e->x); lua_setfield(L, -2, "x");
			lua_pushinteger(L, e->y); lua_setfield(L, -2, "y");
			lua_pushinteger(L, e->kind); lua_setfield(L, -2, "kind");
			lua_pushinteger(L, e->ch); lua_setfield(L, -2, "ch");
			lua_pushinteger(L, e->color); lua_setfield(L, -2, "color");
			lua_pushinteger(L, e->oclass); lua_setfield(L, -2, "oclass");
			lua_pushinteger(L, e->flags); lua_setfield(L, -2, "flags");
			lua_pushinteger(L, e->count); lua_setfield(L, -2, "count");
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
	ensure_core(L);
	lua_newtable(L);
	struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
	CORE_CALL(visit_ext_cmds)(push_ext_cmd_cb, &ctx);
	return 1;
}

static int lcreation_info(lua_State *L) {
	ensure_core(L);
	struct nhrt_creation_info info;
	CORE_CALL(get_creation_info)(&info);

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

static int lvalidate_name(lua_State *L) {
	ensure_core(L);
	const char *name = luaL_optstring(L, 1, "");
	int32_t st = CORE_CALL(validate_player_name)(name);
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

static int lremove_dir(lua_State *L) {
	const char *path = luaL_checkstring(L, 1);
	int ok = 0;
#ifdef _WIN32
	int wlen = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
	if (wlen > 0) {
		wchar_t *wpath = (wchar_t *)malloc((size_t)wlen * sizeof(wchar_t));
		if (wpath) {
			if (MultiByteToWideChar(CP_UTF8, 0, path, -1, wpath, wlen) > 0) {
				ok = (_wrmdir(wpath) == 0);
			}
			free(wpath);
		}
	}
#else
	ok = (rmdir(path) == 0);
#endif
	lua_pushboolean(L, ok);
	return 1;
}

static int lsend_key(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	int32_t key = (int32_t)luaL_checkinteger(L, 1);
	lua_pushboolean(L, CORE_CALL(send_key)(key) > 0);
	return 1;
}

static int lsend_pos(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	int32_t x = (int32_t)luaL_checkinteger(L, 1);
	int32_t y = (int32_t)luaL_checkinteger(L, 2);
	int32_t mod = (int32_t)luaL_optinteger(L, 3, 1);
	lua_pushboolean(L, CORE_CALL(send_pos)(x, y, mod) > 0);
	return 1;
}

static int lsend_line(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	if (lua_isnoneornil(L, 1)) {
		lua_pushboolean(L, CORE_CALL(send_line)(NULL, 1) > 0);
		return 1;
	}
	const char *s = luaL_checkstring(L, 1);
	lua_pushboolean(L, CORE_CALL(send_line)(s, 0) > 0);
	return 1;
}

static int lsend_menu(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	if (lua_isnoneornil(L, 1)) {
		lua_pushboolean(L, CORE_CALL(send_menu)(1, 0, NULL, NULL) > 0);
		return 1;
	}
	luaL_checktype(L, 1, LUA_TTABLE);
	lua_Integer n = luaL_len(L, 1);
	if (n <= 0) {
		lua_pushboolean(L, CORE_CALL(send_menu)(0, 0, NULL, NULL) > 0);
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
	int rc = CORE_CALL(send_menu)(0, out_n, indices, counts);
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
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	int32_t idx = (int32_t)luaL_optinteger(L, 1, -1);
	lua_pushboolean(L, CORE_CALL(send_ext_cmd)(idx) > 0);
	return 1;
}

static void push_inv_item_cb(const struct nhrt_inv_item *it, void *ud) {
	struct ext_cb_ctx *ctx = (struct ext_cb_ctx *)ud;
	lua_State *L = ctx->L;
	ctx->count++;
	lua_createtable(L, 0, 20);
	lua_pushinteger(L, (lua_Integer)it->o_id); lua_setfield(L, -2, "o_id");
	if (it->invlet) lua_pushlstring(L, &it->invlet, 1); else lua_pushliteral(L, "");
	lua_setfield(L, -2, "letter");
	lua_pushinteger(L, it->oclass); lua_setfield(L, -2, "oclass");
	lua_pushinteger(L, it->armcat); lua_setfield(L, -2, "armcat");
	lua_pushinteger(L, it->color); lua_setfield(L, -2, "color");
	lua_pushinteger(L, it->otyp); lua_setfield(L, -2, "otyp");
	lua_pushinteger(L, it->spe); lua_setfield(L, -2, "spe");
	lua_pushinteger(L, it->quan); lua_setfield(L, -2, "quan");
	lua_pushinteger(L, it->buc); lua_setfield(L, -2, "buc");
	lua_pushboolean(L, it->known != 0); lua_setfield(L, -2, "known");
	lua_pushboolean(L, it->dknown != 0); lua_setfield(L, -2, "dknown");
	lua_pushboolean(L, it->bknown != 0); lua_setfield(L, -2, "bknown");
	lua_pushinteger(L, it->erode1); lua_setfield(L, -2, "erode1");
	lua_pushinteger(L, it->erode2); lua_setfield(L, -2, "erode2");
	lua_pushinteger(L, it->flags); lua_setfield(L, -2, "flags");
	lua_pushinteger(L, it->recharged); lua_setfield(L, -2, "recharged");
	lua_pushinteger(L, it->contained_count); lua_setfield(L, -2, "contained_count");
	lua_pushinteger(L, it->weight); lua_setfield(L, -2, "weight");
	lua_pushinteger(L, (lua_Integer)it->worn_mask); lua_setfield(L, -2, "worn_mask");
	lua_pushinteger(L, (lua_Integer)it->actions_mask); lua_setfield(L, -2, "actions_mask");
	lua_pushstring(L, it->name); lua_setfield(L, -2, "name");
	lua_pushstring(L, it->raw_base); lua_setfield(L, -2, "raw_base");
	lua_rawseti(L, ctx->tbl_idx, ctx->count);
}

static int linventory(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_newtable(L); return 1; }
#endif
	lua_newtable(L);
	struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
	CORE_CALL(visit_inventory)(push_inv_item_cb, &ctx);
	return 1;
}

static void push_spell_cb(const struct nhrt_spell_info *sp, void *ud) {
	struct ext_cb_ctx *ctx = (struct ext_cb_ctx *)ud;
	lua_State *L = ctx->L;
	ctx->count++;
	lua_createtable(L, 0, 11);
	lua_pushinteger(L, sp->idx); lua_setfield(L, -2, "idx");
	lua_pushinteger(L, sp->sp_id); lua_setfield(L, -2, "sp_id");
	lua_pushlstring(L, &sp->letter, 1); lua_setfield(L, -2, "letter");
	lua_pushinteger(L, sp->level); lua_setfield(L, -2, "level");
	lua_pushinteger(L, sp->cost); lua_setfield(L, -2, "cost");
	lua_pushinteger(L, sp->fail_pct); lua_setfield(L, -2, "fail_pct");
	lua_pushinteger(L, sp->dir_type); lua_setfield(L, -2, "dir_type");
	lua_pushinteger(L, sp->school); lua_setfield(L, -2, "school");
	lua_pushinteger(L, sp->know); lua_setfield(L, -2, "know");
	lua_pushstring(L, sp->name); lua_setfield(L, -2, "name");
	lua_rawseti(L, ctx->tbl_idx, ctx->count);
}

static int lspells(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_newtable(L); return 1; }
#endif
	lua_newtable(L);
	struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
	CORE_CALL(visit_spells)(push_spell_cb, &ctx);
	return 1;
}

static void push_history_cb(const struct nhrt_history_item *h, void *ud) {
	struct ext_cb_ctx *ctx = (struct ext_cb_ctx *)ud;
	lua_State *L = ctx->L;
	ctx->count++;
	int has_cn = (h->custom_names != NULL && h->custom_names[0] != '\0');
	lua_createtable(L, 0, has_cn ? 4 : 3);
	lua_pushinteger(L, h->turn); lua_setfield(L, -2, "turn");
	lua_pushinteger(L, (lua_Integer)h->flags); lua_setfield(L, -2, "flags");
	lua_pushstring(L, h->text); lua_setfield(L, -2, "text");
	if (has_cn) {
		lua_pushstring(L, h->custom_names); lua_setfield(L, -2, "custom_names");
	}
	lua_rawseti(L, ctx->tbl_idx, ctx->count);
}

static int lhistory(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_newtable(L); return 1; }
#endif
	lua_newtable(L);
	struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
	CORE_CALL(visit_history)(push_history_cb, &ctx);
	return 1;
}

static void push_vanq_cb(const struct nhrt_named_count *v, void *ud) {
	struct ext_cb_ctx *ctx = (struct ext_cb_ctx *)ud;
	lua_State *L = ctx->L;
	ctx->count++;
	lua_createtable(L, 0, 3);
	lua_pushinteger(L, v->count); lua_setfield(L, -2, "count");
	lua_pushboolean(L, v->flags != 0); lua_setfield(L, -2, "genocided");
	lua_pushstring(L, v->name); lua_setfield(L, -2, "name");
	lua_rawseti(L, ctx->tbl_idx, ctx->count);
}

static void push_geno_cb(const char *s, void *ud) {
	struct ext_cb_ctx *ctx = (struct ext_cb_ctx *)ud;
	lua_State *L = ctx->L;
	ctx->count++;
	lua_pushstring(L, s);
	lua_rawseti(L, ctx->tbl_idx, ctx->count);
}

static void push_disc_cb(const struct nhrt_named_count *d, void *ud) {
	struct ext_cb_ctx *ctx = (struct ext_cb_ctx *)ud;
	lua_State *L = ctx->L;
	ctx->count++;
	lua_createtable(L, 0, 3);
	lua_pushinteger(L, d->count); lua_setfield(L, -2, "oclass");
	lua_pushboolean(L, d->flags != 0); lua_setfield(L, -2, "known");
	lua_pushstring(L, d->name); lua_setfield(L, -2, "name");
	lua_rawseti(L, ctx->tbl_idx, ctx->count);
}

static int lchar_sheet(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushnil(L); return 1; }
#endif
	struct nhrt_char_sheet *cs = (struct nhrt_char_sheet *)calloc(1, sizeof(*cs));
	if (!cs) return luaL_error(L, "out of memory");
	CORE_CALL(get_char_sheet)(cs);
	if (!cs->ready) {
		free(cs);
		lua_pushnil(L);
		return 1;
	}
	lua_createtable(L, 0, 22);
	lua_createtable(L, 6, 0);
	for (int i = 0; i < 6; i++) { lua_pushinteger(L, cs->stats[i]); lua_rawseti(L, -2, i + 1); }
	lua_setfield(L, -2, "stats");
	lua_createtable(L, 6, 0);
	for (int i = 0; i < 6; i++) { lua_pushinteger(L, cs->stats_max[i]); lua_rawseti(L, -2, i + 1); }
	lua_setfield(L, -2, "stats_max");
	lua_pushinteger(L, cs->str_ex); lua_setfield(L, -2, "str_ex");
	lua_pushinteger(L, cs->hp); lua_setfield(L, -2, "hp");
	lua_pushinteger(L, cs->hpmax); lua_setfield(L, -2, "hpmax");
	lua_pushinteger(L, cs->pw); lua_setfield(L, -2, "pw");
	lua_pushinteger(L, cs->pwmax); lua_setfield(L, -2, "pwmax");
	lua_pushinteger(L, cs->ac); lua_setfield(L, -2, "ac");
	lua_pushinteger(L, cs->xl); lua_setfield(L, -2, "xl");
	lua_pushinteger(L, cs->exp); lua_setfield(L, -2, "exp");
	lua_pushinteger(L, cs->score); lua_setfield(L, -2, "score");
	lua_pushinteger(L, cs->gold); lua_setfield(L, -2, "gold");
	lua_pushinteger(L, cs->align); lua_setfield(L, -2, "align");
	lua_pushinteger(L, cs->align_record); lua_setfield(L, -2, "align_record");
	lua_pushinteger(L, cs->luck); lua_setfield(L, -2, "luck");
	lua_pushinteger(L, cs->moves); lua_setfield(L, -2, "moves");
	lua_pushinteger(L, (lua_Integer)cs->resists_mask); lua_setfield(L, -2, "resists_mask");
	lua_pushinteger(L, (lua_Integer)cs->conducts_mask); lua_setfield(L, -2, "conducts_mask");
	lua_pushinteger(L, cs->can_enhance_count); lua_setfield(L, -2, "can_enhance_count");
	lua_pushinteger(L, cs->total_vanquished); lua_setfield(L, -2, "total_vanquished");

	lua_createtable(L, cs->skill_count, 0);
	for (int i = 0; i < cs->skill_count; i++) {
		lua_createtable(L, 0, 5);
		lua_pushinteger(L, cs->skills[i].skill_id); lua_setfield(L, -2, "id");
		lua_pushinteger(L, cs->skills[i].level); lua_setfield(L, -2, "level");
		lua_pushinteger(L, cs->skills[i].max_level); lua_setfield(L, -2, "max_level");
		lua_pushboolean(L, cs->skills[i].can_advance != 0); lua_setfield(L, -2, "can_advance");
		lua_pushstring(L, cs->skills[i].name); lua_setfield(L, -2, "name");
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "skills");

	lua_createtable(L, cs->vanq_count, 0);
	{
		struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
		CORE_CALL(visit_vanquished)(push_vanq_cb, &ctx);
	}
	lua_setfield(L, -2, "vanquished");

	lua_createtable(L, cs->geno_count, 0);
	{
		struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
		CORE_CALL(visit_genocided)(push_geno_cb, &ctx);
	}
	lua_setfield(L, -2, "genocided");

	lua_createtable(L, cs->disc_count, 0);
	{
		struct ext_cb_ctx ctx = { L, lua_gettop(L), 0 };
		CORE_CALL(visit_discoveries)(push_disc_cb, &ctx);
	}
	lua_setfield(L, -2, "discoveries");
	free(cs);
	return 1;
}

static int linspect_tile(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushnil(L); return 1; }
#endif
	int32_t x = (int32_t)luaL_checkinteger(L, 1);
	int32_t y = (int32_t)luaL_checkinteger(L, 2);
	struct nhrt_tile_info ti;
	CORE_CALL(inspect_tile)(x, y, &ti);
	if (!ti.valid) { lua_pushnil(L); return 1; }
	lua_createtable(L, 0, 18);
	lua_pushinteger(L, ti.x); lua_setfield(L, -2, "x");
	lua_pushinteger(L, ti.y); lua_setfield(L, -2, "y");
	lua_pushinteger(L, ti.vis); lua_setfield(L, -2, "vis");
	lua_pushinteger(L, ti.terrain); lua_setfield(L, -2, "terrain");
	lua_pushinteger(L, ti.door_state); lua_setfield(L, -2, "door_state");
	lua_pushboolean(L, ti.trap_known != 0); lua_setfield(L, -2, "trap_known");
	if (ti.trap_known) { lua_pushstring(L, ti.trap_name); lua_setfield(L, -2, "trap_name"); }
	lua_pushboolean(L, ti.has_mon != 0); lua_setfield(L, -2, "has_mon");
	if (ti.has_mon) {
		lua_pushstring(L, ti.mon_name); lua_setfield(L, -2, "mon_name");
		lua_pushboolean(L, ti.mon_peaceful != 0); lua_setfield(L, -2, "mon_peaceful");
		lua_pushboolean(L, ti.mon_tame != 0); lua_setfield(L, -2, "mon_tame");
		lua_pushboolean(L, ti.mon_shk != 0); lua_setfield(L, -2, "mon_shk");
		lua_pushboolean(L, ti.mon_priest != 0); lua_setfield(L, -2, "mon_priest");
		lua_pushboolean(L, ti.mon_can_ride != 0); lua_setfield(L, -2, "mon_can_ride");
		lua_pushinteger(L, ti.mon_hp); lua_setfield(L, -2, "mon_hp");
		lua_pushinteger(L, ti.mon_hpmax); lua_setfield(L, -2, "mon_hpmax");
	}
	lua_pushboolean(L, ti.has_container != 0); lua_setfield(L, -2, "has_container");
	lua_pushinteger(L, ti.box_state); lua_setfield(L, -2, "box_state");
	lua_pushboolean(L, ti.has_key_tool != 0); lua_setfield(L, -2, "has_key_tool");
	lua_pushboolean(L, ti.key_can_lock != 0); lua_setfield(L, -2, "key_can_lock");
	lua_pushinteger(L, (lua_Integer)ti.key_o_id); lua_setfield(L, -2, "key_o_id");
	lua_pushinteger(L, ti.obj_total); lua_setfield(L, -2, "obj_total");
	lua_createtable(L, ti.obj_shown, 0);
	for (int i = 0; i < ti.obj_shown; i++) {
		lua_createtable(L, 0, 3);
		lua_pushstring(L, ti.obj_names[i]); lua_setfield(L, -2, "name");
		lua_pushinteger(L, ti.obj_counts[i]); lua_setfield(L, -2, "count");
		lua_pushinteger(L, ti.obj_classes[i]); lua_setfield(L, -2, "oclass");
		lua_rawseti(L, -2, i + 1);
	}
	lua_setfield(L, -2, "objs");
	return 1;
}

static int ldo_inv_action(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	uint32_t oid = (uint32_t)luaL_checkinteger(L, 1);
	int32_t act = (int32_t)luaL_checkinteger(L, 2);
	int32_t cnt = (int32_t)luaL_optinteger(L, 3, 0);
	lua_pushboolean(L, CORE_CALL(do_inv_action)(oid, act, cnt) > 0);
	return 1;
}

static int lcast_spell(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	int32_t idx = (int32_t)luaL_checkinteger(L, 1);
	lua_pushboolean(L, CORE_CALL(cast_spell)(idx) > 0);
	return 1;
}

static int ldo_tile_action(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	int32_t x = (int32_t)luaL_checkinteger(L, 1);
	int32_t y = (int32_t)luaL_checkinteger(L, 2);
	int32_t act = (int32_t)luaL_checkinteger(L, 3);
	uint32_t oid = (uint32_t)luaL_optinteger(L, 4, 0);
	lua_pushboolean(L, CORE_CALL(do_tile_action)(x, y, act, oid) > 0);
	return 1;
}

static int linterrupt_occupation(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	lua_pushboolean(L, CORE_CALL(interrupt_occupation)() > 0);
	return 1;
}

static int lset_option_bool(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	int32_t id = (int32_t)luaL_checkinteger(L, 1);
	int32_t val = lua_toboolean(L, 2);
	lua_pushboolean(L, CORE_CALL(set_option_bool)(id, val) > 0);
	return 1;
}

static int ltoggle_pickup_type(lua_State *L) {
#ifdef NH_DYNAMIC_CORE
	if (!g_core_handle) { lua_pushboolean(L, 0); return 1; }
#endif
	char ch = '\0';
	if (lua_isinteger(L, 1)) {
		ch = (char)lua_tointeger(L, 1);
	} else {
		const char *s = luaL_checkstring(L, 1);
		ch = s[0];
	}
	lua_pushboolean(L, ch != '\0' && CORE_CALL(toggle_pickup_type)(ch) > 0);
	return 1;
}

static int luaopen_ext_nh(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "start", lstart },
		{ "stop", lstop },
		{ "init_snapshot", linit_snapshot },
		{ "generation", lgeneration },
		{ "ext_cmds", lext_cmds },
		{ "inventory", linventory },
		{ "spells", lspells },
		{ "history", lhistory },
		{ "char_sheet", lchar_sheet },
		{ "inspect_tile", linspect_tile },
		{ "creation_info", lcreation_info },
		{ "validate_name", lvalidate_name },
		{ "remove_dir", lremove_dir },
		{ "system_locale", lsystem_locale },
		{ "send_key", lsend_key },
		{ "send_pos", lsend_pos },
		{ "send_line", lsend_line },
		{ "send_menu", lsend_menu },
		{ "send_ext_cmd", lsend_ext_cmd },
		{ "do_inv_action", ldo_inv_action },
		{ "cast_spell", lcast_spell },
		{ "do_tile_action", ldo_tile_action },
		{ "interrupt_occupation", linterrupt_occupation },
		{ "set_option_bool", lset_option_bool },
		{ "toggle_pickup_type", ltoggle_pickup_type },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	void *snap_ud = lua_newuserdatauv(L, sizeof(struct lsnap_ud), 0);
	memset(snap_ud, 0, sizeof(struct lsnap_ud));
	lua_pushvalue(L, -1);
	lua_pushcclosure(L, lsnapshot, 1);
	lua_setfield(L, -3, "snapshot");
	lua_pushcclosure(L, lreset, 1);
	lua_setfield(L, -2, "reset");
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
