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
#define NPARAM 1
#define TILE 8
#define SCALE2 1024
#define GROUND_TILE 2048
#define GROUND_SOIL 4096
#define GROUND_SIDE 8192
#define GROUND_MASK (GROUND_TILE | GROUND_SOIL | GROUND_SIDE)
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
	uint32_t pack[4];
};

_Static_assert(sizeof(struct slice_inst) == 32, "slice_inst must be 32 bytes");

struct model_info {
	int base;
	int count;
	float z;
	float inv_scale;
	float inv_z_scale;
	uint32_t flags;
	uint8_t ratio_q;
};

static int gbuf_id = 0;
static int slice_id = 0;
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
	int ox_i = (int)item->rect.ox;
	int oy_i = (int)item->rect.oy;
	if (ox_i < -2048 || ox_i > 2047 || oy_i < -2048 || oy_i > 2047)
		return "Slice anchor offset out of range";
	const struct model_info *m = &models[sprite_model[item->sprite] - 1];
	int layer = item->sprite - m->base;
	uint32_t u = (uint32_t)(uint16_t)(int)item->rect.u;
	uint32_t v = (uint32_t)(uint16_t)(int)item->rect.v;
	uint32_t w = (uint32_t)(uint16_t)(int)item->rect.w;
	uint32_t h = (uint32_t)(uint16_t)(int)item->rect.h;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = (m->z + (float)layer + 0.5f) * m->inv_z_scale;
	p->pos[3] = m->inv_scale;
	p->pack[0] = u | (v << 16);
	p->pack[1] = w | (h << 16);
	p->pack[2] = ((uint32_t)ox_i & 0xfffu)
		| (((uint32_t)oy_i & 0xfffu) << 12)
		| ((uint32_t)m->ratio_q << 24);
	p->pack[3] = (uint32_t)item->transform_index
		| ((m->flags & 0x7fffu) << 16);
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
lset_slice_id(lua_State *L) {
	slice_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lregister_model(lua_State *L) {
	int base = (int)luaL_checkinteger(L, 1) - 1;
	int count = (int)luaL_checkinteger(L, 2);
	float z = (float)luaL_checknumber(L, 3);
	float scale = (float)luaL_checknumber(L, 4);
	float z_scale = (lua_gettop(L) >= 6) ? (float)luaL_checknumber(L, 5) : scale;
	uint32_t flags = (uint32_t)luaL_checkinteger(L, (lua_gettop(L) >= 6) ? 6 : 5);
	if (model_n >= MAX_MODELS)
		return luaL_error(L, "Too many slice models");
	if (base < 0 || count <= 0 || base + count > MAX_SPRITES)
		return luaL_error(L, "Invalid slice model range");
	if (scale <= 0.0f || z_scale <= 0.0f)
		return luaL_error(L, "Invalid slice scale");
	int rq = (int)((scale / z_scale) * 32.0f + 0.5f);
	if (rq < 1 || rq > 255)
		return luaL_error(L, "Slice aspect ratio out of range");
	if (flags > 0x7fffu)
		return luaL_error(L, "Slice flags out of range");
	int idx = model_n++;
	models[idx] = (struct model_info) {
		.base = base,
		.count = count,
		.z = z,
		.inv_scale = 1.0f / scale,
		.inv_z_scale = 1.0f / z_scale,
		.flags = flags,
		.ratio_q = (uint8_t)rq,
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

int
luaopen_ext_material_lit(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "set_id", lset_id },
		{ "set_slice_id", lset_slice_id },
		{ "register", lregister_model },
		{ "reset_models", lreset_models },
		{ "push", lpush },
		{ "param", lparam },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	lua_pushinteger(L, sizeof(struct inst));
	lua_setfield(L, -2, "instance_size");
	lua_pushinteger(L, sizeof(struct slice_inst));
	lua_setfield(L, -2, "slice_instance_size");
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
