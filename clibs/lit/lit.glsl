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
out float side_depth;
flat out vec4 qs;
flat out vec4 qr;
flat out vec2 qz;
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
	} else if (m == 1u && (flags & 256u) != 0u) {
		// CreateScreen stage & carousel heroes mapped directly onto Swapchain Pass 1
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
	qs = src;
	qr = rc;
	qz = pos.zw;
	kind = mode;
}
@end

@fs gfs
layout(binding=0) uniform texture2D t0;
layout(binding=0) uniform sampler smp;

in vec2 uv;
in float side_depth;
flat in vec4 qs;
flat in vec4 qr;
flat in vec2 qz;
flat in uint kind;

layout(location=0) out vec4 frag_color;

const uint F_CHAR = 4u;
const uint F_STAGE = 256u;
const uint F_DIM = 512u;
const uint F_GROUND_SOIL = 4096u;
const uint F_GROUND_SIDE = 8192u;
const uint F_GROUND_MASK = 14336u;
const float RISE = 43.47767245;

vec4 fetch(texture2D t, ivec2 p) {
	return texelFetch(sampler2D(t, smp), p, 0);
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

void main() {
	uint m = kind & 255u;
	if (m == 0u) discard;
	uint flags = kind >> 8;

	// Rotated seamless top-down ground tiles, 4-corner mountain soil blend, & cliff sides
	if ((flags & F_GROUND_MASK) != 0u) {
		ivec2 base = ivec2(qs.xy);
		vec3 col;
		float z;
		if ((flags & F_GROUND_SIDE) != 0u) {
			z = -0.49 * side_depth + qs.z;
			float lip = side_depth * 21.3;
			vec3 daub = vec3(104.0, 114.0, 136.0);
			if (lip < 2.0) daub = vec3(167.0, 138.0, 111.0);
			else if (lip < 3.3) daub = vec3(120.0, 97.0, 90.0);
			else if (lip < 4.0) daub = vec3(114.0, 113.0, 131.0);
			else if (lip > 19.5) daub = vec3(98.0, 105.0, 125.0);
			col = daub / 255.0;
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
			col = fetch(t0, p_alb).rgb;
		}
		gl_FragDepth = float(depth(z)) / 65536.0;
		frag_color = vec4(col, 1.0);
		return;
	}

	ivec2 base = ivec2(qs.xy);
	vec4 alb;
	float z;
	if ((flags & F_CHAR) != 0u) {
		ivec2 l = ivec2(floor(uv * qr.xy / max(qz, vec2(1.0))));
		alb = fetch(t0, base + l);
		if (alb.a <= 0.5) discard;
		if ((flags & F_STAGE) != 0u) {
			z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) * 0.00102 + 0.014;
		} else {
			z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) / RISE + 0.032;
		}
	} else {
		ivec2 l = ivec2(floor(uv));
		alb = fetch(t0, base + l);
		if (alb.a <= 0.5) discard;
		vec4 g = fetch(t0, base + l + ivec2(0, int(qz.y)));
		z = float(byte(g.r) * 256 + byte(g.g) - 32768) / 8192.0 + qs.z;
	}
	vec3 col = alb.rgb;
	if ((flags & F_DIM) != 0u) {
		col *= 0.78;
	}
	gl_FragDepth = float(depth(z)) / 65536.0;
	frag_color = vec4(col, 1.0);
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
flat out ivec4 qrect;
flat out vec4 qray;
flat out uint qflags;

const uint VS_F_TREE = 2u;
const uint VS_F_LOW_PLANT = 16u;
const uint VS_F_STAIR_GVEG = 64u;
const float SLICE_RISE = 43.4784429;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	int base_x = int(pack.x & 65535u);
	int base_y = int(pack.x >> 16);
	int w_raw = int(pack.y & 4095u);
	int h_raw = int((pack.y >> 12) & 4095u);
	float aspect = float(pack.y >> 24) * (1.0 / 32.0);
	int ox_raw = int(pack.z << 16) >> 16;
	int oy_raw = int(pack.z) >> 16;
	uint sr_idx = pack.w & 65535u;
	uint flags = (pack.w >> 16) & 32767u;

	bool is_ground_flora = (flags & (VS_F_LOW_PLANT | VS_F_STAIR_GVEG)) == (VS_F_LOW_PLANT | VS_F_STAIR_GVEG);
	bool is_canopy = !is_ground_flora && ((flags & (VS_F_TREE | VS_F_LOW_PLANT)) != 0u);
	float ray_aspect = is_ground_flora ? min(aspect, 1.0) : aspect;
	float half_thick = is_ground_flora ? 0.50 : 0.52;

	vec2 wh = vec2(float(w_raw) * 0.5, float(h_raw));
	vec2 off_xy = vec2(float(ox_raw) * 0.5, float(oy_raw));
	mat2 m = sr[int(sr_idx)].m;
	vec2 col0 = vec2(m[0][0], m[1][0]);
	float pscale = length(col0);
	vec2 cs = pscale > 1e-5 ? (col0 / pscale) : vec2(1.0, 0.0);
	// Anisotropic half-ray covering decoupled slice thickness (ground flora capped to 1:1 thin petals/blades)
	vec2 hray = (1.224744871 * half_thick * ray_aspect) * vec2(cs.x + cs.y, cs.y - cs.x);
	int nsteps = clamp(int(ceil(length(hray) * 2.0)), 2, 7);
	vec2 step_uv = (-2.0 * hray) / float(nsteps);
	int leaf_trim = 0;
	if (is_canopy && ray_aspect > 1.65) {
		float keep_frac = 1.65 / ray_aspect;
		int trim = int(ceil(0.5 * (1.0 - keep_frac) * float(nsteps) - 1e-4));
		int max_trim = min(2, (nsteps - 2) / 2);
		leaf_trim = clamp(trim, 0, max_trim);
	}
	int inner_n = nsteps - leaf_trim * 2;
	vec2 start_off = hray + float(leaf_trim) * step_uv;
	vec2 pad = abs(hray) + 0.5;
	uv = c * (wh + pad * 2.0) - pad;
	vec2 q = (uv - off_xy) * vec2(1.0, -1.0) * pos.w;
	float base_z = depth * 6.5 - 2.0;
	float z_world = base_z + pos.z;
	vec2 p = q * m;
	vec2 xy = pos.xy + vec2(35.5 * (p.x - p.y), 17.75 * (p.x + p.y) - pos.z * pscale * SLICE_RISE);
	float d_base = max(256.0, floor(clamp((z_world + 2.0) / 6.5, 0.0, 1.0) * 65535.0));
	// Flat per-prop base-Y tie-break quantized to exact 2^-24 steps (<1 depth tick, identical across all layers)
	float inv_vh = abs(framesize.y) * 0.5;
	float base_sy = pos.y + base_z * SLICE_RISE * pscale;
	float norm_y = clamp((base_sy * inv_vh + 0.08) / (1.16 + 160.0 * pscale * inv_vh), 0.0, 1.0);
	float q_cam = floor(norm_y * 240.0) + 1.0;
	float hw_d = (d_base * 256.0 + q_cam) / 16777216.0;
	gl_Position = vec4(xy * framesize.xy + framesize.zw, hw_d, 1.0);
	qrect = ivec4(base_x, base_y, w_raw >> 1, h_raw);
	qray = vec4(start_off, step_uv);
	qflags = flags | (uint(inner_n) << 16) | (uint(leaf_trim) << 20);
}
@end

@fs slice_fs
layout(binding=1) uniform texture2D stex;
layout(binding=0) uniform sampler smp;

in vec2 uv;
flat in ivec4 qrect;
flat in vec4 qray;
flat in uint qflags;

layout(location=0) out vec4 frag_color;

const uint MAT_WOOD = 1u;
const uint MAT_WATER = 6u;

void main() {
	ivec2 base_tp = qrect.xy;
	ivec2 qzi = qrect.zw;
	uint inner_n = (qflags >> 16) & 7u;
	uint leaf_trim = (qflags >> 20) & 3u;
	vec2 p0 = uv + qray.xy;
	vec2 dp = qray.zw;
	ivec2 coord = ivec2(0);
	vec4 alb = vec4(0.0);
	bool hit = false;
	bool has_alb = false;

	// Unrolled 3..8-tap anisotropic thickness raymarch (zero WGSL loop, zero helper ptr<function>).
	// Solid/inner band [0..inner_n] runs first with 1-fetch early hit; on trees/shrubs (leaf_trim > 0),
	// outer taps run only on miss and accept MAT_WOOD only so trunks/canes stay watertight without
	// extruding canopy leaves into vertical ribbons.
	#define SLICE_TAP(k) \
		if (!hit) { \
			ivec2 c = ivec2(floor(p0 + float(k) * dp)); \
			if (all(greaterThanEqual(c, ivec2(0))) && all(lessThan(c, qzi))) { \
				if (texelFetch(sampler2D(stex, smp), base_tp + c * ivec2(2, 1) + ivec2(1, 0), 0).a > 0.01) { \
					coord = c; \
					hit = true; \
				} \
			} \
		}

	SLICE_TAP(0)
	SLICE_TAP(1)
	SLICE_TAP(2)
	if (!hit && inner_n >= 3u) { SLICE_TAP(3) }
	if (!hit && inner_n >= 4u) { SLICE_TAP(4) }
	if (!hit && inner_n >= 5u) { SLICE_TAP(5) }
	if (!hit && inner_n >= 6u) { SLICE_TAP(6) }
	if (!hit && inner_n >= 7u) { SLICE_TAP(7) }
	#undef SLICE_TAP

	if (!hit && leaf_trim > 0u) {
		#define WOOD_TAP(ofs) \
			if (!hit) { \
				ivec2 c = ivec2(floor(p0 + (ofs) * dp)); \
				if (all(greaterThanEqual(c, ivec2(0))) && all(lessThan(c, qzi))) { \
					ivec2 tp = base_tp + c * ivec2(2, 1); \
					if (texelFetch(sampler2D(stex, smp), tp + ivec2(1, 0), 0).a > 0.01) { \
						vec4 ev = texelFetch(sampler2D(stex, smp), tp, 0); \
						if ((uint(ev.a * 255.0 + 0.5) & 15u) == MAT_WOOD) { \
							coord = c; \
							alb = ev; \
							has_alb = true; \
							hit = true; \
						} \
					} \
				} \
			}

		float fi_n = float(inner_n);
		if (leaf_trim >= 2u) { WOOD_TAP(-2.0) }
		WOOD_TAP(-1.0)
		WOOD_TAP(fi_n + 1.0)
		if (leaf_trim >= 2u) { WOOD_TAP(fi_n + 2.0) }
		#undef WOOD_TAP
	}

	if (!hit) discard;
	if (!has_alb) {
		alb = texelFetch(sampler2D(stex, smp), base_tp + coord * ivec2(2, 1), 0);
	}
	uint mat_id = uint(alb.a * 255.0 + 0.5) & 15u;
	vec3 col = (mat_id == MAT_WATER) ? (vec3(43.0, 183.0, 205.0) / 255.0) : alb.rgb;
	frag_color = vec4(col, 1.0);
}
@end

@program gbuf vs gfs
@program slices slice_vs slice_fs
