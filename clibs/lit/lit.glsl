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
out vec4 v_vig_xy;
out float side_depth;
flat out vec4 qs;
flat out vec4 qr;
flat out vec2 qz;
flat out vec4 q0;
flat out uint kind;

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
	uint flags = (mode >> 8) & 65535u;
	float pscale = p0.z > 0.001 ? p0.z : 1.0;
	vec2 xy;
	vec2 lxy;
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
		lxy = xy;
		uv = q;
	} else if ((m == 1u || m == 3u) && (flags & 256u) != 0u) {
		// CreateScreen procedural sky (m==3), stage & carousel heroes mapped directly onto Swapchain Pass 1
		vec2 wh = pos.zw;
		uv = c * wh;
		lxy = pos.xy + uv;
		xy = p0.xy + lxy * pscale;
	} else if (m == 1u && (flags & 4u) != 0u) {
		// Gameplay 2D character sprite scaled around foot anchor (pos.xy + scaled rc.zw)
		vec2 wh = pos.zw;
		uv = c * wh;
		vec2 foot_off = rc.zw * (wh / max(rc.xy, vec2(1.0)));
		xy = pos.xy + foot_off + (uv - foot_off) * pscale;
		lxy = xy;
	} else {
		vec2 wh = m == 0u ? vec2(0.0) : pos.zw;
		uv = c * wh;
		xy = pos.xy + uv;
		lxy = xy;
	}
	vec2 ndc = xy * framesize.xy + framesize.zw;
	gl_Position = vec4(ndc, 0.0, 1.0);
	v_vig_xy = vec4(ndc * 0.5, lxy);
	qs = src;
	qr = rc;
	qz = pos.zw;
	q0 = p0;
	kind = mode;
}
@end

@block lit_common
layout(binding=1) uniform fs_lit {
	vec4 u_sun_sat;   // xyz = unit sun_cam, w = tod.sat
	vec4 u_sundiff;   // rgb = (tod.lit - tod.shade) * exp_g * gain, w = active light count (0..16)
	vec4 u_shade_sh;  // rgb = tod.shade * exp_g * gain, w = tod.sh_str
	vec4 u_emi_clk;   // rgb = tod.emi * exp_g * gain, w = clock
	vec4 u_shtint_ao; // rgb = tod.sh_tint, w = ao_str (stage only)
	vec4 u_egain_vig; // rgb = exp_g * gain, w = tod.vig (stage only)
	vec4 u_sky;       // x = horizon_y, y = center_u, z = fog_day, w = fog_dusk (stage only)
	vec4 u_cam;       // x = vw*0.5, y = vh*0.5, z = 1/(71*ps), w = 1/(35.5*ps) (gameplay)
	vec4 u_lpos[16];  // xyz = rotated cam-space pos (or stage uv,z), w = inv_r2
	vec4 u_lcol[16];  // rgb = col * inten * tod_g * flk * eg, w = inner_boost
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

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

// Shared inline shading macros (single formula across gfs & slice_fs with zero WGSL ptr<function> stack allocas)
#define SAFE_NORM(v) ((v) * inversesqrt(max(dot((v), (v)), 1e-8)))

#define EVAL_FORWARD_LIGHT(out_l, n_v) { \
	float _ndl = dot((n_v), u_sun_sat.xyz); \
	float _s1 = step(-0.05, _ndl); \
	float _s2 = step(0.36, _ndl); \
	float _s3 = step(0.84, _ndl); \
	vec3 _hemi = u_shade_sh.rgb * (vec3(0.88, 0.86, 0.84) + vec3(0.16, 0.19, 0.24) * (n_v).z); \
	float _rw = 0.78 + 0.14 * _s1 + 0.14 * _s2 + 0.10 * _s3; \
	out_l = (_hemi + u_sundiff.rgb * (0.45 * _s1 + 0.55 * _s2)) * _rw; \
}

#define EVAL_WORLD_LIGHTS_MASK(out_wg, scr_xy, surf_z, n_v, lmask_v) { \
	uint _lm = (lmask_v); \
	if (_lm != 0u) { \
		float _z = (surf_z); \
		float _a = ((scr_xy).x - u_cam.x) * u_cam.z; \
		float _b = ((scr_xy).y - u_cam.y) * u_cam.w + 1.224744871 * _z; \
		vec3 _wp = vec3(_b + _a, _b - _a, _z); \
		vec3 _pl = vec3(0.0); \
		while (_lm != 0u) { \
			uint _t = _lm & (0u - _lm); \
			int _i = 0; \
			if ((_t & 0xff00u) != 0u) _i += 8; \
			if ((_t & 0xf0f0u) != 0u) _i += 4; \
			if ((_t & 0xccccu) != 0u) _i += 2; \
			if ((_t & 0xaaaau) != 0u) _i += 1; \
			_lm ^= _t; \
			vec4 _lp = u_lpos[_i]; \
			vec3 _d = _lp.xyz - _wp; \
			float _r2 = (dot(_d.xy, _d.xy) + _d.z * _d.z * 0.35) * _lp.w; \
			if (_r2 < 1.0) { \
				vec4 _lc = u_lcol[_i]; \
				float _f = 1.0 - _r2; \
				float _fi = max(0.0, 1.0 - _r2 * 5.2); \
				float _att = _f * _f + _fi * _fi * _lc.w; \
				float _ndl = dot((n_v), _d) * inversesqrt(max(dot(_d, _d), 0.04)); \
				float _nl = 0.14 + 0.86 * clamp(_ndl * 0.65 + 0.35, 0.0, 1.0); \
				_pl += _lc.rgb * (_att * _nl); \
			} \
		} \
		out_wg = _pl / (1.0 + _pl * 0.42); \
	} \
}

#define GRADE_COLOR(c_v) { \
	c_v = max(c_v, vec3(0.0)); \
	vec3 _gx = max(c_v - 0.85, vec3(0.0)); \
	c_v = min(c_v, vec3(0.85)) + _gx / (1.0 + _gx * 4.0); \
	c_v = mix(vec3(dot(c_v, LUMA)), c_v, u_sun_sat.w); \
}
@end

@fs gfs
@include_block lit_common
layout(binding=0) uniform texture2D t0;
layout(binding=1) uniform texture2D t1;
layout(binding=0) uniform sampler smp;

in vec2 uv;
in vec4 v_vig_xy;
in float side_depth;
flat in vec4 qs;
flat in vec4 qr;
flat in vec2 qz;
flat in vec4 q0;
flat in uint kind;

layout(location=0) out vec4 frag_color;

const uint G_SKY = 3u;
const uint F_CHAR = 4u;
const uint F_STAGE = 256u;
const uint F_DIM = 512u;
const uint F_GROUND_SOIL = 4096u;
const uint F_GROUND_SIDE = 8192u;
const uint F_GROUND_MASK = 14336u;
const float RISE = 43.47767245;

#define FETCH_PAGE(pg, p) ((pg) == 0u ? texelFetch(sampler2D(t0, smp), (p), 0) : texelFetch(sampler2D(t1, smp), (p), 0))

#define EVAL_STAGE_LIGHTS(out_wg, stg_xy, surf_z, n_v) { \
	int _ln = min(int(u_sundiff.w + 0.5), 16); \
	if (_ln > 0) { \
		vec3 _pl = vec3(0.0); \
		for (int _i = 0; _i < _ln; _i++) { \
			vec4 _lp = u_lpos[_i]; \
			vec2 _sd = _lp.xy - (stg_xy); \
			vec2 _ed = vec2(_sd.x, _sd.y * 1.3888889); \
			float _r2 = dot(_ed, _ed) * _lp.w; \
			if (_r2 < 1.0) { \
				vec4 _lc = u_lcol[_i]; \
				float _f = 1.0 - _r2; \
				float _att = _f * _f * (3.0 - 2.0 * _f) * clamp(1.0 - abs((surf_z) - _lp.z) * 1.15, 0.25, 1.0); \
				vec3 _ld = SAFE_NORM(vec3(_sd.x * 0.015, -0.35, -_sd.y * 0.015 + 0.35)); \
				float _nl = 0.62 + 0.38 * max(0.0, dot((n_v), _ld)); \
				_pl += _lc.rgb * (_att * _nl); \
			} \
		} \
		out_wg = _pl / (1.0 + _pl * 0.42); \
	} \
}

int byte(float v) {
	return int(v * 255.0 + 0.5);
}

int depth(float z) {
	return max(256, int(clamp((z + 2.0) / 6.5, 0.0, 1.0) * 65535.0));
}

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

float bayer_dither(ivec2 frag) {
	int bx = frag.x & 3;
	int by = frag.y & 3;
	int bxy = bx ^ by;
	int b = ((bxy & 1) << 3) | ((by & 1) << 2) | (bxy & 2) | ((by & 2) >> 1);
	return (float(b) * 0.0625 - 0.5) * (1.0 / 255.0);
}

vec3 finish_color(vec3 c, vec2 vq, bool do_vig) {
	GRADE_COLOR(c);
	if (do_vig) {
		c *= 1.0 - u_egain_vig.w * dot(vq, vq) * 1.6;
	}
	return clamp(c, 0.0, 1.0);
}

vec3 mat_shadow_tint(uint mat, vec3 tod_tint) {
	vec3 msh = vec3(0.58, 0.64, 0.80);
	if (mat == MAT_WOOD) msh = vec3(0.58, 0.45, 0.41);
	else if (mat == MAT_EARTH) msh = vec3(0.60, 0.51, 0.46);
	else if (mat == MAT_LEAF || mat == MAT_PETAL) msh = vec3(0.51, 0.64, 0.68);
	else if (mat == MAT_WATER) msh = vec3(0.68, 0.76, 0.90);
	return mix(msh, tod_tint, 0.50);
}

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

	vec3 cloud_col = vec3(0.92, 0.95, 0.97) * day_w + vec3(0.68, 0.44, 0.47) * dusk_w + vec3(0.18, 0.16, 0.30) * night_w;
	float cy1 = horizon_y * 0.24 + floor(sin((sx + drift) * 14.0) * 4.0);
	float cy2 = horizon_y * 0.42 + floor(cos((sx - drift * 0.7) * 18.0 + 1.2) * 3.5);
	float yf = float(frag.y);
	if ((abs(yf - cy1) < 2.2 && sin((sx + drift) * 23.0) > 0.15)
		|| (abs(yf - cy2) < 1.8 && cos((sx - drift * 0.7) * 19.0) > 0.25)) {
		col = mix(col, cloud_col, 0.62);
	}

	float d1 = (sx - 0.51) / 0.068;
	float d2 = (sx - 0.67) / 0.046;
	float d3 = (sx - 0.18) / 0.082;
	float d4 = (sx - 0.86) / 0.075;
	float e1 = exp(-d1 * d1);
	float e2 = exp(-d2 * d2);
	float h_back = horizon_y - floor(12.0 + 14.0 * max(0.0, sin(sx * 11.0 + 0.5)) + e1 * 58.0 + e2 * 78.0 + exp(-d3 * d3) * 46.0 + exp(-d4 * d4) * 40.0);
	if (yf >= h_back) {
		float slope = cos(sx * 11.0 + 0.5) - (sx - 0.51) * 18.0 * e1 - (sx - 0.67) * 24.0 * e2;
		vec3 mb_lit = vec3(0.57, 0.69, 0.77) * day_w + vec3(0.45, 0.34, 0.49) * dusk_w + vec3(0.14, 0.12, 0.25) * night_w;
		vec3 mb_sh = vec3(0.45, 0.57, 0.69) * day_w + vec3(0.32, 0.25, 0.41) * dusk_w + vec3(0.09, 0.08, 0.18) * night_w;
		col = slope >= 0.0 ? mb_lit : mb_sh;
	}

	float g1 = (sx - 0.52) / 0.056;
	float g2 = (sx - 0.67) / 0.038;
	float g3 = (sx - 0.34) / 0.065;
	float fe2 = exp(-g2 * g2);
	float h_front = horizon_y - floor(4.0 + 12.0 * max(0.0, sin(sx * 15.0 + 2.1)) + exp(-g1 * g1) * 42.0 + fe2 * 60.0 + exp(-g3 * g3) * 28.0);
	if (yf >= h_front) {
		float fslope = cos(sx * 15.0 + 2.1) - (sx - 0.67) * 26.0 * fe2;
		vec3 mf_lit = vec3(0.44, 0.56, 0.64) * day_w + vec3(0.36, 0.27, 0.42) * dusk_w + vec3(0.10, 0.09, 0.20) * night_w;
		vec3 mf_sh = vec3(0.35, 0.46, 0.56) * day_w + vec3(0.24, 0.20, 0.34) * dusk_w + vec3(0.07, 0.06, 0.15) * night_w;
		col = fslope >= 0.0 ? mf_lit : mf_sh;
	}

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
	vec2 uv_fw = fwidth(uv);
	uint m = kind & 255u;
	if (m == 0u) discard;
	uint flags = (kind >> 8) & 65535u;
	uint alb_pg = (kind >> 24) & 1u;
	uint nrm_pg = (kind >> 25) & 1u;

	if (m == G_SKY) {
		ivec2 lfrag_i = ivec2(floor(uv));
		vec3 sky = eval_stage_sky(lfrag_i, u_sky.x, u_sky.y, u_sky.z, u_sky.w, u_emi_clk.w);
		vec3 c = finish_color(sky * u_egain_vig.rgb, v_vig_xy.xy, true);
		gl_FragDepth = 0.0;
		frag_color = vec4(clamp(c + bayer_dither(ivec2(gl_FragCoord.xy)), 0.0, 1.0), 1.0);
		return;
	}

	// Rotated seamless top-down ground tiles, 4-corner mountain soil blend, & cliff sides
	if ((flags & F_GROUND_MASK) != 0u) {
		ivec2 base = ivec2(qs.xy);
		vec3 alb_rgb;
		vec3 n;
		float z;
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
			vec2 rn = vec2(q0.x * wn.x - q0.y * wn.y, q0.y * wn.x + q0.x * wn.y);
			n = SAFE_NORM(vec3(rn, 0.0));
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
			vec4 nr;
			if (alb_pg == 0u) {
				alb_rgb = texelFetch(sampler2D(t0, smp), p_alb, 0).rgb;
				nr = texelFetch(sampler2D(t0, smp), p_alb + ivec2(136, 0), 0);
			} else {
				alb_rgb = texelFetch(sampler2D(t1, smp), p_alb, 0).rgb;
				nr = texelFetch(sampler2D(t1, smp), p_alb + ivec2(136, 0), 0);
			}
			vec2 na = nr.xy * 2.0 - 1.0;
			vec3 nv = vec3(q0.x * na.x - q0.y * na.y, q0.y * na.x + q0.x * na.y, nr.z * 2.0 - 1.0);
			n = SAFE_NORM(nv);
		}
		gl_FragDepth = float(depth(z)) / 65536.0;
		vec3 light;
		EVAL_FORWARD_LIGHT(light, n);
		vec3 wg = vec3(0.0);
		EVAL_WORLD_LIGHTS_MASK(wg, v_vig_xy.zw, z, n, uint(qs.w + 0.5));
		vec3 gc = alb_rgb * (light + wg) + wg * 0.028;
		GRADE_COLOR(gc);
		frag_color = vec4(clamp(gc, 0.0, 1.0), 1.0);
		return;
	}

	ivec2 base = ivec2(qs.xy);
	vec4 alb;
	vec3 n;
	float z;
	uint mat_id = MAT_CLOTH;
	vec3 em = vec3(0.0);
	bool is_stage = (flags & F_STAGE) != 0u;
	float cast_sh = 0.0;
	float ao_sh = 0.0;

	if ((flags & F_CHAR) != 0u) {
		vec2 inv_sc = qr.xy / max(qz, vec2(1.0));
		vec2 tc = uv * inv_sc;
		vec2 fw = max(uv_fw * inv_sc, vec2(1e-4));
		vec2 p = tc - 0.5;
		vec2 ip = floor(p);
		vec2 w = clamp((p - ip - 0.5) / fw + 0.5, vec2(0.0), vec2(1.0));
		ivec2 max_l = max(ivec2(qr.xy) - ivec2(1), ivec2(0));
		ivec2 l0 = clamp(ivec2(ip), ivec2(0), max_l);
		ivec2 l1 = min(l0 + ivec2(1), max_l);
		vec4 c00 = FETCH_PAGE(alb_pg, base + l0);
		vec4 c10 = FETCH_PAGE(alb_pg, base + ivec2(l1.x, l0.y));
		vec4 c01 = FETCH_PAGE(alb_pg, base + ivec2(l0.x, l1.y));
		vec4 c11 = FETCH_PAGE(alb_pg, base + l1);
		float a = mix(mix(c00.a, c10.a, w.x), mix(c01.a, c11.a, w.x), w.y);
		if (a <= 0.5) discard;
		vec3 rgb = mix(
			mix(c00.rgb * c00.a, c10.rgb * c10.a, w.x),
			mix(c01.rgb * c01.a, c11.rgb * c11.a, w.x),
			w.y
		) / max(a, 1e-4);
		alb = vec4(rgb, 1.0);
		float foot_y = qr.w * (qz.y / max(qr.y, 1.0));
		float h_px = max(0.0, foot_y - uv.y);
		if (is_stage) {
			z = qs.z + h_px * ((flags & 1024u) != 0u ? 0.00051 : 0.00102) + 0.014;
		} else {
			z = qs.z + h_px / RISE + 0.032;
		}
		if (qs.w >= 0.0) {
			ivec2 l_nrm = clamp(ivec2(floor(tc)), ivec2(0), max_l);
			if ((l_nrm == l0 && c00.a <= 0.5) || (l_nrm == ivec2(l1.x, l0.y) && c10.a <= 0.5)
				|| (l_nrm == ivec2(l0.x, l1.y) && c01.a <= 0.5) || (l_nrm == l1 && c11.a <= 0.5)) {
				l_nrm = c00.a > 0.5 ? l0 : (c10.a > 0.5 ? ivec2(l1.x, l0.y) : (c01.a > 0.5 ? ivec2(l0.x, l1.y) : l1));
			}
			ivec2 nbase = ivec2(int(qs.w + 0.5), int(q0.w + 0.5));
			vec4 nr = FETCH_PAGE(nrm_pg, nbase + l_nrm);
			vec3 nv = nr.rgb * 2.0 - 1.0;
			n = SAFE_NORM(nv);
			if (is_stage) {
				// Map isometric character normal (camera at +X,+Y) into stage space (camera at -Y, right +X)
				n.xy = vec2(n.x - n.y, -(n.x + n.y)) * 0.70710678;
			}
		} else {
			n = vec3(0.0, 0.0, 1.0);
		}
	} else {
		ivec2 l = ivec2(floor(uv));
		alb = FETCH_PAGE(alb_pg, base + l);
		if (alb.a <= 0.5) discard;
		vec4 g = FETCH_PAGE(alb_pg, base + l + ivec2(0, int(qz.y)));
		z = float(byte(g.r) * 256 + byte(g.g) - 32768) / 8192.0 + qs.z;
		mat_id = uint(byte(g.b)) & 15u;
		vec4 nr = FETCH_PAGE(alb_pg, base + l + ivec2(int(qz.x), 0));
		vec3 nv = nr.rgb * 2.0 - 1.0;
		n = SAFE_NORM(nv);
		vec4 e_raw = FETCH_PAGE(alb_pg, base + l + ivec2(qz));
		em = e_raw.rgb;
		if (is_stage) {
			uint ea = uint(byte(e_raw.a));
			cast_sh = g.a < 0.14 ? 0.0 : (g.a < 0.54 ? 0.48 : 0.92);
			ao_sh = float(ea >> 4) / 15.0;
		}
	}

	gl_FragDepth = float(depth(z)) / 65536.0;
	vec3 light;
	EVAL_FORWARD_LIGHT(light, n);
	vec3 wg = vec3(0.0);
	if (is_stage) {
		EVAL_STAGE_LIGHTS(wg, v_vig_xy.zw, z, n);
	} else {
		uint _all_lm = (1u << uint(clamp(int(u_sundiff.w + 0.5), 0, 16))) - 1u;
		EVAL_WORLD_LIGHTS_MASK(wg, v_vig_xy.zw, z, n, _all_lm);
	}
	if (cast_sh > 0.0 || ao_sh > 0.0) {
		float cs = cast_sh;
		float ao = ao_sh;
		if (em.r + em.g + em.b > 0.08) { cs = 0.0; ao = 0.0; }
		float glow_l = dot(wg, LUMA);
		float sh2d = clamp(max(cs * u_shade_sh.w, ao * u_shtint_ao.w) + min(cs * u_shade_sh.w, ao * u_shtint_ao.w) * 0.25, 0.0, 1.0);
		sh2d *= clamp(1.0 - glow_l * 0.80, 0.20, 1.0);
		vec3 sh_col = mat_shadow_tint(mat_id, u_shtint_ao.rgb);
		light *= (1.0 - sh2d * (1.0 - sh_col));
	}
	vec3 c = alb.rgb * (light + wg) + wg * 0.028 + em * u_emi_clk.rgb;
	if ((flags & F_DIM) != 0u) {
		c *= 0.78;
	}
	frag_color = vec4(finish_color(c, v_vig_xy.xy, is_stage), 1.0);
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

// Four outputs. uv_xy carries (uv, logical screen xy); ray.xy is the half-ray for the first four taps.
out vec4 uv_xy;
flat out ivec4 qrect;
flat out vec3 ray;
flat out uint qheight;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	int base_x = int(pack.x & 4095u);
	int base_y = int((pack.x >> 12) & 4095u);
	int w_raw = int(pack.y & 65535u);
	int h_raw = int(pack.y >> 16);
	int ox_raw = int(pack.z << 16) >> 16;
	int oy_raw = int(pack.z) >> 16;
	uint sr_idx = pack.w & 65535u;
	float z_ratio = float((pack.w >> 16) & 255u) * 0.125;
	uint lmask = (pack.x >> 24) | ((pack.w >> 16) & 65280u);
	float hstep = (1.224744871 * 0.50) * z_ratio;
	vec2 wh = vec2(float(w_raw) * 0.5, float(h_raw));
	vec2 off_xy = vec2(float(ox_raw) * 0.5, float(oy_raw));
	mat2 m = sr[int(sr_idx)].m;
	vec2 col0 = vec2(m[0][0], m[1][0]);
	float pscale = length(col0);
	vec2 cs = pscale > 1e-5 ? (col0 / pscale) : vec2(1.0, 0.0);
	vec2 hr = hstep * vec2(cs.x + cs.y, cs.y - cs.x);
	// Exact tight quad margin covers +-hr voxel thickness rays at all 360 deg angles with minimal overdraw
	float margin = max(abs(hr.x), abs(hr.y)) + 0.25;
	vec2 uv_geom = c * (wh + 2.0 * margin) - margin;
	vec2 q = (uv_geom - off_xy) * vec2(1.0, -1.0) * pos.w;
	float base_z = depth * 6.5 - 2.0;
	float z_world = base_z + pos.z;
	vec2 p = q * m;
	vec2 xy = pos.xy + vec2(35.5 * (p.x - p.y), 17.75 * (p.x + p.y));
	float hw_d = max(256.0, floor(clamp((z_world + 2.0) / 6.5, 0.0, 1.0) * 65535.0)) / 65536.0;
	gl_Position = vec4(xy * framesize.xy + framesize.zw, hw_d, 1.0);
	qrect = ivec4(base_x, base_y, w_raw >> 1, h_raw);
	// Keep the front endpoint and carry the original back endpoint as a factor.
	float span = max(1.0, max(abs(hr.x), abs(hr.y)) / 1.4999);
	vec2 hray = hr / span;
	ray = vec3(hray, 2.0 * span - 1.0);
	uv_xy = vec4(uv_geom + (hr - hray), xy);
	qheight = uint(clamp((z_world + 2.0) * 512.0, 0.0, 4095.0)) | (lmask << 12);
}
@end

@fs slice_fs
@include_block lit_common
layout(binding=1) uniform texture2D stex;
layout(binding=0) uniform sampler smp;

in vec4 uv_xy;
flat in ivec4 qrect;
flat in vec3 ray;
flat in uint qheight;

layout(location=0) out vec4 frag_color;

void main() {
	ivec2 base_tp = qrect.xy;
	uvec2 qzu = uvec2(qrect.zw);
	vec2 uv = uv_xy.xy;
	vec2 hray = ray.xy;
	vec2 h3 = hray * 0.33333334;
	ivec2 c0 = ivec2(floor(uv + hray));
	ivec2 c1 = ivec2(floor(uv + h3));
	ivec2 c2 = ivec2(floor(uv - h3));
	ivec2 c3 = ivec2(floor(uv - hray));
	ivec2 coord = c0;
	bool hit = false;
	vec3 nr = vec3(0.0);
	// Four regular taps, spaced by less than one texel on each axis.
	if (all(lessThan(uvec2(c0), qzu))) {
		vec4 t = texelFetch(sampler2D(stex, smp), base_tp + c0 * ivec2(2, 1) + ivec2(1, 0), 0);
		if (t.a > 0.01) { nr = t.rgb; hit = true; }
	}
	if (!hit && all(lessThan(uvec2(c1), qzu))) {
		vec4 t = texelFetch(sampler2D(stex, smp), base_tp + c1 * ivec2(2, 1) + ivec2(1, 0), 0);
		if (t.a > 0.01) { coord = c1; nr = t.rgb; hit = true; }
	}
	if (!hit && all(lessThan(uvec2(c2), qzu))) {
		vec4 t = texelFetch(sampler2D(stex, smp), base_tp + c2 * ivec2(2, 1) + ivec2(1, 0), 0);
		if (t.a > 0.01) { coord = c2; nr = t.rgb; hit = true; }
	}
	if (!hit && all(lessThan(uvec2(c3), qzu))) {
		vec4 t = texelFetch(sampler2D(stex, smp), base_tp + c3 * ivec2(2, 1) + ivec2(1, 0), 0);
		if (t.a > 0.01) { coord = c3; nr = t.rgb; hit = true; }
	}
	if (!hit && ray.z > 1.0) {
		ivec2 end_cell = ivec2(floor(uv - hray * ray.z));
		if (any(notEqual(end_cell, c3)) && all(lessThan(uvec2(end_cell), qzu))) {
			vec4 t = texelFetch(sampler2D(stex, smp), base_tp + end_cell * ivec2(2, 1) + ivec2(1, 0), 0);
			if (t.a > 0.01) { coord = end_cell; nr = t.rgb; hit = true; }
		}
	}
	if (!hit) discard;
	vec4 alb = texelFetch(sampler2D(stex, smp), base_tp + coord * ivec2(2, 1), 0);

	uint alb_a = uint(alb.a * 255.0 + 0.5);
	uint mat_id = alb_a & 15u;
	uint kindE = alb_a >> 4;
	vec3 c = alb.rgb;
	vec3 em = vec3(0.0);
	uint qh = qheight & 4095u;
	if (mat_id == MAT_WATER) {
		float z = float(qh) * (1.0 / 512.0) - 2.0;
		float crest = smoothstep(0.68, 0.84, fract(z * 5.21 + dot(vec2(coord), vec2(0.071, 0.034)) + u_emi_clk.w * 3.0));
		c = mix(vec3(0.1686, 0.7176, 0.8039), vec3(0.6745, 0.9529, 0.9216), crest);
		em = mix(vec3(0.0, 0.0706, 0.0863), vec3(0.2353, 0.2941, 0.2392), crest);
	} else if (kindE != 0u) {
		em = (kindE == 1u) ? vec3(0.3804, 0.3137, 0.2039)
			: ((kindE == 2u) ? vec3(0.5765, 0.1725, 0.0471) : vec3(0.1333, 0.0863, 0.0314));
	}

	// Recover unit (cos, sin) from hray (scale-invariant across anisotropic z_ratio); rotate winning-tap normal to camera space
	vec2 cs_raw = vec2(hray.x - hray.y, hray.x + hray.y);
	vec2 cs = cs_raw * inversesqrt(max(dot(cs_raw, cs_raw), 1e-8));
	vec2 na = nr.xy * 2.0 - 1.0;
	vec3 n = vec3(cs.x * na.x - cs.y * na.y, cs.y * na.x + cs.x * na.y, nr.z * 2.0 - 1.0);
	n = SAFE_NORM(n);

	// Shared 4-step forward sun + hemisphere ambient + forward point lights + TOD grading
	vec3 light;
	EVAL_FORWARD_LIGHT(light, n);
	vec3 wg = vec3(0.0);
	EVAL_WORLD_LIGHTS_MASK(wg, uv_xy.zw, float(qh) * (1.0 / 512.0) - 2.0, n, (qheight >> 12) & 65535u);
	c = c * (light + wg) + wg * 0.028 + em * u_emi_clk.rgb;
	GRADE_COLOR(c);
	frag_color = vec4(clamp(c, 0.0, 1.0), 1.0);
}
@end

@program gbuf vs gfs
@program slices slice_vs slice_fs
