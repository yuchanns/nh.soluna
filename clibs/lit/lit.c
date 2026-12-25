#include <lua.h>
#include <lauxlib.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

#include "materialapi.h"
#include "lit.glsl.h"

LUA_API void luaapi_init(lua_State *L);
void materialapi_init(lua_State *L);

#if defined(_WIN32)
#define EXTLUA_EXPORT __declspec(dllexport)
#else
#define EXTLUA_EXPORT __attribute__((visibility("default")))
#endif

#define ENV_PARAM 13
#define CHAR_NRM 14
#define PARAM 15
#define NPARAM 1
#define NENV 8
#define CHAR_FLAG 4
#define TILE 8
#define SCALE2 1024
#define GROUND_TILE 2048
#define GROUND_SOIL 4096
#define GROUND_SIDE 8192
#define GROUND_MASK (GROUND_TILE | GROUND_SOIL | GROUND_SIDE)
#define MAX_MODELS 64
#define MAX_SPRITES 16384
#define MAX_CHAR_SPRITES 4096

struct data {
	uint16_t mode;
	uint16_t flags;
	float z;
	uint16_t a;
	uint16_t b;
};

struct pdata {
	uint16_t mode;
	uint16_t index;
	float v[2];
};

struct inst {
	float pos[4];
	float src[4];
	float rc[4];
	float prm[NPARAM * 4];
	uint32_t mode;
};

struct slice_inst {
	float pos[4];
	uint32_t pack[4];
};

_Static_assert(sizeof(struct slice_inst) == 32, "slice_inst must be 32 bytes");

struct model_info {
	float lo;
	float dz;
	float z_min;
	float z_step;
	uint8_t n;
	uint8_t layers;
	uint8_t dz_q;
	uint8_t kind;
	int16_t oy_q;
};

struct char_nrm_info {
	uint16_t u;
	uint16_t v;
	int16_t ox;
	int16_t oy;
	int16_t tex;
	uint8_t valid;
};

static int gbuf_id = 0;
static float prm[NPARAM * 4];
static float env[NENV * 4] = {
	-0.52f, -0.23f, 0.82f, 0.72f,
	 1.13f,  1.11f, 1.05f, 1.00f,
	 0.95f,  1.00f, 1.12f, 1.05704f,
	 1.04f,  1.04f, 1.03f, 1.02f,
	 0.00f,  0.00f, 0.00f, 0.04f,
	256.0f, 400.0f, 1.00f, 0.00f,
	 0.00f, 1280.0f, 720.0f, 0.00f,
	 1.00f,  0.00f, 0.00f, 0.00f,
};
static int env_dirty = 1;
static struct model_info models[MAX_MODELS];
static int model_n = 0;
static uint8_t sprite_model[MAX_SPRITES];
static uint8_t sprite_layer[MAX_SPRITES];
static struct char_nrm_info char_nrm[MAX_CHAR_SPRITES];

static material_error
submit(const struct material_item *item, void *out) {
	struct inst *p = (struct inst *)out;
	const struct data *d = (const struct data *)item->data;
	if (d->mode == PARAM) {
		memset(p, 0, sizeof(*p));
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < NPARAM * 2) {
			prm[q->index * 2] = q->v[0];
			prm[q->index * 2 + 1] = q->v[1];
		}
		p->mode = 0;
		return NULL;
	}
	if (d->mode == ENV_PARAM) {
		memset(p, 0, sizeof(*p));
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < NENV * 2) {
			env[q->index * 2] = q->v[0];
			env[q->index * 2 + 1] = q->v[1];
			env_dirty = 1;
		}
		p->mode = 0;
		return NULL;
	}
	if (d->mode == CHAR_NRM) {
		memset(p, 0, sizeof(*p));
		int alb = (int)d->a;
		if (alb >= 0 && alb < MAX_CHAR_SPRITES) {
			char_nrm[alb] = (struct char_nrm_info) {
				.u = (uint16_t)(int)item->rect.u,
				.v = (uint16_t)(int)item->rect.v,
				.ox = (int16_t)(int)item->rect.ox,
				.oy = (int16_t)(int)item->rect.oy,
				.tex = (int16_t)item->texture,
				.valid = 1,
			};
		}
		p->mode = 0;
		return NULL;
	}
	if ((d->mode == 1 && (d->flags & GROUND_MASK)) || d->a) {
		p->pos[0] = item->x;
		p->pos[1] = item->y;
		p->pos[2] = (float)d->a;
		p->pos[3] = (float)d->b;
	} else {
		float sc = (d->flags & SCALE2) ? 2.0f : 1.0f;
		p->pos[0] = item->x - item->rect.ox * sc;
		p->pos[1] = item->y - item->rect.oy * sc;
		p->pos[2] = item->rect.w * sc;
		p->pos[3] = item->rect.h * sc;
		if (d->flags & TILE) {
			p->pos[2] *= 0.5f;
			p->pos[3] *= 0.5f;
		}
	}
	p->src[0] = item->rect.u;
	p->src[1] = item->rect.v;
	p->src[2] = d->z;
	p->src[3] = 0.0f;
	if (d->mode == 1 && (d->flags & CHAR_FLAG) && item->sprite >= 0 && item->sprite < MAX_CHAR_SPRITES) {
		const struct char_nrm_info *cn = &char_nrm[item->sprite];
		if (cn->valid && cn->tex == item->texture) {
			int nu = (int)cn->u + ((int)cn->ox - (int)item->rect.ox);
			int nv = (int)cn->v + ((int)cn->oy - (int)item->rect.oy);
			if (nu >= 0 && nv >= 0 && nu < 4096 && nv < 4096) {
				p->src[3] = (float)(nu + nv * 4096 + 1);
			}
		}
	}
	p->rc[0] = item->rect.w;
	p->rc[1] = item->rect.h;
	p->rc[2] = item->rect.ox;
	p->rc[3] = item->rect.oy;
	memcpy(p->prm, prm, sizeof(prm));
	p->mode = (uint32_t)d->mode | ((uint32_t)d->flags << 8);
	return NULL;
}

static material_error
submit_slice(const struct material_item *item, void *out) {
	struct slice_inst *p = (struct slice_inst *)out;
	if (item->sprite < 0 || item->sprite >= MAX_SPRITES || sprite_model[item->sprite] == 0)
		return "Unregistered slice sprite";
	if (item->transform_index < 0 || item->transform_index > 0xffff)
		return "Slice transform index out of range";
	const struct model_info *m = &models[sprite_model[item->sprite] - 1];
	int layer = (int)sprite_layer[item->sprite];
	int tx0 = (int)m->n - (int)item->rect.ox;
	int ty0 = (int)m->n - (int)item->rect.oy;
	if (tx0 < 0 || tx0 > 255 || ty0 < 0 || ty0 > 255)
		return "Slice trim offset out of range";
	uint32_t u = (uint32_t)(uint16_t)(int)item->rect.u;
	uint32_t v = (uint32_t)(uint16_t)(int)item->rect.v;
	uint32_t w = (uint32_t)(uint16_t)(int)item->rect.w;
	uint32_t h_px = (uint32_t)(uint16_t)(int)item->rect.h;
	if (w > 255u || h_px > 255u)
		return "Slice cell dimensions out of range";
	float lf = (float)layer + 0.5f;
	int ln_q = (int)floorf((lf / (float)m->layers) * 255.0f + 0.5f);
	if (ln_q < 0) ln_q = 0;
	else if (ln_q > 255) ln_q = 255;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = m->z_min + lf * m->z_step;
	p->pos[3] = m->lo + lf * m->dz;
	p->pack[0] = u | (v << 16);
	p->pack[1] = w
		| (h_px << 8)
		| ((uint32_t)ln_q << 16)
		| ((uint32_t)m->kind << 24);
	p->pack[2] = (uint32_t)tx0
		| ((uint32_t)ty0 << 8)
		| ((uint32_t)m->n << 16)
		| ((uint32_t)m->dz_q << 24);
	p->pack[3] = (uint32_t)item->transform_index
		| ((uint32_t)(uint16_t)m->oy_q << 16);
	return NULL;
}

static void
pipeline_gbuf(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_gbuf_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_src].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_rc].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_p0].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_mode].format = SG_VERTEXFORMAT_UINT;
	desc->color_count = 1;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = true;
}

static void
pipeline_slices(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_slices_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_slices_pack].format = SG_VERTEXFORMAT_UINT4;
	desc->color_count = 1;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = true;
}

static const struct material_hook hooks_gbuf[] = {
	{ "shader", { .shader = gbuf_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_gbuf } },
	{ "submit", { .submit = submit } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_slices[] = {
	{ "shader", { .shader = slices_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_slices } },
	{ "submit", { .submit = submit_slice } },
	{ NULL, { NULL } },
};

static int
lset_id(lua_State *L) {
	gbuf_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lregister_model(lua_State *L) {
	int n = (int)luaL_checkinteger(L, 1);
	int layers = (int)luaL_checkinteger(L, 2);
	float lo = (float)luaL_checknumber(L, 3);
	float dz = (float)luaL_checknumber(L, 4);
	float z_min = (float)luaL_checknumber(L, 5);
	float z_max = (float)luaL_checknumber(L, 6);
	float oy_px = (float)luaL_checknumber(L, 7);
	int kind = (int)luaL_checkinteger(L, 8);
	if (model_n >= MAX_MODELS)
		return luaL_error(L, "Too many slice models");
	if (n < 1 || n > 255 || layers < 1 || layers > 255)
		return luaL_error(L, "Invalid slice model dimensions");
	if (dz <= 0.0f || z_max <= z_min)
		return luaL_error(L, "Invalid slice step or height range");
	if (kind < 0 || kind > 255)
		return luaL_error(L, "Invalid slice model kind");
	int dz_q = (int)floorf(dz * 64.0f + 0.5f);
	if (dz_q < 1 || dz_q > 255)
		return luaL_error(L, "Slice step out of range");
	int oy_q = (int)floorf(oy_px * 64.0f + 0.5f);
	if (oy_q < -32768 || oy_q > 32767)
		return luaL_error(L, "Slice vertical offset out of range");
	int idx = model_n++;
	models[idx] = (struct model_info) {
		.lo = lo,
		.dz = dz,
		.z_min = z_min,
		.z_step = (z_max - z_min) / (float)layers,
		.n = (uint8_t)n,
		.layers = (uint8_t)layers,
		.dz_q = (uint8_t)dz_q,
		.kind = (uint8_t)kind,
		.oy_q = (int16_t)oy_q,
	};
	lua_pushinteger(L, idx + 1);
	return 1;
}

static int
lbind_view(lua_State *L) {
	int mid = (int)luaL_checkinteger(L, 1);
	luaL_checktype(L, 2, LUA_TTABLE);
	luaL_checktype(L, 3, LUA_TTABLE);
	if (mid < 1 || mid > model_n)
		return luaL_error(L, "Invalid slice model id");
	int layers = (int)models[mid - 1].layers;
	lua_Integer len = luaL_len(L, 2);
	if (len != luaL_len(L, 3))
		return luaL_error(L, "Slice view table length mismatch");
	for (lua_Integer i = 1; i <= len; i++) {
		lua_geti(L, 2, i);
		int spr = (int)luaL_checkinteger(L, -1) - 1;
		lua_pop(L, 1);
		lua_geti(L, 3, i);
		int layer = (int)luaL_checkinteger(L, -1);
		lua_pop(L, 1);
		if (spr < 0 || spr >= MAX_SPRITES || layer < 0 || layer >= layers)
			return luaL_error(L, "Slice sprite or layer out of range");
		if (sprite_model[spr] != 0)
			return luaL_error(L, "Duplicate slice sprite binding");
		sprite_model[spr] = (uint8_t)mid;
		sprite_layer[spr] = (uint8_t)layer;
	}
	return 0;
}

static int
lreset_models(lua_State *L) {
	(void)L;
	model_n = 0;
	memset(sprite_model, 0, sizeof(sprite_model));
	memset(sprite_layer, 0, sizeof(sprite_layer));
	return 0;
}

static int
lpush(lua_State *L) {
	struct data d;
	d.mode = (uint16_t)luaL_checkinteger(L, 1);
	d.flags = (uint16_t)luaL_checkinteger(L, 2);
	d.z = (float)luaL_optnumber(L, 6, 0);
	d.a = (uint16_t)luaL_optinteger(L, 7, 0);
	d.b = (uint16_t)luaL_optinteger(L, 8, 0);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.x = (float)luaL_checknumber(L, 4);
	item.y = (float)luaL_checknumber(L, 5);
	item.sprite = (int)luaL_checkinteger(L, 3) - 1;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lparam(lua_State *L) {
	struct pdata d;
	d.mode = PARAM;
	d.index = (uint16_t)luaL_checkinteger(L, 1);
	d.v[0] = (float)luaL_checknumber(L, 2);
	d.v[1] = (float)luaL_checknumber(L, 3);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 4) - 1;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lenv(lua_State *L) {
	struct pdata d;
	d.mode = ENV_PARAM;
	d.index = (uint16_t)luaL_checkinteger(L, 1);
	d.v[0] = (float)luaL_checknumber(L, 2);
	d.v[1] = (float)luaL_checknumber(L, 3);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 4) - 1;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lbind_char_nrm(lua_State *L) {
	int alb = (int)luaL_checkinteger(L, 1) - 1;
	int nrm = (int)luaL_checkinteger(L, 2) - 1;
	if (alb < 0 || alb >= MAX_CHAR_SPRITES || nrm < 0)
		return luaL_error(L, "Character sprite id out of range");
	struct data d;
	memset(&d, 0, sizeof(d));
	d.mode = CHAR_NRM;
	d.a = (uint16_t)alb;
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = nrm;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lenv_commit(lua_State *L) {
	if (!env_dirty)
		return 0;
	env_dirty = 0;
	lua_pushlightuserdata(L, env);
	lua_pushinteger(L, (lua_Integer)sizeof(env));
	return 2;
}

int
luaopen_ext_material_lit(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "set_id", lset_id },
		{ "register_model", lregister_model },
		{ "bind_view", lbind_view },
		{ "reset_models", lreset_models },
		{ "push", lpush },
		{ "param", lparam },
		{ "env", lenv },
		{ "bind_char_nrm", lbind_char_nrm },
		{ "env_commit", lenv_commit },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	lua_pushinteger(L, sizeof(struct inst));
	lua_setfield(L, -2, "instance_size");
	lua_pushinteger(L, sizeof(struct slice_inst));
	lua_setfield(L, -2, "slice_instance_size");
	lua_pushinteger(L, sizeof(env));
	lua_setfield(L, -2, "env_size");
	material_push_hooks(L, hooks_gbuf);
	lua_setfield(L, -2, "hooks_gbuf");
	material_push_hooks(L, hooks_slices);
	lua_setfield(L, -2, "hooks_slices");
	return 1;
}

EXTLUA_EXPORT int
extlua_init(lua_State *L) {
	luaapi_init(L);
	materialapi_init(L);
	luaL_Reg l[] = {
		{ "ext.material.lit", luaopen_ext_material_lit },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	return 1;
}
