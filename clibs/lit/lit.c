#include <lua.h>
#include <lauxlib.h>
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

#define PARAM 15
#define NPARAM 8
#define TILE 8
#define SCALE2 1024
#define GROUND_TILE 2048
#define GROUND_SOIL 4096
#define GROUND_SIDE 8192
#define GROUND_MASK (GROUND_TILE | GROUND_SOIL | GROUND_SIDE)
#define FOG_CELL 14
#define MAX_MODELS 128
#define MAX_SPRITES 16384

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
	float src[4];
	float off[4];
	float f6[4];
	uint32_t mode;
};

struct model_info {
	int base;
	int count;
	float z;
	float inv_scale;
	uint32_t flags;
};

static int ids[6];
static int flush_sprite = -1;
static float prm[NPARAM * 4];
static struct model_info models[MAX_MODELS];
static int model_n = 0;
static uint8_t sprite_model[MAX_SPRITES];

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
	if (d->mode == FOG_CELL || (d->mode == 1 && (d->flags & GROUND_MASK)) || d->a) {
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
	if (flush_sprite >= 0 && item->sprite == flush_sprite) {
		memset(p, 0, sizeof(*p));
		return NULL;
	}
	if (item->sprite < 0 || item->sprite >= MAX_SPRITES || sprite_model[item->sprite] == 0)
		return "Unregistered slice sprite";
	if (item->texture < 0 || item->texture > 1)
		return "Slice texture out of range";
	const struct model_info *m = &models[sprite_model[item->sprite] - 1];
	int layer = item->sprite - m->base;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = (float)item->transform_index;
	p->pos[3] = (m->z + (float)layer + 0.5f) * m->inv_scale;
	p->src[0] = item->rect.u;
	p->src[1] = item->rect.v;
	p->src[2] = item->rect.w * 0.5f;
	p->src[3] = item->rect.h;
	p->off[0] = item->rect.ox * 0.5f;
	p->off[1] = item->rect.oy;
	p->off[2] = m->inv_scale;
	p->off[3] = m->z;
	p->f6[0] = prm[6 * 4 + 0];
	p->f6[1] = prm[6 * 4 + 1];
	p->f6[2] = prm[6 * 4 + 2];
	p->f6[3] = prm[5 * 4 + 0];
	p->mode = m->flags | ((uint32_t)layer << 16) | ((uint32_t)(item->texture & 1) << 31);
	return NULL;
}

static void
layout(sg_pipeline_desc *desc) {
	int i;
	desc->layout.attrs[ATTR_lit_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_lit_src].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_lit_rc].format = SG_VERTEXFORMAT_FLOAT4;
	for (i = 0; i < NPARAM; i++)
		desc->layout.attrs[ATTR_lit_p0 + i].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_lit_mode].format = SG_VERTEXFORMAT_UINT;
}

static void
pipeline_put(sg_pipeline_desc *desc) {
	layout(desc);
}

static void
pipeline_max(sg_pipeline_desc *desc) {
	layout(desc);
	desc->colors[0].blend = (sg_blend_state) {
		.enabled = true,
		.src_factor_rgb = SG_BLENDFACTOR_ONE,
		.dst_factor_rgb = SG_BLENDFACTOR_ONE,
		.op_rgb = SG_BLENDOP_MAX,
		.src_factor_alpha = SG_BLENDFACTOR_ONE,
		.dst_factor_alpha = SG_BLENDFACTOR_ONE,
		.op_alpha = SG_BLENDOP_MAX,
	};
}

static void
pipeline_add(sg_pipeline_desc *desc) {
	layout(desc);
	desc->colors[0].blend = (sg_blend_state) {
		.enabled = true,
		.src_factor_rgb = SG_BLENDFACTOR_ONE,
		.dst_factor_rgb = SG_BLENDFACTOR_ONE,
		.src_factor_alpha = SG_BLENDFACTOR_ONE,
		.dst_factor_alpha = SG_BLENDFACTOR_ONE,
	};
}

static void
pipeline_gbuf(sg_pipeline_desc *desc) {
	layout(desc);
	desc->color_count = 4;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = true;
}

static void
pipeline_gnrm(sg_pipeline_desc *desc) {
	int i;
	layout(desc);
	desc->color_count = 4;
	for (i = 0; i < 4; i++)
		desc->colors[i].write_mask = (i == 2) ? SG_COLORMASK_RGBA : SG_COLORMASK_NONE;
	desc->depth.compare = SG_COMPAREFUNC_EQUAL;
}

static void
pipeline_slices(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_slices_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_slices_src].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_slices_off].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_slices_f6].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_slices_mode].format = SG_VERTEXFORMAT_UINT;
	desc->color_count = 4;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = true;
}

static const struct material_hook hooks_put[] = {
	{ "shader", { .shader = lit_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_put } },
	{ "submit", { .submit = submit } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_max[] = {
	{ "shader", { .shader = lit_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_max } },
	{ "submit", { .submit = submit } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_add[] = {
	{ "shader", { .shader = lit_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_add } },
	{ "submit", { .submit = submit } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_gbuf[] = {
	{ "shader", { .shader = gbuf_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_gbuf } },
	{ "submit", { .submit = submit } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_gnrm[] = {
	{ "shader", { .shader = gbuf_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_gnrm } },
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
	int slot = (int)luaL_checkinteger(L, 1);
	if (slot < 0 || slot >= 6)
		return luaL_argerror(L, 1, "slot out of range");
	ids[slot] = (int)luaL_checkinteger(L, 2);
	return 0;
}

static int
lset_flush(lua_State *L) {
	flush_sprite = (int)luaL_checkinteger(L, 1) - 1;
	return 0;
}

static int
lregister_model(lua_State *L) {
	int base = (int)luaL_checkinteger(L, 1) - 1;
	int count = (int)luaL_checkinteger(L, 2);
	float z = (float)luaL_checknumber(L, 3);
	float scale = (float)luaL_checknumber(L, 4);
	uint32_t flags = (uint32_t)luaL_checkinteger(L, 5);
	if (model_n >= MAX_MODELS)
		return luaL_error(L, "Too many slice models");
	if (base < 0 || count <= 0 || base + count > MAX_SPRITES)
		return luaL_error(L, "Invalid slice model range");
	int idx = model_n++;
	models[idx] = (struct model_info) {
		.base = base,
		.count = count,
		.z = z,
		.inv_scale = 1.0f / scale,
		.flags = flags,
	};
	for (int i = 0; i < count; i++)
		sprite_model[base + i] = (uint8_t)(idx + 1);
	return 0;
}

static int
lreset_models(lua_State *L) {
	(void)L;
	model_n = 0;
	memset(sprite_model, 0, sizeof(sprite_model));
	return 0;
}

static int
lpush(lua_State *L) {
	struct data d;
	int slot = (int)luaL_checkinteger(L, 1);
	if (slot < 0 || slot >= 5)
		return luaL_argerror(L, 1, "slot out of range");
	d.mode = (uint16_t)luaL_checkinteger(L, 2);
	d.flags = (uint16_t)luaL_checkinteger(L, 3);
	d.z = (float)luaL_optnumber(L, 7, 0);
	d.a = (uint16_t)luaL_optinteger(L, 8, 0);
	d.b = (uint16_t)luaL_optinteger(L, 9, 0);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.x = (float)luaL_checknumber(L, 5);
	item.y = (float)luaL_checknumber(L, 6);
	item.sprite = (int)luaL_checkinteger(L, 4) - 1;
	item.data = &d;
	return material_push(L, ids[slot], &item);
}

static int
lparam(lua_State *L) {
	struct pdata d;
	int slot = (int)luaL_checkinteger(L, 1);
	if (slot < 0 || slot >= 5)
		return luaL_argerror(L, 1, "slot out of range");
	d.mode = PARAM;
	d.index = (uint16_t)luaL_checkinteger(L, 2);
	d.v[0] = (float)luaL_checknumber(L, 3);
	d.v[1] = (float)luaL_checknumber(L, 4);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 5) - 1;
	item.data = &d;
	return material_push(L, ids[slot], &item);
}

static int
ltex(lua_State *L) {
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 1) - 1;
	return material_push(L, ids[5], &item);
}

static int
lview(lua_State *L) {
	luaL_checktype(L, 1, LUA_TUSERDATA);
	lua_getiuservalue(L, 1, 1);
	return 1;
}

int
luaopen_ext_material_lit(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "set_id", lset_id },
		{ "set_flush", lset_flush },
		{ "register", lregister_model },
		{ "reset_models", lreset_models },
		{ "push", lpush },
		{ "param", lparam },
		{ "tex", ltex },
		{ "view", lview },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	lua_pushinteger(L, sizeof(struct inst));
	lua_setfield(L, -2, "instance_size");
	lua_pushinteger(L, sizeof(struct slice_inst));
	lua_setfield(L, -2, "slice_instance_size");
	material_push_hooks(L, hooks_put);
	lua_setfield(L, -2, "hooks_put");
	material_push_hooks(L, hooks_max);
	lua_setfield(L, -2, "hooks_max");
	material_push_hooks(L, hooks_add);
	lua_setfield(L, -2, "hooks_add");
	material_push_hooks(L, hooks_gbuf);
	lua_setfield(L, -2, "hooks_gbuf");
	material_push_hooks(L, hooks_gnrm);
	lua_setfield(L, -2, "hooks_gnrm");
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
