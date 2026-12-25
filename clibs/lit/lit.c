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

#define G_MODE 1
#define G_NRM_SET 2
#define PARAM 15
#define PARAM_LPOS 16
#define PARAM_LCOL 17
#define PARAM_FOG_UPLOAD 18
#define PARAM_SH_UPLOAD 19
#define NPARAM 1
#define LIT_HDR_N 18
#define MAX_LIGHTS 16
#define LIT_TOTAL_F (LIT_HDR_N * 2 + MAX_LIGHTS * 8)
#define FOG_W 196
#define FOG_H 76
#define FOG_OX 9
#define FOG_OY 9
#define FOG_RING_N 4
#define FOG_TEXELS (FOG_W * FOG_H)
#define FOG_BYTES (FOG_TEXELS * 4)
#define SH_SCALE 4
#define SH_W (FOG_W * 2)
#define SH_H (FOG_H * 2)
#define SH_OX FOG_OX
#define SH_OY FOG_OY
#define SH_RING_N 4
#define SH_TEXELS (SH_W * SH_H)
#define SH_BYTES (SH_TEXELS * 4)
#define SH_Z_MIN (-0.60f)
#define SH_Z_SPAN 4.00f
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

struct slice_z_data {
	float z;
	uint32_t pad[2];
};
_Static_assert(sizeof(struct slice_z_data) == 12, "slice_z_data must be 12 bytes");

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
_Static_assert(sizeof(fs_lit_t) == LIT_TOTAL_F * sizeof(float), "fs_lit_t size mismatch");

struct model_info {
	int base;
	int count;
	float z;
	float inv_scale_xy;
	float inv_scale_z;
	float margin_max;
	float walkable_max_z;
	uint32_t thick_q;
};

struct light_cull {
	float lx;
	float ly;
	float lz;
	float r2;
};

static int gbuf_id = 0;
static int slice_id = 0;
static float cur_slice_base_z = 0.0f;
static float prm[NPARAM * 4];
static float cur_lit[LIT_TOTAL_F];
_Static_assert(sizeof(cur_lit) == sizeof(fs_lit_t), "cur_lit must match fs_lit_t");
static struct light_cull lcache[MAX_LIGHTS];
static int lcache_n = 0;
static int lcache_dirty = 1;
static int nrm_valid = 0;
static int nrm_tex = -1;
static float nrm_u = 0.0f;
static float nrm_v = 0.0f;
static float nrm_ox = 0.0f;
static float nrm_oy = 0.0f;
static struct model_info models[MAX_MODELS];
static int model_n = 0;
static uint8_t sprite_model[MAX_SPRITES];

static const float FOG_W_K[11][3] = {
	{ 0.1899726f, 0.1210615f, 0.3626748f },
	{ 0.1696099f, 0.1156288f, 0.2399147f },
	{ 0.1207069f, 0.1007502f, 0.0694505f },
	{ 0.0684752f, 0.0800839f, 0.0087978f },
	{ 0.0309639f, 0.0580718f, 0.0004877f },
	{ 0.0111609f, 0.0384153f, 0.0000118f },
	{ 0.0032067f, 0.0231827f, 0.0000001f },
	{ 0.0007344f, 0.0127627f, 0.0000000f },
	{ 0.0001341f, 0.0064098f, 0.0000000f },
	{ 0.0000195f, 0.0029367f, 0.0000000f },
	{ 0.0000023f, 0.0012274f, 0.0000000f },
};

static uint8_t fog_slots[FOG_RING_N][FOG_BYTES];
static uint8_t fog_zero[FOG_BYTES];
static uint8_t fog_raw[FOG_TEXELS * 3];
static float fog_tmp[FOG_TEXELS * 3];
static unsigned int fog_write_idx = 0;
static int fog_has_prev = 0;
static const uint8_t *pending_fog_ptr = NULL;
static const uint8_t *last_fog_buf = NULL;

static uint8_t sh_slots[SH_RING_N][SH_BYTES];
static uint8_t sh_zero[SH_BYTES];
static float sh_h[SH_TEXELS];
static float sh_base[SH_TEXELS];
static float sh_ao_tmp[SH_TEXELS];
static unsigned int sh_write_idx = 0;
static const uint8_t *pending_sh_ptr = NULL;

static void
ensure_lcache(void) {
	if (!lcache_dirty)
		return;
	lcache_dirty = 0;
	int ln = (int)(cur_lit[7] + 0.5f);
	if (ln < 0)
		ln = 0;
	if (ln > MAX_LIGHTS)
		ln = MAX_LIGHTS;
	lcache_n = ln;
	for (int i = 0; i < ln; i++) {
		int off = LIT_HDR_N * 2 + i * 4;
		float lx = cur_lit[off];
		float ly = cur_lit[off + 1];
		float lz = cur_lit[off + 2];
		float inv_r2 = cur_lit[off + 3];
		float r2 = (inv_r2 > 1e-8f) ? (1.0f / inv_r2) : 0.0f;
		lcache[i] = (struct light_cull) {
			.lx = lx,
			.ly = ly,
			.lz = lz,
			.r2 = r2,
		};
	}
}

static uint32_t
ground_lmask(float sx, float sy, float d_z, uint16_t flags) {
	ensure_lcache();
	if (lcache_n == 0)
		return 0u;
	float z_min = d_z;
	float z_max = d_z;
	if (flags & GROUND_SIDE) {
		z_min = d_z - 0.49f;
	} else if (flags & GROUND_SOIL) {
		z_min = d_z - 0.46f;
		z_max = z_min;
	}
	float a = (sx - cur_lit[28]) * cur_lit[30];
	float b = (sy - cur_lit[29]) * cur_lit[31] + 1.224744871f * d_z;
	float wx = b + a;
	float wy = b - a;
	uint32_t mask = 0u;
	for (int i = 0; i < lcache_n; i++) {
		const struct light_cull *lc = &lcache[i];
		float dz = 0.0f;
		if (lc->lz < z_min)
			dz = z_min - lc->lz;
		else if (lc->lz > z_max)
			dz = lc->lz - z_max;
		float rem = lc->r2 - dz * dz * 0.35f;
		if (rem <= 0.0f)
			continue;
		float dx = lc->lx - wx;
		float dy = lc->ly - wy;
		float d2 = dx * dx + dy * dy;
		// Exact conservative test against 1x1 rotated tile circumradius (sqrt(0.5) = 0.7071, padded to 0.73).
		float lhs = d2 - rem - (0.73f * 0.73f);
		if (lhs >= 0.0f && lhs * lhs >= (4.0f * 0.73f * 0.73f) * rem)
			continue;
		mask |= (1u << i);
	}
	return mask;
}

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
		} else if (q->index < NPARAM * 2 + LIT_HDR_N) {
			int off = (q->index - NPARAM * 2) * 2;
			cur_lit[off] = q->v[0];
			cur_lit[off + 1] = q->v[1];
			if (off == 6 || off == 28 || off == 30)
				lcache_dirty = 1;
		}
		return NULL;
	}
	if (d->mode == PARAM_LPOS || d->mode == PARAM_LCOL) {
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < MAX_LIGHTS) {
			int off = (LIT_HDR_N * 2) + (d->mode == PARAM_LCOL ? MAX_LIGHTS * 4 : 0) + q->index * 4;
			if (d->mode == PARAM_LPOS) {
				cur_lit[off] = item->x;
				cur_lit[off + 1] = item->y;
				lcache_dirty = 1;
			} else {
				cur_lit[off] = item->x * (1.0f / 16.0f);
				cur_lit[off + 1] = item->y * (1.0f / 16.0f);
			}
			cur_lit[off + 2] = q->v[0];
			cur_lit[off + 3] = q->v[1];
		}
		return NULL;
	}
	if (d->mode == PARAM_FOG_UPLOAD) {
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < FOG_RING_N) {
			pending_fog_ptr = fog_slots[q->index];
		}
		return NULL;
	}
	if (d->mode == PARAM_SH_UPLOAD) {
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < SH_RING_N) {
			pending_sh_ptr = sh_slots[q->index];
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
	} else if (d->mode == G_MODE && (d->flags & GROUND_MASK)) {
		p->src[3] = (float)ground_lmask(item->x, item->y, d->z, d->flags);
	} else {
		p->src[3] = 0.0f;
	}
	p->mode = mode_bits;
	return NULL;
}

static material_error
submit_slice(const struct material_item *item, void *out) {
	struct slice_inst *p = (struct slice_inst *)out;
	if (item->sprite < 0) {
		const struct slice_z_data *sz = (const struct slice_z_data *)item->data;
		cur_slice_base_z = sz->z;
		return NULL;
	}
	if (item->sprite >= MAX_SPRITES || sprite_model[item->sprite] == 0)
		return "Unregistered slice sprite";
	if (item->transform_index < 0 || item->transform_index > 0xffff)
		return "Slice transform index out of range";
	const struct model_info *m = &models[sprite_model[item->sprite] - 1];
	int layer = item->sprite - m->base;
	uint32_t u = (uint32_t)(uint16_t)(int)item->rect.u;
	uint32_t v = (uint32_t)(uint16_t)(int)item->rect.v;
	if (u > 0xfffu || v > 0xfffu)
		return "Slice atlas coord out of range";
	uint32_t w = (uint32_t)(uint16_t)(int)item->rect.w;
	uint32_t h = (uint32_t)(uint16_t)(int)item->rect.h;
	if (h > 0x7fffu)
		return "Slice height out of range";
	uint32_t ox = (uint32_t)(uint16_t)(int16_t)(int)item->rect.ox;
	uint32_t oy = (uint32_t)(uint16_t)(int16_t)(int)item->rect.oy;
	float pos_z = (m->z + (float)layer + 0.5f) * m->inv_scale_z;
	uint32_t hsh = (m->walkable_max_z > -9.0f && pos_z <= m->walkable_max_z) ? 0x80000000u : 0u;
	uint32_t lmask = 0u;
	ensure_lcache();
	if (lcache_n > 0) {
		float z_world = cur_slice_base_z + pos_z;
		float wh_x = item->rect.w * 0.5f;
		float wh_y = item->rect.h;
		float ox_h = item->rect.ox * 0.5f;
		float oy_h = item->rect.oy;
		float qx = (fmaxf(fabsf(ox_h), fabsf(wh_x - ox_h)) + m->margin_max) * m->inv_scale_xy;
		float qy = (fmaxf(fabsf(oy_h), fabsf(wh_y - oy_h)) + m->margin_max) * m->inv_scale_xy;
		float sr = sqrtf(qx * qx + qy * qy) + 0.06f;
		float sr2 = sr * sr;
		float a = (item->x - cur_lit[28]) * cur_lit[30];
		float b = (item->y - cur_lit[29]) * cur_lit[31] + 1.224744871f * z_world;
		float wx = b + a;
		float wy = b - a;
		for (int i = 0; i < lcache_n; i++) {
			const struct light_cull *lc = &lcache[i];
			float dz = fabsf(lc->lz - z_world) - 0.01f;
			if (dz < 0.0f)
				dz = 0.0f;
			float rem = lc->r2 - dz * dz * 0.35f;
			if (rem <= 0.0f)
				continue;
			float dx = lc->lx - wx;
			float dy = lc->ly - wy;
			float d2 = dx * dx + dy * dy;
			// Exact conservative 3D check against slice horizontal circumradius sr at z_world.
			float lhs = d2 - rem - sr2;
			if (lhs >= 0.0f && lhs * lhs >= 4.0f * sr2 * rem)
				continue;
			lmask |= (1u << i);
		}
	}
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = pos_z;
	p->pos[3] = m->inv_scale_xy;
	p->pack[0] = u | (v << 12) | ((lmask & 0xffu) << 24);
	p->pack[1] = w | (h << 16) | hsh;
	p->pack[2] = ox | (oy << 16);
	p->pack[3] = (uint32_t)item->transform_index | m->thick_q | ((lmask & 0xff00u) << 16);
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
	float walkable_max_z = (float)luaL_optnumber(L, 6, -10.0);
	if (model_n >= MAX_MODELS)
		return luaL_error(L, "Too many slice models");
	if (base < 0 || count <= 0 || base + count > MAX_SPRITES)
		return luaL_error(L, "Invalid slice model range");
	if (scale_xy <= 0.0f || scale_z <= 0.0f)
		return luaL_error(L, "Invalid slice scale");
	uint32_t tq = (uint32_t)(scale_xy / scale_z * 8.0f + 0.5f);
	if (tq < 1u || tq > 0xffu)
		return luaL_error(L, "Invalid slice z ratio");
	int idx = model_n++;
	models[idx] = (struct model_info) {
		.base = base,
		.count = count,
		.z = z,
		.inv_scale_xy = 1.0f / scale_xy,
		.inv_scale_z = 1.0f / scale_z,
		.margin_max = 0.8661f * ((float)tq * 0.125f) + 0.25f,
		.walkable_max_z = walkable_max_z,
		.thick_q = tq << 16,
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
llight(lua_State *L) {
	int idx = (int)luaL_checkinteger(L, 1);
	if (idx < 0 || idx >= MAX_LIGHTS)
		return luaL_error(L, "Light index out of range");
	float lx = (float)luaL_checknumber(L, 2);
	float ly = (float)luaL_checknumber(L, 3);
	float lz = (float)luaL_checknumber(L, 4);
	float inv_r2 = (float)luaL_checknumber(L, 5);
	float r = (float)luaL_checknumber(L, 6);
	float g = (float)luaL_checknumber(L, 7);
	float b = (float)luaL_checknumber(L, 8);
	float inner = (float)luaL_checknumber(L, 9);
	int spr = (int)luaL_checkinteger(L, 10) - 1;
	struct pdata d1 = { PARAM_LPOS, (uint16_t)idx, { lz, inv_r2 } };
	struct pdata d2 = { PARAM_LCOL, (uint16_t)idx, { b, inner } };
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = spr;
	item.x = lx;
	item.y = ly;
	item.data = &d1;
	material_push(L, gbuf_id, &item);
	item.x = r * 16.0f;
	item.y = g * 16.0f;
	item.data = &d2;
	material_push(L, gbuf_id, &item);
	lua_concat(L, 2);
	return 1;
}

static int
lflush_gbuf(lua_State *L) {
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = -1;
	return material_push(L, gbuf_id, &item);
}

static int
lslice_z(lua_State *L) {
	struct slice_z_data d = { (float)luaL_checknumber(L, 1), { 0u, 0u } };
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = -1;
	item.data = &d;
	return material_push(L, slice_id, &item);
}

static int
lbuild_fog(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	luaL_checktype(L, 2, LUA_TTABLE);
	luaL_checktype(L, 3, LUA_TTABLE);
	int n = (int)luaL_checkinteger(L, 4);
	int spr = (int)luaL_checkinteger(L, 5) - 1;
	float prev_blend = (float)luaL_optnumber(L, 6, -1.0);
	const uint8_t *prev_src = fog_has_prev ? fog_slots[(fog_write_idx - 1u) & (FOG_RING_N - 1)] : NULL;
	uint32_t slot = (fog_write_idx++) & (FOG_RING_N - 1);
	uint8_t *dst = fog_slots[slot];
	memset(dst, 0, FOG_BYTES);
	if (n > 0) {
		memset(fog_raw, 0, sizeof(fog_raw));
		int x0 = FOG_W, x1 = -1, y0 = FOG_H, y1 = -1;
		for (int i = 1; i <= n; i++) {
			lua_rawgeti(L, 1, i);
			int cx = (int)lua_tointeger(L, -1);
			lua_rawgeti(L, 2, i);
			int cy = (int)lua_tointeger(L, -1);
			lua_rawgeti(L, 3, i);
			int fl = (int)lua_tointeger(L, -1);
			lua_pop(L, 3);
			int qx = (cx + FOG_OX) * 2 - 1;
			int qy = (cy + FOG_OY) * 2 - 1;
			uint8_t rv = (fl & 1) ? 1 : 0;
			uint8_t re = (fl & 2) ? 1 : 0;
			uint8_t rb = (fl & 4) ? 1 : 0;
			for (int dy = 0; dy < 2; dy++) {
				int py = qy + dy;
				if (py < 0 || py >= FOG_H)
					continue;
				if (py < y0) y0 = py;
				if (py > y1) y1 = py;
				for (int dx = 0; dx < 2; dx++) {
					int px = qx + dx;
					if (px < 0 || px >= FOG_W)
						continue;
					if (px < x0) x0 = px;
					if (px > x1) x1 = px;
					uint8_t *cell = &fog_raw[(py * FOG_W + px) * 3];
					cell[0] |= rv;
					cell[1] |= re;
					cell[2] |= rb;
				}
			}
		}
		if (x0 <= x1 && y0 <= y1) {
			int hx0 = x0 > 10 ? x0 - 10 : 0;
			int hx1 = x1 + 10 < FOG_W ? x1 + 10 : FOG_W - 1;
			int vy0 = y0 > 10 ? y0 - 10 : 0;
			int vy1 = y1 + 10 < FOG_H ? y1 + 10 : FOG_H - 1;
			for (int y = y0; y <= y1; y++) {
				const uint8_t *rrow = &fog_raw[y * FOG_W * 3];
				float *trow = &fog_tmp[y * FOG_W * 3];
				for (int x = hx0; x <= hx1; x++) {
					float ar = 0.0f, ag = 0.0f, ab = 0.0f;
					if (x >= x0 && x <= x1) {
						const uint8_t *c = &rrow[x * 3];
						ar = (float)c[0] * FOG_W_K[0][0];
						ag = (float)c[1] * FOG_W_K[0][1];
						ab = (float)c[2] * FOG_W_K[0][2];
					}
					for (int k = 1; k <= 10; k++) {
						int lx = x - k;
						int rx = x + k;
						float sr = 0.0f, sg = 0.0f, sb = 0.0f;
						if (lx >= x0 && lx <= x1) {
							const uint8_t *c = &rrow[lx * 3];
							sr += (float)c[0];
							sg += (float)c[1];
							sb += (float)c[2];
						}
						if (rx >= x0 && rx <= x1) {
							const uint8_t *c = &rrow[rx * 3];
							sr += (float)c[0];
							sg += (float)c[1];
							sb += (float)c[2];
						}
						ar += sr * FOG_W_K[k][0];
						ag += sg * FOG_W_K[k][1];
						ab += sb * FOG_W_K[k][2];
					}
					float *o = &trow[x * 3];
					o[0] = ar;
					o[1] = ag;
					o[2] = ab;
				}
			}
			for (int y = vy0; y <= vy1; y++) {
				uint8_t *drow = &dst[y * FOG_W * 4];
				for (int x = hx0; x <= hx1; x++) {
					float ar = 0.0f, ag = 0.0f, ab = 0.0f;
					if (y >= y0 && y <= y1) {
						const float *c = &fog_tmp[(y * FOG_W + x) * 3];
						ar = c[0] * FOG_W_K[0][0];
						ag = c[1] * FOG_W_K[0][1];
						ab = c[2] * FOG_W_K[0][2];
					}
					for (int k = 1; k <= 10; k++) {
						int uy = y - k;
						int dy = y + k;
						float sr = 0.0f, sg = 0.0f, sb = 0.0f;
						if (uy >= y0 && uy <= y1) {
							const float *c = &fog_tmp[(uy * FOG_W + x) * 3];
							sr += c[0];
							sg += c[1];
							sb += c[2];
						}
						if (dy >= y0 && dy <= y1) {
							const float *c = &fog_tmp[(dy * FOG_W + x) * 3];
							sr += c[0];
							sg += c[1];
							sb += c[2];
						}
						ar += sr * FOG_W_K[k][0];
						ag += sg * FOG_W_K[k][1];
						ab += sb * FOG_W_K[k][2];
					}
					// Suppress blur spill onto unvisited playable rooms/corridors so secret rooms never leak early
					// while keeping a tight smooth feather across immediate open doorway/corridor thresholds.
					float blk_v = 1.0f - 1.50f * ab;
					float blk_e = 1.0f - 1.80f * ab;
					float r = blk_v > 0.0f ? ar * blk_v : 0.0f;
					float g = blk_e > 0.0f ? ag * blk_e : 0.0f;
					if (r > 1.0f) r = 1.0f;
					if (g > 1.0f) g = 1.0f;
					uint8_t *o = &drow[x * 4];
					o[0] = (uint8_t)(r * 255.0f + 0.5f);
					o[1] = (uint8_t)(g * 255.0f + 0.5f);
				}
			}
		}
	}
	// Pack previous displayed (vis, exp) into B/A for zero-extra-tap temporal fade in Pass 1.
	if (prev_src == NULL || prev_blend < 0.0f) {
		for (int p = 0; p < FOG_TEXELS; p++) {
			uint8_t *pd = &dst[p * 4];
			pd[2] = pd[0];
			pd[3] = pd[1];
		}
	} else if (prev_blend >= 1.0f) {
		for (int p = 0; p < FOG_TEXELS; p++) {
			const uint8_t *ps = &prev_src[p * 4];
			uint8_t *pd = &dst[p * 4];
			pd[2] = ps[0];
			pd[3] = ps[1];
		}
	} else {
		for (int p = 0; p < FOG_TEXELS; p++) {
			const uint8_t *ps = &prev_src[p * 4];
			uint8_t *pd = &dst[p * 4];
			pd[2] = (uint8_t)((float)ps[2] + ((float)ps[0] - (float)ps[2]) * prev_blend + 0.5f);
			pd[3] = (uint8_t)((float)ps[3] + ((float)ps[1] - (float)ps[3]) * prev_blend + 0.5f);
		}
	}
	fog_has_prev = 1;
	last_fog_buf = dst;
	struct pdata d = { PARAM_FOG_UPLOAD, (uint16_t)slot, { 0.0f, 0.0f } };
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = spr;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
fog_box_vis(const uint8_t *buf, int qx, int qy, int pad) {
	int x0 = qx - pad;
	int x1 = qx + 1 + pad;
	int y0 = qy - pad;
	int y1 = qy + 1 + pad;
	if (x0 < 0) x0 = 0;
	if (x1 >= FOG_W) x1 = FOG_W - 1;
	if (y0 < 0) y0 = 0;
	if (y1 >= FOG_H) y1 = FOG_H - 1;
	for (int y = y0; y <= y1; y++) {
		const uint8_t *row = &buf[(y * FOG_W + x0) * 4];
		for (int x = x0; x <= x1; x++, row += 4) {
			// Shader discards fog_ve.g < 0.025; 6/255 = 0.0235 < 0.025 guarantees 100% discard across steady & fade.
			if (row[1] > 6 || row[3] > 6)
				return 1;
		}
	}
	return 0;
}

static int
lfog_cell_vis(lua_State *L) {
	if (last_fog_buf == NULL) {
		lua_pushinteger(L, 14);
		return 1;
	}
	int cx = (int)luaL_checkinteger(L, 1);
	int cy = (int)luaL_checkinteger(L, 2);
	int qx = (cx + FOG_OX) * 2 - 1;
	int qy = (cy + FOG_OY) * 2 - 1;
	int bits = 0;
	if (fog_box_vis(last_fog_buf, qx, qy, 1))
		bits = 14;
	else if (fog_box_vis(last_fog_buf, qx, qy, 3))
		bits = 12;
	else if (fog_box_vis(last_fog_buf, qx, qy, 6))
		bits = 8;
	lua_pushinteger(L, bits);
	return 1;
}

static int
ltake_fog_upload(lua_State *L) {
	if (pending_fog_ptr == NULL)
		return 0;
	const uint8_t *p = pending_fog_ptr;
	pending_fog_ptr = NULL;
	lua_pushlightuserdata(L, (void *)p);
	return 1;
}

static int
lfog_zero(lua_State *L) {
	lua_pushlightuserdata(L, (void *)fog_zero);
	return 1;
}

static inline float
sample_sh_h_bilinear(float fx, float fy) {
	int x0 = (int)fx;
	int y0 = (int)fy;
	int x1 = x0 + 1 < SH_W ? x0 + 1 : SH_W - 1;
	int y1 = y0 + 1 < SH_H ? y0 + 1 : SH_H - 1;
	float tx = fx - (float)x0;
	float ty = fy - (float)y0;
	const float *r0 = &sh_h[y0 * SH_W];
	const float *r1 = &sh_h[y1 * SH_W];
	float a = r0[x0] + (r0[x1] - r0[x0]) * tx;
	float b = r1[x0] + (r1[x1] - r1[x0]) * tx;
	return a + (b - a) * ty;
}

static int
lbuild_shadow(lua_State *L) {
	// Args: (gx, gy, gn, px, py, pz0, pz1, prx, pry, prot, pkind, pn, sun_x, sun_y, sun_z, spr)
	luaL_checktype(L, 1, LUA_TTABLE);
	luaL_checktype(L, 2, LUA_TTABLE);
	int gn = (int)luaL_checkinteger(L, 3);
	luaL_checktype(L, 4, LUA_TTABLE);
	luaL_checktype(L, 5, LUA_TTABLE);
	luaL_checktype(L, 6, LUA_TTABLE);
	luaL_checktype(L, 7, LUA_TTABLE);
	luaL_checktype(L, 8, LUA_TTABLE);
	luaL_checktype(L, 9, LUA_TTABLE);
	luaL_checktype(L, 10, LUA_TTABLE);
	luaL_checktype(L, 11, LUA_TTABLE);
	int pn = (int)luaL_checkinteger(L, 12);
	float sun_x = (float)luaL_checknumber(L, 13);
	float sun_y = (float)luaL_checknumber(L, 14);
	float sun_z = (float)luaL_checknumber(L, 15);
	int spr = (int)luaL_checkinteger(L, 16) - 1;

	for (int i = 0; i < SH_TEXELS; i++) {
		sh_h[i] = -0.46f;
		sh_base[i] = -0.46f;
	}

	// 1. Stamp raised walkable terrain / cliff plateaus (z = 0.0 vs lowered soil -0.46).
	for (int i = 1; i <= gn; i++) {
		lua_rawgeti(L, 1, i);
		int gx = (int)lua_tointeger(L, -1);
		lua_rawgeti(L, 2, i);
		int gy = (int)lua_tointeger(L, -1);
		lua_pop(L, 2);
		int qx = (gx + SH_OX) * SH_SCALE - 2;
		int qy = (gy + SH_OY) * SH_SCALE - 2;
		int x0 = qx < 0 ? 0 : qx;
		int x1 = qx + SH_SCALE - 1 >= SH_W ? SH_W - 1 : qx + SH_SCALE - 1;
		int y0 = qy < 0 ? 0 : qy;
		int y1 = qy + SH_SCALE - 1 >= SH_H ? SH_H - 1 : qy + SH_SCALE - 1;
		for (int y = y0; y <= y1; y++) {
			float *hr = &sh_h[y * SH_W];
			float *br = &sh_base[y * SH_W];
			for (int x = x0; x <= x1; x++) {
				hr[x] = 0.0f;
				br[x] = 0.0f;
			}
		}
	}

	// 2. Stamp 3D prop occluders (kind 1 = oriented box, kind 2 = dome/ellipsoid, kind 3 = open doorway jambs).
	float max_occ_h = 0.0f;
	for (int i = 1; i <= pn; i++) {
		lua_rawgeti(L, 4, i);
		float wx = (float)lua_tonumber(L, -1);
		lua_rawgeti(L, 5, i);
		float wy = (float)lua_tonumber(L, -1);
		lua_rawgeti(L, 6, i);
		float z0 = (float)lua_tonumber(L, -1);
		lua_rawgeti(L, 7, i);
		float z1 = (float)lua_tonumber(L, -1);
		lua_rawgeti(L, 8, i);
		float rx = (float)lua_tonumber(L, -1);
		lua_rawgeti(L, 9, i);
		float ry = (float)lua_tonumber(L, -1);
		lua_rawgeti(L, 10, i);
		float rot = (float)lua_tonumber(L, -1);
		lua_rawgeti(L, 11, i);
		int kind = (int)lua_tointeger(L, -1);
		lua_pop(L, 8);
		if (kind <= 0 || rx <= 0.01f || ry <= 0.01f || z1 <= -0.46f)
			continue;
		if (z1 > max_occ_h)
			max_occ_h = z1;
		float cr = cosf(rot);
		float sr = sinf(rot);
		float ex = fabsf(cr) * rx + fabsf(sr) * ry;
		float ey = fabsf(sr) * rx + fabsf(cr) * ry;
		int x0 = (int)floorf((wx - ex + (float)SH_OX) * (float)SH_SCALE);
		int x1 = (int)ceilf((wx + ex + (float)SH_OX) * (float)SH_SCALE);
		int y0 = (int)floorf((wy - ey + (float)SH_OY) * (float)SH_SCALE);
		int y1 = (int)ceilf((wy + ey + (float)SH_OY) * (float)SH_SCALE);
		if (x0 < 0) x0 = 0;
		if (x1 >= SH_W) x1 = SH_W - 1;
		if (y0 < 0) y0 = 0;
		if (y1 >= SH_H) y1 = SH_H - 1;
		float inv_rx = 1.0f / rx;
		float inv_ry = 1.0f / ry;
		float h_span = z1 - z0;
		if (h_span < 0.0f) h_span = 0.0f;
		for (int py = y0; py <= y1; py++) {
			float dy = ((float)py + 0.5f) * 0.25f - (float)SH_OY - wy;
			float *hr = &sh_h[py * SH_W];
			for (int px = x0; px <= x1; px++) {
				float dx = ((float)px + 0.5f) * 0.25f - (float)SH_OX - wx;
				float lx = cr * dx + sr * dy;
				float ly = -sr * dx + cr * dy;
				float ph = -10.0f;
				if (kind == 1) {
					if (fabsf(lx) <= rx && fabsf(ly) <= ry)
						ph = z1;
				} else if (kind == 2) {
					float nx = lx * inv_rx;
					float ny = ly * inv_ry;
					float r2 = nx * nx + ny * ny;
					if (r2 < 1.0f) {
						float dome = sqrtf(1.0f - r2);
						ph = z0 + h_span * (0.35f + 0.65f * dome);
					}
				} else if (kind == 3) {
					// Open doorway: leave center threshold open for sunlit beam, stamp twin jamb pillars.
					if (fabsf(lx) <= rx && fabsf(ly) <= ry && fabsf(lx) >= 0.28f)
						ph = z1;
				}
				if (ph > hr[px])
					hr[px] = ph;
			}
		}
	}

	// 3. Bake subtle ground/wall/cliff base Contact AO directly from the world heightfield.
	for (int y = 0; y < SH_H; y++) {
		int y_m1 = y > 0 ? y - 1 : 0;
		int y_p1 = y + 1 < SH_H ? y + 1 : SH_H - 1;
		int y_m2 = y > 1 ? y - 2 : 0;
		int y_p2 = y + 2 < SH_H ? y + 2 : SH_H - 1;
		const float *r0 = &sh_h[y * SH_W];
		const float *b0 = &sh_base[y * SH_W];
		const float *rm1 = &sh_h[y_m1 * SH_W];
		const float *rp1 = &sh_h[y_p1 * SH_W];
		const float *rm2 = &sh_h[y_m2 * SH_W];
		const float *rp2 = &sh_h[y_p2 * SH_W];
		float *aor = &sh_ao_tmp[y * SH_W];
		for (int x = 0; x < SH_W; x++) {
			float base_z = b0[x];
			int xm1 = x > 0 ? x - 1 : 0;
			int xp1 = x + 1 < SH_W ? x + 1 : SH_W - 1;
			int xm2 = x > 1 ? x - 2 : 0;
			int xp2 = x + 2 < SH_W ? x + 2 : SH_W - 1;
			float s1 = 0.0f;
			float d;
			d = r0[xm1] - base_z; if (d > 0.12f) s1 += d < 1.2f ? d : 1.2f;
			d = r0[xp1] - base_z; if (d > 0.12f) s1 += d < 1.2f ? d : 1.2f;
			d = rm1[x]  - base_z; if (d > 0.12f) s1 += d < 1.2f ? d : 1.2f;
			d = rp1[x]  - base_z; if (d > 0.12f) s1 += d < 1.2f ? d : 1.2f;
			float s2 = 0.0f;
			d = rm1[xm1] - base_z; if (d > 0.15f) s2 += d < 1.0f ? d : 1.0f;
			d = rm1[xp1] - base_z; if (d > 0.15f) s2 += d < 1.0f ? d : 1.0f;
			d = rp1[xm1] - base_z; if (d > 0.15f) s2 += d < 1.0f ? d : 1.0f;
			d = rp1[xp1] - base_z; if (d > 0.15f) s2 += d < 1.0f ? d : 1.0f;
			d = r0[xm2]  - base_z; if (d > 0.25f) s2 += (d < 1.0f ? d : 1.0f) * 0.5f;
			d = r0[xp2]  - base_z; if (d > 0.25f) s2 += (d < 1.0f ? d : 1.0f) * 0.5f;
			d = rm2[x]   - base_z; if (d > 0.25f) s2 += (d < 1.0f ? d : 1.0f) * 0.5f;
			d = rp2[x]   - base_z; if (d > 0.25f) s2 += (d < 1.0f ? d : 1.0f) * 0.5f;
			float ao = s1 * 0.11f + s2 * 0.055f;
			if (ao > 0.72f) ao = 0.72f;
			aor[x] = ao;
		}
	}
	// Gentle 3x3 smoothing on Contact AO into sh_base (no longer read after pass 3a).
	for (int y = 0; y < SH_H; y++) {
		int ym = y > 0 ? y - 1 : 0;
		int yp = y + 1 < SH_H ? y + 1 : SH_H - 1;
		const float *rm = &sh_ao_tmp[ym * SH_W];
		const float *r0 = &sh_ao_tmp[y * SH_W];
		const float *rp = &sh_ao_tmp[yp * SH_W];
		float *dst_ao = &sh_base[y * SH_W];
		for (int x = 0; x < SH_W; x++) {
			int xm = x > 0 ? x - 1 : 0;
			int xp = x + 1 < SH_W ? x + 1 : SH_W - 1;
			dst_ao[x] = (r0[x] * 4.0f + (r0[xm] + r0[xp] + rm[x] + rp[x]) * 2.0f
				+ (rm[xm] + rm[xp] + rp[xm] + rp[xp])) * (1.0f / 16.0f);
		}
	}

	// 4. Horizon-height raymarch toward sun (world-space 3D shadow volume encoded in R, Contact AO in G).
	uint32_t slot = (sh_write_idx++) & (SH_RING_N - 1);
	uint8_t *dst = sh_slots[slot];
	float horiz = sqrtf(sun_x * sun_x + sun_y * sun_y);
	int do_cast = (horiz > 1e-4f && sun_z > 0.05f && max_occ_h > -0.45f);
	float step_x = 0.0f, step_y = 0.0f, step_dz = 0.0f;
	int max_steps = 0;
	if (do_cast) {
		float ds = 0.20f;
		step_x = (sun_x / horiz) * (ds * (float)SH_SCALE);
		step_y = (sun_y / horiz) * (ds * (float)SH_SCALE);
		step_dz = (sun_z / horiz) * ds;
		float reach = (max_occ_h - SH_Z_MIN) / step_dz;
		max_steps = (int)ceilf(reach);
		if (max_steps > 24) max_steps = 24;
	}
	float inv_span = 1.0f / SH_Z_SPAN;
	for (int y = 0; y < SH_H; y++) {
		uint8_t *drow = &dst[y * SH_W * 4];
		const float *aor = &sh_base[y * SH_W];
		for (int x = 0; x < SH_W; x++) {
			float best = SH_Z_MIN;
			if (do_cast) {
				float fx = (float)x;
				float fy = (float)y;
				float drop = 0.0f;
				for (int k = 1; k <= max_steps; k++) {
					fx += step_x;
					fy += step_y;
					drop += step_dz;
					if (fx < 0.0f || fx > (float)(SH_W - 1) || fy < 0.0f || fy > (float)(SH_H - 1))
						break;
					if (max_occ_h - drop <= best)
						break;
					float cand = sample_sh_h_bilinear(fx, fy) - drop;
					if (cand > best)
						best = cand;
				}
			}
			float rn = (best - SH_Z_MIN) * inv_span;
			if (rn < 0.0f) rn = 0.0f;
			else if (rn > 1.0f) rn = 1.0f;
			float gn_v = aor[x];
			if (gn_v < 0.0f) gn_v = 0.0f;
			else if (gn_v > 1.0f) gn_v = 1.0f;
			uint8_t *o = &drow[x * 4];
			o[0] = (uint8_t)(rn * 255.0f + 0.5f);
			o[1] = (uint8_t)(gn_v * 255.0f + 0.5f);
			o[2] = 0;
			o[3] = 255;
		}
	}

	struct pdata d = { PARAM_SH_UPLOAD, (uint16_t)slot, { 0.0f, 0.0f } };
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = spr;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
ltake_shadow_upload(lua_State *L) {
	if (pending_sh_ptr == NULL)
		return 0;
	const uint8_t *p = pending_sh_ptr;
	pending_sh_ptr = NULL;
	lua_pushlightuserdata(L, (void *)p);
	return 1;
}

static int
lshadow_zero(lua_State *L) {
	lua_pushlightuserdata(L, (void *)sh_zero);
	return 1;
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
		{ "light", llight },
		{ "flush_gbuf", lflush_gbuf },
		{ "slice_z", lslice_z },
		{ "build_fog", lbuild_fog },
		{ "fog_cell_vis", lfog_cell_vis },
		{ "take_fog_upload", ltake_fog_upload },
		{ "fog_zero", lfog_zero },
		{ "build_shadow", lbuild_shadow },
		{ "take_shadow_upload", ltake_shadow_upload },
		{ "shadow_zero", lshadow_zero },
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
	lua_pushinteger(L, FOG_W);
	lua_setfield(L, -2, "fog_w");
	lua_pushinteger(L, FOG_H);
	lua_setfield(L, -2, "fog_h");
	lua_pushinteger(L, SH_W);
	lua_setfield(L, -2, "sh_w");
	lua_pushinteger(L, SH_H);
	lua_setfield(L, -2, "sh_h");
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
