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

#define CHAR_NRM 13
#define ENV 14
#define PARAM 15
#define NPARAM 1
#define NENV_VEC4 8
#define NRAMP_VEC4 48
#define CHAR_FLAG 4
#define TILE 8
#define SCALE2 1024
#define GROUND_TILE 2048
#define GROUND_SOIL 4096
#define GROUND_SIDE 8192
#define GROUND_MASK (GROUND_TILE | GROUND_SOIL | GROUND_SIDE)
#define F_NRM_ALT 16384u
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

struct sky_inst {
	float pos[4];
};

struct env_block {
	float ev[NENV_VEC4 * 4];
	float ramp[NRAMP_VEC4 * 4];
};

_Static_assert(sizeof(struct slice_inst) == 32, "slice_inst must be 32 bytes");
_Static_assert(sizeof(struct sky_inst) == 16, "sky_inst must be 16 bytes");
_Static_assert(sizeof(struct env_block) == (NENV_VEC4 + NRAMP_VEC4) * 16, "env_block size mismatch");
_Static_assert(sizeof(struct data) <= MATERIAL_DATA_SIZE, "data must fit in MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct pdata) <= MATERIAL_DATA_SIZE, "pdata must fit in MATERIAL_DATA_SIZE");

struct model_info {
	int base;
	int count;
	float z;
	float inv_scale;
	float inv_z_scale;
	uint32_t aspect_q;
	uint32_t flags;
};

struct nrm_info {
	float u;
	float v;
	int16_t tex;
	uint8_t valid;
};

static int gbuf_id = 0;
static int sky_id = 0;
static float prm[NPARAM * 4];
static struct env_block env_data = {
	.ramp = {
		// 0: default / fallback
		6.0f, 1.06f, 0.015f, 0.87f,   3.0f, 1.03f, 0.008f, 0.96f,   0.0f, 1.00f, 0.000f, 1.07f,   0.0f, 1.00f, 0.000f, 1.07f,
		// 1: MAT_WOOD
		6.0f, 1.06f, 0.010f, 0.87f,   3.0f, 1.03f, 0.005f, 0.96f,   0.0f, 1.00f, 0.000f, 1.07f,  -6.0f, 0.96f, 0.000f, 1.13f,
		// 2: MAT_STONE
		12.0f, 1.14f, 0.032f, 0.72f,  6.0f, 1.06f, 0.016f, 0.88f,   0.0f, 1.00f, 0.000f, 1.03f,  -4.0f, 0.84f, 0.000f, 1.19f,
		// 3: MAT_ROOF
		8.0f, 1.12f, 0.020f, 0.85f,   4.0f, 1.06f, 0.010f, 0.95f,   0.0f, 1.00f, 0.000f, 1.08f, -10.0f, 0.68f, 0.000f, 1.44f,
		// 4: MAT_PLASTER
		4.0f, 1.00f, 0.045f, 0.88f,   2.0f, 1.00f, 0.020f, 0.96f,   0.0f, 1.00f, 0.000f, 1.05f,   0.0f, 1.00f, 0.000f, 1.05f,
		// 5: MAT_LEAF
		14.0f, 1.14f, 0.020f, 0.78f,  5.0f, 1.08f, 0.015f, 0.93f,  -3.0f, 1.03f, 0.005f, 1.10f, -14.0f, 0.95f, 0.018f, 1.25f,
		// 6: MAT_WATER
		6.0f, 1.05f, 0.015f, 0.88f,   3.0f, 1.02f, 0.005f, 0.97f,   0.0f, 1.00f, 0.000f, 1.08f,   0.0f, 0.30f, 0.000f, 1.50f,
		// 7: MAT_CLOTH
		6.0f, 1.08f, 0.015f, 0.85f,   3.0f, 1.04f, 0.010f, 0.95f,   0.0f, 1.00f, 0.000f, 1.08f,   0.0f, 1.00f, 0.000f, 1.08f,
		// 8: MAT_METAL
		8.0f, 1.06f, 0.010f, 0.82f,   4.0f, 1.02f, 0.005f, 0.94f,   0.0f, 1.00f, 0.000f, 1.08f, -10.0f, 0.55f, 0.000f, 1.55f,
		// 9: MAT_EARTH
		6.0f, 1.06f, 0.015f, 0.87f,   3.0f, 1.03f, 0.008f, 0.96f,   0.0f, 1.00f, 0.000f, 1.07f,   0.0f, 1.00f, 0.000f, 1.07f,
		// 10: MAT_PETAL
		16.0f, 1.16f, 0.030f, 0.76f,  6.0f, 1.08f, 0.015f, 0.92f,   0.0f, 1.02f, 0.000f, 1.09f, -10.0f, 0.92f, 0.010f, 1.24f,
		// 11: MAT_SKIN
		5.0f, 1.04f, 0.010f, 0.88f,   2.0f, 1.02f, 0.005f, 0.97f,   0.0f, 1.00f, 0.000f, 1.08f,   0.0f, 1.00f, 0.000f, 1.08f,
	},
};
static int env_dirty = 1;
static struct model_info models[MAX_MODELS];
static int model_n = 0;
static uint8_t sprite_model[MAX_SPRITES];
static struct nrm_info nrm_cache[MAX_SPRITES];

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
	if (d->mode == ENV) {
		memset(p, 0, sizeof(*p));
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < NENV_VEC4 * 2) {
			int off = q->index * 2;
			if (env_data.ev[off] != q->v[0] || env_data.ev[off + 1] != q->v[1]) {
				env_data.ev[off] = q->v[0];
				env_data.ev[off + 1] = q->v[1];
				env_dirty = 1;
			}
		}
		p->mode = 0;
		return NULL;
	}
	if (d->mode == CHAR_NRM) {
		memset(p, 0, sizeof(*p));
		if (item->sprite >= 0 && item->sprite < MAX_SPRITES) {
			nrm_cache[item->sprite].u = item->rect.u;
			nrm_cache[item->sprite].v = item->rect.v;
			nrm_cache[item->sprite].tex = (int16_t)item->texture;
			nrm_cache[item->sprite].valid = 1;
		}
		p->mode = 0;
		return NULL;
	}
	uint32_t out_flags = d->flags;
	float npack = 0.0f;
	if (d->mode == 1 && (d->flags & GROUND_MASK)) {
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
		if ((d->flags & CHAR_FLAG) && d->a > 0) {
			int nspr = (int)d->a - 1;
			if (nspr >= 0 && nspr < MAX_SPRITES && nrm_cache[nspr].valid) {
				int nu = (int)nrm_cache[nspr].u;
				int nv = (int)nrm_cache[nspr].v;
				if (nu >= 0 && nu < 4096 && nv >= 0 && nv < 4096) {
					npack = (float)(nu + nv * 4096) + 1.0f;
					if (nrm_cache[nspr].tex != item->texture)
						out_flags |= F_NRM_ALT;
				}
			}
		}
	}
	p->src[0] = item->rect.u;
	p->src[1] = item->rect.v;
	p->src[2] = d->z;
	p->src[3] = npack;
	p->rc[0] = item->rect.w;
	p->rc[1] = item->rect.h;
	p->rc[2] = item->rect.ox;
	p->rc[3] = item->rect.oy;
	memcpy(p->prm, prm, sizeof(prm));
	p->mode = (uint32_t)d->mode | (out_flags << 8);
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
	int layer = item->sprite - m->base;
	uint32_t u = (uint32_t)(uint16_t)(int)item->rect.u;
	uint32_t v = (uint32_t)(uint16_t)(int)item->rect.v;
	uint32_t w = (uint32_t)(int)item->rect.w;
	uint32_t h = (uint32_t)(int)item->rect.h;
	uint32_t ox = (uint32_t)(uint16_t)(int16_t)(int)item->rect.ox;
	uint32_t oy = (uint32_t)(uint16_t)(int16_t)(int)item->rect.oy;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = (m->z + (float)layer + 0.5f) * m->inv_z_scale;
	p->pos[3] = m->inv_scale;
	p->pack[0] = u | (v << 16);
	p->pack[1] = w | (h << 12) | (m->aspect_q << 24);
	p->pack[2] = ox | (oy << 16);
	p->pack[3] = (uint32_t)item->transform_index
		| ((m->flags & 0x7fffu) << 16);
	return NULL;
}

static material_error
submit_sky(const struct material_item *item, void *out) {
	struct sky_inst *p = (struct sky_inst *)out;
	const struct data *d = (const struct data *)item->data;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = (float)d->a;
	p->pos[3] = (float)d->b;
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

static void
pipeline_sky(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_sky_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->color_count = 1;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = false;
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

static const struct material_hook hooks_sky[] = {
	{ "shader", { .shader = sky_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_sky } },
	{ "submit", { .submit = submit_sky } },
	{ NULL, { NULL } },
};

static int
lset_id(lua_State *L) {
	gbuf_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lset_sky_id(lua_State *L) {
	sky_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lregister_model(lua_State *L) {
	int base = (int)luaL_checkinteger(L, 1) - 1;
	int count = (int)luaL_checkinteger(L, 2);
	float z = (float)luaL_checknumber(L, 3);
	float scale = (float)luaL_checknumber(L, 4);
	float z_scale = (float)luaL_checknumber(L, 5);
	uint32_t flags = (uint32_t)luaL_checkinteger(L, 6);
	if (model_n >= MAX_MODELS)
		return luaL_error(L, "Too many slice models");
	if (base < 0 || count <= 0 || base + count > MAX_SPRITES)
		return luaL_error(L, "Invalid slice model range");
	if (scale <= 0.0f || z_scale <= 0.0f)
		return luaL_error(L, "Invalid slice model scale");
	if (flags > 0x7fffu)
		return luaL_error(L, "Slice flags out of range");
	int aq = (int)((scale / z_scale) * 32.0f + 0.5f);
	if (aq < 1 || aq > 255)
		return luaL_error(L, "Slice aspect out of range");
	int idx = model_n++;
	models[idx] = (struct model_info) {
		.base = base,
		.count = count,
		.z = z,
		.inv_scale = 1.0f / scale,
		.inv_z_scale = 1.0f / z_scale,
		.aspect_q = (uint32_t)aq,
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
	memset(nrm_cache, 0, sizeof(nrm_cache));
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
	int index = (int)luaL_checkinteger(L, 1);
	if (index < 0 || index >= NENV_VEC4 * 2)
		return luaL_error(L, "Invalid env slot %d", index);
	struct pdata d;
	d.mode = ENV;
	d.index = (uint16_t)index;
	d.v[0] = (float)luaL_checknumber(L, 2);
	d.v[1] = (float)luaL_checknumber(L, 3);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 4) - 1;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lnrm(lua_State *L) {
	struct data d;
	memset(&d, 0, sizeof(d));
	d.mode = CHAR_NRM;
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 1) - 1;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lsky(lua_State *L) {
	struct data d;
	memset(&d, 0, sizeof(d));
	d.a = (uint16_t)luaL_checkinteger(L, 1);
	d.b = (uint16_t)luaL_checkinteger(L, 2);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.x = (float)luaL_optnumber(L, 3, 0);
	item.y = (float)luaL_optnumber(L, 4, 0);
	item.sprite = -1;
	item.data = &d;
	return material_push(L, sky_id, &item);
}

static int
lenv_commit(lua_State *L) {
	if (!env_dirty)
		return 0;
	env_dirty = 0;
	lua_pushlightuserdata(L, &env_data);
	lua_pushinteger(L, (lua_Integer)sizeof(env_data));
	return 2;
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
		{ "set_sky_id", lset_sky_id },
		{ "register", lregister_model },
		{ "reset_models", lreset_models },
		{ "push", lpush },
		{ "param", lparam },
		{ "env", lenv },
		{ "nrm", lnrm },
		{ "sky", lsky },
		{ "env_commit", lenv_commit },
		{ "view", lview },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	lua_pushinteger(L, sizeof(struct inst));
	lua_setfield(L, -2, "instance_size");
	lua_pushinteger(L, sizeof(struct slice_inst));
	lua_setfield(L, -2, "slice_instance_size");
	lua_pushinteger(L, sizeof(struct sky_inst));
	lua_setfield(L, -2, "sky_instance_size");
	lua_pushinteger(L, sizeof(struct env_block));
	lua_setfield(L, -2, "env_size");
	material_push_hooks(L, hooks_gbuf);
	lua_setfield(L, -2, "hooks_gbuf");
	material_push_hooks(L, hooks_slices);
	lua_setfield(L, -2, "hooks_slices");
	material_push_hooks(L, hooks_sky);
	lua_setfield(L, -2, "hooks_sky");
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
