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
in vec4 p1;
in vec4 p2;
in vec4 p3;
in vec4 p4;
in vec4 p5;
in vec4 p6;
in vec4 p7;
in uint mode;

out vec2 uv;
out float side_depth;
flat out vec4 qs;
flat out vec4 qr;
flat out vec2 qz;
flat out vec4 f0;
flat out vec4 f1;
flat out vec4 f2;
flat out vec4 f3;
flat out vec4 f4;
flat out vec4 f5;
flat out vec4 f6;
flat out vec4 f7;
flat out uint kind;
flat out float qdpi;

const float VS_RISE = 43.47767245;

vec2 iso_proj(vec2 q, float z) {
	return vec2(35.5 * (q.x - q.y), 17.75 * (q.x + q.y) - VS_RISE * z);
}

vec2 turn_xy(vec2 q) {
	return vec2(p7.x * q.x - p7.y * q.y, p7.y * q.x + p7.x * q.y);
}

void main() {
	side_depth = 0.0;
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	uint m = mode & 255u;
	uint flags = mode >> 8;
	float pscale = p7.z > 0.001 ? p7.z : 1.0;
	vec2 xy;
	if (m == 14u) {
		// Rotated quarter-res isometric Fog-of-War cell parallelogram
		vec2 q = (c - 0.5) * 1.14;
		xy = pos.xy + iso_proj(turn_xy(q), src.z) * (0.25 * pscale);
		uv = q;
	} else if (m == 1u && (flags & 14336u) != 0u) {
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
	} else if ((m == 1u || m == 2u) && (flags & 4u) != 0u && (flags & 256u) == 0u) {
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
	qs = src;
	qr = rc;
	qz = pos.zw;
	f0 = p0; f1 = p1; f2 = p2; f3 = p3;
	f4 = p4; f5 = p5; f6 = p6; f7 = p7;
	kind = mode;
	qdpi = dpi_scale > 0.0 ? dpi_scale : 1.0;
}
@end

@block fs_common
layout(binding=0) uniform texture2D t0;
layout(binding=0) uniform sampler smp;

in vec2 uv;
in float side_depth;
flat in vec4 qs;
flat in vec4 qr;
flat in vec2 qz;
flat in vec4 f0;
flat in vec4 f1;
flat in vec4 f2;
flat in vec4 f3;
flat in vec4 f4;
flat in vec4 f5;
flat in vec4 f6;
flat in vec4 f7;
flat in uint kind;
flat in float qdpi;

const uint G = 1u;
const uint G_NRM = 2u;
const uint DROP = 6u;
const uint LAMP = 8u;
const uint LIT = 9u;
const uint BRIGHT = 10u;
const uint BLUR_H = 11u;
const uint BLUR_V = 12u;
const uint GRADE = 13u;
const uint FOG_CELL = 14u;
// 15u is reserved for PARAM in lit.c
const uint FOG_BLUR_H = 16u;
const uint FOG_BLUR_V = 17u;

// Per-draw flags in (kind >> 8) -- TILE=8 matches lit.c
const uint F_GATE = 1u;
const uint F_TREE = 2u;
const uint F_CHAR = 4u;
const uint F_TILE = 8u;
const uint F_LOW_PLANT = 16u;
const uint F_FLOOR = 32u;
const uint F_STAIR_GVEG = 64u;
const uint F_CUSTOM = 128u;
const uint F_STAGE = 256u;
const uint F_DIM = 512u;
const uint F_GROUND_TILE = 2048u;
const uint F_GROUND_SOIL = 4096u;
const uint F_GROUND_SIDE = 8192u;
const uint F_GROUND_MASK = 14336u;

// Per-cell flags for FOG_CELL in (kind >> 8)
const uint F_FOG_VIS = 1u;
const uint F_FOG_EXP = 2u;
const uint F_FOG_BLK = 4u;
const uint F_FOG_TALL = 8u;

// Packed alb.a bits: low 4 bits = mat_id (1..11), high 4 bits = flags
const uint A_GATE = 16u;
const uint A_TREE = 32u;
const uint A_LOW_PLANT = 64u;
const uint A_FLOOR = 128u;

// Packed emi.a bits
const uint E_CHAR = 1u;
const uint E_CUSTOM = 2u;
const uint E_STAIR_GVEG = 4u;
const uint E_DIM = 8u;

// Material IDs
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
const vec3 BG = vec3(17.0, 26.0, 39.0) / 255.0;
const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
const vec3 COOL = vec3(0.80, 0.90, 1.28);
const vec3 WARM = vec3(1.25, 1.10, 0.62);

const int BAYER[16] = int[16](
	0, 8, 2, 10,
	12, 4, 14, 6,
	3, 11, 1, 9,
	15, 7, 13, 5
);

const float BLOOM_W[11] = float[11](
	0.1750498, 0.1488105, 0.0980222, 0.0602450, 0.0397080,
	0.0269885, 0.0175495, 0.0106218, 0.0059546, 0.0030904, 0.0014848
);

vec4 fetch(texture2D t, ivec2 p) {
	return texelFetch(sampler2D(t, smp), p, 0);
}

int byte(float v) {
	return int(v * 255.0 + 0.5);
}

int depth(float z) {
	// Floor at 256 so dhi == 0 is an exact empty-pixel sentinel.
	return max(256, int(clamp((z + 2.0) / 6.5, 0.0, 1.0) * 65535.0));
}

float zof(int d) {
	return float(d) / 65535.0 * 6.5 - 2.0;
}

vec3 rgb2hsv(vec3 c) {
	float mx = max(c.r, max(c.g, c.b));
	float mn = min(c.r, min(c.g, c.b));
	float d = mx - mn;
	float h = 0.0;
	if (d > 1e-5) {
		if (mx == c.r) h = mod((c.g - c.b) / d, 6.0);
		else if (mx == c.g) h = (c.b - c.r) / d + 2.0;
		else h = (c.r - c.g) / d + 4.0;
		h *= 60.0;
		if (h < 0.0) h += 360.0;
	}
	float s = mx > 1e-6 ? d / mx : 0.0;
	return vec3(h, s, mx);
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

@end

@fs fs
@include_block fs_common
out vec4 frag_color;

layout(binding=1) uniform texture2D t1;
layout(binding=2) uniform texture2D t2;
layout(binding=3) uniform texture2D t3;
layout(binding=4) uniform texture2D t4;
layout(binding=5) uniform texture2D t5;
layout(binding=6) uniform texture2D t6;

int stored_raw(ivec2 p) {
	int hi = byte(fetch(t1, p).r);
	if (hi == 0) return 0;
	return hi * 256 + byte(fetch(t1, p).g);
}

int stored_lim(ivec2 p, ivec2 lim) {
	ivec2 q = clamp(p, ivec2(0), lim - 1);
	int hi = byte(fetch(t1, q).r);
	if (hi == 0) return 0;
	return hi * 256 + byte(fetch(t1, q).g);
}

vec3 enc_hdr(vec3 c) {
	vec3 x = max(c, vec3(0.0));
	return sqrt(x / (1.0 + x));
}

vec3 dec_hdr(vec3 c) {
	vec3 x = clamp(c, vec3(0.0), vec3(0.996));
	vec3 s = x * x;
	return s / max(vec3(1e-4), 1.0 - s);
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

vec4 mat_ramp(uint mat, int step) {
	if (mat == MAT_WOOD) {
		if (step == 0) return vec4(6.0, 1.06, 0.010, 0.87);
		if (step == 1) return vec4(3.0, 1.03, 0.005, 0.96);
		if (step == 2) return vec4(0.0, 1.00, 0.000, 1.07);
		return vec4(-6.0, 0.96, 0.000, 1.13);
	}
	if (mat == MAT_STONE) {
		if (step == 0) return vec4(12.0, 1.14, 0.032, 0.72);
		if (step == 1) return vec4(6.0, 1.06, 0.016, 0.88);
		if (step == 2) return vec4(0.0, 1.00, 0.000, 1.03);
		return vec4(-4.0, 0.84, 0.000, 1.19);
	}
	if (mat == MAT_ROOF) {
		if (step == 0) return vec4(8.0, 1.12, 0.020, 0.85);
		if (step == 1) return vec4(4.0, 1.06, 0.010, 0.95);
		if (step == 2) return vec4(0.0, 1.00, 0.000, 1.08);
		return vec4(-10.0, 0.68, 0.000, 1.44);
	}
	if (mat == MAT_PLASTER) {
		if (step == 0) return vec4(4.0, 1.00, 0.045, 0.88);
		if (step == 1) return vec4(2.0, 1.00, 0.020, 0.96);
		return vec4(0.0, 1.00, 0.000, 1.05);
	}
	if (mat == MAT_LEAF) {
		if (step == 0) return vec4(14.0, 1.14, 0.020, 0.78);
		if (step == 1) return vec4(5.0, 1.08, 0.015, 0.93);
		if (step == 2) return vec4(-3.0, 1.03, 0.005, 1.10);
		return vec4(-14.0, 0.95, 0.018, 1.25);
	}
	if (mat == MAT_PETAL) {
		if (step == 0) return vec4(16.0, 1.16, 0.030, 0.76);
		if (step == 1) return vec4(6.0, 1.08, 0.015, 0.92);
		if (step == 2) return vec4(0.0, 1.02, 0.000, 1.09);
		return vec4(-10.0, 0.92, 0.010, 1.24);
	}
	if (mat == MAT_WATER) {
		if (step == 0) return vec4(6.0, 1.05, 0.015, 0.88);
		if (step == 1) return vec4(3.0, 1.02, 0.005, 0.97);
		if (step == 2) return vec4(0.0, 1.00, 0.000, 1.08);
		return vec4(0.0, 0.30, 0.000, 1.50);
	}
	if (mat == MAT_CLOTH) {
		if (step == 0) return vec4(6.0, 1.08, 0.015, 0.85);
		if (step == 1) return vec4(3.0, 1.04, 0.010, 0.95);
		return vec4(0.0, 1.00, 0.000, 1.08);
	}
	if (mat == MAT_SKIN) {
		if (step == 0) return vec4(5.0, 1.04, 0.010, 0.88);
		if (step == 1) return vec4(2.0, 1.02, 0.005, 0.97);
		return vec4(0.0, 1.00, 0.000, 1.08);
	}
	if (mat == MAT_METAL) {
		if (step == 0) return vec4(8.0, 1.06, 0.010, 0.82);
		if (step == 1) return vec4(4.0, 1.02, 0.005, 0.94);
		if (step == 2) return vec4(0.0, 1.00, 0.000, 1.08);
		return vec4(-10.0, 0.55, 0.000, 1.55);
	}
	if (step == 0) return vec4(6.0, 1.06, 0.015, 0.87);
	if (step == 1) return vec4(3.0, 1.03, 0.008, 0.96);
	return vec4(0.0, 1.00, 0.000, 1.07);
}

vec3 mat_shadow_tint(uint mat, vec3 tod_tint) {
	vec3 msh;
	if (mat == MAT_WOOD) msh = vec3(0.58, 0.45, 0.41);
	else if (mat == MAT_EARTH) msh = vec3(0.60, 0.51, 0.46);
	else if (mat == MAT_LEAF || mat == MAT_PETAL) msh = vec3(0.51, 0.64, 0.68);
	else if (mat == MAT_WATER) msh = vec3(0.68, 0.76, 0.90);
	else msh = vec3(0.58, 0.64, 0.80);
	return mix(msh, tod_tint, 0.50);
}

vec2 trace_2d_shadow_and_ao(ivec2 frag, float z, uint alb_a, uint emi_a, vec2 ray_uv, float max_h, ivec2 lim, float dpi) {
	uint mat = alb_a & 15u;
	bool is_floor = (alb_a & A_FLOOR) != 0u;
	bool is_tree = (alb_a & A_TREE) != 0u;
	bool is_char = (emi_a & E_CHAR) != 0u;
	bool is_rec = is_floor || ((emi_a & E_STAIR_GVEG) != 0u);

	float cast_sh = 0.0;
	float ao = 0.0;

	if (!is_tree && !is_char && max_h > 0.1) {
		vec2 pray = ray_uv * dpi;
		float dz = 0.036;
		ivec2 last_q = ivec2(-1);
		int q_hi = 0;
		float zq_lo = 0.0;
		float zq_hi = 0.0;
		float zq = 0.0;
		bool lo_ok = false;
		bool mat_ok = false;
		uint qa = 0u;
		uint qe = 0u;
		for (int i = 0; i < 96; i++) {
			if (dz > max_h) break;
			ivec2 q = frag + ivec2(floor(pray * dz + 0.5));
			if (q.x < 0 || q.y < 0 || q.x >= lim.x || q.y >= lim.y) break;
			if (q != last_q) {
				last_q = q;
				q_hi = byte(fetch(t1, q).r);
				if (q_hi != 0) {
					zq_lo = zof(q_hi * 256);
					zq_hi = zof(q_hi * 256 + 255);
				}
				lo_ok = false;
				mat_ok = false;
			}
			if (q_hi != 0) {
				float ray_z = z + dz;
				if (zq_hi > z + 0.0219 && zq_hi >= ray_z - 0.0201 && zq_lo <= ray_z + 0.5601) {
					if (!lo_ok) {
						zq = zof(q_hi * 256 + byte(fetch(t1, q).g));
						lo_ok = true;
					}
					if (zq > z + 0.022 && zq >= ray_z - 0.020 && zq <= ray_z + 0.56) {
						if (!mat_ok) {
							qa = uint(byte(fetch(t2, q).a));
							qe = uint(byte(fetch(t3, q).a));
							mat_ok = true;
						}
						uint qmat = qa & 15u;
						bool q_tree = (qa & A_TREE) != 0u;
						bool q_low = (qa & A_LOW_PLANT) != 0u;
						bool q_char = (qe & E_CHAR) != 0u;

						if (q_tree) {
							if (zq <= ray_z + 0.34 && zq > z + 0.14) {
								cast_sh = max(cast_sh, 0.88);
							}
						} else if (q_low) {
							if (is_floor && dz <= 0.65 && zq >= ray_z - 0.012 && zq <= ray_z + 0.09) {
								cast_sh = max(cast_sh, 0.78);
							}
						} else if (q_char) {
							if (is_rec && zq <= ray_z + 0.090) {
								cast_sh = max(cast_sh, 0.96);
							}
						} else if (zq > z + 0.030) {
							bool is_roof_solid = (qmat == MAT_ROOF) && (ray_z >= 0.32);
							float thick = is_roof_solid ? 0.56 : 0.16;
							bool allow = is_rec || (qmat == MAT_ROOF && zq > z + 0.18) || (dz >= 0.22 && zq > z + 0.18);
							if (allow && zq >= ray_z - 0.012 && zq <= ray_z + thick) {
								cast_sh = 1.0;
								break;
							}
						}
					}
				}
			}
			dz += (i < 60) ? 0.016 : 0.030;
		}
	}

	if (is_rec) {
		const ivec2 offs[8] = ivec2[8](
			ivec2(0, -1), ivec2(-1, 0), ivec2(1, 0), ivec2(0, 1),
			ivec2(-1, -1), ivec2(1, -1), ivec2(0, -2), ivec2(-2, 0)
		);
		const float wts[8] = float[8](0.56, 0.46, 0.30, 0.22, 0.42, 0.28, 0.28, 0.22);
		for (int k = 0; k < 8; k++) {
			ivec2 q = frag + ivec2(floor(vec2(offs[k]) * dpi + 0.5));
			if (q.x < 0 || q.y < 0 || q.x >= lim.x || q.y >= lim.y) continue;
			int q_hi = byte(fetch(t1, q).r);
			if (q_hi == 0 || zof(q_hi * 256 + 255) <= z + 0.0149) continue;
			float dz = zof(q_hi * 256 + byte(fetch(t1, q).g)) - z;
			if (dz <= 0.015) continue;
			uint qa = uint(byte(fetch(t2, q).a));
			uint qe = uint(byte(fetch(t3, q).a));
			if ((qa & A_TREE) != 0u || (qe & E_CHAR) != 0u) continue;
			bool q_low = (qa & A_LOW_PLANT) != 0u;
			if (q_low) {
				if (is_floor) ao = max(ao, wts[k] * 0.72);
			} else if (dz > 0.09) {
				ao = max(ao, wts[k]);
			}
		}
	}

	bool is_wall_face = !is_floor && !is_tree && !is_char && (mat == MAT_PLASTER || mat == MAT_WOOD || mat == MAT_STONE);
	if (is_wall_face) {
		for (int dy = 1; dy <= 5; dy++) {
			ivec2 q = frag - ivec2(0, max(1, int(floor(float(dy) * dpi + 0.5))));
			if (q.y < 0) continue;
			uint qmat = uint(byte(fetch(t2, q).a)) & 15u;
			if (qmat == MAT_ROOF) {
				int dq = stored_raw(q);
				if (dq != 0 && zof(dq) > z + 0.05) {
					ao = max(ao, dy <= 2 ? 0.78 : (dy <= 4 ? 0.50 : 0.28));
				}
			}
		}
	}

	if (mat == MAT_WATER) {
		cast_sh *= 0.28;
		ao *= 0.35;
	}
	return vec2(cast_sh, ao);
}

float gauss(float x, float s) {
	return exp(-x * x / (2.0 * s * s)) / s;
}

float fog_drift(vec2 wp, float t) {
	vec2 s = wp * vec2(0.0038, 0.0085) + vec2(t * 0.016, t * 0.003);
	float n1 = vnoise(s);
	float n2 = vnoise(s * 2.2 + vec2(13.7, 5.3));
	float n3 = vnoise(s * 4.4 + vec2(29.1, 17.9));
	return 0.56 * n1 + 0.30 * n2 + 0.14 * n3;
}

vec3 desat(vec3 c, float keep) {
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	return mix(vec3(l), c, keep);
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

	// Distant pixel mountain ridge (two peaks framing center-right pagoda silhouette)
	float p1 = exp(-pow((sx - 0.51) / 0.068, 2.0)) * 58.0;
	float p2 = exp(-pow((sx - 0.67) / 0.046, 2.0)) * 78.0;
	float p3 = exp(-pow((sx - 0.18) / 0.082, 2.0)) * 46.0;
	float p4 = exp(-pow((sx - 0.86) / 0.075, 2.0)) * 40.0;
	float h_back = horizon_y - floor(12.0 + 14.0 * max(0.0, sin(sx * 11.0 + 0.5)) + p1 + p2 + p3 + p4);
	if (yf >= h_back) {
		float slope = cos(sx * 11.0 + 0.5) - (sx - 0.51) * 18.0 * exp(-pow((sx - 0.51) / 0.068, 2.0))
			- (sx - 0.67) * 24.0 * exp(-pow((sx - 0.67) / 0.046, 2.0));
		vec3 mb_lit = vec3(0.57, 0.69, 0.77) * day_w + vec3(0.45, 0.34, 0.49) * dusk_w + vec3(0.14, 0.12, 0.25) * night_w;
		vec3 mb_sh = vec3(0.45, 0.57, 0.69) * day_w + vec3(0.32, 0.25, 0.41) * dusk_w + vec3(0.09, 0.08, 0.18) * night_w;
		col = slope >= 0.0 ? mb_lit : mb_sh;
	}

	// Closer layered ridge + misty valley band near balustrade
	float f1 = exp(-pow((sx - 0.52) / 0.056, 2.0)) * 42.0;
	float f2 = exp(-pow((sx - 0.67) / 0.038, 2.0)) * 60.0;
	float f3 = exp(-pow((sx - 0.34) / 0.065, 2.0)) * 28.0;
	float h_front = horizon_y - floor(4.0 + 12.0 * max(0.0, sin(sx * 15.0 + 2.1)) + f1 + f2 + f3);
	if (yf >= h_front) {
		float fslope = cos(sx * 15.0 + 2.1) - (sx - 0.67) * 26.0 * exp(-pow((sx - 0.67) / 0.038, 2.0));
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

	// Fallback stone-wall shade below deep stairs on extra-tall screens
	if (yf > horizon_y + 160.0) {
		col = vec3(0.32, 0.35, 0.40) * day_w + vec3(0.22, 0.18, 0.27) * dusk_w + vec3(0.08, 0.07, 0.15) * night_w;
	}

	return col;
}


void main() {
	uint m = kind & 255u;
	uint flags = kind >> 8;
	ivec2 frag = ivec2(gl_FragCoord.xy);
	vec2 lfrag = gl_FragCoord.xy / qdpi;

	// --- Pass 6: DROP (height-proportional cast shadow + Contact AO + character foot oval) ---
	if (m == DROP) {
		if (f6.w > 3.5) {
			frag_color = vec4(0.0, 0.0, 0.0, 1.0);
			return;
		}
		if (f6.w > 1.5) {
			ivec2 lim = max(ivec2(1), ivec2(floor(qz * qdpi + 0.5)));
			if (f6.z > 0.5) {
				ivec2 fhi = max(ivec2(0), ivec2(floor(qz * 0.25 * qdpi + 0.5)) - 1);
				ivec2 fpos = clamp(ivec2(floor((vec2(frag) + 0.5) / vec2(lim) * vec2(fhi + 1))), ivec2(0), fhi);
				if (fetch(t4, fpos).g < 0.002) {
					frag_color = vec4(0.0, 0.0, 0.0, 1.0);
					return;
				}
			}
			int d = stored_raw(frag);
			if (d == 0) {
				frag_color = vec4(0.0, 0.0, 0.0, 1.0);
				return;
			}
			uint alb_a = uint(byte(fetch(t2, frag).a));
			uint emi_a = uint(byte(fetch(t3, frag).a));
			if (f6.w > 2.5) {
				if ((emi_a & E_CHAR) != 0u) {
					frag_color = vec4(0.0, 0.0, 0.0, 1.0);
					return;
				}
				ivec2 l = ivec2(floor(uv));
				ivec2 base = ivec2(qs.xy);
				float cast_sh = fetch(t0, base + l + ivec2(0, int(qz.y))).a;
				float ao_sh = float(byte(fetch(t0, base + l + ivec2(qz)).a) >> 4) / 15.0;
				frag_color = vec4(cast_sh, ao_sh, 0.0, 1.0);
				return;
			}
			float z = zof(d);
			vec2 sh_ao = trace_2d_shadow_and_ao(frag, z, alb_a, emi_a, f5.xy, f5.z, lim, qdpi);
			frag_color = vec4(sh_ao.x, sh_ao.y, 0.0, 1.0);
			return;
		}
		int d = stored_raw(frag);
		if (d == 0)
			discard;
		uint alb_a = uint(byte(fetch(t2, frag).a));
		uint emi_a = uint(byte(fetch(t3, frag).a));
		float z = zof(d);
		bool is_rec = ((alb_a & A_FLOOR) != 0u) || ((emi_a & E_STAIR_GVEG) != 0u);
		if (!is_rec || (emi_a & E_CHAR) != 0u)
			discard;
		if (z > f6.x + f6.y)
			discard;
		vec2 p = (lfrag - f5.xy) / max(f5.zw, vec2(1.0));
		float r2 = dot(p, p);
		if (r2 > 1.0)
			discard;
		float foot_ao = r2 < 0.55 ? f6.z : f6.z * 0.52;
		frag_color = vec4(0.0, foot_ao, 0.0, 1.0);
		return;
	}

	// --- Pass 8: LAMP (half-res multi-light pools with per-light 3D shadow raymarching, ADD into _bloom_a) ---
	if (m == LAMP) {
		bool is_stage_lamp = f4.z > 0.5;
		float ps = f4.w > 0.001 ? f4.w : 1.0;
		vec2 f4_sz = (f4.x > 1.0 && f4.y > 1.0) ? f4.xy : vec2(800.0, 800.0);
		ivec2 lim = max(ivec2(1), ivec2(floor(f4_sz * qdpi + 0.5)));
		ivec2 gfrag = min(frag * 2, lim - 1);
		if (!is_stage_lamp) {
			ivec2 fhi = max(ivec2(0), ivec2(floor(f4_sz * 0.25 * qdpi + 0.5)) - 1);
			ivec2 fpos = clamp(ivec2(floor((vec2(gfrag) + 0.5) / vec2(lim) * vec2(fhi + 1))), ivec2(0), fhi);
			if (fetch(t5, fpos).g < 0.002)
				discard;
		}
		int d = stored_raw(gfrag);
		if (d == 0)
			discard;
		vec2 p_xy = (vec2(gfrag) + 0.5) / qdpi;
		vec2 p = (p_xy - f5.xy) / max(f5.zw, vec2(1.0));
		float r2 = dot(p, p);
		if (r2 >= 1.0)
			discard;
		float f = 1.0 - r2;
		f = f * f * (3.0 - 2.0 * f);
		float z = zof(d);
		float zf = is_stage_lamp
			? clamp(1.0 - abs(z - f7.x) * 1.15, 0.25, 1.0)
			: clamp(1.0 - abs(z - f7.x) * 0.52, 0.16, 1.0);
		f *= zf;

		vec2 emit_xy = f7.yz;
		float ez = f7.w;
		vec4 em_self = fetch(t4, gfrag);
		uint emi_a = uint(byte(em_self.a));
		bool self_char = (emi_a & E_CHAR) != 0u;
		bool self_emi = (em_self.r + em_self.g + em_self.b) > 0.10;

		vec3 n = normalize(fetch(t3, gfrag).rgb * 2.0 - 1.0);
		vec2 scr_d = (emit_xy - p_xy) / ps;
		vec3 ldir = is_stage_lamp
			? normalize(vec3(scr_d.x * 0.015, -0.35, -scr_d.y * 0.015 + 0.35))
			: normalize(vec3(scr_d.x * 0.018 + scr_d.y * 0.018, -scr_d.x * 0.018 + scr_d.y * 0.018, max(0.32, ez - z + 0.45)));
		float nl = self_char ? 1.0 : (0.62 + 0.38 * max(0.0, dot(n, ldir)));
		f *= nl;

		float vis = 1.0;
		float dist = length(scr_d);
		uint self_alb_a = uint(byte(fetch(t2, gfrag).a));
		bool self_rec = ((self_alb_a & A_FLOOR) != 0u) || ((emi_a & E_STAIR_GVEG) != 0u);
		if (!is_stage_lamp && !self_char && !self_emi && dist > 6.0) {
			int steps = clamp(int(dist * 0.55), 10, 40);
			float st0 = max(0.05, 3.0 / dist);
			float st1 = max(st0, 1.0 - 10.0 / dist);
			float occ = 0.0;
			ivec2 last_q = ivec2(-1);
			int q_hi = 0;
			float zq_lo = 0.0;
			float zq_hi = 0.0;
			float zq = 0.0;
			bool lo_ok = false;
			bool mat_ok = false;
			bool q_skip = false;
			uint qa = 0u;
			uint qe = 0u;
			for (int i = 0; i < 40; i++) {
				if (i >= steps) break;
				float t = mix(st0, st1, (float(i) + 0.5) / float(steps));
				vec2 lp = mix(p_xy, emit_xy, t);
				ivec2 q = ivec2(floor(lp * qdpi));
				if (q.x < 0 || q.y < 0 || q.x >= lim.x || q.y >= lim.y) break;
				if (q != last_q) {
					last_q = q;
					q_hi = byte(fetch(t1, q).r);
					if (q_hi != 0) {
						zq_lo = zof(q_hi * 256);
						zq_hi = zof(q_hi * 256 + 255);
					}
					lo_ok = false;
					mat_ok = false;
				}
				if (q_hi == 0) continue;
				float ray_z = mix(z, ez, t);
				if (ray_z < z + 0.018 || zq_hi <= z + 0.0219 || zq_hi < ray_z - 0.0301 || zq_lo > ray_z + 0.5001) continue;
				if (!lo_ok) {
					zq = zof(q_hi * 256 + byte(fetch(t1, q).g));
					lo_ok = true;
				}
				if (zq <= z + 0.022 || zq < ray_z - 0.030 || zq > ray_z + 0.50) continue;
				if (!mat_ok) {
					vec4 qem = fetch(t4, q);
					qa = uint(byte(fetch(t2, q).a));
					qe = uint(byte(qem.a));
					q_skip = (qem.r + qem.g + qem.b > 0.12) || ((qa & A_LOW_PLANT) != 0u);
					mat_ok = true;
				}
				if (q_skip) continue;
				uint qmat = qa & 15u;
				bool q_char = (qe & E_CHAR) != 0u;
				bool q_tree = (qa & A_TREE) != 0u;

				if (q_char) {
					if (self_rec && zq <= ray_z + 0.12) {
						float soft = clamp(1.0 - t * 0.20, 0.72, 1.0);
						occ = max(occ, 0.90 * soft);
					}
				} else if (q_tree) {
					if (zq >= ray_z - 0.020 && zq <= ray_z + 0.30 && zq > z + 0.14) {
						occ = max(occ, 0.68);
					}
				} else if (t < 0.78 && dist * (1.0 - t) > 16.0 && zq > z + 0.035) {
					if (abs(lp.x - emit_xy.x) < 10.0 * ps && lp.y >= emit_xy.y && lp.y < emit_xy.y + 26.0 * ps) continue;
					bool is_roof_solid = (qmat == MAT_ROOF) && (ray_z >= 0.32);
					float thick = is_roof_solid ? 0.50 : 0.16;
					bool allow = self_rec || (t > 0.18 && zq > z + 0.16);
					if (allow && zq >= ray_z - 0.015 && zq <= ray_z + thick) {
						occ = max(occ, 0.82);
					}
				}
				if (occ >= 0.89) break;
			}
			vis = 1.0 - occ * 0.90;
		}
		f *= vis;
		frag_color = vec4(f6.rgb * (f * f6.w * 0.25), 1.0);
		return;
	}

	// --- Pass 9: LIT (4-step hue-shifted material ramps + 2D shadows + warm pools) ---
	if (m == LIT) {
		ivec2 lim = max(ivec2(1), ivec2(floor(qz * qdpi + 0.5)));
		ivec2 hi = lim - 1;
		ivec2 lfrag_i = ivec2(floor(lfrag));
		int st = max(1, int(floor(qdpi + 0.5)));
		int d = stored_raw(frag);
		vec3 col = (f4.w > 0.5)
			? eval_stage_sky(lfrag_i, f5.x, f5.y, f5.z, f5.w, f6.x)
			: (BG * f2.w);

		if (d != 0) {
			float z = zof(d);
			vec4 a = fetch(t2, frag);
			vec4 nr = fetch(t3, frag);
			vec4 em = fetch(t5, frag);
			uint alb_a = uint(byte(a.a));
			uint emi_a = uint(byte(em.a));
			uint mat = alb_a & 15u;
			if (f4.w < 0.5 && mat == MAT_WATER && (alb_a & A_FLOOR) == 0u) {
				float phase = float(byte(a.r) * 256 + byte(a.g)) / 65535.0 + f6.x * 3.0;
				float crest = smoothstep(0.68, 0.84, fract(phase));
				a.rgb = floor(mix(vec3(43.0, 183.0, 205.0), vec3(172.0, 243.0, 235.0), crest) + 0.5) / 255.0;
				em.rgb = floor(mix(vec3(0.0, 18.0, 22.0), vec3(60.0, 75.0, 61.0), crest) + 0.5) / 255.0;
			}
			bool is_cust = (emi_a & E_CUSTOM) != 0u;
			bool is_cust_lf = is_cust && (mat == MAT_LEAF || mat == MAT_PETAL);
			bool is_cust_rk = is_cust && (mat == MAT_STONE);

			vec3 n = normalize(nr.rgb * 2.0 - 1.0);
			vec3 sun = normalize(f1.xyz);
			vec2 s0 = fetch(t4, frag).rg;
			float sL = fetch(t4, clamp(frag + ivec2(-st, 0), ivec2(0), hi)).r;
			float sR = fetch(t4, clamp(frag + ivec2(st, 0), ivec2(0), hi)).r;
			float sU = fetch(t4, clamp(frag + ivec2(0, -st), ivec2(0), hi)).r;
			float sD = fetch(t4, clamp(frag + ivec2(0, st), ivec2(0), hi)).r;
			float s_avg = (s0.r * 2.0 + sL + sR + sU + sD) / 6.0;
			float cast_sh = s_avg < 0.14 ? 0.0 : (s_avg < 0.54 ? 0.48 : 0.92);
			float ao_sh = s0.g;
			if (em.r + em.g + em.b > 0.08) { cast_sh = 0.0; ao_sh = 0.0; }
			float sh2d = clamp(max(cast_sh * f0.z, ao_sh * f0.w) + min(cast_sh * f0.z, ao_sh * f0.w) * 0.25, 0.0, 1.0);

			vec3 warm_glow = vec3(0.0);
			if (f3.w < 0.5) {
				ivec2 lhi = max(ivec2(0), ivec2(floor(qz * 0.5 * qdpi + 0.5)) - 1);
				vec2 lp = (vec2(frag) + 0.5) / vec2(lim) * vec2(lhi + 1) - 0.5;
				ivec2 li = ivec2(floor(lp));
				vec2 lf = lp - floor(lp);
				vec3 g00 = fetch(t6, clamp(li, ivec2(0), lhi)).rgb;
				vec3 g10 = fetch(t6, clamp(li + ivec2(1, 0), ivec2(0), lhi)).rgb;
				vec3 g01 = fetch(t6, clamp(li + ivec2(0, 1), ivec2(0), lhi)).rgb;
				vec3 g11 = fetch(t6, clamp(li + ivec2(1, 1), ivec2(0), lhi)).rgb;
				vec3 raw_glow = mix(mix(g00, g10, lf.x), mix(g01, g11, lf.x), lf.y) * 4.0;
				float max_c = 1.65;
				warm_glow = max_c * (1.0 - exp(-raw_glow / max_c));
			}

			float ndl = is_cust_lf ? (0.78 * dot(n, sun) + 0.22 * n.z) : dot(n, sun);
			int step = ndl < -0.05 ? 0 : (ndl < 0.36 ? 1 : 2);
			if (!is_cust && (mat == MAT_LEAF || mat == MAT_PETAL) && step == 0 && ndl > -0.45) {
				step = 1;
			}
			if (is_cust_lf) {
				step = ndl < 0.14 ? 0 : (ndl < 0.50 ? 1 : (ndl < 0.80 ? 2 : 3));
			} else if (is_cust_rk) {
				step = ndl < 0.08 ? 0 : (ndl < 0.48 ? 1 : (ndl < 0.86 ? 2 : 3));
			}

			if (step == 2 && (mat == MAT_ROOF || mat == MAT_METAL || (mat == MAT_STONE && (z >= 0.05 || is_cust_rk)))) {
				ivec2 nb = clamp(frag + ivec2(-st, -st), ivec2(0), hi);
				vec3 n_nb = normalize(fetch(t3, nb).rgb * 2.0 - 1.0);
				uint m_nb = uint(byte(fetch(t2, nb).a)) & 15u;
				int d_nb = stored_lim(nb, lim);
				float z_nb = d_nb != 0 ? zof(d_nb) : -10.0;
				if (m_nb != mat || dot(n, n_nb) < 0.92 || z_nb < z - 0.08) {
					step = 3;
				}
			}
			if (mat == MAT_WATER) {
				float hsh = fract(sin(dot(vec2(lfrag_i) + f0.xy, vec2(12.9898, 78.233))) * 43758.5453);
				if (hsh > 0.90) step = 3;
			}

			vec3 hsv = rgb2hsv(a.rgb);
			float ref_v = max(nr.a, 0.05);
			float vv = hsv.z;
			float det = is_cust
				? (vv < ref_v * 0.62 ? (vv - ref_v) * 0.98 : clamp((vv - ref_v) * 0.90, -0.28, 0.32))
				: clamp((vv - ref_v) * 0.85, -0.35, 0.25);

			vec4 rp = mat_ramp(mat, step);
			float cool = rp.x;
			float ns = clamp(hsv.y * rp.y + rp.z, 0.0, 1.0);
			float nh = hsv.x;
			if (mat == MAT_LEAF || mat == MAT_PETAL) {
				nh = toward_hue(nh, cool >= 0.0 ? 235.0 : 40.0, abs(cool) * 0.95);
			}
			bool ink_px = vv < 0.30;
			float nv = ink_px ? (vv * min(rp.w, 1.02)) : clamp((ref_v + det) * rp.w, 0.0, 1.38);
			vec3 c = hsv2rgb(nh, ns, min(nv, 1.0)) * max(nv, 1.0);
			float lum = dot(c, LUMA);
			float f = min(abs(cool) / 85.0, 0.30);
			c = mix(c, (cool >= 0.0 ? COOL : WARM) * lum, f);

			vec3 tint = step >= 2 ? f2.rgb : (step == 1 ? mix(f3.rgb, f2.rgb, 0.45) : f3.rgb);

			float glow_l = dot(warm_glow, LUMA);
			float eff_sh = sh2d * clamp(1.0 - glow_l * 0.80, 0.20, 1.0);
			vec3 sh_col = mat_shadow_tint(mat, f4.rgb);
			if (f4.w < 0.5 && (alb_a & A_FLOOR) != 0u) {
				sh_col *= vec3(0.76, 0.80, 0.85);
				if (z < -0.4) sh_col *= vec3(0.90, 0.93, 0.96);
			}
			vec3 env_light = tint * (1.0 - eff_sh * (1.0 - sh_col));

			// Post-rotation pixel-art contour ink for 3D voxel slices (gameplay world only, skip 2D pixel-art hero)
			if (f4.w < 0.5 && (emi_a & E_CHAR) == 0u && mat != MAT_WATER) {
				ivec2 dx = ivec2(1, 0);
				ivec2 dy = ivec2(0, 1);
				float dl = fetch(t1, max(frag - dx, ivec2(0))).r;
				float dr = fetch(t1, min(frag + dx, hi)).r;
				float du = fetch(t1, max(frag - dy, ivec2(0))).r;
				float dd = fetch(t1, min(frag + dy, hi)).r;
				float dz = float(d >> 8) - 255.0 * min(min(dl, dr), min(du, dd));
				float farZ = 255.0 * max(max(dl, dr), max(du, dd)) - float(d >> 8);
				if ((alb_a & A_FLOOR) == 0u && dz > (is_cust_lf ? 7.5 : 4.5)) {
					c *= is_cust_lf ? vec3(0.42, 0.45, 0.52) : vec3(0.32, 0.34, 0.40);
				} else if (!is_cust_lf && (alb_a & A_FLOOR) == 0u && farZ > 2.5 && farZ < 10.0) {
					c *= vec3(0.58, 0.58, 0.68);
				} else if (!is_cust_lf && z > 0.035) {
					vec3 up = fetch(t3, max(frag - dy, ivec2(0))).rgb * 2.0 - 1.0;
					if (n.z < 0.55 && up.z > 0.90) c *= 0.62;
					if (mat == MAT_ROOF && up.z < 0.58 && n.z > 0.72) c *= 1.15;
				}
			}

			c = c * (env_light + warm_glow) + warm_glow * 0.032 + em.rgb * f1.w;
			if ((emi_a & E_DIM) != 0u) {
				c *= 0.78;
			}
			col = c;
		}

		vec3 lin = pow(max(col, vec3(0.0)), vec3(2.2));
		frag_color = vec4(enc_hdr(lin), 1.0);
		return;
	}

	// --- Pass 10: BRIGHT (half-res emissive + water glint bloom extract) ---
	if (m == BRIGHT) {
		ivec2 p = frag * 2;
		ivec2 full_hi = max(ivec2(0), ivec2(floor(qz * 2.0 * qdpi + 0.5)) - 1);
		vec3 sum = vec3(0.0);
		for (int dy = 0; dy < 2; dy++) {
			for (int dx = 0; dx < 2; dx++) {
				ivec2 q = clamp(p + ivec2(dx, dy), ivec2(0), full_hi);
				vec3 lin = dec_hdr(fetch(t1, q).rgb);
				float lum = dot(lin, LUMA);
				if (lum <= 0.25) continue;
				bool emi_or_water = false;
				if (byte(fetch(t4, q).r) != 0) {
					vec3 em = fetch(t2, q).rgb;
					uint mat = uint(byte(fetch(t3, q).a)) & 15u;
					emi_or_water = (em.r + em.g + em.b > 0.06) || (mat == MAT_WATER);
				}
				float w = emi_or_water ? clamp((lum - 0.25) / 0.55, 0.0, 1.0) : clamp((lum - 0.92) / 0.55, 0.0, 1.0);
				sum += lin * w;
			}
		}
		frag_color = vec4(enc_hdr(sum * 0.25), 1.0);
		return;
	}

	// --- Pass 11 & 12: Separable Gaussian bloom at half-res (precomputed symmetric kernel) ---
	if (m == BLUR_H || m == BLUR_V) {
		vec2 fdir = m == BLUR_H ? vec2(qdpi, 0.0) : vec2(0.0, qdpi);
		ivec2 hi = max(ivec2(0), ivec2(floor(qz * qdpi + 0.5)) - 1);
		vec2 base_p = vec2(frag) + 0.5;
		vec3 acc = dec_hdr(fetch(t1, clamp(frag, ivec2(0), hi)).rgb) * BLOOM_W[0];
		for (int i = 1; i <= 10; i++) {
			vec3 s0 = dec_hdr(fetch(t1, clamp(ivec2(floor(base_p - fdir * float(i))), ivec2(0), hi)).rgb);
			vec3 s1 = dec_hdr(fetch(t1, clamp(ivec2(floor(base_p + fdir * float(i))), ivec2(0), hi)).rgb);
			acc += (s0 + s1) * BLOOM_W[i];
		}
		frag_color = vec4(enc_hdr(acc), 1.0);
		return;
	}

	// --- Pass 14: FOG_CELL (quarter-res rotated isometric tile parallelogram, MAX blend) ---
	if (m == FOG_CELL) {
		float rv = (flags & F_FOG_VIS) != 0u ? 1.0 : 0.0;
		float re = (flags & F_FOG_EXP) != 0u ? 1.0 : 0.0;
		float rb = (flags & F_FOG_BLK) != 0u ? 1.0 : 0.0;
		frag_color = vec4(rv, re, rb, 1.0);
		return;
	}

	// --- Pass 16 & 17: Separable anisotropic Gaussian fog blur (exact isotropic world-space 2-3 tile diffusion) ---
	if (m == FOG_BLUR_H || m == FOG_BLUR_V) {
		ivec2 hi = max(ivec2(0), ivec2(floor(qz * qdpi + 0.5)) - 1);
		bool horiz = (m == FOG_BLUR_H);
		float ps = f7.z > 0.001 ? f7.z : 1.0;
		// Exact 2:1 iso ratio: sigma_x = 2 * sigma_y matches world-space tile sigmas (vis ~1.05, exp ~1.65, blk ~0.55)
		float s_vis = horiz ? 13.2 : 6.6;
		float s_exp = horiz ? 20.6 : 10.3;
		float s_blk = horiz ? 6.8 : 3.4;
		int step_px = horiz ? 2 : 1;
		vec2 fdir = horiz ? vec2(2.0 * qdpi * ps, 0.0) : vec2(0.0, qdpi * ps);
		vec2 base_p = vec2(frag) + 0.5;
		vec3 w0 = vec3(1.0 / s_vis, 1.0 / s_exp, 1.0 / s_blk);
		vec3 acc = fetch(t1, clamp(frag, ivec2(0), hi)).rgb * w0;
		vec3 wsum = w0;
		for (int i = 1; i <= 24; i++) {
			float x = float(i * step_px);
			vec3 w = vec3(gauss(x, s_vis), gauss(x, s_exp), gauss(x, s_blk));
			vec3 s0 = fetch(t1, clamp(ivec2(floor(base_p - fdir * float(i))), ivec2(0), hi)).rgb;
			vec3 s1 = fetch(t1, clamp(ivec2(floor(base_p + fdir * float(i))), ivec2(0), hi)).rgb;
			acc += (s0 + s1) * w;
			wsum += 2.0 * w;
		}
		vec3 res = acc / max(wsum, vec3(1e-5));
		if (!horiz) {
			// Suppress blur spill onto unvisited playable rooms/corridors so secret rooms NEVER leak early!
			res.r = clamp(res.r * (1.0 - 0.85 * res.b), 0.0, 1.0);
			res.g = clamp(res.g * (1.0 - 0.90 * res.b), 0.0, 1.0);
		}
		frag_color = vec4(res, 1.0);
		return;
	}

	// --- Pass 13: GRADE (direct to Swapchain Pass 1: bloom + tone curve + lift/gain + sat + vignette + TOD fog + Bayer dither) ---
	vec2 src_sz = f4.x > 0.5 ? f4.xy : qz;
	float bscale = f4.z > 0.001 ? f4.z : 1.0;
	vec2 psize = max(vec2(1.0), floor(src_sz * qdpi + 0.5));
	vec2 src_lfrag = clamp(uv / bscale, vec2(0.0), src_sz - vec2(1e-3));
	ivec2 sfrag = clamp(ivec2(floor(src_lfrag * qdpi)), ivec2(0), ivec2(psize) - 1);
	bool has_fog = f1.w > 0.5;
	vec2 fog_ve = vec2(1.0);
	if (has_fog) {
		ivec2 fhi = max(ivec2(0), ivec2(floor(src_sz * 0.25 * qdpi + 0.5)) - 1);
		vec2 fp = (vec2(sfrag) + 0.5) / psize * vec2(fhi + 1) - 0.5;
		ivec2 fi = ivec2(floor(fp));
		vec2 ff = fp - floor(fp);
		vec2 fv00 = fetch(t3, clamp(fi, ivec2(0), fhi)).rg;
		vec2 fv10 = fetch(t3, clamp(fi + ivec2(1, 0), ivec2(0), fhi)).rg;
		vec2 fv01 = fetch(t3, clamp(fi + ivec2(0, 1), ivec2(0), fhi)).rg;
		vec2 fv11 = fetch(t3, clamp(fi + ivec2(1, 1), ivec2(0), fhi)).rg;
		fog_ve = mix(mix(fv00, fv10, ff.x), mix(fv01, fv11, ff.x), ff.y);
		if (fog_ve.g < 0.005) {
			// Fully unexplored pixel: scene is 100% covered by solid mist / night void.
			// Skip _lit_buf, 4x _bloom_a, and tone-curve work for exact pixel-identical output.
			float drift = fog_drift(src_lfrag + f3.xy, f3.z);
			float day_mix = clamp(f2.w, 0.0, 1.0);
			float dusk_mix = clamp(f3.w, 0.0, 1.0);
			float v_grad = (float(sfrag.y) + 0.5) / psize.y;
			vec3 mist_light = mix(vec3(0.84, 0.87, 0.90), vec3(0.74, 0.67, 0.77), dusk_mix);
			vec3 mist_deep = mix(vec3(0.74, 0.78, 0.83), vec3(0.54, 0.48, 0.64), dusk_mix);
			float mt = clamp(0.65 + v_grad * 0.20 + (1.0 - drift) * 0.25, 0.0, 1.0);
			vec3 c_day = mix(mist_light, mist_deep, mt);
			vec3 c_night = mix(vec3(0.024, 0.020, 0.050), vec3(0.056, 0.046, 0.105), drift * 0.18);
			vec3 c_fog = mix(c_night, c_day, day_mix);
			float dith = (float(BAYER[(frag.y & 3) * 4 + (frag.x & 3)]) / 16.0 - 0.5) / 255.0;
			frag_color = vec4(floor(clamp(c_fog + dith, 0.0, 1.0) * 255.0 + 0.5) / 255.0, 1.0);
			return;
		}
	}

	vec3 lin = dec_hdr(fetch(t1, sfrag).rgb);
	ivec2 hi = max(ivec2(0), ivec2(floor(src_sz * 0.5 * qdpi + 0.5)) - 1);
	vec2 b = (vec2(sfrag) + 0.5) / psize * vec2(hi + 1) - 0.5;
	ivec2 bi = ivec2(floor(b));
	vec2 bf = b - floor(b);
	vec3 b00 = dec_hdr(fetch(t2, clamp(bi, ivec2(0), hi)).rgb);
	vec3 b10 = dec_hdr(fetch(t2, clamp(bi + ivec2(1, 0), ivec2(0), hi)).rgb);
	vec3 b01 = dec_hdr(fetch(t2, clamp(bi + ivec2(0, 1), ivec2(0), hi)).rgb);
	vec3 b11 = dec_hdr(fetch(t2, clamp(bi + ivec2(1, 1), ivec2(0), hi)).rgb);
	vec3 bl = mix(mix(b00, b10, bf.x), mix(b01, b11, bf.x), bf.y);

	float bloom_gain = f0.x;
	float expo = f0.y;
	float sat = f0.z;
	float vig = f0.w;
	vec3 gain = f1.rgb;
	vec3 lift = f2.rgb;

	vec3 c = (lin + bl * bloom_gain * 1.8) * expo;
	vec3 x = max(c - 0.76, vec3(0.0));
	c = pow(max(min(c, vec3(0.76)) + x / (1.0 + x / 0.24), vec3(1e-6)), vec3(1.0 / 2.2));
	c = lift + c * (gain - lift);
	float l = dot(c, LUMA);
	c = mix(vec3(l), c, sat);
	vec2 q = (vec2(sfrag) + 0.5) / psize - 0.5;
	c *= 1.0 - vig * dot(q, q) * 1.6;
	c = clamp(c, 0.0, 1.0);

	// Scenic 3-state Fog-of-War composite (enabled when f1.w > 0.5)
	if (has_fog) {
		float drift = fog_drift(src_lfrag + f3.xy, f3.z);
		float vis_f = smoothstep(0.14, 0.85, fog_ve.r);
		float exp_s = fog_ve.g;
		float day_mix = clamp(f2.w, 0.0, 1.0);
		float dusk_mix = clamp(f3.w, 0.0, 1.0);

		// Day: airy pale grey-white mountain mist (gentle lavender shift at dusk)
		float exp_mod_d = exp_s + (drift - 0.5) * 0.13 * (1.0 - abs(2.0 * exp_s - 1.0));
		float unexp_base = clamp(1.0 - smoothstep(0.04, 0.72, exp_mod_d), 0.0, 1.0);
		float unexp_d = unexp_base <= 0.0 ? 0.0 : pow(unexp_base, 1.15);
		vec3 mem_mist_col = mix(vec3(0.79, 0.82, 0.86), vec3(0.68, 0.63, 0.75), dusk_mix);
		vec3 mem_d = mix(desat(c, 0.56), mem_mist_col, 0.34 + 0.04 * drift);
		vec3 scene_d = mix(mem_d, c, vis_f);
		float v_grad = (float(sfrag.y) + 0.5) / psize.y;
		vec3 mist_light = mix(vec3(0.84, 0.87, 0.90), vec3(0.74, 0.67, 0.77), dusk_mix);
		vec3 mist_deep = mix(vec3(0.74, 0.78, 0.83), vec3(0.54, 0.48, 0.64), dusk_mix);
		float mt = clamp(unexp_d * 0.65 + v_grad * 0.20 + (1.0 - drift) * 0.25, 0.0, 1.0);
		vec3 fog_col_d = mix(mist_light, mist_deep, mt);
		vec3 c_day = mix(scene_d, fog_col_d, unexp_d);

		// Night: natural lightless plum-indigo gradual darkness falloff
		float exp_mod_n = exp_s + (drift - 0.5) * 0.07 * (1.0 - abs(2.0 * exp_s - 1.0));
		float light_base = clamp(smoothstep(0.03, 0.82, exp_mod_n), 0.0, 1.0);
		float light_rem = light_base <= 0.0 ? 0.0 : pow(light_base, 1.24);
		vec3 mem_n = c / (1.0 + max(c - 0.44, vec3(0.0)) * 1.2);
		mem_n = desat(mem_n, 0.54) * vec3(0.46, 0.44, 0.58) + vec3(0.014, 0.011, 0.028);
		vec3 scene_n = mix(mem_n, c, vis_f);
		vec3 night_void = mix(vec3(0.024, 0.020, 0.050), vec3(0.056, 0.046, 0.105), drift * (0.18 + 0.30 * light_rem));
		vec3 c_night = mix(night_void, scene_n, light_rem);

		c = mix(c_night, c_day, day_mix);
	}

	float dith = (float(BAYER[(frag.y & 3) * 4 + (frag.x & 3)]) / 16.0 - 0.5) / 255.0;
	frag_color = vec4(floor(clamp(c + dith, 0.0, 1.0) * 255.0 + 0.5) / 255.0, 1.0);
}
@end

@fs gfs
@include_block fs_common
layout(location=0) out vec4 g_depth;
layout(location=1) out vec4 g_alb;
layout(location=2) out vec4 g_nrm;
layout(location=3) out vec4 g_emi;

void surface(out vec4 alb, out float z, out uint mat_id, out bool cov) {
	ivec2 base = ivec2(qs.xy);
	uint flags = kind >> 8;
	mat_id = 0u;
	if ((flags & F_CHAR) != 0u) {
		ivec2 l = ivec2(floor(uv * qr.xy / max(qz, vec2(1.0))));
		alb = fetch(t0, base + l);
		if (alb.a <= 0.5) {
			cov = false;
			z = 0.0;
			return;
		}
		cov = true;
		if ((flags & F_STAGE) != 0u) {
			z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) * 0.00102 + 0.014;
		} else {
			z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) / RISE + 0.032;
		}
		vec3 hsv = rgb2hsv(alb.rgb);
		if (hsv.y < 0.25 && hsv.z < 0.45) mat_id = MAT_METAL;
		else if (hsv.x < 40.0 && hsv.y > 0.15 && hsv.y < 0.55 && hsv.z > 0.70) mat_id = MAT_SKIN;
		else mat_id = MAT_CLOTH;
		return;
	}
	ivec2 l = ivec2(floor(uv));
	alb = fetch(t0, base + l);
	if (alb.a <= 0.5) {
		cov = false;
		z = 0.0;
		return;
	}
	cov = true;
	vec4 g = fetch(t0, base + l + ivec2(0, int(qz.y)));
	z = float(byte(g.r) * 256 + byte(g.g) - 32768) / 8192.0 + qs.z;
	mat_id = uint(byte(g.b)) & 15u;
}


// Single G-buffer pass into 4 attachments with hardware depth (GREATER_EQUAL keeps the highest
// surface; equal heights resolve to the later draw). Handles rotated seamless ground tiles/cliffs
// AND CreateScreen eye-level mountain-gate stage + 2D character sheets.
void main() {
	uint m = kind & 255u;
	uint flags = kind >> 8;

	// Fast path: rotated seamless top-down ground tiles, 4-corner mountain soil blend, & cliff sides
	if ((flags & F_GROUND_MASK) != 0u) {
		ivec2 base = ivec2(qs.xy);
		vec4 alb;
		vec4 nr;
		float z;
		uint mat_id;
		uint hi = A_FLOOR;

		if ((flags & F_GROUND_SIDE) != 0u) {
			int edge = int(flags >> 14);
			z = -0.49 * side_depth + qs.z;
			float lip = side_depth * 21.3;
			vec3 daub = vec3(104.0, 114.0, 136.0);
			if (lip < 2.0) daub = vec3(167.0, 138.0, 111.0);
			else if (lip < 3.3) daub = vec3(120.0, 97.0, 90.0);
			else if (lip < 4.0) daub = vec3(114.0, 113.0, 131.0);
			else if (lip > 19.5) daub = vec3(98.0, 105.0, 125.0);
			alb = vec4(daub / 255.0, 1.0);
			vec2 wn = edge < 2 ? vec2(edge == 0 ? 1.0 : -1.0, 0.0) : vec2(0.0, edge == 2 ? 1.0 : -1.0);
			vec2 rn = vec2(f7.x * wn.x - f7.y * wn.y, f7.y * wn.x + f7.x * wn.y);
			nr = vec4(rn * 0.5 + 0.5, 0.5, 0.45);
			mat_id = MAT_STONE;
			hi = A_GATE;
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
			// ground.png cell: 128x128 inner + 4px periodic wrapped border -> 136x136, albedo+normal pairs = 272px stride
			int ix = clamp(int(floor((uv.x + 0.5) * 128.0)), -4, 131);
			int iy = clamp(int(floor((0.5 - uv.y) * 128.0)), -4, 131);
			ivec2 p_alb = base + ivec2(tidx * 272 + 4 + ix, 4 + iy);
			alb = fetch(t0, p_alb);
			mat_id = uint(byte(alb.a)) & 15u;
			nr = fetch(t0, p_alb + ivec2(136, 0));
			vec2 na = nr.xy - 0.5;
			nr.xy = 0.5 + vec2(f7.x * na.x - f7.y * na.y, f7.y * na.x + f7.x * na.y);
		}

		int d = depth(z);
		gl_FragDepth = float(d) / 65536.0;
		g_depth = vec4(float(d >> 8) / 255.0, float(d & 255) / 255.0, 0.0, 1.0);
		g_alb = vec4(alb.rgb, float(mat_id | hi) / 255.0);
		g_nrm = nr;
		g_emi = vec4(0.0);
		return;
	}

	vec4 alb;
	float z;
	uint mat_id;
	bool cov;
	surface(alb, z, mat_id, cov);
	if (!cov)
		discard;
	int d = depth(z);
	gl_FragDepth = float(d) / 65536.0;
	ivec2 l = ((flags & F_CHAR) != 0u) ? ivec2(floor(uv * qr.xy / max(qz, vec2(1.0)))) : ivec2(floor(uv));
	ivec2 base = ivec2(qs.xy);
	if (m == G_NRM) {
		g_nrm = vec4(fetch(t0, base + l).rgb, 168.0 / 255.0);
		return;
	}
	g_depth = vec4(float(d >> 8) / 255.0, float(d & 255) / 255.0, 0.0, 1.0);

	uint hi = 0u;
	if ((flags & F_STAGE) != 0u && (flags & F_CHAR) == 0u) {
		hi = uint(byte(fetch(t0, base + l + ivec2(0, int(qz.y))).b)) & 240u;
	} else {
		if ((flags & F_GATE) != 0u) hi |= A_GATE;
		if ((flags & F_TREE) != 0u) hi |= A_TREE;
		if ((flags & F_LOW_PLANT) != 0u) hi |= A_LOW_PLANT;
		if ((flags & F_FLOOR) != 0u) hi |= A_FLOOR;
	}
	g_alb = vec4(alb.rgb, float(mat_id | hi) / 255.0);

	g_nrm = ((flags & F_CHAR) != 0u) ? vec4(0.0) : fetch(t0, base + l + ivec2(int(qz.x), 0));

	uint ef = 0u;
	vec3 e = vec3(0.0);
	if ((flags & F_CHAR) != 0u) {
		ef |= E_CHAR;
		if ((flags & F_DIM) != 0u) ef |= E_DIM;
	} else if ((flags & F_STAGE) != 0u) {
		vec4 e_raw = fetch(t0, base + l + ivec2(qz));
		e = e_raw.rgb;
		ef = uint(byte(e_raw.a)) & 7u;
	} else {
		if ((flags & F_CUSTOM) != 0u) ef |= E_CUSTOM;
		if ((flags & F_STAIR_GVEG) != 0u) ef |= E_STAIR_GVEG;
		e = fetch(t0, base + l + ivec2(qz)).rgb;
	}
	g_emi = vec4(e, float(ef) / 255.0);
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
in vec4 src;
in vec4 off;
in vec4 f6;
in uint mode;

out vec2 uv;
flat out vec4 qs;
flat out vec2 qz;
flat out vec4 qf6;
flat out vec2 cs;
flat out uint qflags;
flat out float qdpi;
flat out float qps;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	vec2 wh = src.zw;
	// 2.5px expanded quad margin covers seamless +-0.56 voxel thickness rays at all angles
	uv = c * (wh + 2.5) - 1.25;
	vec2 q = (uv - off.xy) * vec2(1.0, -1.0) * off.z;
	uint layer = mode >> 16;
	uint flags = mode & 65535u;
	float base_z = depth * 6.5 - 2.0;
	float z_world = base_z + pos.w;
	if ((flags & 8192u) != 0u) {
		float sway = sin(f6.x * 2.1 + off.w * 0.77) + 0.4 * sin(4.3 * f6.x + (float(layer) + off.w + 0.5) * 0.09);
		q.x += sway * smoothstep(0.0, 0.35, float(layer) * off.z) * 0.022;
	}
	mat2 m = sr[int(pos.z)].m;
	vec2 col0 = vec2(m[0][0], m[1][0]);
	float pscale = length(col0);
	vec2 p = q * m;
	vec2 xy = pos.xy + vec2(35.5 * (p.x - p.y), 17.75 * (p.x + p.y));
	gl_Position = vec4(xy * framesize.xy + framesize.zw, 0.0, 1.0);
	qs = vec4(src.xy, z_world, off.z);
	qz = wh;
	qf6 = f6;
	cs = pscale > 1e-5 ? (col0 / pscale) : vec2(1.0, 0.0);
	qflags = flags;
	qdpi = dpi_scale > 0.0 ? dpi_scale : 1.0;
	qps = pscale > 1e-5 ? pscale : 1.0;
}
@end

@fs slice_fs
layout(binding=1) uniform texture2D stex0;
layout(binding=0) uniform sampler smp;

in vec2 uv;
flat in vec4 qs;
flat in vec2 qz;
flat in vec4 qf6;
flat in vec2 cs;
flat in uint qflags;
flat in float qdpi;
flat in float qps;

layout(location=0) out vec4 g_depth;
layout(location=1) out vec4 g_alb;
layout(location=2) out vec4 g_nrm;
layout(location=3) out vec4 g_emi;

const uint F_CHAR = 4u;
const uint F_FLOOR = 32u;
const uint F_STAIR_GVEG = 64u;
const uint MAT_WATER = 6u;
const float RISE = 43.47767245;

const int BAYER[16] = int[16](
	0, 8, 2, 10,
	12, 4, 14, 6,
	3, 11, 1, 9,
	15, 7, 13, 5
);

int byte(float v) {
	return int(v * 255.0 + 0.5);
}

int depth(float z) {
	return max(256, int(clamp((z + 2.0) / 6.5, 0.0, 1.0) * 65535.0));
}

void main() {
	uint flags = qflags;
	ivec2 coord = ivec2(0);
	ivec2 base_tp = ivec2(qs.xy + 0.5);
	vec2 ray = 1.224744871 * vec2(cs.x + cs.y, cs.y - cs.x);
	int hit = 5;
	vec4 nr = vec4(0.0);
	// 5-tap +-0.56 voxel thickness eliminates inter-slice gaps at every angle and zoom
	for (int i = 0; i < 5; ++i) {
		float offset = (2.0 - float(i)) * 0.28;
		coord = ivec2(floor(uv + ray * offset));
		if (any(lessThan(coord, ivec2(0))) || any(greaterThanEqual(coord, ivec2(qz)))) continue;
		ivec2 tp = base_tp + coord * ivec2(2, 1);
		vec4 n = texelFetch(sampler2D(stex0, smp), tp + ivec2(1, 0), 0);
		if (n.a > 0.01) { hit = i; nr = n; break; }
	}
	if (hit == 5) discard;
	ivec2 p = base_tp + coord * ivec2(2, 1);
	float z = qs.z + (2.0 - float(hit)) * 0.28 * qs.w;

	// Bayer cutaway when tall walls/facades/trees occlude the hero
	vec2 lfrag = gl_FragCoord.xy / qdpi;
	if (qf6.y > -900.0 && (flags & (F_CHAR | F_STAIR_GVEG | F_FLOOR)) == 0u) {
		vec2 delta = (lfrag - qf6.yz) / qps;
		vec2 e = (delta + vec2(0.0, 22.0)) / vec2(22.0, 34.0);
		ivec2 bcell = ivec2(floor(lfrag));
		if (z > qf6.w + max(0.0, -delta.y / RISE) + 0.04 &&
			dot(e, e) < 0.65 + 0.035 * float(BAYER[(bcell.x & 3) + 4 * (bcell.y & 3)])) discard;
	}

	vec4 alb = texelFetch(sampler2D(stex0, smp), p, 0);
	uint mat_id = uint(byte(alb.a)) & 15u;
	int kindE = byte(alb.a) >> 4;
	vec3 em = vec3(0.0);
	if (mat_id == MAT_WATER) {
		float phase = fract(z * 5.21 + dot(vec2(p) - qs.xy, vec2(0.0355, 0.034)));
		int seed = int(phase * 65535.0 + 0.5);
		alb.rgb = vec3(float(seed >> 8), float(seed & 255), 0.0) / 255.0;
		em = vec3(0.0, 18.0, 22.0) / 255.0;
	} else if (kindE == 1) {
		em = vec3(97.0, 80.0, 52.0) / 255.0;
	} else if (kindE == 2) {
		em = vec3(147.0, 44.0, 12.0) / 255.0;
	} else if (kindE == 3) {
		em = vec3(34.0, 22.0, 8.0) / 255.0;
	}

	int d = depth(z);
	gl_FragDepth = float(d) / 65536.0;
	uint hi = ((flags & 3u) << 4) | ((flags & 48u) << 2);
	vec2 a = nr.xy - 0.5;
	nr.xy = 0.5 + vec2(cs.x * a.x - cs.y * a.y, cs.y * a.x + cs.x * a.y);
	uint ef = ((flags & 4u) >> 2) | ((flags & 128u) >> 6) | ((flags & 64u) >> 4);
	g_depth = vec4(float(d >> 8) / 255.0, float(d & 255) / 255.0, 0.0, 1.0);
	g_alb = vec4(alb.rgb, float(mat_id | hi) / 255.0);
	g_nrm = nr;
	g_emi = vec4(em, float(ef) / 255.0);
}
@end

@program lit vs fs
@program gbuf vs gfs
@program slices slice_vs slice_fs
