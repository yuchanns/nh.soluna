#include <lua.h>
#include <lauxlib.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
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

#define SHD_SUN 6
#define SHD_GEOM_PKT 7
#define FOG_PKT 9
#define LIGHT_A 11
#define LIGHT_B 12
#define CHAR_NRM 13
#define ENV 14
#define PARAM 15
#define NPARAM 1
#define NENV_VEC4 13
#define NRAMP_VEC4 48
#define MAX_LIGHTS 128
#define LGRID_W 32
#define LGRID_H 24
#define LGRID_N (LGRID_W * LGRID_H)
#define LGRID_BANKS (MAX_LIGHTS / 32)
#define FOG_W 196
#define FOG_H 76
#define FOG_PAD 3
#define FOG_CW (80 + FOG_PAD * 2)
#define FOG_CH (21 + FOG_PAD * 2)
#define FOG_CELLS (FOG_CW * FOG_CH)
#define FOG_X0 11
#define FOG_Y0 11
#define DEEP_FOG_U8 7u
#define SHD_W 392
#define SHD_H 152
#define SHD_PIX (SHD_W * SHD_H)
#define SHD_Z_MIN (-0.60f)
#define SHD_Z_SPAN 3.60f
#define CHAR_FLAG 4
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

struct ground_inst {
	float pos[4];
	float p1[2];
	uint32_t pack[2];
};

struct slice_inst {
	float pos[4];
	uint32_t pack[4];
};

struct sky_inst {
	float pos[4];
};

struct post_inst {
	float pos[4];
	float src[4];
};

struct post_data {
	float vw;
	float vh;
	float bscale;
};

struct bloom_inst {
	float pos[4];
	float lim[4];
};

struct bloom_data {
	uint16_t mode;
	uint16_t pad;
	uint16_t dst_w;
	uint16_t dst_h;
	uint16_t src_w;
	uint16_t src_h;
};

struct env_block {
	float ev[NENV_VEC4 * 4];
	float ramp[NRAMP_VEC4 * 4];
};

struct light_a_data {
	uint16_t mode;
	uint16_t idx;
	float inv_rx;
	float inv_ry;
};

struct light_b_data {
	uint16_t tag;
	int16_t wz_q;
	int16_t ez_q;
	uint16_t cr_q;
	uint16_t cg_q;
	uint16_t cb_q;
};

struct fog_pkt_data {
	uint16_t mode;
	uint16_t pad;
	uint32_t ptr_lo;
	uint32_t ptr_hi;
};

struct fog_pkt {
	uint8_t rgba[FOG_W * FOG_H * 4];
};

struct shd_pkt_data {
	uint16_t mode;
	uint16_t pad;
	uint32_t ptr_lo;
	uint32_t ptr_hi;
};

struct shd_sun_data {
	uint16_t mode;
	uint16_t pad;
	float sun_dx;
	float sun_dy;
};

struct shd_geom_pkt {
	int min_x;
	int max_x;
	int min_y;
	int max_y;
	uint8_t occ_h[SHD_PIX];
	uint8_t sun_h[SHD_PIX];
	uint8_t can_h[SHD_PIX];
	uint8_t can_w[SHD_PIX];
	uint8_t floor[SHD_PIX];
	uint8_t ao[SHD_PIX];
};

struct light_item {
	float pos_invr[4];
	float emit_z[4];
	float col_p[4];
};

struct lights_block {
	uint32_t grid0[LGRID_N];
	struct light_item lb[MAX_LIGHTS];
	uint32_t grid_hi[(LGRID_BANKS - 1) * LGRID_N];
};

_Static_assert(sizeof(struct ground_inst) == 32, "ground_inst must be 32 bytes");
_Static_assert(sizeof(struct slice_inst) == 32, "slice_inst must be 32 bytes");
_Static_assert(sizeof(struct sky_inst) == 16, "sky_inst must be 16 bytes");
_Static_assert(sizeof(struct post_inst) == 32, "post_inst must be 32 bytes");
_Static_assert(sizeof(struct post_data) == MATERIAL_DATA_SIZE, "post_data must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct bloom_inst) == 32, "bloom_inst must be 32 bytes");
_Static_assert(sizeof(struct bloom_data) == MATERIAL_DATA_SIZE, "bloom_data must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct env_block) == (NENV_VEC4 + NRAMP_VEC4) * 16, "env_block size mismatch");
_Static_assert(sizeof(struct light_item) == 48, "light_item must be 48 bytes");
_Static_assert(offsetof(struct lights_block, lb) == LGRID_N * sizeof(uint32_t), "lights_block lb offset mismatch");
_Static_assert(offsetof(struct lights_block, grid_hi) == LGRID_N * sizeof(uint32_t) + MAX_LIGHTS * sizeof(struct light_item), "lights_block grid_hi offset mismatch");
_Static_assert(sizeof(struct lights_block) == LGRID_BANKS * LGRID_N * sizeof(uint32_t) + MAX_LIGHTS * sizeof(struct light_item), "lights_block size mismatch");
_Static_assert(sizeof(struct data) == MATERIAL_DATA_SIZE, "data must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct pdata) == MATERIAL_DATA_SIZE, "pdata must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct light_a_data) == MATERIAL_DATA_SIZE, "light_a_data must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct light_b_data) == MATERIAL_DATA_SIZE, "light_b_data must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct fog_pkt_data) == MATERIAL_DATA_SIZE, "fog_pkt_data must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct shd_pkt_data) == MATERIAL_DATA_SIZE, "shd_pkt_data must match MATERIAL_DATA_SIZE");
_Static_assert(sizeof(struct shd_sun_data) == MATERIAL_DATA_SIZE, "shd_sun_data must match MATERIAL_DATA_SIZE");

struct model_info {
	int base;
	int count;
	float z;
	float inv_scale;
	float inv_z_scale;
	uint32_t aspect_q;
	uint32_t flags;
};

static int gbuf_id = 0;
static int ground_id = 0;
static int sky_id = 0;
static int bloom_id = 0;
static int post_id = 0;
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
static int env_ramp_uploaded = 0;
static struct lights_block lights_data;
static int lights_count = 0;
static int lights_dirty = 0;
// Main logic thread fog state (blur + SAT + pending handoff); never touched by render thread.
static uint8_t main_fog_raw[FOG_CELLS];
static uint8_t main_fog_hr[FOG_CH][FOG_W];
static uint8_t main_fog_hg[FOG_CH][FOG_W];
static uint8_t main_fog_hb[FOG_CH][FOG_W];
static const uint8_t fog_zero_row[FOG_W];
static uint8_t main_fog_rgba[FOG_W * FOG_H * 4];
static uint16_t main_fog_sat[FOG_H + 1][FOG_W + 1];
static struct fog_pkt *main_pending_fog_pkt = NULL;
// Render thread fog upload staging buffer; never touched by main logic thread.
static uint8_t fog_rgba[FOG_W * FOG_H * 4];
static int fog_dirty = 0;
static struct shd_geom_pkt *stage_shd_geom = NULL;
static uint8_t stage_shd_ao_src[SHD_PIX];
static struct shd_geom_pkt *render_shd_geom = NULL;
static uint8_t shd_rgba[SHD_PIX * 4];
static float shd_sun_dx = 0.0f;
static float shd_sun_dy = 0.0f;
static int shd_geom_dirty = 0;
static int shd_sun_dirty = 0;
static struct model_info models[MAX_MODELS];

static inline uint8_t
encode_shd_z(float z) {
	if (z <= SHD_Z_MIN + 0.005f)
		return 0u;
	float t = (z - SHD_Z_MIN) * (255.0f / SHD_Z_SPAN);
	if (t >= 255.0f) return 255u;
	if (t < 1.0f) return 1u;
	return (uint8_t)lrintf(t);
}

static inline float
decode_shd_z(uint8_t q) {
	return q == 0u ? SHD_Z_MIN : ((float)q * (SHD_Z_SPAN / 255.0f) + SHD_Z_MIN);
}

static void
stamp_shd_caster(struct shd_geom_pkt *g, uint8_t *ao_src, float wx, float wy, int shape, uint8_t w, float hx, float hy, float zhi, uint8_t fl) {
	if (shape == 1 || shape == 4 || shape == 5) {
		// Ensure circular/elliptical casters always cover nearest 4-texel/tile sample centers (dist <= sqrt(2)/8 ~= 0.177)
		if (hx < 0.18f) hx = 0.18f;
		if (hy < 0.18f) hy = 0.18f;
	}
	float reach_x = (shape == 3) ? hy : hx;
	float reach_y = (shape == 3 || (shape >= 7 && shape <= 15)) ? hx : hy;
	int tx0 = (int)floorf((wx - reach_x + 9.0f) * 4.0f);
	int tx1 = (int)ceilf((wx + reach_x + 9.0f) * 4.0f) - 1;
	int ty0 = (int)floorf((wy - reach_y + 9.0f) * 4.0f);
	int ty1 = (int)ceilf((wy + reach_y + 9.0f) * 4.0f) - 1;
	if (tx1 < 0 || tx0 >= SHD_W || ty1 < 0 || ty0 >= SHD_H)
		return;
	if (tx0 < 0) tx0 = 0;
	if (tx1 >= SHD_W) tx1 = SHD_W - 1;
	if (ty0 < 0) ty0 = 0;
	if (ty1 >= SHD_H) ty1 = SHD_H - 1;
	if (tx0 < g->min_x) g->min_x = tx0;
	if (tx1 > g->max_x) g->max_x = tx1;
	if (ty0 < g->min_y) g->min_y = ty0;
	if (ty1 > g->max_y) g->max_y = ty1;

	uint8_t zhi_q = encode_shd_z(zhi);
	float inv_hx = hx > 1e-4f ? (1.0f / hx) : 0.0f;
	float inv_hy = hy > 1e-4f ? (1.0f / hy) : 0.0f;
	uint8_t ao_tag = (fl & 4u) ? ((fl & 8u) ? 1u : 2u) : 0u;
	float zhi_f = decode_shd_z(zhi_q);

	for (int ty = ty0; ty <= ty1; ty++) {
		float dy = ((float)ty + 0.5f) * 0.25f - 9.0f - wy;
		float ady = fabsf(dy);
		int row = ty * SHD_W;
		for (int tx = tx0; tx <= tx1; tx++) {
			float dx = ((float)tx + 0.5f) * 0.25f - 9.0f - wx;
			float adx = fabsf(dx);
			int idx = row + tx;
			if (shape == 6) {
				if (adx <= hx && ady <= hy)
					g->floor[idx] = 1u;
				continue;
			}
			if (shape == 2 || shape == 3) {
				float along = (shape == 2) ? adx : ady;
				float across = (shape == 2) ? ady : adx;
				if (along <= hx && across <= hy) {
					if (along >= 0.24f) {
						if ((fl & 1u) && zhi_q > g->occ_h[idx]) g->occ_h[idx] = zhi_q;
						if ((fl & 2u) && zhi_q > g->sun_h[idx]) g->sun_h[idx] = zhi_q;
						if (ao_tag > ao_src[idx]) ao_src[idx] = ao_tag;
					} else if ((fl & 2u) && zhi_f > 1.0f) {
						// Tall open_door gatehouse roof casts overhead sun shadow while keeping doorway open to lights
						if (zhi_q > g->can_h[idx]) {
							g->can_h[idx] = zhi_q;
							if (w > g->can_w[idx]) g->can_w[idx] = w;
						}
					}
				}
				continue;
			}
			int hit = 0;
			if (shape == 0) {
				hit = (adx <= hx && ady <= hy);
			} else if (shape == 1 || shape == 4 || shape == 5) {
				float nx = dx * inv_hx;
				float ny = dy * inv_hy;
				hit = (nx * nx + ny * ny <= 1.0f);
			} else if (shape == 7) {
				hit = ((dx >= -hy && dx <= hx && ady <= hy) || (dy >= -hy && dy <= hx && adx <= hy));
			} else if (shape == 8) {
				hit = ((dx <= hy && dx >= -hx && ady <= hy) || (dy >= -hy && dy <= hx && adx <= hy));
			} else if (shape == 9) {
				hit = ((dx <= hy && dx >= -hx && ady <= hy) || (dy <= hy && dy >= -hx && adx <= hy));
			} else if (shape == 10) {
				hit = ((dx >= -hy && dx <= hx && ady <= hy) || (dy <= hy && dy >= -hx && adx <= hy));
			} else if (shape == 11) {
				hit = ((adx <= hx && ady <= hy) || (dy >= -hy && dy <= hx && adx <= hy));
			} else if (shape == 12) {
				hit = ((ady <= hx && adx <= hy) || (dx <= hy && dx >= -hx && ady <= hy));
			} else if (shape == 13) {
				hit = ((adx <= hx && ady <= hy) || (dy <= hy && dy >= -hx && adx <= hy));
			} else if (shape == 14) {
				hit = ((ady <= hx && adx <= hy) || (dx >= -hy && dx <= hx && ady <= hy));
			} else if (shape == 15) {
				hit = ((adx <= hx && ady <= hy) || (ady <= hx && adx <= hy));
			}
			if (!hit)
				continue;
			if (shape == 4 || shape == 5) {
				if ((fl & 2u) && zhi_q > g->can_h[idx]) {
					g->can_h[idx] = zhi_q;
					if (w > g->can_w[idx]) g->can_w[idx] = w;
				}
				if (ao_tag > ao_src[idx]) ao_src[idx] = ao_tag;
			} else {
				if ((fl & 1u) && zhi_q > g->occ_h[idx]) g->occ_h[idx] = zhi_q;
				if ((fl & 2u) && zhi_q > g->sun_h[idx]) g->sun_h[idx] = zhi_q;
				if (ao_tag > ao_src[idx]) ao_src[idx] = ao_tag;
			}
		}
	}
}
static int model_n = 0;
static uint8_t sprite_model[MAX_SPRITES];
static uint32_t nrm_pack[MAX_SPRITES];

static material_error
submit(const struct material_item *item, void *out) {
	struct inst *p = (struct inst *)out;
	const struct data *d = (const struct data *)item->data;
	if (d->mode == PARAM) {
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < NPARAM * 2) {
			prm[q->index * 2] = q->v[0];
			prm[q->index * 2 + 1] = q->v[1];
		}
		return NULL;
	}
	if (d->mode == ENV) {
		const struct pdata *q = (const struct pdata *)item->data;
		if (q->index < NENV_VEC4 * 2) {
			int off = q->index * 2;
			float v0 = q->v[0];
			float v1 = q->v[1];
			if (q->index == 3) {
				int lc = (int)v1;
				if (lc < 0) lc = 0;
				else if (lc > MAX_LIGHTS) lc = MAX_LIGHTS;
				if (lc != lights_count) {
					lights_count = lc;
					lights_dirty = 1;
				}
				v1 = (float)lc;
			}
			if (env_data.ev[off] != v0 || env_data.ev[off + 1] != v1) {
				env_data.ev[off] = v0;
				env_data.ev[off + 1] = v1;
				env_dirty = 1;
				if (q->index == 13)
					lights_dirty = 1;
			}
		}
		return NULL;
	}
	if (d->mode == LIGHT_A) {
		const struct light_a_data *q = (const struct light_a_data *)item->data;
		if (q->idx < MAX_LIGHTS) {
			float *dst = lights_data.lb[q->idx].pos_invr;
			if (dst[0] != item->x || dst[1] != item->y || dst[2] != q->inv_rx || dst[3] != q->inv_ry) {
				dst[0] = item->x;
				dst[1] = item->y;
				dst[2] = q->inv_rx;
				dst[3] = q->inv_ry;
				lights_dirty = 1;
			}
		}
		return NULL;
	}
	if ((d->mode & 0xffu) == LIGHT_B) {
		const struct light_b_data *q = (const struct light_b_data *)item->data;
		int idx = (int)(q->tag >> 8);
		if (idx < MAX_LIGHTS) {
			float wz = (float)q->wz_q * (1.0f / 1024.0f);
			float ez = (float)q->ez_q * (1.0f / 1024.0f);
			float cr = (float)q->cr_q * (1.0f / 16384.0f);
			float cg = (float)q->cg_q * (1.0f / 16384.0f);
			float cb = (float)q->cb_q * (1.0f / 16384.0f);
			float *ezd = lights_data.lb[idx].emit_z;
			float *cd = lights_data.lb[idx].col_p;
			if (ezd[0] != item->x || ezd[1] != item->y || ezd[2] != wz || ezd[3] != ez
				|| cd[0] != cr || cd[1] != cg || cd[2] != cb) {
				ezd[0] = item->x;
				ezd[1] = item->y;
				ezd[2] = wz;
				ezd[3] = ez;
				cd[0] = cr;
				cd[1] = cg;
				cd[2] = cb;
				cd[3] = 0.0f;
				lights_dirty = 1;
			}
		}
		return NULL;
	}
	if (d->mode == SHD_GEOM_PKT) {
		const struct shd_pkt_data *q = (const struct shd_pkt_data *)item->data;
		uint64_t addr = ((uint64_t)q->ptr_hi << 32) | (uint64_t)q->ptr_lo;
		struct shd_geom_pkt *pkt = (struct shd_geom_pkt *)(uintptr_t)addr;
		if (render_shd_geom)
			free(render_shd_geom);
		render_shd_geom = pkt;
		if (pkt) {
			shd_geom_dirty = 1;
		} else {
			shd_geom_dirty = 0;
			shd_sun_dirty = 0;
		}
		return NULL;
	}
	if (d->mode == SHD_SUN) {
		const struct shd_sun_data *q = (const struct shd_sun_data *)item->data;
		if (shd_sun_dx != q->sun_dx || shd_sun_dy != q->sun_dy) {
			shd_sun_dx = q->sun_dx;
			shd_sun_dy = q->sun_dy;
			shd_sun_dirty = 1;
		}
		return NULL;
	}
	if (d->mode == FOG_PKT) {
		const struct fog_pkt_data *q = (const struct fog_pkt_data *)item->data;
		uint64_t addr = ((uint64_t)q->ptr_hi << 32) | (uint64_t)q->ptr_lo;
		struct fog_pkt *pkt = (struct fog_pkt *)(uintptr_t)addr;
		if (pkt) {
			memcpy(fog_rgba, pkt->rgba, sizeof(fog_rgba));
			free(pkt);
			fog_dirty = 1;
		}
		return NULL;
	}
	if (d->mode == CHAR_NRM) {
		if (item->sprite >= 0 && item->sprite < MAX_SPRITES) {
			int nu = (int)item->rect.u;
			int nv = (int)item->rect.v;
			nrm_pack[item->sprite] = (nu >= 0 && nu < 4096 && nv >= 0 && nv < 4096)
				? (uint32_t)(nu + nv * 4096 + 1)
				: 0u;
		}
		return NULL;
	}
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
			if (nspr >= 0 && nspr < MAX_SPRITES)
				npack = (float)nrm_pack[nspr];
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
	p->mode = (uint32_t)d->mode | ((uint32_t)d->flags << 8);
	return NULL;
}

static material_error
submit_ground(const struct material_item *item, void *out) {
	struct ground_inst *p = (struct ground_inst *)out;
	const struct data *d = (const struct data *)item->data;
	uint32_t gkind = 0u;
	if (d->flags & GROUND_SIDE) {
		gkind = 2u + ((uint32_t)(d->flags >> 14) & 3u);
	} else if (d->flags & GROUND_SOIL) {
		gkind = 1u;
	}
	uint32_t u = (uint32_t)(uint16_t)(int)item->rect.u;
	uint32_t v = (uint32_t)(uint16_t)(int)item->rect.v;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = prm[0];
	p->pos[3] = prm[1];
	p->p1[0] = prm[2];
	p->p1[1] = d->z;
	p->pack[0] = u | (v << 16);
	p->pack[1] = ((uint32_t)d->a & 4095u)
		| (((uint32_t)d->b & 4095u) << 12)
		| (gkind << 24)
		| (prm[3] > 0.5f ? 0x80000000u : 0u);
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
		| ((m->flags & 0x7fffu) << 16)
		| (prm[3] > 0.5f ? 0x80000000u : 0u);
	return NULL;
}

static material_error
submit_sky(const struct material_item *item, void *out) {
	struct sky_inst *p = (struct sky_inst *)out;
	const struct data *d = (const struct data *)item->data;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = d->flags ? -(float)d->a : (float)d->a;
	p->pos[3] = (float)d->b;
	return NULL;
}

static material_error
submit_bloom(const struct material_item *item, void *out) {
	struct bloom_inst *p = (struct bloom_inst *)out;
	const struct bloom_data *d = (const struct bloom_data *)item->data;
	p->pos[0] = 0.0f;
	p->pos[1] = 0.0f;
	p->pos[2] = (float)d->dst_w;
	p->pos[3] = (float)d->dst_h;
	p->lim[0] = (float)d->src_w;
	p->lim[1] = (float)d->src_h;
	p->lim[2] = (float)d->mode;
	p->lim[3] = 0.0f;
	return NULL;
}

static material_error
submit_post(const struct material_item *item, void *out) {
	struct post_inst *p = (struct post_inst *)out;
	const struct post_data *d = (const struct post_data *)item->data;
	float vw = d->vw;
	float vh = d->vh;
	float bs = d->bscale > 0.0f ? d->bscale : 1.0f;
	p->pos[0] = item->x;
	p->pos[1] = item->y;
	p->pos[2] = vw * bs;
	p->pos[3] = vh * bs;
	p->src[0] = vw;
	p->src[1] = vh;
	p->src[2] = 1.0f / bs;
	p->src[3] = 0.0f;
	return NULL;
}

static void
pipeline_gbuf(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_gbuf_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_src].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_rc].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_p0].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_gbuf_mode].format = SG_VERTEXFORMAT_UINT;
	desc->color_count = 2;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = true;
}

static void
pipeline_ground(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_ground_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_ground_p1].format = SG_VERTEXFORMAT_FLOAT2;
	desc->layout.attrs[ATTR_ground_pack].format = SG_VERTEXFORMAT_UINT2;
	desc->color_count = 2;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = true;
}

static void
pipeline_slices(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_slices_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_slices_pack].format = SG_VERTEXFORMAT_UINT4;
	desc->color_count = 2;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = true;
}

static void
pipeline_sky(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_sky_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->color_count = 2;
	desc->depth.compare = SG_COMPAREFUNC_GREATER_EQUAL;
	desc->depth.write_enabled = false;
}

static void
pipeline_bloom(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_bloom_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_bloom_lim].format = SG_VERTEXFORMAT_FLOAT4;
	desc->color_count = 1;
	desc->depth.compare = SG_COMPAREFUNC_ALWAYS;
	desc->depth.write_enabled = false;
}

static void
pipeline_post(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_post_pos].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_post_src].format = SG_VERTEXFORMAT_FLOAT4;
	desc->color_count = 1;
	desc->depth.compare = SG_COMPAREFUNC_ALWAYS;
	desc->depth.write_enabled = false;
}

static const struct material_hook hooks_gbuf[] = {
	{ "shader", { .shader = gbuf_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_gbuf } },
	{ "submit", { .submit = submit } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_ground[] = {
	{ "shader", { .shader = ground_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_ground } },
	{ "submit", { .submit = submit_ground } },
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

static const struct material_hook hooks_bloom[] = {
	{ "shader", { .shader = bloom_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_bloom } },
	{ "submit", { .submit = submit_bloom } },
	{ NULL, { NULL } },
};

static const struct material_hook hooks_post[] = {
	{ "shader", { .shader = post_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_post } },
	{ "submit", { .submit = submit_post } },
	{ NULL, { NULL } },
};

static int
lset_id(lua_State *L) {
	gbuf_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lset_ground_id(lua_State *L) {
	ground_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lset_sky_id(lua_State *L) {
	sky_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lset_bloom_id(lua_State *L) {
	bloom_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lset_post_id(lua_State *L) {
	post_id = (int)luaL_checkinteger(L, 1);
	return 0;
}

static int
lview(lua_State *L) {
	luaL_checktype(L, 1, LUA_TUSERDATA);
	lua_getiuservalue(L, 1, 1);
	return 1;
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
	memset(nrm_pack, 0, sizeof(nrm_pack));
	return 0;
}

static int
push_data_item(lua_State *L, int mat_id) {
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
	return material_push(L, mat_id, &item);
}

static int
lpush(lua_State *L) {
	return push_data_item(L, gbuf_id);
}

static int
lground_push(lua_State *L) {
	return push_data_item(L, ground_id);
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
	d.flags = lua_toboolean(L, 3) ? 1u : 0u;
	d.a = (uint16_t)luaL_checkinteger(L, 1);
	d.b = (uint16_t)luaL_checkinteger(L, 2);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = -1;
	item.data = &d;
	return material_push(L, sky_id, &item);
}

static int
lbloom(lua_State *L) {
	struct bloom_data d;
	memset(&d, 0, sizeof(d));
	d.mode = (uint16_t)luaL_checkinteger(L, 2);
	d.dst_w = (uint16_t)luaL_checkinteger(L, 3);
	d.dst_h = (uint16_t)luaL_checkinteger(L, 4);
	d.src_w = (uint16_t)luaL_checkinteger(L, 5);
	d.src_h = (uint16_t)luaL_checkinteger(L, 6);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 1) - 1;
	item.data = &d;
	return material_push(L, bloom_id, &item);
}

static int
lpost_tex(lua_State *L) {
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 1) - 1;
	return material_push(L, post_id, &item);
}

static int
lpost(lua_State *L) {
	struct post_data d;
	memset(&d, 0, sizeof(d));
	d.vw = (float)luaL_checknumber(L, 4);
	d.vh = (float)luaL_checknumber(L, 5);
	d.bscale = (float)luaL_optnumber(L, 6, 1.0);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = (int)luaL_checkinteger(L, 1) - 1;
	item.x = (float)luaL_checknumber(L, 2);
	item.y = (float)luaL_checknumber(L, 3);
	item.data = &d;
	return material_push(L, post_id, &item);
}

static int16_t
quant_z(float v) {
	float s = v * 1024.0f;
	if (s >= 32767.0f) return 32767;
	if (s <= -32768.0f) return -32768;
	return (int16_t)lrintf(s);
}

static uint16_t
quant_col(float v) {
	if (v <= 0.0f) return 0u;
	float s = v * 16384.0f;
	if (s >= 65535.0f) return 65535u;
	return (uint16_t)lrintf(s);
}

static int
llight(lua_State *L) {
	int idx = (int)luaL_checkinteger(L, 1);
	if (idx < 0 || idx >= MAX_LIGHTS)
		return luaL_error(L, "Invalid light index %d", idx);
	int spr = (int)luaL_checkinteger(L, 2) - 1;
	struct light_a_data da;
	da.mode = LIGHT_A;
	da.idx = (uint16_t)idx;
	da.inv_rx = (float)luaL_checknumber(L, 5);
	da.inv_ry = (float)luaL_checknumber(L, 6);
	struct material_push_item item_a;
	memset(&item_a, 0, sizeof(item_a));
	item_a.x = (float)luaL_checknumber(L, 3);
	item_a.y = (float)luaL_checknumber(L, 4);
	item_a.sprite = spr;
	item_a.data = &da;
	material_push(L, gbuf_id, &item_a);

	struct light_b_data db;
	db.tag = (uint16_t)(LIGHT_B | ((uint16_t)idx << 8));
	db.wz_q = quant_z((float)luaL_checknumber(L, 9));
	db.ez_q = quant_z((float)luaL_checknumber(L, 10));
	db.cr_q = quant_col((float)luaL_checknumber(L, 11));
	db.cg_q = quant_col((float)luaL_checknumber(L, 12));
	db.cb_q = quant_col((float)luaL_checknumber(L, 13));
	struct material_push_item item_b;
	memset(&item_b, 0, sizeof(item_b));
	item_b.x = (float)luaL_checknumber(L, 7);
	item_b.y = (float)luaL_checknumber(L, 8);
	item_b.sprite = spr;
	item_b.data = &db;
	material_push(L, gbuf_id, &item_b);
	return 2;
}

static int
lenv_commit(lua_State *L) {
	if (!env_dirty)
		return 0;
	env_dirty = 0;
	lua_pushlightuserdata(L, &env_data);
	if (!env_ramp_uploaded) {
		env_ramp_uploaded = 1;
		lua_pushinteger(L, (lua_Integer)sizeof(env_data));
	} else {
		lua_pushinteger(L, (lua_Integer)sizeof(env_data.ev));
	}
	return 2;
}

static void
build_light_grid(int n) {
	memset(lights_data.grid0, 0, sizeof(lights_data.grid0));
	if (n > 32) {
		int hi_banks = (n - 1) >> 5;
		memset(lights_data.grid_hi, 0, (size_t)hi_banks * LGRID_N * sizeof(uint32_t));
	}
	float inv_w = env_data.ev[26];
	float inv_h = env_data.ev[27];
	if (inv_w <= 0.0f || inv_h <= 0.0f)
		return;
	float vw = 1.0f / inv_w;
	float vh = 1.0f / inv_h;
	float cw = vw * (1.0f / (float)LGRID_W);
	float ch = vh * (1.0f / (float)LGRID_H);
	for (int i = 0; i < n; i++) {
		const float *pa = lights_data.lb[i].pos_invr;
		float u = pa[0];
		float v = pa[1];
		float irx = pa[2];
		float iry = pa[3];
		if (irx <= 0.0f || iry <= 0.0f)
			continue;
		float rx_p = 1.0f / irx + 1.0f;
		float ry_p = 1.0f / iry + 1.0f;
		int tx0 = (int)floorf((u - rx_p) * inv_w * (float)LGRID_W);
		int tx1 = (int)floorf((u + rx_p) * inv_w * (float)LGRID_W);
		int ty0 = (int)floorf((v - ry_p) * inv_h * (float)LGRID_H);
		int ty1 = (int)floorf((v + ry_p) * inv_h * (float)LGRID_H);
		if (tx1 < 0 || tx0 >= LGRID_W || ty1 < 0 || ty0 >= LGRID_H)
			continue;
		if (tx0 < 0) tx0 = 0;
		if (tx1 >= LGRID_W) tx1 = LGRID_W - 1;
		if (ty0 < 0) ty0 = 0;
		if (ty1 >= LGRID_H) ty1 = LGRID_H - 1;
		float irx_p = 1.0f / rx_p;
		float iry_p = 1.0f / ry_p;
		uint32_t *bank = (i < 32)
			? lights_data.grid0
			: (lights_data.grid_hi + (size_t)((i >> 5) - 1) * LGRID_N);
		uint32_t bit = 1u << (i & 31);
		for (int ty = ty0; ty <= ty1; ty++) {
			float y0 = (float)ty * ch;
			float y1 = (float)(ty + 1) * ch;
			float cy = v < y0 ? y0 : (v > y1 ? y1 : v);
			float dy = (cy - v) * iry_p;
			float dy2 = dy * dy;
			if (dy2 > 1.0f)
				continue;
			float rem = 1.0f - dy2;
			uint32_t *row = bank + ty * LGRID_W;
			for (int tx = tx0; tx <= tx1; tx++) {
				float x0 = (float)tx * cw;
				float x1 = (float)(tx + 1) * cw;
				float cx = u < x0 ? x0 : (u > x1 ? x1 : u);
				float dx = (cx - u) * irx_p;
				if (dx * dx <= rem)
					row[tx] |= bit;
			}
		}
	}
}

// Fixed-point 16-bit Gaussian weights matching d215da9 FOG_W[11] (round(w * 65536)).
static const uint32_t FOG_WR[11] = {
	12450u, 11116u, 7911u, 4488u, 2029u, 731u, 210u, 48u, 9u, 1u, 0u
};
static const uint32_t FOG_WG[11] = {
	7934u, 7578u, 6603u, 5248u, 3806u, 2518u, 1519u, 836u, 420u, 192u, 80u
};
static const uint32_t FOG_WB[6] = {
	23768u, 15723u, 4552u, 577u, 32u, 1u
};

static inline uint8_t
clamp_u8_q16(uint32_t v) {
	uint32_t c = (v * 255u + 32768u) >> 16;
	return c > 255u ? 255u : (uint8_t)c;
}

static void
rebuild_fog_sat(int use_prev) {
	memset(main_fog_sat[0], 0, sizeof(main_fog_sat[0]));
	for (int y = 0; y < FOG_H; y++) {
		const uint8_t *src_row = main_fog_rgba + y * FOG_W * 4;
		const uint16_t *prev_sat = main_fog_sat[y];
		uint16_t *cur_sat = main_fog_sat[y + 1];
		uint16_t row_sum = 0;
		cur_sat[0] = 0;
		for (int x = 0; x < FOG_W; x++) {
			const uint8_t *px = src_row + x * 4;
			uint8_t v = px[1];
			if (use_prev && px[3] > v)
				v = px[3];
			if (v >= DEEP_FOG_U8)
				row_sum++;
			cur_sat[x + 1] = (uint16_t)(prev_sat[x + 1] + row_sum);
		}
	}
}

static void
build_main_fog_map(int snap) {
	int min_cx = FOG_CW, max_cx = -1;
	int min_cy = FOG_CH, max_cy = -1;
	for (int cy = 0; cy < FOG_CH; cy++) {
		const uint8_t *row = main_fog_raw + cy * FOG_CW;
		for (int cx = 0; cx < FOG_CW; cx++) {
			if (row[cx] != 0) {
				if (cx < min_cx) min_cx = cx;
				if (cx > max_cx) max_cx = cx;
				if (cy < min_cy) min_cy = cy;
				if (cy > max_cy) max_cy = cy;
			}
		}
	}
	if (max_cx < min_cx) {
		for (int i = 0; i < FOG_W * FOG_H; i++) {
			uint8_t *px = &main_fog_rgba[i * 4];
			px[0] = 0u;
			px[1] = 0u;
			if (snap) {
				px[2] = 0u;
				px[3] = 0u;
			}
		}
		return;
	}
	int fx0 = FOG_X0 + min_cx * 2 - 10;
	int fx1 = FOG_X0 + max_cx * 2 + 1 + 10;
	int fy0 = FOG_Y0 + min_cy * 2 - 10;
	int fy1 = FOG_Y0 + max_cy * 2 + 1 + 10;
	if (fx0 < 0) fx0 = 0;
	if (fx1 >= FOG_W) fx1 = FOG_W - 1;
	if (fy0 < 0) fy0 = 0;
	if (fy1 >= FOG_H) fy1 = FOG_H - 1;

	// Horizontal 21-tap Gaussian per unique cell row (planar branchless SIMD-friendly).
	uint8_t rr[FOG_W + 20], rg[FOG_W + 20], rb[FOG_W + 20];
	memset(rr, 0, sizeof(rr));
	memset(rg, 0, sizeof(rg));
	memset(rb, 0, sizeof(rb));
	for (int cy = min_cy; cy <= max_cy; cy++) {
		const uint8_t *raw_row = main_fog_raw + cy * FOG_CW;
		for (int cx = min_cx; cx <= max_cx; cx++) {
			uint8_t fl = raw_row[cx];
			int p = 10 + FOG_X0 + cx * 2;
			uint8_t vr = fl & 1u;
			uint8_t vg = (fl >> 1) & 1u;
			uint8_t vb = (fl >> 2) & 1u;
			rr[p] = vr; rr[p + 1] = vr;
			rg[p] = vg; rg[p + 1] = vg;
			rb[p] = vb; rb[p + 1] = vb;
		}
		uint8_t *hr = main_fog_hr[cy];
		uint8_t *hg = main_fog_hg[cy];
		uint8_t *hb = main_fog_hb[cy];
		for (int x = fx0; x <= fx1; x++) {
			int p = x + 10;
			uint32_t sr = (uint32_t)rr[p] * FOG_WR[0]
				+ (uint32_t)(rr[p - 1] + rr[p + 1]) * FOG_WR[1]
				+ (uint32_t)(rr[p - 2] + rr[p + 2]) * FOG_WR[2]
				+ (uint32_t)(rr[p - 3] + rr[p + 3]) * FOG_WR[3]
				+ (uint32_t)(rr[p - 4] + rr[p + 4]) * FOG_WR[4]
				+ (uint32_t)(rr[p - 5] + rr[p + 5]) * FOG_WR[5]
				+ (uint32_t)(rr[p - 6] + rr[p + 6]) * FOG_WR[6]
				+ (uint32_t)(rr[p - 7] + rr[p + 7]) * FOG_WR[7]
				+ (uint32_t)(rr[p - 8] + rr[p + 8]) * FOG_WR[8]
				+ (uint32_t)(rr[p - 9] + rr[p + 9]) * FOG_WR[9];
			uint32_t sg = (uint32_t)rg[p] * FOG_WG[0]
				+ (uint32_t)(rg[p - 1] + rg[p + 1]) * FOG_WG[1]
				+ (uint32_t)(rg[p - 2] + rg[p + 2]) * FOG_WG[2]
				+ (uint32_t)(rg[p - 3] + rg[p + 3]) * FOG_WG[3]
				+ (uint32_t)(rg[p - 4] + rg[p + 4]) * FOG_WG[4]
				+ (uint32_t)(rg[p - 5] + rg[p + 5]) * FOG_WG[5]
				+ (uint32_t)(rg[p - 6] + rg[p + 6]) * FOG_WG[6]
				+ (uint32_t)(rg[p - 7] + rg[p + 7]) * FOG_WG[7]
				+ (uint32_t)(rg[p - 8] + rg[p + 8]) * FOG_WG[8]
				+ (uint32_t)(rg[p - 9] + rg[p + 9]) * FOG_WG[9]
				+ (uint32_t)(rg[p - 10] + rg[p + 10]) * FOG_WG[10];
			uint32_t sb = (uint32_t)rb[p] * FOG_WB[0]
				+ (uint32_t)(rb[p - 1] + rb[p + 1]) * FOG_WB[1]
				+ (uint32_t)(rb[p - 2] + rb[p + 2]) * FOG_WB[2]
				+ (uint32_t)(rb[p - 3] + rb[p + 3]) * FOG_WB[3]
				+ (uint32_t)(rb[p - 4] + rb[p + 4]) * FOG_WB[4]
				+ (uint32_t)(rb[p - 5] + rb[p + 5]) * FOG_WB[5];
			hr[x] = clamp_u8_q16(sr);
			hg[x] = clamp_u8_q16(sg);
			hb[x] = clamp_u8_q16(sb);
		}
	}

	// Vertical 21-tap Gaussian + unvisited-room spill suppression (pre-resolved row pointers, branchless x loop).
	const uint8_t *row_r[FOG_H], *row_g[FOG_H], *row_b[FOG_H];
	for (int y = 0; y < FOG_H; y++) {
		int cy = (y >= FOG_Y0) ? ((y - FOG_Y0) >> 1) : -1;
		if (cy >= min_cy && cy <= max_cy) {
			row_r[y] = main_fog_hr[cy];
			row_g[y] = main_fog_hg[cy];
			row_b[y] = main_fog_hb[cy];
		} else {
			row_r[y] = fog_zero_row;
			row_g[y] = fog_zero_row;
			row_b[y] = fog_zero_row;
		}
	}
	for (int y = 0; y < FOG_H; y++) {
		uint8_t *dst_row = main_fog_rgba + y * FOG_W * 4;
		if (y < fy0 || y > fy1) {
			for (int x = 0; x < FOG_W; x++) {
				uint8_t *px = dst_row + x * 4;
				px[0] = 0u;
				px[1] = 0u;
				if (snap) {
					px[2] = 0u;
					px[3] = 0u;
				}
			}
			continue;
		}
		const uint8_t *pr[21], *pg[21], *pb[11];
		for (int k = -10; k <= 10; k++) {
			int sy = y + k;
			if (sy < 0) sy = 0;
			else if (sy >= FOG_H) sy = FOG_H - 1;
			pr[k + 10] = row_r[sy];
			pg[k + 10] = row_g[sy];
		}
		for (int k = -5; k <= 5; k++) {
			int sy = y + k;
			if (sy < 0) sy = 0;
			else if (sy >= FOG_H) sy = FOG_H - 1;
			pb[k + 5] = row_b[sy];
		}
		for (int x = 0; x < fx0; x++) {
			uint8_t *px = dst_row + x * 4;
			px[0] = 0u;
			px[1] = 0u;
			if (snap) {
				px[2] = 0u;
				px[3] = 0u;
			}
		}
		for (int x = fx0; x <= fx1; x++) {
			uint32_t sr = (uint32_t)pr[10][x] * FOG_WR[0]
				+ (uint32_t)(pr[9][x] + pr[11][x]) * FOG_WR[1]
				+ (uint32_t)(pr[8][x] + pr[12][x]) * FOG_WR[2]
				+ (uint32_t)(pr[7][x] + pr[13][x]) * FOG_WR[3]
				+ (uint32_t)(pr[6][x] + pr[14][x]) * FOG_WR[4]
				+ (uint32_t)(pr[5][x] + pr[15][x]) * FOG_WR[5]
				+ (uint32_t)(pr[4][x] + pr[16][x]) * FOG_WR[6]
				+ (uint32_t)(pr[3][x] + pr[17][x]) * FOG_WR[7]
				+ (uint32_t)(pr[2][x] + pr[18][x]) * FOG_WR[8]
				+ (uint32_t)(pr[1][x] + pr[19][x]) * FOG_WR[9];
			uint32_t sg = (uint32_t)pg[10][x] * FOG_WG[0]
				+ (uint32_t)(pg[9][x] + pg[11][x]) * FOG_WG[1]
				+ (uint32_t)(pg[8][x] + pg[12][x]) * FOG_WG[2]
				+ (uint32_t)(pg[7][x] + pg[13][x]) * FOG_WG[3]
				+ (uint32_t)(pg[6][x] + pg[14][x]) * FOG_WG[4]
				+ (uint32_t)(pg[5][x] + pg[15][x]) * FOG_WG[5]
				+ (uint32_t)(pg[4][x] + pg[16][x]) * FOG_WG[6]
				+ (uint32_t)(pg[3][x] + pg[17][x]) * FOG_WG[7]
				+ (uint32_t)(pg[2][x] + pg[18][x]) * FOG_WG[8]
				+ (uint32_t)(pg[1][x] + pg[19][x]) * FOG_WG[9]
				+ (uint32_t)(pg[0][x] + pg[20][x]) * FOG_WG[10];
			uint32_t sb = (uint32_t)pb[5][x] * FOG_WB[0]
				+ (uint32_t)(pb[4][x] + pb[6][x]) * FOG_WB[1]
				+ (uint32_t)(pb[3][x] + pb[7][x]) * FOG_WB[2]
				+ (uint32_t)(pb[2][x] + pb[8][x]) * FOG_WB[3]
				+ (uint32_t)(pb[1][x] + pb[9][x]) * FOG_WB[4]
				+ (uint32_t)(pb[0][x] + pb[10][x]) * FOG_WB[5];
			// sr, sg, sb are in [0 .. 255 * 65536]; apply (1 - 0.85*b) and (1 - 0.90*b) matching d215da9.
			uint32_t r8 = (sr + 32768u) >> 16;
			uint32_t g8 = (sg + 32768u) >> 16;
			uint32_t b8 = (sb + 32768u) >> 16;
			if (b8 > 0u) {
				if (b8 > 255u) b8 = 255u;
				uint32_t keep_r = 65536u - ((b8 * 55706u) / 255u);
				uint32_t keep_g = 65536u - ((b8 * 58982u) / 255u);
				r8 = (r8 * keep_r + 32768u) >> 16;
				g8 = (g8 * keep_g + 32768u) >> 16;
			}
			uint8_t *px = dst_row + x * 4;
			px[0] = r8 > 255u ? 255u : (uint8_t)r8;
			px[1] = g8 > 255u ? 255u : (uint8_t)g8;
			if (snap) {
				px[2] = px[0];
				px[3] = px[1];
			}
		}
		for (int x = fx1 + 1; x < FOG_W; x++) {
			uint8_t *px = dst_row + x * 4;
			px[0] = 0u;
			px[1] = 0u;
			if (snap) {
				px[2] = 0u;
				px[3] = 0u;
			}
		}
	}
}

static inline int
fog_sat_box_any(float wx, float wy, float rad_x, float rad_y) {
	// fog_tex continuous texel coordinate: u = (w + 9) * 2 / FOG_W, texel center at (tx + 0.5) / FOG_W
	// => t_cont = 2 * w + 17.5. Bilinear sampling at t_cont touches floor(t_cont) and floor(t_cont) + 1.
	float cx = wx * 2.0f + 17.5f;
	float cy = wy * 2.0f + 17.5f;
	float rx = rad_x * 2.0f;
	float ry = rad_y * 2.0f;
	int tx0 = (int)floorf(cx - rx);
	int tx1 = (int)floorf(cx + rx) + 1;
	int ty0 = (int)floorf(cy - ry);
	int ty1 = (int)floorf(cy + ry) + 1;
	if (tx1 < 0 || ty1 < 0 || tx0 >= FOG_W || ty0 >= FOG_H)
		return 0;
	if (tx0 < 0) tx0 = 0;
	if (ty0 < 0) ty0 = 0;
	if (tx1 >= FOG_W) tx1 = FOG_W - 1;
	if (ty1 >= FOG_H) ty1 = FOG_H - 1;
	uint32_t s = (uint32_t)main_fog_sat[ty1 + 1][tx1 + 1]
		- (uint32_t)main_fog_sat[ty0][tx1 + 1]
		- (uint32_t)main_fog_sat[ty1 + 1][tx0]
		+ (uint32_t)main_fog_sat[ty0][tx0];
	return s != 0u;
}

static int
lfog_build(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	int snap = lua_toboolean(L, 2) ? 1 : 0;
	float prev_s = (float)luaL_optnumber(L, 3, 1.0);
	if (prev_s < 0.0f) prev_s = 0.0f;
	else if (prev_s > 1.0f) prev_s = 1.0f;

	for (int i = 0; i < FOG_CELLS; i++) {
		lua_rawgeti(L, 1, i + 1);
		main_fog_raw[i] = (uint8_t)((lua_tointeger(L, -1)) & 0x07u);
		lua_pop(L, 1);
	}
	if (!snap) {
		if (prev_s >= 1.0f) {
			for (int i = 0; i < FOG_W * FOG_H; i++) {
				uint8_t *px = &main_fog_rgba[i * 4];
				px[2] = px[0];
				px[3] = px[1];
			}
		} else {
			for (int i = 0; i < FOG_W * FOG_H; i++) {
				uint8_t *px = &main_fog_rgba[i * 4];
				float pv = (float)px[2] + ((float)px[0] - (float)px[2]) * prev_s;
				float pe = (float)px[3] + ((float)px[1] - (float)px[3]) * prev_s;
				px[2] = (uint8_t)(pv + 0.5f);
				px[3] = (uint8_t)(pe + 0.5f);
			}
		}
	}
	build_main_fog_map(snap);
	rebuild_fog_sat(!snap);

	struct fog_pkt *pkt = (struct fog_pkt *)malloc(sizeof(*pkt));
	if (!pkt)
		return luaL_error(L, "out of memory allocating fog packet");
	memcpy(pkt->rgba, main_fog_rgba, sizeof(pkt->rgba));
	if (main_pending_fog_pkt)
		free(main_pending_fog_pkt);
	main_pending_fog_pkt = pkt;
	return 0;
}

static int
lfog_finish_fade(lua_State *L) {
	(void)L;
	rebuild_fog_sat(0);
	return 0;
}

static int
lfog_release(lua_State *L) {
	(void)L;
	if (main_pending_fog_pkt) {
		free(main_pending_fog_pkt);
		main_pending_fog_pkt = NULL;
	}
	memset(main_fog_rgba, 0, sizeof(main_fog_rgba));
	memset(main_fog_sat, 0, sizeof(main_fog_sat));
	return 0;
}

static int
lfog_commit_pkt(lua_State *L) {
	int spr = (int)luaL_checkinteger(L, 1) - 1;
	struct fog_pkt *pkt = main_pending_fog_pkt;
	if (!pkt)
		return 0;
	main_pending_fog_pkt = NULL;
	uint64_t addr = (uint64_t)(uintptr_t)pkt;
	struct fog_pkt_data d;
	memset(&d, 0, sizeof(d));
	d.mode = FOG_PKT;
	d.ptr_lo = (uint32_t)(addr & 0xffffffffu);
	d.ptr_hi = (uint32_t)(addr >> 32);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = spr;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lfog_box_vis(lua_State *L) {
	float wx = (float)luaL_checknumber(L, 1);
	float wy = (float)luaL_checknumber(L, 2);
	float rx = (float)luaL_checknumber(L, 3);
	float ry = (float)luaL_optnumber(L, 4, rx);
	lua_pushboolean(L, fog_sat_box_any(wx, wy, rx, ry));
	return 1;
}

static int
lfog_prop_vis(lua_State *L) {
	float wx = (float)luaL_checknumber(L, 1);
	float wy = (float)luaL_checknumber(L, 2);
	float rad = (float)luaL_checknumber(L, 3);
	float z_lo = (float)luaL_checknumber(L, 4);
	float z_hi = (float)luaL_checknumber(L, 5);
	float up_x = (float)luaL_checknumber(L, 6);
	float up_y = (float)luaL_checknumber(L, 7);
	if (z_hi > 0.15f && fog_sat_box_any(wx, wy, rad, rad)) {
		lua_pushboolean(L, 1);
		return 1;
	}
	float span = z_hi - z_lo;
	int segs = 1;
	if (span > 0.6f) {
		segs = (int)ceilf(span * 1.5f);
		if (segs > 6) segs = 6;
	}
	for (int i = 0; i <= segs; i++) {
		float z = z_lo + span * ((float)i / (float)segs);
		if (fog_sat_box_any(wx + z * up_x, wy + z * up_y, rad, rad)) {
			lua_pushboolean(L, 1);
			return 1;
		}
	}
	lua_pushboolean(L, 0);
	return 1;
}

static int
lfog_commit(lua_State *L) {
	if (!fog_dirty)
		return 0;
	fog_dirty = 0;
	lua_pushlightuserdata(L, fog_rgba);
	return 1;
}

static void
build_shadow_ao(struct shd_geom_pkt *g, const uint8_t *ao_src) {
	memset(g->ao, 0, sizeof(g->ao));
	if (g->max_x < g->min_x)
		return;
	int x0 = g->min_x - 3; if (x0 < 0) x0 = 0;
	int x1 = g->max_x + 3; if (x1 >= SHD_W) x1 = SHD_W - 1;
	int y0 = g->min_y - 3; if (y0 < 0) y0 = 0;
	int y1 = g->max_y + 3; if (y1 >= SHD_H) y1 = SHD_H - 1;
	static const int ox[12] = { 0, -1, 1, 0, -1, 1, -1, 1, 0, -2, 2, 0 };
	static const int oy[12] = { -1, 0, 0, 1, -1, -1, 1, 1, -2, 0, 0, 2 };
	static const uint8_t ws[12] = { 148u, 132u, 118u, 108u, 108u, 92u, 88u, 78u, 64u, 56u, 48u, 44u };
	static const uint8_t wp[12] = { 96u, 88u, 80u, 74u, 66u, 58u, 56u, 50u, 0u, 0u, 0u, 0u };
	static const uint8_t wc[12] = { 120u, 110u, 100u, 92u, 82u, 72u, 70u, 64u, 48u, 44u, 38u, 34u };
	for (int y = y0; y <= y1; y++) {
		int row = y * SHD_W;
		for (int x = x0; x <= x1; x++) {
			int idx = row + x;
			uint8_t src = ao_src[idx];
			if (src == 2u) {
				g->ao[idx] = 158u;
				continue;
			}
			uint8_t ao = (src == 1u) ? 112u : 0u;
			uint8_t fl_self = g->floor[idx];
			for (int k = 0; k < 12; k++) {
				int nx = x + ox[k];
				int ny = y + oy[k];
				if (nx < 0 || nx >= SHD_W || ny < 0 || ny >= SHD_H)
					continue;
				int nidx = ny * SHD_W + nx;
				uint8_t nsrc = ao_src[nidx];
				if (nsrc == 2u) {
					if (ws[k] > ao) ao = ws[k];
				} else if (nsrc == 1u) {
					if (wp[k] > ao) ao = wp[k];
				} else if (!fl_self && g->floor[nidx]) {
					if (wc[k] > ao) ao = wc[k];
				}
			}
			g->ao[idx] = ao;
		}
	}
}

static int
lshd_begin(lua_State *L) {
	if (!stage_shd_geom) {
		stage_shd_geom = (struct shd_geom_pkt *)calloc(1, sizeof(*stage_shd_geom));
		if (!stage_shd_geom)
			return luaL_error(L, "out of memory allocating shadow geometry");
	} else {
		memset(stage_shd_geom, 0, sizeof(*stage_shd_geom));
	}
	stage_shd_geom->min_x = SHD_W;
	stage_shd_geom->max_x = -1;
	stage_shd_geom->min_y = SHD_H;
	stage_shd_geom->max_y = -1;
	memset(stage_shd_ao_src, 0, sizeof(stage_shd_ao_src));
	return 0;
}

static int
lshd_caster(lua_State *L) {
	if (!stage_shd_geom)
		return 0;
	float wx = (float)luaL_checknumber(L, 1);
	float wy = (float)luaL_checknumber(L, 2);
	int shape = (int)luaL_checkinteger(L, 3);
	int weight = (int)luaL_checkinteger(L, 4);
	float hx = (float)luaL_checknumber(L, 5);
	float hy = (float)luaL_checknumber(L, 6);
	float zhi = (float)luaL_checknumber(L, 7);
	int flags = (int)luaL_checkinteger(L, 8);
	if (weight < 0) weight = 0; else if (weight > 255) weight = 255;
	stamp_shd_caster(stage_shd_geom, stage_shd_ao_src, wx, wy, shape, (uint8_t)weight, hx, hy, zhi, (uint8_t)flags);
	return 0;
}

static int
lshd_commit_geom(lua_State *L) {
	int spr = (int)luaL_checkinteger(L, 1) - 1;
	struct shd_geom_pkt *pkt = stage_shd_geom;
	if (!pkt)
		return luaL_error(L, "shd_commit_geom called without shd_begin");
	stage_shd_geom = NULL;
	build_shadow_ao(pkt, stage_shd_ao_src);
	uint64_t addr = (uint64_t)(uintptr_t)pkt;
	struct shd_pkt_data d;
	memset(&d, 0, sizeof(d));
	d.mode = SHD_GEOM_PKT;
	d.ptr_lo = (uint32_t)(addr & 0xffffffffu);
	d.ptr_hi = (uint32_t)(addr >> 32);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = spr;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lshd_release(lua_State *L) {
	int spr = (int)luaL_checkinteger(L, 1) - 1;
	if (stage_shd_geom) {
		free(stage_shd_geom);
		stage_shd_geom = NULL;
	}
	struct shd_pkt_data d;
	memset(&d, 0, sizeof(d));
	d.mode = SHD_GEOM_PKT;
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = spr;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static int
lshd_sun(lua_State *L) {
	int spr = (int)luaL_checkinteger(L, 1) - 1;
	struct shd_sun_data d;
	memset(&d, 0, sizeof(d));
	d.mode = SHD_SUN;
	d.sun_dx = (float)luaL_checknumber(L, 2);
	d.sun_dy = (float)luaL_checknumber(L, 3);
	struct material_push_item item;
	memset(&item, 0, sizeof(item));
	item.sprite = spr;
	item.data = &d;
	return material_push(L, gbuf_id, &item);
}

static void
build_shadow_cast(const struct shd_geom_pkt *g, int geom_changed) {
	if (geom_changed) {
		for (int i = 0; i < SHD_PIX; i++) {
			uint8_t *px = &shd_rgba[i * 4];
			px[0] = 0u;
			px[1] = g->ao[i];
			px[2] = g->occ_h[i];
			px[3] = 0u;
		}
	} else {
		for (int i = 0; i < SHD_PIX; i++) {
			uint8_t *px = &shd_rgba[i * 4];
			px[0] = 0u;
			px[3] = 0u;
		}
	}
	if (g->max_x < g->min_x)
		return;
	float sdx = shd_sun_dx;
	float sdy = shd_sun_dy;
	float rlen = hypotf(sdx, sdy);
	if (rlen < 1e-4f)
		return;
	float ux = sdx / rlen;
	float uy = sdy / rlen;
	// Shadow projects along (-sdx, -sdy) up to max height 3.0 tiles
	float pmax_x = -sdx * 3.0f * 4.0f;
	float pmax_y = -sdy * 3.0f * 4.0f;
	int x0 = g->min_x + (pmax_x < 0.0f ? (int)floorf(pmax_x) : 0) - 2;
	int x1 = g->max_x + (pmax_x > 0.0f ? (int)ceilf(pmax_x) : 0) + 2;
	int y0 = g->min_y + (pmax_y < 0.0f ? (int)floorf(pmax_y) : 0) - 2;
	int y1 = g->max_y + (pmax_y > 0.0f ? (int)ceilf(pmax_y) : 0) + 2;
	if (x0 < 0) x0 = 0;
	if (x1 >= SHD_W) x1 = SHD_W - 1;
	if (y0 < 0) y0 = 0;
	if (y1 >= SHD_H) y1 = SHD_H - 1;

	float step_dz = 0.125f / rlen;
	int max_steps = (int)ceilf(3.05f / step_dz);
	if (max_steps > 36) max_steps = 36;
	float step_ux = ux * 0.5f;
	float step_uy = uy * 0.5f;

	for (int y = y0; y <= y1; y++) {
		int row = y * SHD_W;
		for (int x = x0; x <= x1; x++) {
			int idx = row + x;
			uint8_t fl_self = g->floor[idx];
			float z_self = fl_self ? 0.0f : -0.46f;
			float self_h = decode_shd_z(g->sun_h[idx]);
			int is_open = (self_h <= z_self + 0.05f);
			float best_h = SHD_Z_MIN;
			uint8_t best_w = 0u;
			float fx = (float)x + 0.5f;
			float fy = (float)y + 0.5f;
			float dz = 0.0f;
			for (int s = 1; s <= max_steps; s++) {
				fx += step_ux;
				fy += step_uy;
				dz += step_dz;
				if (z_self + dz > 3.00f)
					break;
				int qx = (int)floorf(fx);
				int qy = (int)floorf(fy);
				if (qx < 0 || qx >= SHD_W || qy < 0 || qy >= SHD_H)
					break;
				int qidx = qy * SHD_W + qx;
				uint8_t sq = g->sun_h[qidx];
				if (sq != 0u) {
					float cast_top = decode_shd_z(sq) - dz;
					if (cast_top > z_self + 0.02f && (is_open || (dz >= 0.20f && cast_top > self_h + 0.06f))) {
						if (cast_top > best_h) {
							best_h = cast_top;
							best_w = 255u;
						}
					}
				}
				uint8_t cw = g->can_w[qidx];
				if (cw != 0u) {
					if (cw != 199u || (is_open && dz <= 0.65f)) {
						float cast_top = decode_shd_z(g->can_h[qidx]) - dz;
						if (cast_top > z_self + 0.02f && (is_open || (dz >= 0.20f && cast_top > self_h + 0.06f))) {
							if (cast_top > best_h) {
								best_h = cast_top;
								best_w = cw;
							}
						}
					}
				}
				if (!fl_self && g->floor[qidx]) {
					float cast_top = -dz;
					if (cast_top > -0.44f && cast_top > best_h) {
						best_h = cast_top;
						best_w = 255u;
					}
				}
			}
			if (best_w != 0u) {
				uint8_t *px = &shd_rgba[idx * 4];
				px[0] = encode_shd_z(best_h);
				px[3] = best_w;
			}
		}
	}
}

static int
lshd_commit(lua_State *L) {
	if ((!shd_geom_dirty && !shd_sun_dirty) || !render_shd_geom)
		return 0;
	int geom_changed = shd_geom_dirty;
	shd_geom_dirty = 0;
	shd_sun_dirty = 0;
	build_shadow_cast(render_shd_geom, geom_changed);
	lua_pushlightuserdata(L, shd_rgba);
	return 1;
}

static int
llights_commit(lua_State *L) {
	if (!lights_dirty || lights_count <= 0)
		return 0;
	lights_dirty = 0;
	build_light_grid(lights_count);
	size_t sz;
	if (lights_count <= 32) {
		sz = offsetof(struct lights_block, lb) + (size_t)lights_count * sizeof(struct light_item);
	} else {
		int hi_banks = (lights_count - 1) >> 5;
		sz = offsetof(struct lights_block, grid_hi) + (size_t)hi_banks * LGRID_N * sizeof(uint32_t);
	}
	lua_pushlightuserdata(L, &lights_data);
	lua_pushinteger(L, (lua_Integer)sz);
	return 2;
}

int
luaopen_ext_material_lit(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "set_id", lset_id },
		{ "set_ground_id", lset_ground_id },
		{ "set_sky_id", lset_sky_id },
		{ "set_bloom_id", lset_bloom_id },
		{ "set_post_id", lset_post_id },
		{ "view", lview },
		{ "register", lregister_model },
		{ "reset_models", lreset_models },
		{ "push", lpush },
		{ "ground_push", lground_push },
		{ "param", lparam },
		{ "env", lenv },
		{ "light", llight },
		{ "fog_build", lfog_build },
		{ "fog_finish_fade", lfog_finish_fade },
		{ "fog_release", lfog_release },
		{ "fog_commit_pkt", lfog_commit_pkt },
		{ "fog_box_vis", lfog_box_vis },
		{ "fog_prop_vis", lfog_prop_vis },
		{ "shd_begin", lshd_begin },
		{ "shd_caster", lshd_caster },
		{ "shd_commit_geom", lshd_commit_geom },
		{ "shd_release", lshd_release },
		{ "shd_sun", lshd_sun },
		{ "nrm", lnrm },
		{ "sky", lsky },
		{ "bloom", lbloom },
		{ "post_geo", lpost_tex },
		{ "post_bloom", lpost_tex },
		{ "post", lpost },
		{ "env_commit", lenv_commit },
		{ "lights_commit", llights_commit },
		{ "fog_commit", lfog_commit },
		{ "shd_commit", lshd_commit },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	lua_pushinteger(L, sizeof(struct inst));
	lua_setfield(L, -2, "instance_size");
	lua_pushinteger(L, sizeof(struct ground_inst));
	lua_setfield(L, -2, "ground_instance_size");
	lua_pushinteger(L, sizeof(struct slice_inst));
	lua_setfield(L, -2, "slice_instance_size");
	lua_pushinteger(L, sizeof(struct sky_inst));
	lua_setfield(L, -2, "sky_instance_size");
	lua_pushinteger(L, sizeof(struct bloom_inst));
	lua_setfield(L, -2, "bloom_instance_size");
	lua_pushinteger(L, sizeof(struct post_inst));
	lua_setfield(L, -2, "post_instance_size");
	lua_pushinteger(L, sizeof(struct env_block));
	lua_setfield(L, -2, "env_size");
	lua_pushinteger(L, sizeof(lights_data));
	lua_setfield(L, -2, "lights_size");
	lua_pushinteger(L, MAX_LIGHTS);
	lua_setfield(L, -2, "max_lights");
	lua_pushinteger(L, FOG_W);
	lua_setfield(L, -2, "fog_width");
	lua_pushinteger(L, FOG_H);
	lua_setfield(L, -2, "fog_height");
	lua_pushinteger(L, SHD_W);
	lua_setfield(L, -2, "shd_width");
	lua_pushinteger(L, SHD_H);
	lua_setfield(L, -2, "shd_height");
	material_push_hooks(L, hooks_gbuf);
	lua_setfield(L, -2, "hooks_gbuf");
	material_push_hooks(L, hooks_ground);
	lua_setfield(L, -2, "hooks_ground");
	material_push_hooks(L, hooks_slices);
	lua_setfield(L, -2, "hooks_slices");
	material_push_hooks(L, hooks_sky);
	lua_setfield(L, -2, "hooks_sky");
	material_push_hooks(L, hooks_bloom);
	lua_setfield(L, -2, "hooks_bloom");
	material_push_hooks(L, hooks_post);
	lua_setfield(L, -2, "hooks_post");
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
