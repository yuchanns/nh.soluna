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

#define G_MODE 1
#define G_NRM_SET 2
#define PARAM 15
#define NPARAM 1
#define LIT_PARAM_N 14
#define F_CHAR 4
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
_Static_assert(sizeof(fs_lit_t) == LIT_PARAM_N * 2 * sizeof(float), "fs_lit_t must be 112 bytes");

struct model_info {
	int base;
	int count;
	float z;
	float inv_scale_xy;
	float inv_scale_z;
	uint32_t packed_flags;
	uint32_t thick_q;
};

static int gbuf_id = 0;
static int slice_id = 0;
static float prm[NPARAM * 4];
static float cur_lit[LIT_PARAM_N * 2];
_Static_assert(sizeof(cur_lit) == sizeof(fs_lit_t), "cur_lit must match fs_lit_t");
static int nrm_valid = 0;
static int nrm_tex = -1;
static float nrm_u = 0.0f;
static float nrm_v = 0.0f;
static float nrm_ox = 0.0f;
static float nrm_oy = 0.0f;
static struct model_info models[MAX_MODELS];
static int model_n = 0;
static uint8_t sprite_model[MAX_SPRITES];

static material_error
uniform_lit(const struct material_item *item, void *out) {
	(void)item;
	memcpy(out, cur_lit, sizeof(cur_lit));
	return NULL;
}

static material_error
submit(const struct material_item *item, void *out) {
	struct inst *p = (struct inst *)out;
	if (item->sprite < 0)
		return NULL;
	const struct data *d = (const struct data *)item->data;
	if (d->mode == PARAM) {
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < NPARAM * 2) {
			prm[q->index * 2] = q->v[0];
			prm[q->index * 2 + 1] = q->v[1];
		} else if (q->index < NPARAM * 2 + LIT_PARAM_N) {
			int off = (q->index - NPARAM * 2) * 2;
			cur_lit[off] = q->v[0];
			cur_lit[off + 1] = q->v[1];
		}
		return NULL;
	}
	if (d->mode == G_NRM_SET) {
		nrm_valid = (item->texture >= 0);
		nrm_tex = item->texture;
		nrm_u = item->rect.u;
		nrm_v = item->rect.v;
		nrm_ox = item->rect.ox;
		nrm_oy = item->rect.oy;
		return NULL;
	}
	if ((d->mode == G_MODE && (d->flags & GROUND_MASK)) || d->a) {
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
	p->rc[0] = item->rect.w;
	p->rc[1] = item->rect.h;
	p->rc[2] = item->rect.ox;
	p->rc[3] = item->rect.oy;
	memcpy(p->prm, prm, sizeof(prm));
	uint32_t mode_bits = (uint32_t)d->mode
		| ((uint32_t)d->flags << 8)
		| ((uint32_t)(item->texture & 1) << 24);
	if (d->mode == G_MODE && (d->flags & F_CHAR)) {
		if (nrm_valid && ((item->texture <= 1 && nrm_tex <= 1) || nrm_tex == item->texture)) {
			p->src[3] = nrm_u + (nrm_ox - item->rect.ox);
			p->prm[3] = nrm_v + (nrm_oy - item->rect.oy);
			mode_bits |= ((uint32_t)(nrm_tex & 1) << 25);
		} else {
			p->src[3] = -1.0f;
			p->prm[3] = 0.0f;
		}
		nrm_valid = 0;
	} else {
		p->src[3] = 0.0f;
	}
	p->mode = mode_bits;
	return NULL;
}

static material_error
submit_slice(const struct material_item *item, void *out) {
	struct slice_inst *p = (struct slice_inst *)out;
	if (item->sprite < 0)
		return NULL;
	if (item->sprite >= MAX_SPRITES || sprite_model[item->sprite] == 0)
		return "Unregistered slice sprite";
	if (item->texture < 0 || item->texture > 1)
		return "Slice texture out of range";
	if (item->transform_index < 0 || item->transform_index > 0xffff)
		return "Slice transform index out of range";
	const struct model_info *m = &models[sprite_model[item->sprite] - 1];
	int layer = item->sprite - m->base;
	uint32_t u = (uint32_t)(uint16_t)(int)item->rect.u;
	uint32_t v = (uint32_t)(uint16_t)(int)item->rect.v;
	uint32_t w = (uint32_t)(uint16_t)(int)item->rect.w;
	uint32_t h = (uint32_t)(uint16_t)(int)item->rect.h;
	uint32_t ox = (uint32_t)(uint16_t)(int16_t)(int)item->rect.ox;
	uint32_t oy = (uint32_t)(uint16_t)(int16_t)(int)item->rect.oy;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = (m->z + (float)layer + 0.5f) * m->inv_scale_z;
	p->pos[3] = m->inv_scale_xy;
	p->pack[0] = u | (v << 16);
	p->pack[1] = w | (h << 16);
	p->pack[2] = ox | (oy << 16);
	p->pack[3] = (uint32_t)item->transform_index
		| (m->packed_flags << 16)
		| (m->thick_q << 25)
		| ((uint32_t)(item->texture & 1) << 31);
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
	{ "uniform", { .uniform = uniform_lit } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_slices[] = {
	{ "shader", { .shader = slices_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_slices } },
	{ "submit", { .submit = submit_slice } },
	{ "uniform", { .uniform = uniform_lit } },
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
luniform_buf(lua_State *L) {
	void *p = lua_newuserdatauv(L, sizeof(fs_lit_t), 0);
	memset(p, 0, sizeof(fs_lit_t));
	luaL_newmetatable(L, "SOKOL_UNIFORM");
	lua_setmetatable(L, -2);
	return 1;
}

static int
lregister_model(lua_State *L) {
	int base = (int)luaL_checkinteger(L, 1) - 1;
	int count = (int)luaL_checkinteger(L, 2);
	float z = (float)luaL_checknumber(L, 3);
	float scale_xy = (float)luaL_checknumber(L, 4);
	float scale_z = (float)luaL_checknumber(L, 5);
	uint32_t flags = (uint32_t)luaL_checkinteger(L, 6);
	if (model_n >= MAX_MODELS)
		return luaL_error(L, "Too many slice models");
	if (base < 0 || count <= 0 || base + count > MAX_SPRITES)
		return luaL_error(L, "Invalid slice model range");
	if (scale_xy <= 0.0f || scale_z <= 0.0f)
		return luaL_error(L, "Invalid slice scale");
	if (flags > 0x7fffu)
		return luaL_error(L, "Slice flags out of range");
	int tq = (int)((scale_xy / scale_z) * 8.0f + 0.5f);
	if (tq < 1) tq = 1;
	if (tq > 63) tq = 63;
	uint32_t pflags = (flags & 0xffu) | ((flags & 8192u) ? 256u : 0u);
	int idx = model_n++;
	models[idx] = (struct model_info) {
		.base = base,
		.count = count,
		.z = z,
		.inv_scale_xy = 1.0f / scale_xy,
		.inv_scale_z = 1.0f / scale_z,
		.packed_flags = pflags,
		.thick_q = (uint32_t)tq,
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

static int
lflush_gbuf(lua_State *L) {
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = -1;
	return material_push(L, gbuf_id, &item);
}

static int
lflush_slices(lua_State *L) {
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = -1;
	return material_push(L, slice_id, &item);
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
		{ "set_slice_id", lset_slice_id },
		{ "uniform_buf", luniform_buf },
		{ "register", lregister_model },
		{ "reset_models", lreset_models },
		{ "push", lpush },
		{ "param", lparam },
		{ "flush_gbuf", lflush_gbuf },
		{ "flush_slices", lflush_slices },
		{ "view", lview },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	lua_pushinteger(L, sizeof(struct inst));
	lua_setfield(L, -2, "instance_size");
	lua_pushinteger(L, sizeof(struct slice_inst));
	lua_setfield(L, -2, "slice_instance_size");
	lua_pushinteger(L, UB_fs_lit);
	lua_setfield(L, -2, "uniform_slot");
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
