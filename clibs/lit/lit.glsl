@block lit_common
struct env_t {
	vec4 v0; // sun_rx, sun_ry, sun_rz, emi
	vec4 v1; // lit.rgb, bg_lum
	vec4 v2; // shade.rgb, expo
	vec4 v3; // gain.rgb, sat
	vec4 v4; // lift.rgb, vig
	vec4 v5; // horizon_y, center_x, fog_day, fog_dusk
	vec4 v6; // clock, screen_w, screen_h, is_stage
	vec4 v7; // ca, sa, cam_wx*35.5, cam_wy*35.5
};

const uint MAT_WOOD = 1u;
const uint MAT_STONE = 2u;
const uint MAT_ROOF = 3u;
const uint MAT_PLASTER = 4u;
const uint MAT_LEAF = 5u;
const uint MAT_WATER = 6u;
const uint MAT_CLOTH = 7u;
const uint MAT_METAL = 8u;
const uint MAT_EARTH = 9u;
const uint MAT_PETAL = 10u;
const uint MAT_SKIN = 11u;

const float RISE = 43.47767245;
const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
const vec3 COOL = vec3(0.80, 0.90, 1.28);
const vec3 WARM = vec3(1.25, 1.10, 0.62);

#define BYTE(v) int((v) * 255.0 + 0.5)
#define DEPTH(z) max(256, int(clamp(((z) + 2.0) / 6.5, 0.0, 1.0) * 65535.0))
#define SQ(x) ((x) * (x))

#define GRADE_COLOR(OUT, COL, Q, PX, EXPO_SRGB, GAIN_SAT, LIFT_VIG) do { \
	vec3 _s = max((COL), vec3(0.0)) * (EXPO_SRGB); \
	vec3 _x = max(_s - 0.882723, vec3(0.0)); \
	vec3 _c = min(_s, vec3(0.882723)) + _x / (1.0 + _x * 8.064516); \
	_c = (LIFT_VIG).rgb + _c * ((GAIN_SAT).rgb - (LIFT_VIG).rgb); \
	float _l = dot(_c, LUMA); \
	_c = mix(vec3(_l), _c, (GAIN_SAT).w); \
	_c *= 1.0 - (LIFT_VIG).w * dot((Q), (Q)) * 1.6; \
	int _a = ((PX).x ^ (PX).y) & 3; \
	int _b = ((_a & 1) << 3) | (((PX).y & 1) << 2) | (_a & 2) | (((PX).y & 2) >> 1); \
	float _dith = (float(_b) * 0.0625 - 0.5) * (1.0 / 255.0); \
	(OUT) = floor(clamp(_c + _dith, 0.0, 1.0) * 255.0 + 0.5) * (1.0 / 255.0); \
} while (false)

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

vec3 hsv2rgb(float h, float s, float v) {
	float hh = mod(h, 360.0) / 60.0;
	if (hh < 0.0) hh += 6.0;
	int i = int(floor(hh)) % 6;
	float f = hh - floor(hh);
	float p = v * (1.0 - s);
	float q = v * (1.0 - s * f);
	float t = v * (1.0 - s * (1.0 - f));
	if (i == 0) return vec3(v, t, p);
	if (i == 1) return vec3(q, v, p);
	if (i == 2) return vec3(p, v, t);
	if (i == 3) return vec3(p, q, v);
	if (i == 4) return vec3(t, p, v);
	return vec3(v, p, q);
}

float toward_hue(float h, float hue_target, float amt) {
	float d = mod(hue_target - h + 540.0, 360.0) - 180.0;
	return h + clamp(amt, -abs(d), abs(d)) * sign(d);
}
@end

@vs vs
layout(binding=0) uniform vs_params {
	vec4 framesize;
	vec2 texsize;
	float depth;
	float dpi_scale;
};

in vec4 pos;
in vec4 src;
in vec4 rc;
in vec4 p0;
in uint mode;

out vec2 uv;
out vec2 vxy;
out float side_depth;
flat out vec4 qs;
flat out vec4 qr;
flat out vec2 qz;
flat out vec4 qp0;
flat out uint kind;
flat out float qdpi;

const float VS_RISE = 43.47767245;

vec2 iso_proj(vec2 q, float z) {
	return vec2(35.5 * (q.x - q.y), 17.75 * (q.x + q.y) - VS_RISE * z);
}

vec2 turn_xy(vec2 q) {
	return vec2(p0.x * q.x - p0.y * q.y, p0.y * q.x + p0.x * q.y);
}

void main() {
	side_depth = 0.0;
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	uint m = mode & 255u;
	uint flags = mode >> 8;
	float pscale = p0.z > 0.001 ? p0.z : 1.0;
	vec2 xy;
	if (m == 1u && (flags & 14336u) != 0u) {
		// Rotated seamless ground tile (2048), soil blend (4096), or cliff side (8192)
		vec2 q = c - 0.5;
		float z = (flags & 4096u) != 0u ? -0.46 : 0.0;
		if ((flags & 8192u) != 0u) {
			int side = int(flags >> 14);
			q = side < 2 ? vec2(side == 0 ? 0.5 : -0.5, q.x) : vec2(q.x, side == 2 ? 0.5 : -0.5);
			side_depth = c.y;
			z = -0.49 * c.y;
		}
		xy = pos.xy + iso_proj(turn_xy(q), z) * pscale;
		uv = q;
	} else if ((m == 1u || m == 3u) && (flags & 256u) != 0u) {
		// CreateScreen stage sky, mountain-gate stage & carousel heroes mapped onto Swapchain Pass 1
		vec2 wh = pos.zw;
		uv = c * wh;
		xy = p0.xy + (pos.xy + uv) * pscale;
	} else if (m == 1u && (flags & 4u) != 0u) {
		// Gameplay 2D pixel-art character sprite scaled around foot anchor (pos.xy + rc.zw)
		vec2 wh = pos.zw;
		uv = c * wh;
		xy = pos.xy + rc.zw + (uv - rc.zw) * pscale;
	} else {
		vec2 wh = m == 0u ? vec2(0.0) : pos.zw;
		uv = c * wh;
		xy = pos.xy + uv;
	}
	gl_Position = vec4(xy * framesize.xy + framesize.zw, 0.0, 1.0);
	vxy = xy;
	qs = src;
	qr = rc;
	qz = pos.zw;
	qp0 = p0;
	kind = mode;
	qdpi = dpi_scale > 0.0 ? dpi_scale : 1.0;
}
@end

@fs gfs
@include_block lit_common
layout(binding=0) uniform texture2D t0;
layout(binding=1) readonly buffer env_buf {
	env_t env[];
};
layout(binding=0) uniform sampler smp;

in vec2 uv;
in vec2 vxy;
in float side_depth;
flat in vec4 qs;
flat in vec4 qr;
flat in vec2 qz;
flat in vec4 qp0;
flat in uint kind;
flat in float qdpi;

layout(location=0) out vec4 frag_color;

const uint G_SKY = 3u;
const uint F_CHAR = 4u;
const uint F_STAGE = 256u;
const uint F_DIM = 512u;
const uint F_GROUND_SOIL = 4096u;
const uint F_GROUND_SIDE = 8192u;
const uint F_GROUND_MASK = 14336u;

#define FETCH(t, p) texelFetch(sampler2D((t), smp), (p), 0)

vec3 eval_stage_sky(ivec2 frag, float horizon_y, float center_x, float fog_day, float fog_dusk, float clock) {
	float dusk_w = clamp(fog_dusk, 0.0, 1.0);
	float day_w = clamp(fog_day * (1.0 - dusk_w), 0.0, 1.0);
	float night_w = clamp(1.0 - dusk_w - day_w, 0.0, 1.0);

	float t_raw = clamp((float(frag.y) + 0.5) / max(horizon_y, 1.0), 0.0, 1.0);
	float tb = floor(t_raw * 7.0) / 6.0;

	vec3 c_top = vec3(0.31, 0.54, 0.78) * day_w + vec3(0.14, 0.14, 0.29) * dusk_w + vec3(0.04, 0.04, 0.11) * night_w;
	vec3 c_mid = vec3(0.58, 0.78, 0.90) * day_w + vec3(0.43, 0.28, 0.44) * dusk_w + vec3(0.11, 0.09, 0.21) * night_w;
	vec3 c_hor = vec3(0.86, 0.91, 0.93) * day_w + vec3(0.86, 0.56, 0.44) * dusk_w + vec3(0.20, 0.17, 0.32) * night_w;

	vec3 col = tb < 0.5
		? mix(c_top, c_mid, tb * 2.0)
		: mix(c_mid, c_hor, (tb - 0.5) * 2.0);

	// Crisp 1px pixel stars in upper night sky
	if (night_w > 0.25 && t_raw < 0.58) {
		ivec2 cell = frag / 4;
		float sh = hash21(vec2(cell) + vec2(17.3, 41.9));
		if (sh > 0.986 && (frag.x & 3) == 1 && (frag.y & 3) == 1) {
			float tw = 0.72 + 0.28 * sin(clock * 2.4 + sh * 90.0);
			col = mix(col, vec3(0.88, 0.89, 0.98), night_w * tw * (1.0 - t_raw * 1.4));
		}
	}

	float sx = (float(frag.x) - center_x) / 800.0 + 0.5;
	float drift = clock * 0.0022;

	// Layered pixel cloud ribbons
	vec3 cloud_col = vec3(0.92, 0.95, 0.97) * day_w + vec3(0.68, 0.44, 0.47) * dusk_w + vec3(0.18, 0.16, 0.30) * night_w;
	float cy1 = horizon_y * 0.24 + floor(sin((sx + drift) * 14.0) * 4.0);
	float cy2 = horizon_y * 0.42 + floor(cos((sx - drift * 0.7) * 18.0 + 1.2) * 3.5);
	float yf = float(frag.y);
	if ((abs(yf - cy1) < 2.2 && sin((sx + drift) * 23.0) > 0.15)
		|| (abs(yf - cy2) < 1.8 && cos((sx - drift * 0.7) * 19.0) > 0.25)) {
		col = mix(col, cloud_col, 0.62);
	}

	// Distant pixel mountain ridge
	float e1 = exp(-SQ((sx - 0.51) / 0.068));
	float e2 = exp(-SQ((sx - 0.67) / 0.046));
	float p1 = e1 * 58.0;
	float p2 = e2 * 78.0;
	float p3 = exp(-SQ((sx - 0.18) / 0.082)) * 46.0;
	float p4 = exp(-SQ((sx - 0.86) / 0.075)) * 40.0;
	float h_back = horizon_y - floor(12.0 + 14.0 * max(0.0, sin(sx * 11.0 + 0.5)) + p1 + p2 + p3 + p4);
	if (yf >= h_back) {
		float slope = cos(sx * 11.0 + 0.5) - (sx - 0.51) * 18.0 * e1 - (sx - 0.67) * 24.0 * e2;
		vec3 mb_lit = vec3(0.57, 0.69, 0.77) * day_w + vec3(0.45, 0.34, 0.49) * dusk_w + vec3(0.14, 0.12, 0.25) * night_w;
		vec3 mb_sh = vec3(0.45, 0.57, 0.69) * day_w + vec3(0.32, 0.25, 0.41) * dusk_w + vec3(0.09, 0.08, 0.18) * night_w;
		col = slope >= 0.0 ? mb_lit : mb_sh;
	}

	// Closer layered ridge + misty valley band near balustrade
	float f1 = exp(-SQ((sx - 0.52) / 0.056)) * 42.0;
	float ef2 = exp(-SQ((sx - 0.67) / 0.038));
	float f2 = ef2 * 60.0;
	float f3 = exp(-SQ((sx - 0.34) / 0.065)) * 28.0;
	float h_front = horizon_y - floor(4.0 + 12.0 * max(0.0, sin(sx * 15.0 + 2.1)) + f1 + f2 + f3);
	if (yf >= h_front) {
		float fslope = cos(sx * 15.0 + 2.1) - (sx - 0.67) * 26.0 * ef2;
		vec3 mf_lit = vec3(0.44, 0.56, 0.64) * day_w + vec3(0.36, 0.27, 0.42) * dusk_w + vec3(0.10, 0.09, 0.20) * night_w;
		vec3 mf_sh = vec3(0.35, 0.46, 0.56) * day_w + vec3(0.24, 0.20, 0.34) * dusk_w + vec3(0.07, 0.06, 0.15) * night_w;
		col = fslope >= 0.0 ? mf_lit : mf_sh;
	}

	// Soft stepped valley cloud sea hugging the balustrade horizon
	float mist_top = horizon_y - 18.0 + floor(sin(sx * 24.0 + 0.9) * 3.0);
	if (yf >= mist_top) {
		float mt = clamp((yf - mist_top) / 26.0, 0.0, 1.0);
		float m_step = mt < 0.38 ? 0.34 : (mt < 0.72 ? 0.64 : 0.88);
		vec3 mist_c = vec3(0.84, 0.89, 0.91) * day_w + vec3(0.76, 0.59, 0.54) * dusk_w + vec3(0.19, 0.17, 0.31) * night_w;
		col = mix(col, mist_c, m_step);
	}

	if (yf > horizon_y + 160.0) {
		col = vec3(0.32, 0.35, 0.40) * day_w + vec3(0.22, 0.18, 0.27) * dusk_w + vec3(0.08, 0.07, 0.15) * night_w;
	}

	return col;
}

void main() {
	uint m = kind & 255u;
	if (m == 0u) discard;
	uint flags = kind >> 8;
	vec4 ev6 = env[0].v6;
	bool is_stage = ev6.w > 0.5;
	vec2 sz = max(ev6.yz, vec2(1.0));
	float pscale = qp0.z > 0.001 ? qp0.z : 1.0;
	vec2 lpos = is_stage ? ((vxy - qp0.xy) / pscale) : vxy;
	vec2 vq = lpos / sz - 0.5;
	ivec2 px = ivec2(floor(vxy * qdpi));
	vec4 ev2 = env[0].v2;
	vec4 ev3 = env[0].v3;
	vec4 ev4 = env[0].v4;

	vec3 col;
	float out_depth;

	// Live 24h procedural stage sky (CreateScreen only; depth 0.0 behind stage & heroes)
	if (m == G_SKY) {
		vec4 ev5 = env[0].v5;
		col = eval_stage_sky(ivec2(floor(uv)), ev5.x, ev5.y, ev5.z, ev5.w, ev6.x);
		out_depth = 0.0;
	} else {
		vec4 ev0 = env[0].v0;
		vec3 lit_rgb = env[0].v1.rgb;
		vec4 ev7 = env[0].v7;
		ivec2 base = ivec2(qs.xy);
		vec3 alb_rgb;
		vec3 n;
		float ref_a;
		vec3 em = vec3(0.0);
		float z;
		uint mat_id = 0u;
		bool is_cust = false;

		if ((flags & F_GROUND_MASK) != 0u) {
			vec2 cs = ev7.xy;
			if ((flags & F_GROUND_SIDE) != 0u) {
				int edge = int(flags >> 14);
				z = -0.49 * side_depth + qs.z;
				float lip = side_depth * 21.3;
				vec3 daub = vec3(104.0, 114.0, 136.0);
				if (lip < 2.0) daub = vec3(167.0, 138.0, 111.0);
				else if (lip < 3.3) daub = vec3(120.0, 97.0, 90.0);
				else if (lip < 4.0) daub = vec3(114.0, 113.0, 131.0);
				else if (lip > 19.5) daub = vec3(98.0, 105.0, 125.0);
				alb_rgb = daub / 255.0;
				vec2 wn = edge < 2 ? vec2(edge == 0 ? 1.0 : -1.0, 0.0) : vec2(0.0, edge == 2 ? 1.0 : -1.0);
				n = vec3(cs.x * wn.x - cs.y * wn.y, cs.y * wn.x + cs.x * wn.y, 0.0);
				ref_a = 0.45;
				mat_id = MAT_STONE;
			} else {
				int tidx;
				if ((flags & F_GROUND_SOIL) != 0u) {
					int mask = int(qz.x + 0.5);
					int c00 = mask & 3;
					int c10 = (mask >> 2) & 3;
					int c01 = (mask >> 4) & 3;
					int c11 = (mask >> 6) & 3;
					vec2 t = clamp(uv + 0.5, vec2(0.0), vec2(1.0));
					float w00 = (1.0 - t.x) * (1.0 - t.y);
					float w10 = t.x * (1.0 - t.y);
					float w01 = (1.0 - t.x) * t.y;
					float w11 = t.x * t.y;
					float w0 = (c00 == 0 ? w00 : 0.0) + (c10 == 0 ? w10 : 0.0) + (c01 == 0 ? w01 : 0.0) + (c11 == 0 ? w11 : 0.0);
					float w1 = (c00 == 1 ? w00 : 0.0) + (c10 == 1 ? w10 : 0.0) + (c01 == 1 ? w01 : 0.0) + (c11 == 1 ? w11 : 0.0);
					float w2 = (c00 == 2 ? w00 : 0.0) + (c10 == 2 ? w10 : 0.0) + (c01 == 2 ? w01 : 0.0) + (c11 == 2 ? w11 : 0.0);
					int wpack = int(qz.y + 0.5);
					vec2 wpos = vec2(float(wpack & 63), float((wpack >> 6) & 63)) + uv + 0.5;
					float jit = (vnoise(wpos * 4.5) - 0.5) * 0.24;
					w1 += jit;
					w2 -= jit * 0.5;
					int best = (w1 >= w0 && w1 >= w2) ? 1 : (w2 >= w0 ? 2 : 0);
					tidx = 8 + best;
					z = -0.46 + qs.z;
				} else {
					tidx = int(qz.x + 0.5);
					z = qs.z;
				}
				int ix = clamp(int(floor((uv.x + 0.5) * 128.0)), -4, 131);
				int iy = clamp(int(floor((0.5 - uv.y) * 128.0)), -4, 131);
				ivec2 p_alb = base + ivec2(tidx * 272 + 4 + ix, 4 + iy);
				vec4 alb = FETCH(t0, p_alb);
				alb_rgb = alb.rgb;
				mat_id = uint(BYTE(alb.a)) & 15u;
				vec4 nr = FETCH(t0, p_alb + ivec2(136, 0));
				vec2 na = nr.xy * 2.0 - 1.0;
				n = normalize(vec3(cs.x * na.x - cs.y * na.y, cs.y * na.x + cs.x * na.y, nr.z * 2.0 - 1.0));
				ref_a = nr.a;
			}
		} else if ((flags & F_CHAR) != 0u) {
			ivec2 l = ivec2(floor(uv * qr.xy / max(qz, vec2(1.0))));
			vec4 alb = FETCH(t0, base + l);
			if (alb.a <= 0.5) discard;
			alb_rgb = alb.rgb;
			if ((flags & F_STAGE) != 0u) {
				z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) * 0.00102 + 0.014;
			} else {
				z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) / RISE + 0.032;
			}
			float cmx = max(alb_rgb.r, max(alb_rgb.g, alb_rgb.b));
			float cmn = min(alb_rgb.r, min(alb_rgb.g, alb_rgb.b));
			float cd = cmx - cmn;
			if (cmx < 0.45 && cd < 0.25 * cmx) mat_id = MAT_METAL;
			else if (cmx > 0.70 && cd > 0.15 * cmx && cd < 0.55 * cmx && alb_rgb.r == cmx && alb_rgb.g >= alb_rgb.b && 3.0 * (alb_rgb.g - alb_rgb.b) < 2.0 * cd) mat_id = MAT_SKIN;
			else mat_id = MAT_CLOTH;
			vec3 nr_rgb = vec3(0.5, 0.5, 1.0);
			if (qs.w > 0.5) {
				int np = int(qs.w) - 1;
				nr_rgb = FETCH(t0, ivec2(np & 4095, np >> 12) + l).rgb;
			}
			n = normalize(nr_rgb * 2.0 - 1.0);
			if ((flags & F_STAGE) != 0u) {
				n = vec3((n.x - n.y) * 0.70710678, -(n.x + n.y) * 0.70710678, n.z);
			}
			ref_a = 168.0 / 255.0;
		} else {
			ivec2 l = ivec2(floor(uv));
			vec4 alb = FETCH(t0, base + l);
			if (alb.a <= 0.5) discard;
			alb_rgb = alb.rgb;
			vec4 g = FETCH(t0, base + l + ivec2(0, int(qz.y)));
			z = float(BYTE(g.r) * 256 + BYTE(g.g) - 32768) / 8192.0 + qs.z;
			mat_id = uint(BYTE(g.b)) & 15u;
			vec4 nr = FETCH(t0, base + l + ivec2(int(qz.x), 0));
			n = normalize(nr.rgb * 2.0 - 1.0);
			ref_a = nr.a;
			vec4 e_raw = FETCH(t0, base + l + ivec2(int(qz.x), int(qz.y)));
			em = e_raw.rgb;
			is_cust = (uint(BYTE(e_raw.a)) & 2u) != 0u;
		}

		// Inline single-callsite surface shading (zero WGSL ptr<function> stack allocas)
		bool is_lf = (mat_id == MAT_LEAF || mat_id == MAT_PETAL);
		bool is_cust_lf = is_cust && is_lf;
		bool is_cust_rk = is_cust && (mat_id == MAT_STONE);
		float ndl = is_cust_lf ? (0.78 * dot(n, ev0.xyz) + 0.22 * n.z) : dot(n, ev0.xyz);
		int step = ndl < -0.05 ? 0 : (ndl < 0.36 ? 1 : 2);
		if (!is_cust && is_lf && step == 0 && ndl > -0.45) {
			step = 1;
		}
		if (is_cust_lf) {
			step = ndl < 0.14 ? 0 : (ndl < 0.50 ? 1 : (ndl < 0.80 ? 2 : 3));
		} else if (is_cust_rk) {
			step = ndl < 0.08 ? 0 : (ndl < 0.48 ? 1 : (ndl < 0.86 ? 2 : 3));
		}
		if (mat_id == MAT_WATER) {
			float hsh = fract(sin(dot(floor(lpos) + ev7.zw, vec2(12.9898, 78.233))) * 43758.5453);
			if (hsh > 0.90) step = 3;
		}

		vec4 rp;
		switch (mat_id) {
		case MAT_STONE:
			rp = step == 2 ? vec4(0.0, 1.00, 0.000, 1.03)
				: (step == 1 ? vec4(6.0, 1.06, 0.016, 0.88)
				: (step == 0 ? vec4(12.0, 1.14, 0.032, 0.72) : vec4(-4.0, 0.84, 0.000, 1.19)));
			break;
		case MAT_WOOD:
			rp = step == 2 ? vec4(0.0, 1.00, 0.000, 1.07)
				: (step == 1 ? vec4(3.0, 1.03, 0.005, 0.96)
				: (step == 0 ? vec4(6.0, 1.06, 0.010, 0.87) : vec4(-6.0, 0.96, 0.000, 1.13)));
			break;
		case MAT_LEAF:
			rp = step == 2 ? vec4(-3.0, 1.03, 0.005, 1.10)
				: (step == 1 ? vec4(5.0, 1.08, 0.015, 0.93)
				: (step == 0 ? vec4(14.0, 1.14, 0.020, 0.78) : vec4(-14.0, 0.95, 0.018, 1.25)));
			break;
		case MAT_ROOF:
			rp = step == 2 ? vec4(0.0, 1.00, 0.000, 1.08)
				: (step == 1 ? vec4(4.0, 1.06, 0.010, 0.95)
				: (step == 0 ? vec4(8.0, 1.12, 0.020, 0.85) : vec4(-10.0, 0.68, 0.000, 1.44)));
			break;
		case MAT_PLASTER:
			rp = step == 0 ? vec4(4.0, 1.00, 0.045, 0.88)
				: (step == 1 ? vec4(2.0, 1.00, 0.020, 0.96) : vec4(0.0, 1.00, 0.000, 1.05));
			break;
		case MAT_PETAL:
			rp = step == 2 ? vec4(0.0, 1.02, 0.000, 1.09)
				: (step == 1 ? vec4(6.0, 1.08, 0.015, 0.92)
				: (step == 0 ? vec4(16.0, 1.16, 0.030, 0.76) : vec4(-10.0, 0.92, 0.010, 1.24)));
			break;
		case MAT_WATER:
			rp = step == 2 ? vec4(0.0, 1.00, 0.000, 1.08)
				: (step == 1 ? vec4(3.0, 1.02, 0.005, 0.97)
				: (step == 0 ? vec4(6.0, 1.05, 0.015, 0.88) : vec4(0.0, 0.30, 0.000, 1.50)));
			break;
		case MAT_CLOTH:
			rp = step == 0 ? vec4(6.0, 1.08, 0.015, 0.85)
				: (step == 1 ? vec4(3.0, 1.04, 0.010, 0.95) : vec4(0.0, 1.00, 0.000, 1.08));
			break;
		case MAT_SKIN:
			rp = step == 0 ? vec4(5.0, 1.04, 0.010, 0.88)
				: (step == 1 ? vec4(2.0, 1.02, 0.005, 0.97) : vec4(0.0, 1.00, 0.000, 1.08));
			break;
		case MAT_METAL:
			rp = step == 2 ? vec4(0.0, 1.00, 0.000, 1.08)
				: (step == 1 ? vec4(4.0, 1.02, 0.005, 0.94)
				: (step == 0 ? vec4(8.0, 1.06, 0.010, 0.82) : vec4(-10.0, 0.55, 0.000, 1.55)));
			break;
		default:
			rp = step == 0 ? vec4(6.0, 1.06, 0.015, 0.87)
				: (step == 1 ? vec4(3.0, 1.03, 0.008, 0.96) : vec4(0.0, 1.00, 0.000, 1.07));
			break;
		}

		float cool = rp.x;
		float ref_v = max(ref_a, 0.05);
		float mx = max(alb_rgb.r, max(alb_rgb.g, alb_rgb.b));
		float det = is_cust
			? (mx < ref_v * 0.62 ? (mx - ref_v) * 0.98 : clamp((mx - ref_v) * 0.90, -0.28, 0.32))
			: clamp((mx - ref_v) * 0.85, -0.35, 0.25);
		float nv = mx < 0.30 ? (mx * min(rp.w, 1.02)) : clamp((ref_v + det) * rp.w, 0.0, 1.38);

		vec3 c;
		if (!is_lf && rp.y == 1.0 && rp.z == 0.0) {
			c = mx > 1e-6 ? (alb_rgb * (nv / mx)) : vec3(nv);
		} else {
			float mn = min(alb_rgb.r, min(alb_rgb.g, alb_rgb.b));
			float d = mx - mn;
			float sat = mx > 1e-6 ? (d / mx) : 0.0;
			float ns = clamp(sat * rp.y + rp.z, 0.0, 1.0);
			if (is_lf) {
				float h = 0.0;
				if (d > 1e-5) {
					if (mx == alb_rgb.r) h = mod((alb_rgb.g - alb_rgb.b) / d, 6.0);
					else if (mx == alb_rgb.g) h = (alb_rgb.b - alb_rgb.r) / d + 2.0;
					else h = (alb_rgb.r - alb_rgb.g) / d + 4.0;
					h *= 60.0;
					if (h < 0.0) h += 360.0;
				}
				float nh = toward_hue(h, cool >= 0.0 ? 235.0 : 40.0, abs(cool) * 0.95);
				c = hsv2rgb(nh, ns, min(nv, 1.0)) * max(nv, 1.0);
			} else {
				c = (d > 1e-5 ? (vec3(1.0) + (ns / d) * (alb_rgb - mx)) : vec3(1.0)) * nv;
			}
		}

		if (cool != 0.0) {
			float lum = dot(c, LUMA);
			float f = min(abs(cool) / 85.0, 0.30);
			c = mix(c, (cool >= 0.0 ? COOL : WARM) * lum, f);
		}

		vec3 hemi = vec3(0.88, 0.86, 0.84) + vec3(0.16, 0.19, 0.24) * n.z;
		float sun_w = step >= 2 ? 1.0 : (step == 1 ? 0.45 : 0.0);
		vec3 tint = ev2.rgb * hemi + (lit_rgb - ev2.rgb) * sun_w;
		col = c * tint + em * ev0.w;
		if ((flags & F_DIM) != 0u) {
			col *= 0.78;
		}
		out_depth = float(DEPTH(z)) / 65536.0;
	}
	gl_FragDepth = out_depth;
	vec3 out_col;
	GRADE_COLOR(out_col, col, vq, px, ev2.w, ev3, ev4);
	frag_color = vec4(out_col, 1.0);
}
@end

@vs slice_vs
@glsl_options fixup_clipspace
layout(binding=0) uniform vs_params {
	vec4 framesize;
	vec2 texsize;
	float depth;
	float dpi_scale;
};

struct sr_mat {
	mat2 m;
};

layout(binding=0) readonly buffer sr_lut {
	sr_mat sr[];
};

in vec4 pos;
in uvec4 pack;

out vec2 uv;
out vec2 mdir;
out vec2 vxy;
flat out ivec4 qrect;
flat out vec4 qray;
flat out vec2 qh;
flat out uint qsteps;
flat out float qdpi;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	int base_x = int(pack.x & 65535u);
	int base_y = int(pack.x >> 16);
	int tw = int(pack.y & 255u);
	int th = int((pack.y >> 8) & 255u);
	float h_norm = float((pack.y >> 16) & 255u) / 255.0;
	uint mkind = pack.y >> 24;
	float tx0 = float(pack.z & 255u);
	float ty0 = float((pack.z >> 8) & 255u);
	float n = float((pack.z >> 16) & 255u);
	float dz = float(pack.z >> 24) * 0.015625;
	uint sr_idx = pack.w & 65535u;
	float oy = float(int(pack.w) >> 16) * 0.015625;

	mat2 m = sr[int(sr_idx)].m;
	vec2 col0 = vec2(m[0][0], m[1][0]);
	float s = length(col0);
	vec2 cs = s > 1e-5 ? (col0 / s) : vec2(1.0, 0.0);
	float co = cs.x;
	float si = cs.y;

	vec2 hr = vec2(-si * dz, 0.5 * (co - 1.0) * dz);
	vec2 margin = ceil(abs(hr));
	float max_span = max(abs(hr.x), abs(hr.y)) * 2.0;
	int steps = max_span < 0.01 ? 0 : clamp(int(ceil(max_span * 1.5)), 1, 3);

	vec2 wh = vec2(float(tw), float(th));
	uv = c * (wh + 2.0 * margin) - margin;

	float h = pos.w;
	float cx0 = tx0 - 0.5 * n;
	float cy0 = ty0 - 0.5 * n + h;
	float x = uv.x + cx0;
	float d = 2.0 * (uv.y + cy0);
	vec2 rot_hd = vec2(co * x + si * d, -si * x + co * d);
	vec2 local_xy = vec2(rot_hd.x, 0.5 * rot_hd.y - h - oy);
	vec2 xy = pos.xy + local_xy * s;

	float base_z = depth * 6.5 - 2.0;
	float z_world = base_z + pos.z;
	float hw_d = max(256.0, floor(clamp((z_world + 2.0) / 6.5, 0.0, 1.0) * 65535.0)) / 65536.0;
	gl_Position = vec4(xy * framesize.xy + framesize.zw, hw_d, 1.0);
	mdir = rot_hd / max(0.5 * n, 1.0);
	vxy = xy;
	qrect = ivec4(base_x, base_y, tw, th);
	qray = steps > 0 ? vec4(hr, (-2.0 * hr) / float(steps)) : vec4(0.0);
	qh = vec2(h_norm, z_world);
	qsteps = uint(steps) | (mkind << 8);
	qdpi = dpi_scale > 0.0 ? dpi_scale : 1.0;
}
@end

@fs slice_fs
@include_block lit_common
layout(binding=1) uniform texture2D stex0;
layout(binding=2) readonly buffer slice_env_buf {
	env_t env[];
};
layout(binding=0) uniform sampler smp;

in vec2 uv;
in vec2 mdir;
in vec2 vxy;
flat in ivec4 qrect;
flat in vec4 qray;
flat in vec2 qh;
flat in uint qsteps;
flat in float qdpi;

layout(location=0) out vec4 frag_color;

const uint MK_LAMP = 1u;
const uint MK_WATER = 2u;

void main() {
	ivec2 base_tp = qrect.xy;
	ivec2 qzi = qrect.zw;
	uint steps = qsteps & 255u;
	uint mkind = qsteps >> 8;
	vec2 p0 = uv + qray.xy;
	vec2 dp = qray.zw;
	vec4 hit_col = vec4(0.0);
	// Exact cut.cpp slice prism inverse raymarch: 1 tap at all 8 anchor angles, 2..4 taps in between
	#define SLICE_TAP(IDX) \
		if (hit_col.a <= 0.5) { \
			ivec2 _c = ivec2(floor(p0 + dp * float(IDX))); \
			if (all(greaterThanEqual(_c, ivec2(0))) && all(lessThan(_c, qzi))) { \
				vec4 _s = texelFetch(sampler2D(stex0, smp), base_tp + _c, 0); \
				if (_s.a > 0.5) hit_col = _s; \
			} \
		}
	SLICE_TAP(0)
	if (hit_col.a <= 0.5 && steps >= 1u) { SLICE_TAP(1) }
	if (hit_col.a <= 0.5 && steps >= 2u) { SLICE_TAP(2) }
	if (hit_col.a <= 0.5 && steps >= 3u) { SLICE_TAP(3) }
	#undef SLICE_TAP
	if (hit_col.a <= 0.5) discard;

	vec3 alb = hit_col.rgb;
	vec4 ev0 = env[0].v0;
	vec2 sun_h = vec2(ev0.x - ev0.y, ev0.x + ev0.y) * 0.70710678;
	float sun_side = clamp(dot(clamp(mdir, vec2(-1.0), vec2(1.0)), sun_h) * 0.55 + 0.5, 0.0, 1.0);
	float luma = dot(alb, LUMA);
	float lit_mix = clamp(0.45 * smoothstep(0.16, 0.72, luma) + 0.35 * qh.x + 0.20 * sun_side, 0.0, 1.0);
	vec4 ev2 = env[0].v2;
	vec3 hemi = vec3(0.94, 0.93, 0.92) + vec3(0.09, 0.10, 0.13) * qh.x;
	vec3 tint = ev2.rgb * hemi + (env[0].v1.rgb - ev2.rgb) * lit_mix;
	vec3 col = alb * tint;

	if (mkind == MK_LAMP) {
		if (alb.r >= 0.80 && alb.g >= 0.55 && (alb.r - alb.b) >= 0.30 && (alb.g - alb.b) >= 0.20) {
			col = max(col, alb * 0.82) + vec3(0.42, 0.26, 0.11) * ev0.w;
		}
	} else if (mkind == MK_WATER) {
		if (alb.b >= 0.48 && alb.g >= 0.48 && (alb.b - alb.r) >= 0.14 && (alb.g - alb.r) >= 0.14) {
			float phase = fract(qh.y * 5.21 + dot(mdir, vec2(1.4, 1.35)) + env[0].v6.x * 3.0);
			float crest = smoothstep(0.70, 0.86, phase);
			vec3 wcol = mix(alb, vec3(172.0, 243.0, 235.0) / 255.0, crest * 0.65);
			vec3 wem = mix(vec3(0.0, 18.0, 22.0), vec3(60.0, 75.0, 61.0), crest) / 255.0;
			float hsh = fract(sin(dot(floor(vxy) + env[0].v7.zw, vec2(12.9898, 78.233))) * 43758.5453);
			if (hsh > 0.92) wcol = mix(wcol, vec3(0.92, 0.98, 1.0), 0.55);
			col = wcol * tint + wem * ev0.w;
		}
	}

	vec2 sz = max(env[0].v6.yz, vec2(1.0));
	vec2 vq = vxy / sz - 0.5;
	ivec2 px = ivec2(floor(vxy * qdpi));
	vec3 out_col;
	GRADE_COLOR(out_col, col, vq, px, ev2.w, env[0].v3, env[0].v4);
	frag_color = vec4(out_col, 1.0);
}
@end

@program gbuf vs gfs
@program slices slice_vs slice_fs
