@block lit_common
const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
const vec3 COOL = vec3(0.80, 0.90, 1.28);
const vec3 WARM = vec3(1.25, 1.10, 0.62);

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

struct env_block {
	vec4 ev[13];
	vec4 ramp[48];
};
#define EV(i) eb[0].ev[i]

// C1-continuous LDR-preserving HDR codec for RGBA8 color0 (<= 0.73/255 error across [0..1], headroom to 36+ for Step 09 Bloom).
#define ENC_SCENE_COL(out_e, in_c) \
{ \
	vec3 _ep = max((in_c), vec3(0.0)); \
	(out_e) = mix(_ep * 0.6875, vec3(1.0) - 0.3125 / max(2.2 * _ep - 1.2, vec3(1.0)), step(vec3(1.0), _ep)); \
}

#define DEC_SCENE_COL(out_c, in_e) \
{ \
	vec3 _de = clamp((in_e), vec3(0.0), vec3(1.0)); \
	(out_c) = mix(_de * (16.0 / 11.0), vec3(1.0) + (0.3125 / max(vec3(1.0) - _de, vec3(0.002)) - 1.0) * (1.0 / 2.2), step(vec3(0.6875), _de)); \
}

// Pow-free HDR Reinhard-sqrt codec for half-res RGBA8 bloom targets (exact d215da9 dark halo tail precision).
#define ENC_BLOOM(out_e, in_c) \
{ \
	vec3 _bx = max((in_c), vec3(0.0)); \
	(out_e) = sqrt(_bx / (vec3(1.0) + _bx)); \
}

#define DEC_BLOOM(out_c, in_e) \
{ \
	vec3 _be = clamp((in_e), vec3(0.0), vec3(0.996)); \
	vec3 _bs = _be * _be; \
	(out_c) = _bs / max(vec3(1e-4), vec3(1.0) - _bs); \
}

// 2-byte octahedral unit-normal codec for RGBA8 color1.ba (8-bit UNORM per axis, max error < 1.0 deg, zero NaN).
#define PACK_OCT_NRM(out_v2, n_in) \
{ \
	vec3 _on = (n_in); \
	vec2 _op = _on.xy * (1.0 / max(abs(_on.x) + abs(_on.y) + abs(_on.z), 1e-6)); \
	if (_on.z < 0.0) { \
		vec2 _os = vec2(_op.x >= 0.0 ? 1.0 : -1.0, _op.y >= 0.0 ? 1.0 : -1.0); \
		_op = (1.0 - abs(_op.yx)) * _os; \
	} \
	(out_v2) = _op * 0.5 + 0.5; \
}

#define UNPACK_OCT_NRM(out_n, v2_in) \
{ \
	vec2 _oe = (v2_in) * 2.0 - 1.0; \
	vec3 _ov = vec3(_oe.x, _oe.y, 1.0 - abs(_oe.x) - abs(_oe.y)); \
	if (_ov.z < 0.0) { \
		vec2 _os = vec2(_ov.x >= 0.0 ? 1.0 : -1.0, _ov.y >= 0.0 ? 1.0 : -1.0); \
		_ov.xy = (1.0 - abs(_ov.yx)) * _os; \
	} \
	(out_n) = normalize(_ov); \
}

#define MAT_SHADOW_TINT(out_col, mat_in, sh_tint_in) \
{ \
	vec3 _msh = vec3(0.58, 0.64, 0.80); \
	if ((mat_in) == MAT_WOOD) _msh = vec3(0.58, 0.45, 0.41); \
	else if ((mat_in) == MAT_EARTH) _msh = vec3(0.60, 0.51, 0.46); \
	else if ((mat_in) == MAT_LEAF || (mat_in) == MAT_PETAL) _msh = vec3(0.51, 0.64, 0.68); \
	else if ((mat_in) == MAT_WATER) _msh = vec3(0.68, 0.76, 0.90); \
	(out_col) = mix(_msh, (sh_tint_in), 0.50); \
}
@end

@block lit_grade_fog
// Pow-free linear bloom composite + sRGB tone knee (max error 0.194/255 vs pow(2.2)/pow(1/2.2)) + lift/gain/sat/vignette.
// CPU precomputes: EV(3).rgb = gain - lift, EV(3).w = expo^(1/2.2), EV(5).x = vig * 1.6, EV(6).zw = 1/view_wh, EV(7).x = bloom * 1.8, EV(7).z = 1/stage_scale.
#define GRADE_TONE(out_rgb, in_rgb, bl_rgb, vig_q) \
{ \
	vec3 _c0 = max((in_rgb), vec3(0.0)); \
	float _bg = EV(7).x; \
	vec3 _gc; \
	if (_bg > 0.001 && any(greaterThan((bl_rgb), vec3(0.0005)))) { \
		vec3 _g2 = (_c0 * _c0 + (bl_rgb) * _bg) * (EV(3).w * EV(3).w); \
		vec3 _gk = max(_g2 - 0.779274, vec3(0.0)); \
		_gc = sqrt(min(_g2, vec3(0.779274)) + _gk / (1.0 + _gk * (1.0 / 0.220726))); \
	} else { \
		_gc = _c0 * EV(3).w; \
		if (any(greaterThan(_gc, vec3(0.882765)))) { \
			vec3 _g2 = _gc * _gc; \
			vec3 _gk = max(_g2 - 0.779274, vec3(0.0)); \
			_gc = sqrt(min(_g2, vec3(0.779274)) + _gk / (1.0 + _gk * (1.0 / 0.220726))); \
		} \
	} \
	_gc = EV(4).rgb + _gc * EV(3).rgb; \
	float _gl = dot(_gc, LUMA); \
	_gc = mix(vec3(_gl), _gc, EV(4).w); \
	_gc *= 1.0 - EV(5).x * dot((vig_q), (vig_q)); \
	(out_rgb) = clamp(_gc, 0.0, 1.0); \
}

#define BAYER_DITHER(out_rgb, in_rgb, dith_w_in, frag_xy) \
{ \
	uint _bx = uint(int((frag_xy).x)) & 3u; \
	uint _by = uint(int((frag_xy).y)) & 3u; \
	uint _bxy = _bx ^ _by; \
	uint _bay = ((_by & 1u) << 2) | ((_bxy & 1u) << 3) | ((_by & 2u) >> 1) | (_bxy & 2u); \
	float _dith = (dith_w_in) * (float(_bay) * (1.0 / 16.0) - 0.5) * (1.0 / 255.0); \
	(out_rgb) = floor(clamp((in_rgb) + _dith, 0.0, 1.0) * 255.0 + 0.5) * (1.0 / 255.0); \
}

// Vectorized 4-corner 2D value noise (0 ptr<function>, bit-identical to 4x hash21).
#define _FOG_VNOISE(out_v, p_in) \
{ \
	vec2 _fi = floor(p_in); \
	vec2 _ff = fract(p_in); \
	_ff = _ff * _ff * (3.0 - 2.0 * _ff); \
	vec4 _hx = fract(vec4(_fi.x, _fi.x + 1.0, _fi.x, _fi.x + 1.0) * 123.34); \
	vec4 _hy = fract(vec4(_fi.y, _fi.y, _fi.y + 1.0, _fi.y + 1.0) * 456.21); \
	vec4 _hd = _hx * (_hx + 45.32) + _hy * (_hy + 45.32); \
	vec4 _hv = fract((_hx + _hd) * (_hy + _hd)); \
	(out_v) = mix(mix(_hv.x, _hv.y, _ff.x), mix(_hv.z, _hv.w, _ff.x), _ff.y); \
}

// World-space 196x76 RGBA8 zero-LOD bilinear fog lookup using precomputed affine basis in EV(8)/EV(9).
// EV(8) = (u_org, v_org, du_dx, dv_dx), EV(9) = (du_dy, dv_dy, fog_blend, fog_zmul = 43.4784429*ps or 0).
#define SAMPLE_WORLD_FOG(fve_out, lxy_in, z_in) \
{ \
	vec2 _fuv0 = EV(8).xy + (lxy_in).x * EV(8).zw + (lxy_in).y * EV(9).xy; \
	vec4 _f4 = textureLod(sampler2D(fog_tex, fog_smp), _fuv0, 0.0); \
	vec2 _fve = mix(_f4.ba, _f4.rg, EV(9).z); \
	if ((z_in) > 0.15 && (_fve.r < 0.85 || _fve.g < 0.90)) { \
		vec2 _fuvz = _fuv0 + ((z_in) * EV(9).w) * EV(9).xy; \
		vec4 _f4z = textureLod(sampler2D(fog_tex, fog_smp), _fuvz, 0.0); \
		_fve = max(_fve, mix(_f4z.ba, _f4z.rg, EV(9).z)); \
	} \
	(fve_out) = _fve; \
}

#define OUTER_FOG_RGB(out_rgb) \
{ \
	float _odm = clamp(EV(5).z, 0.0, 1.0); \
	float _odk = clamp(EV(5).w, 0.0, 1.0); \
	vec3 _oml = mix(vec3(0.84, 0.87, 0.90), vec3(0.74, 0.67, 0.77), _odk); \
	vec3 _omd = mix(vec3(0.74, 0.78, 0.83), vec3(0.54, 0.48, 0.64), _odk); \
	vec3 _obg = mix(_oml, _omd, 0.85); \
	(out_rgb) = floor(clamp(mix(vec3(0.024, 0.020, 0.050), _obg, _odm), 0.0, 1.0) * 255.0 + 0.5) * (1.0 / 255.0); \
}

// Scenic 3-state Fog-of-War composite matching d215da9 (skipped completely on 100% visible interior pixels).
#define APPLY_SCENIC_FOG(c_io, fog_ve_in, lxy_in) \
{ \
	if ((fog_ve_in).r < 0.85 || (fog_ve_in).g < 0.90) { \
		vec2 _fuv = EV(8).xy + (lxy_in).x * EV(8).zw + (lxy_in).y * EV(9).xy; \
		vec2 _wp = _fuv * vec2(98.0, 38.0) - vec2(9.0, 9.0); \
		vec2 _dp = vec2(_wp.x - _wp.y, _wp.x + _wp.y) * vec2(35.5, 17.75); \
		vec2 _fs = _dp * vec2(0.0038, 0.0085) + vec2(EV(5).y * 0.016, EV(5).y * 0.003); \
		float _fn1, _fn2; \
		_FOG_VNOISE(_fn1, _fs) \
		_FOG_VNOISE(_fn2, _fs * 2.2 + vec2(13.7, 5.3)) \
		float _drift = 0.65 * _fn1 + 0.35 * _fn2; \
		float _vis_f = smoothstep(0.14, 0.85, (fog_ve_in).r); \
		float _exp_s = (fog_ve_in).g; \
		float _edge_fade = smoothstep(0.025, 0.16, _exp_s); \
		float _day_mix = clamp(EV(5).z, 0.0, 1.0); \
		vec3 _fc_out = vec3(0.0); \
		if (_day_mix > 0.001) { \
			float _dusk_mix = clamp(EV(5).w, 0.0, 1.0); \
			float _fluma = dot((c_io), vec3(0.299, 0.587, 0.114)); \
			float _emd = _exp_s + (_drift - 0.5) * 0.13 * (1.0 - abs(2.0 * _exp_s - 1.0)); \
			float _ub = clamp(1.0 - smoothstep(0.04, 0.72, _emd), 0.0, 1.0); \
			float _ud = _ub * (0.405 + 0.595 * sqrt(sqrt(_ub))); \
			vec3 _mmc = mix(vec3(0.79, 0.82, 0.86), vec3(0.68, 0.63, 0.75), _dusk_mix); \
			vec3 _mem_d = mix(mix(vec3(_fluma), (c_io), 0.56), _mmc, 0.34 + 0.04 * _drift); \
			vec3 _sc_d = mix(_mem_d, (c_io), _vis_f); \
			float _vg = clamp((lxy_in).y * EV(6).w, 0.0, 1.0); \
			vec3 _ml = mix(vec3(0.84, 0.87, 0.90), vec3(0.74, 0.67, 0.77), _dusk_mix); \
			vec3 _md = mix(vec3(0.74, 0.78, 0.83), vec3(0.54, 0.48, 0.64), _dusk_mix); \
			vec3 _bg_d = mix(_ml, _md, 0.85); \
			float _mt = clamp(_ud * 0.65 + _vg * 0.20 + (1.0 - _drift) * 0.25, 0.0, 1.0); \
			vec3 _fc_d = mix(_bg_d, mix(_ml, _md, _mt), _edge_fade); \
			_fc_out = mix(_sc_d, _fc_d, _ud); \
		} \
		if (_day_mix < 0.999) { \
			float _emn = _exp_s + (_drift - 0.5) * 0.07 * (1.0 - abs(2.0 * _exp_s - 1.0)); \
			float _lb_f = clamp(smoothstep(0.03, 0.82, _emn), 0.0, 1.0); \
			float _lr = _lb_f * (0.040 + 0.960 * sqrt(sqrt(_lb_f))); \
			vec3 _mn = (c_io) / (1.0 + max((c_io) - 0.44, vec3(0.0)) * 1.2); \
			float _mnl = dot(_mn, vec3(0.299, 0.587, 0.114)); \
			_mn = mix(vec3(_mnl), _mn, 0.54) * vec3(0.46, 0.44, 0.58) + vec3(0.014, 0.011, 0.028); \
			vec3 _sc_n = mix(_mn, (c_io), _vis_f); \
			vec3 _nv_col = mix(vec3(0.024, 0.020, 0.050), vec3(0.056, 0.046, 0.105), _drift * (0.18 + 0.30 * _lr) * _edge_fade); \
			vec3 _c_night = mix(_nv_col, _sc_n, _lr); \
			_fc_out = _day_mix > 0.001 ? mix(_c_night, _fc_out, _day_mix) : _c_night; \
		} \
		(c_io) = _fc_out; \
	} \
}
@end

@block lit_shade
struct light_item {
	vec4 pos_invr;
	vec4 emit_z;
	vec4 col_p;
};

struct lights_block {
	uint grid0[768];
	light_item lb[128];
	uint grid_hi[2304];
};

#if LIT_STAGE_CHAR
#define _LIT_DECL_MODE(allow_stage) \
	float _ips = EV(2).w; \
	bool _stg = (allow_stage) && (_ips < 0.0); \
	float _zf_k = _stg ? 1.15 : 0.52; \
	float _zf_lo = _stg ? 0.25 : 0.16;
#define _LIT_APPLY_NORM(f_var, ez_v, lxy, z_in, n_in, is_char_in) \
	if (!(is_char_in)) { \
		vec2 _sd = _stg ? ((ez_v).xy - (lxy)) : (((ez_v).xy - (lxy)) * _ips); \
		vec3 _ld = _stg \
			? normalize(vec3(_sd.x * 0.015, -0.35, -_sd.y * 0.015 + 0.35)) \
			: normalize(vec3((_sd.x + _sd.y) * 0.018, (_sd.y - _sd.x) * 0.018, max(0.32, (ez_v).w - (z_in) + 0.45))); \
		(f_var) *= 0.62 + 0.38 * max(0.0, dot((n_in), _ld)); \
	}
#define _LIT_ALLOW_LOCC(is_char_in) (!_stg && !(is_char_in))
#define _STG_OVAL(ao_o, lxy_in, z_in, ir_v, ou, ov, oz) \
	if ((ou) > -1e4 && (z_in) <= (oz) + 0.14) { \
		vec2 _po = ((lxy_in) - vec2((ou), (ov))) * (ir_v); \
		float _ro = dot(_po, _po); \
		if (_ro <= 1.0) (ao_o) = max((ao_o), _ro < 0.55 ? 0.72 : 0.72 * 0.52); \
	}
#define _LIT_EVAL_SHADOW(cs_o, ao_o, is_char_in, is_stage_in, stage_rec_in, stg_cast_in, stg_ao_in, lxy_in, z_in, is_floor_in, is_cliff_in, is_walk_in, is_tree_in, is_plant_in) \
	if (!(is_char_in)) { \
		if ((is_stage_in)) { \
			uint _sfg = uint(EV(7).w + 0.5) & 31u; \
			if ((_sfg & 1u) != 0u) { \
				(cs_o) = (stg_cast_in) < 0.14 ? 0.0 : ((stg_cast_in) < 0.54 ? 0.48 : 0.92); \
			} \
			if ((_sfg & 2u) != 0u) { \
				(ao_o) = (stg_ao_in); \
			} \
			if ((_sfg & 16u) != 0u && (stage_rec_in)) { \
				vec2 _ir = vec2(EV(8).w, EV(9).z); \
				_STG_OVAL(ao_o, lxy_in, z_in, _ir, EV(11).x, EV(11).y, EV(11).z) \
				_STG_OVAL(ao_o, lxy_in, z_in, _ir, EV(12).x, EV(12).y, EV(12).z) \
				_STG_OVAL(ao_o, lxy_in, z_in, _ir, EV(8).x, EV(8).y, EV(8).z) \
				_STG_OVAL(ao_o, lxy_in, z_in, _ir, EV(9).x, EV(9).y, EV(12).w) \
			} \
		} else { \
			EVAL_WORLD_SHADOW_AO(cs_o, ao_o, lxy_in, z_in, is_floor_in, is_cliff_in, is_walk_in, is_tree_in, is_plant_in) \
		} \
	}
#else
#define _LIT_DECL_MODE(allow_stage) \
	float _ips = EV(2).w; \
	const float _zf_k = 0.52; \
	const float _zf_lo = 0.16;
#define _LIT_APPLY_NORM(f_var, ez_v, lxy, z_in, n_in, is_char_in) \
	{ \
		vec2 _sd = ((ez_v).xy - (lxy)) * _ips; \
		vec3 _ld = normalize(vec3((_sd.x + _sd.y) * 0.018, (_sd.y - _sd.x) * 0.018, max(0.32, (ez_v).w - (z_in) + 0.45))); \
		(f_var) *= 0.62 + 0.38 * max(0.0, dot((n_in), _ld)); \
	}
#define _LIT_ALLOW_LOCC(is_char_in) true
#define _LIT_EVAL_SHADOW(cs_o, ao_o, is_char_in, is_stage_in, stage_rec_in, stg_cast_in, stg_ao_in, lxy_in, z_in, is_floor_in, is_cliff_in, is_walk_in, is_tree_in, is_plant_in) \
	EVAL_WORLD_SHADOW_AO(cs_o, ao_o, lxy_in, z_in, is_floor_in, is_cliff_in, is_walk_in, is_tree_in, is_plant_in)
#endif

// World-space static cast shadow, contact AO, dynamic hero sun shadow & dual-ring foot oval (0 ptr, 0 loop, 0 sin/sqrt).
// Exact roof-overhang eave AO runs in Pass 5 (post_fs) over screen-space depth/material to avoid double-darkening.
#define EVAL_WORLD_SHADOW_AO(cast_out, ao_out, lxy_in, z_in, is_floor_in, is_cliff_in, is_walk_in, is_tree_in, is_plant_in) \
{ \
	uint _sf = uint(EV(7).w + 0.5) & 31u; \
	float _co = 0.0; \
	float _ao = 0.0; \
	vec2 _wuv = EV(8).xy + (lxy_in).x * EV(8).zw + ((lxy_in).y + (z_in) * EV(9).w) * EV(9).xy; \
	if ((_sf & 3u) != 0u && !(is_tree_in)) { \
		vec4 _s4 = textureLod(sampler2D(shd_tex, shd_smp), _wuv, 0.0); \
		if ((_sf & 1u) != 0u) { \
			float _ch = _s4.r * 3.6 - 0.6; \
			if (_ch > (z_in) - 0.04) { \
				float _cs = smoothstep((z_in) - 0.04, (z_in) + 0.10, _ch) * _s4.a; \
				_co = _cs < 0.14 ? 0.0 : (_cs < 0.54 ? 0.48 : 0.92 * _s4.a); \
			} \
		} \
		if ((_sf & 2u) != 0u) { \
			if ((is_floor_in) || (is_walk_in)) { \
				_ao = _s4.g; \
			} else if (!(is_plant_in)) { \
				float _zb = (is_cliff_in) ? -0.46 : 0.0; \
				_ao = _s4.g * (1.0 - smoothstep(_zb + 0.02, _zb + 0.28, (z_in))) * 0.65; \
			} \
		} \
	} \
	if (((is_floor_in) || (is_walk_in)) && (z_in) <= EV(11).z + 0.16) { \
		if ((_sf & 8u) != 0u) { \
			vec2 _hd = (_wuv * vec2(98.0, 38.0) - vec2(9.0, 9.0)) - EV(11).xy; \
			float _hd2 = dot(_hd, _hd); \
			if (_hd2 < 2.25) { \
				vec2 _hsd = EV(12).zw; \
				float _hsd2 = dot(_hsd, _hsd); \
				if (_hsd2 > 0.0004) { \
					float _th = dot(_hd, _hsd) / _hsd2; \
					if (_th > -0.14 && _th < 1.18) { \
						float _ac2 = max(0.0, _hd2 - _th * _th * _hsd2); \
						if (_ac2 < 0.058) { \
							float _tc = clamp(_th, 0.0, 1.0); \
							float _u = _tc * (1.0 / 0.68); \
							float _hw = _tc < 0.68 ? (0.15 + 0.28 * _u * (1.0 - _u)) : (0.15 - 0.125 * (_tc - 0.68)); \
							float _hw2 = _hw * _hw; \
							float _ex = 1.0 - smoothstep(_hw2 * 0.46, _hw2, _ac2); \
							float _el = smoothstep(-0.12, 0.08, _th) * (1.0 - smoothstep(0.94, 1.16, _th)); \
							float _hs = _ex * _el * 0.94; \
							if (_hs > 0.14) { \
								_co = max(_co, _hs < 0.54 ? 0.48 : 0.92); \
							} \
						} \
					} \
				} \
			} \
		} \
		if ((_sf & 16u) != 0u && (z_in) <= EV(11).z + 0.14) { \
			vec2 _fp = ((lxy_in) - EV(12).xy) * (EV(2).w * vec2(0.125, 0.3125)); \
			float _fr2 = dot(_fp, _fp); \
			if (_fr2 <= 1.0) { \
				_ao = max(_ao, _fr2 < 0.55 ? 0.62 : 0.62 * 0.52); \
			} \
		} \
	} \
	(cast_out) = _co; \
	(ao_out) = _ao; \
}

#define _LOCC_TAP(frac, z_v) \
	if (_occ < 0.90) { \
		float _lt = _t0 + _sp * (frac); \
		float _oh = textureLod(sampler2D(shd_tex, shd_smp), _wuv_l + _deuv * _lt, 0.0).b * 3.6 - 0.6; \
		float _rz = mix((z_v), _ez.w, _lt); \
		if (_oh > _rz - 0.02 && _oh > (z_v) + 0.08) { \
			_occ = max(_occ, smoothstep(_rz - 0.02, _rz + 0.18, _oh) * 0.94); \
		} \
	}

#if LIT_GROUND_ONLY
#define _LIT_WATER_STEP(step_v, mat_id, lfrag_xy, water_off)
#define _LIT_WATER_SHD(cs_v, ao_v, mat_id)
#define _LIT_BEVEL_EXPR(bevel_out, is_char_in, step_v, mx_v, em_sum_v, mat_id, z_in, is_rk) (bevel_out) = false;
#else
#define _LIT_WATER_STEP(step_v, mat_id, lfrag_xy, water_off) \
	if ((mat_id) == MAT_WATER) { \
		float _hsh = fract(sin(dot(floor(lfrag_xy) + (water_off), vec2(12.9898, 78.233))) * 43758.5453); \
		if (_hsh > 0.90) (step_v) = 3; \
	}
#define _LIT_WATER_SHD(cs_v, ao_v, mat_id) \
	if ((mat_id) == MAT_WATER) { \
		(cs_v) *= 0.28; \
		(ao_v) *= 0.35; \
	}
#define _LIT_BEVEL_EXPR(bevel_out, is_char_in, step_v, mx_v, em_sum_v, mat_id, z_in, is_rk) \
	(bevel_out) = !(is_char_in) && ((step_v) == 2) && ((mx_v) >= 0.30) && ((em_sum_v) <= 0.08) \
		&& (((mat_id) == MAT_ROOF) || ((mat_id) == MAT_METAL) || (((mat_id) == MAT_STONE) && (((z_in) >= 0.05) || (is_rk))));
#endif

// Inline 11-material LUT ramp + exact algebraic RGB saturation + branchless HSV for leaf/petal only
// + 32x24 screen-space tile-culled forward point lights with unrolled 5-tap world-space 3D occlusion (loop=2)
// + post-light-loop d215da9 shadows & contact AO. Outputs shaded pre-grade RGB + bevel eligibility bit.
#define SHADE_SURFACE(col_out, bevel_out, alb_rgb, n_in, ref_v_in, mat_id, is_cust, em_rgb, dim_flag, lfrag_xy, water_off, z_in, is_char_in, allow_stage, is_stage_in, stage_rec_in, stg_cast_in, stg_ao_in, is_floor_in, is_cliff_in, is_walk_in, is_tree_in, is_plant_in) \
{ \
	vec3 _sun = EV(0).xyz; \
	bool _is_flora = ((mat_id) == MAT_LEAF || (mat_id) == MAT_PETAL); \
	bool _is_lf = (is_cust) && _is_flora; \
	bool _is_rk = (is_cust) && ((mat_id) == MAT_STONE); \
	float _ndl = _is_lf ? (0.78 * dot((n_in), _sun) + 0.22 * (n_in).z) : dot((n_in), _sun); \
	int _step = _ndl < -0.05 ? 0 : (_ndl < 0.36 ? 1 : 2); \
	if (!(is_cust) && _is_flora && _step == 0 && _ndl > -0.45) { \
		_step = 1; \
	} \
	if (_is_lf) { \
		_step = _ndl < 0.14 ? 0 : (_ndl < 0.50 ? 1 : (_ndl < 0.80 ? 2 : 3)); \
	} else if (_is_rk) { \
		_step = _ndl < 0.08 ? 0 : (_ndl < 0.48 ? 1 : (_ndl < 0.86 ? 2 : 3)); \
	} \
	_LIT_WATER_STEP(_step, mat_id, lfrag_xy, water_off) \
	vec4 _rp = eb[0].ramp[min((mat_id), 11u) * 4u + uint(_step)]; \
	float _mx = max((alb_rgb).r, max((alb_rgb).g, (alb_rgb).b)); \
	float _refv = max((ref_v_in), 0.05); \
	float _det = (is_cust) \
		? (_mx < _refv * 0.62 ? (_mx - _refv) * 0.98 : clamp((_mx - _refv) * 0.90, -0.28, 0.32)) \
		: clamp((_mx - _refv) * 0.85, -0.35, 0.25); \
	float _nv = (_mx < 0.30) ? (_mx * min(_rp.w, 1.02)) : clamp((_refv + _det) * _rp.w, 0.0, 1.38); \
	vec3 _c; \
	if (_rp.x == 0.0 && _rp.y == 1.0 && _rp.z == 0.0) { \
		_c = _mx > 1e-6 ? ((alb_rgb) * (_nv / _mx)) : vec3(_nv); \
	} else { \
		float _mn = min((alb_rgb).r, min((alb_rgb).g, (alb_rgb).b)); \
		float _dd = _mx - _mn; \
		float _ss = _mx > 1e-6 ? _dd / _mx : 0.0; \
		float _cool = _rp.x; \
		float _ns = clamp(_ss * _rp.y + _rp.z, 0.0, 1.0); \
		if (_is_flora) { \
			float _hh = 0.0; \
			if (_dd > 1e-5) { \
				if (_mx == (alb_rgb).r) _hh = mod(((alb_rgb).g - (alb_rgb).b) / _dd, 6.0); \
				else if (_mx == (alb_rgb).g) _hh = ((alb_rgb).b - (alb_rgb).r) / _dd + 2.0; \
				else _hh = ((alb_rgb).r - (alb_rgb).g) / _dd + 4.0; \
				_hh *= 60.0; \
				if (_hh < 0.0) _hh += 360.0; \
			} \
			float _ht = _cool >= 0.0 ? 235.0 : 40.0; \
			float _hd = mod(_ht - _hh + 540.0, 360.0) - 180.0; \
			_hh = _hh + clamp(abs(_cool) * 0.95, -abs(_hd), abs(_hd)) * sign(_hd); \
			vec3 _k = clamp(abs(fract(_hh * (1.0 / 360.0) + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0); \
			_c = _nv * mix(vec3(1.0), _k, _ns); \
		} else if (_dd > 1e-5) { \
			_c = _nv * (1.0 - (_ns / _dd) * (_mx - (alb_rgb))); \
		} else { \
			_c = vec3(_nv, _nv * (1.0 - _ns), _nv * (1.0 - _ns)); \
		} \
		float _lum = dot(_c, LUMA); \
		float _cf = min(abs(_cool) * (1.0 / 85.0), 0.30); \
		_c = mix(_c, (_cool >= 0.0 ? COOL : WARM) * _lum, _cf); \
	} \
	float _sun_w = _step >= 2 ? 1.0 : (_step == 1 ? 0.45 : 0.0); \
	vec3 _hemi = vec3(0.92, 0.91, 0.90) + vec3(0.08, 0.09, 0.10) * clamp((n_in).z, -1.0, 1.0); \
	vec3 _tint = mix(EV(2).rgb * _hemi, EV(1).rgb, _sun_w); \
	float _em_sum = (em_rgb).r + (em_rgb).g + (em_rgb).b; \
	_LIT_BEVEL_EXPR(bevel_out, is_char_in, _step, _mx, _em_sum, mat_id, z_in, _is_rk) \
	vec3 _warm = vec3(0.0); \
	bool _has_warm = false; \
	uint _ln = uint(EV(1).w); \
	if (_ln > 0u) { \
		vec2 _lxy = (lfrag_xy); \
		vec2 _tn = clamp(_lxy * EV(6).zw, vec2(0.0), vec2(0.999999)); \
		uint _tidx = uint(_tn.y * 24.0) * 32u + uint(_tn.x * 32.0); \
		uint _bm = lbuf[0].grid0[_tidx]; \
		if (_bm != 0u || _ln > 32u) { \
			_LIT_DECL_MODE(allow_stage) \
			bool _do_locc = _LIT_ALLOW_LOCC(is_char_in) && ((uint(EV(7).w + 0.5) & 4u) != 0u) && (_em_sum <= 0.08); \
			vec3 _rg = vec3(0.0); \
			uint _nw = (_ln + 31u) >> 5; \
			uint _wb = 0u; \
			while (true) { \
				uint _base = _wb << 5; \
				while (_bm != 0u) { \
					uint _lb = _bm & (0u - _bm); \
					_bm ^= _lb; \
					uint _li = _base \
						+ ((_lb & 0xFFFF0000u) != 0u ? 16u : 0u) \
						+ ((_lb & 0xFF00FF00u) != 0u ? 8u : 0u) \
						+ ((_lb & 0xF0F0F0F0u) != 0u ? 4u : 0u) \
						+ ((_lb & 0xCCCCCCCCu) != 0u ? 2u : 0u) \
						+ ((_lb & 0xAAAAAAAAu) != 0u ? 1u : 0u); \
					vec4 _pa = lbuf[0].lb[_li].pos_invr; \
					vec2 _dp = (_lxy - _pa.xy) * _pa.zw; \
					float _r2 = dot(_dp, _dp); \
					if (_r2 < 1.0) { \
						vec4 _ez = lbuf[0].lb[_li].emit_z; \
						float _f = 1.0 - _r2; \
						_f = _f * _f * (3.0 - 2.0 * _f); \
						_f *= clamp(1.0 - abs((z_in) - _ez.z) * _zf_k, _zf_lo, 1.0); \
						_LIT_APPLY_NORM(_f, _ez, _lxy, z_in, n_in, is_char_in) \
						if (_do_locc && _f > 0.02) { \
							vec2 _wuv_l = EV(8).xy + _lxy.x * EV(8).zw + (_lxy.y + (z_in) * EV(9).w) * EV(9).xy; \
							vec2 _deuv = (EV(8).xy + _ez.x * EV(8).zw + (_ez.y + _ez.w * EV(9).w) * EV(9).xy) - _wuv_l; \
							vec2 _wd = _deuv * vec2(98.0, 38.0); \
							float _wd2 = dot(_wd, _wd); \
							if (_wd2 > 0.1225) { \
								float _inv_d = inversesqrt(_wd2); \
								float _t0 = max(0.14, 0.22 * _inv_d); \
								float _sp = max(0.0, 1.0 - 0.38 * _inv_d - _t0); \
								float _occ = 0.0; \
								_LOCC_TAP(0.10, z_in) \
								_LOCC_TAP(0.30, z_in) \
								_LOCC_TAP(0.50, z_in) \
								_LOCC_TAP(0.70, z_in) \
								_LOCC_TAP(0.90, z_in) \
								if (_occ < 0.85 && ((is_floor_in) || (is_walk_in)) && (z_in) <= EV(11).z + 0.14) { \
									vec2 _vh = EV(11).xy - (_wuv_l * vec2(98.0, 38.0) - vec2(9.0, 9.0)); \
									if (dot(_vh, _vh) < _wd2) { \
										float _ht = clamp(dot(_vh, _wd) / _wd2, 0.0, 1.0); \
										if (_ht > 0.06 && _ht < 0.90) { \
											vec2 _hdv = _vh - _wd * _ht; \
											float _hd2 = dot(_hdv, _hdv); \
											if (_hd2 < 0.0625 && mix((z_in), _ez.w, _ht) <= EV(11).z + 0.95) { \
												_occ = max(_occ, 0.82 * (1.0 - smoothstep(0.015, 0.0625, _hd2)) * clamp(1.0 - _ht * 0.20, 0.72, 1.0)); \
											} \
										} \
									} \
								} \
								_f *= (1.0 - _occ * 0.94); \
							} \
						} \
						_rg += lbuf[0].lb[_li].col_p.rgb * _f; \
					} \
				} \
				_wb++; \
				if (_wb >= _nw) break; \
				_bm = lbuf[0].grid_hi[(_wb - 1u) * 768u + _tidx]; \
			} \
			if (any(greaterThan(_rg, vec3(0.0)))) { \
				_warm = 1.65 * (1.0 - exp(-_rg * (1.0 / 1.65))); \
				_has_warm = true; \
			} \
		} \
	} \
	float _cs_v = 0.0; \
	float _ao_v = 0.0; \
	if (_em_sum <= 0.08) { \
		_LIT_EVAL_SHADOW(_cs_v, _ao_v, is_char_in, is_stage_in, stage_rec_in, stg_cast_in, stg_ao_in, lfrag_xy, z_in, is_floor_in, is_cliff_in, is_walk_in, is_tree_in, is_plant_in) \
		_LIT_WATER_SHD(_cs_v, _ao_v, mat_id) \
	} \
	float _sh_c = _cs_v * EV(10).w; \
	float _sh_a = _ao_v * EV(11).w; \
	float _sh2d = clamp(max(_sh_c, _sh_a) + min(_sh_c, _sh_a) * 0.25, 0.0, 1.0); \
	vec3 _env_light = _tint; \
	if (_sh2d > 0.001) { \
		float _eff_sh = _has_warm ? (_sh2d * clamp(1.0 - dot(_warm, LUMA) * 0.80, 0.20, 1.0)) : _sh2d; \
		vec3 _sh_col; \
		MAT_SHADOW_TINT(_sh_col, mat_id, EV(10).rgb) \
		if ((is_floor_in)) { \
			_sh_col *= vec3(0.76, 0.80, 0.85); \
			if ((z_in) < -0.4) _sh_col *= vec3(0.90, 0.93, 0.96); \
		} \
		_env_light = _tint * (1.0 - _eff_sh * (1.0 - _sh_col)); \
	} \
	vec3 _c_out = _c * (_env_light + _warm) + _warm * 0.032 + (em_rgb) * EV(0).w; \
	if (dim_flag) { \
		_c_out *= 0.78; \
	} \
	(col_out) = _c_out; \
}

// 4x4 ordered Bayer screen-door clip for newly revealed fog transition geometry (0 ptr, HLSL4-safe).
#define BAYER_FADE_CLIP(p_in, fq_in) \
{ \
	uint _bx = uint(int(floor((p_in).x))) & 3u; \
	uint _by = uint(int(floor((p_in).y))) & 3u; \
	uint _bxy = _bx ^ _by; \
	uint _b4 = ((_bxy & 1u) << 3) | ((_by & 1u) << 2) | (_bxy & 2u) | ((_by & 2u) >> 1); \
	if (_b4 >= (fq_in)) discard; \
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
out vec2 vpos;
out float side_depth;
flat out vec4 qs;
flat out vec4 qr;
flat out vec2 qz;
flat out vec2 qcs;
flat out uint kind;

const float VS_RISE = 43.4784429;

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
		vec2 rq = vec2(p0.x * q.x - p0.y * q.y, p0.y * q.x + p0.x * q.y);
		xy = pos.xy + vec2(35.5 * (rq.x - rq.y), 17.75 * (rq.x + rq.y) - VS_RISE * z) * pscale;
		uv = q;
	} else if (m == 1u && (flags & 256u) != 0u) {
		// CreateScreen stage & carousel heroes in Pass 1 (_scene_pass)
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
	vec2 clip_xy = p0.w > 0.5 ? xy.yx : xy;
	gl_Position = vec4(clip_xy * framesize.xy + framesize.zw, 0.0, 1.0);
	vpos = xy;
	qs = src;
	qr = rc;
	qz = pos.zw;
	qcs = p0.xy;
	kind = mode;
}
@end

@fs gfs
#define LIT_STAGE_CHAR 1
#define LIT_GROUND_ONLY 0
@include_block lit_common
@include_block lit_shade
layout(binding=0) uniform texture2D t0;
layout(binding=2) readonly buffer lit_env {
	env_block eb[];
};
layout(binding=3) readonly buffer lit_lights {
	lights_block lbuf[];
};
layout(binding=4) uniform texture2D shd_tex;
layout(binding=0) uniform sampler smp;
layout(binding=1) uniform sampler shd_smp;

in vec2 uv;
in vec2 vpos;
in float side_depth;
flat in vec4 qs;
flat in vec4 qr;
flat in vec2 qz;
flat in vec2 qcs;
flat in uint kind;

layout(location=0) out vec4 frag_color;
layout(location=1) out vec4 frag_geo;

const uint F_CHAR = 4u;
const uint F_STAGE = 256u;
const uint F_DIM = 512u;
const uint F_GROUND_SOIL = 4096u;
const uint F_GROUND_SIDE = 8192u;
const uint F_GROUND_MASK = 14336u;
const float RISE = 43.4784429;

void main() {
	uint m = kind & 255u;
	if (m == 0u) discard;
	uint flags = kind >> 8;

	ivec2 base = ivec2(qs.xy);
	vec3 alb_rgb;
	vec3 n;
	vec3 em = vec3(0.0);
	float ref_v;
	float z;
	uint mat_id = 0u;
	bool is_cust = false;
	bool is_stage = false;
	bool is_dim = false;
	bool is_floor = false;
	bool is_cliff = false;
	bool stage_rec = false;
	float stg_cast = 0.0;
	float stg_ao = 0.0;

	if ((flags & F_GROUND_MASK) != 0u) {
		uint fade_q = (flags >> 4) & 15u;
		if (fade_q != 0u) {
			BAYER_FADE_CLIP(vpos, fade_q)
		}
		// Rotated seamless top-down ground tiles, 4-corner mountain soil blend, & cliff sides
		if ((flags & F_GROUND_SIDE) != 0u) {
			is_cliff = true;
			int edge = int(flags >> 14);
			z = -0.49 * side_depth + qs.z;
			float lip = side_depth * 21.3;
			vec3 daub = vec3(104.0, 114.0, 136.0);
			if (lip < 2.0) daub = vec3(167.0, 138.0, 111.0);
			else if (lip < 3.3) daub = vec3(120.0, 97.0, 90.0);
			else if (lip < 4.0) daub = vec3(114.0, 113.0, 131.0);
			else if (lip > 19.5) daub = vec3(98.0, 105.0, 125.0);
			alb_rgb = daub * (1.0 / 255.0);
			vec2 wn = edge < 2 ? vec2(edge == 0 ? 1.0 : -1.0, 0.0) : vec2(0.0, edge == 2 ? 1.0 : -1.0);
			n = vec3(qcs.x * wn.x - qcs.y * wn.y, qcs.y * wn.x + qcs.x * wn.y, 0.0);
			ref_v = 0.45;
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
				vec2 wpos = (vec2(float(wpack & 63), float((wpack >> 6) & 63)) + uv + 0.5) * 4.5;
				vec2 vi = floor(wpos);
				vec2 vf = fract(wpos);
				vec2 vu = vf * vf * (3.0 - 2.0 * vf);
				vec4 hx = fract(vec4(vi.x, vi.x + 1.0, vi.x, vi.x + 1.0) * 123.34);
				vec4 hy = fract(vec4(vi.y, vi.y, vi.y + 1.0, vi.y + 1.0) * 456.21);
				vec4 hd = hx * (hx + 45.32) + hy * (hy + 45.32);
				vec4 hv = fract((hx + hd) * (hy + hd));
				float jit = (mix(mix(hv.x, hv.y, vu.x), mix(hv.z, hv.w, vu.x), vu.y) - 0.5) * 0.24;
				w1 += jit;
				w2 -= jit * 0.5;
				int best = (w1 >= w0 && w1 >= w2) ? 1 : (w2 >= w0 ? 2 : 0);
				tidx = 8 + best;
				z = -0.46 + qs.z;
			} else {
				tidx = int(qz.x + 0.5);
				z = qs.z;
			}
			is_floor = true;
			int ix = clamp(int(floor((uv.x + 0.5) * 128.0)), -4, 131);
			int iy = clamp(int(floor((0.5 - uv.y) * 128.0)), -4, 131);
			ivec2 p_alb = base + ivec2(tidx * 272 + 4 + ix, 4 + iy);
			vec4 alb = texelFetch(sampler2D(t0, smp), p_alb, 0);
			alb_rgb = alb.rgb;
			mat_id = uint(int(alb.a * 255.0 + 0.5)) & 15u;
			vec4 nr = texelFetch(sampler2D(t0, smp), p_alb + ivec2(136, 0), 0);
			vec2 na = nr.xy * 2.0 - 1.0;
			n = normalize(vec3(qcs.x * na.x - qcs.y * na.y, qcs.y * na.x + qcs.x * na.y, nr.z * 2.0 - 1.0));
			ref_v = nr.a;
		}
	} else if ((flags & F_CHAR) != 0u) {
		is_stage = (flags & F_STAGE) != 0u;
		is_dim = (flags & F_DIM) != 0u;
		ivec2 l = ivec2(floor(uv * qr.xy / max(qz, vec2(1.0))));
		vec4 alb = texelFetch(sampler2D(t0, smp), base + l, 0);
		if (alb.a <= 0.5) discard;
		alb_rgb = alb.rgb;
		if (is_stage) {
			z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) * 0.00102 + 0.014;
		} else {
			z = qs.z + max(0.0, qr.w - (float(l.y) + 0.5)) * (1.0 / RISE) + 0.032;
		}
		float cmx = max(alb_rgb.r, max(alb_rgb.g, alb_rgb.b));
		float cmn = min(alb_rgb.r, min(alb_rgb.g, alb_rgb.b));
		float cd = cmx - cmn;
		float cs = cmx > 1e-6 ? cd / cmx : 0.0;
		bool is_skin_h = (cmx == alb_rgb.r) && (alb_rgb.g >= alb_rgb.b) && (3.0 * (alb_rgb.g - alb_rgb.b) < 2.0 * cd);
		if (cs < 0.25 && cmx < 0.45) mat_id = MAT_METAL;
		else if (is_skin_h && cs > 0.15 && cs < 0.55 && cmx > 0.70) mat_id = MAT_SKIN;
		else mat_id = MAT_CLOTH;

		int npack = int(qs.w) - 1;
		if (npack >= 0) {
			ivec2 nbase = ivec2(npack & 4095, npack >> 12);
			vec3 nraw = texelFetch(sampler2D(t0, smp), nbase + l, 0).rgb;
			n = normalize(nraw * 2.0 - 1.0);
			if (is_stage) {
				n = vec3((n.x - n.y) * 0.70710678, -(n.x + n.y) * 0.70710678, n.z);
			}
		} else {
			n = vec3(0.0, 0.0, 1.0);
		}
		ref_v = 168.0 * (1.0 / 255.0);
	} else {
		is_stage = (flags & F_STAGE) != 0u;
		is_dim = (flags & F_DIM) != 0u;
		ivec2 l = ivec2(floor(uv));
		vec4 alb = texelFetch(sampler2D(t0, smp), base + l, 0);
		if (alb.a <= 0.5) discard;
		alb_rgb = alb.rgb;
		ivec2 qzi = ivec2(qz);
		vec4 g = texelFetch(sampler2D(t0, smp), base + l + ivec2(0, qzi.y), 0);
		int gz_hi = int(g.r * 255.0 + 0.5);
		int gz_lo = int(g.g * 255.0 + 0.5);
		z = float(gz_hi * 256 + gz_lo - 32768) * (1.0 / 8192.0) + qs.z;
		uint gb_u = uint(int(g.b * 255.0 + 0.5));
		mat_id = gb_u & 15u;
		vec4 nr = texelFetch(sampler2D(t0, smp), base + l + ivec2(qzi.x, 0), 0);
		n = normalize(nr.rgb * 2.0 - 1.0);
		ref_v = nr.a;
		vec4 e_raw = texelFetch(sampler2D(t0, smp), base + l + qzi, 0);
		em = e_raw.rgb;
		uint ea_u = uint(int(e_raw.a * 255.0 + 0.5));
		is_cust = (ea_u & 2u) != 0u;
		stage_rec = ((gb_u & 128u) != 0u) || ((ea_u & 4u) != 0u);
		stg_cast = g.a;
		stg_ao = float(ea_u >> 4) * (1.0 / 15.0);
	}

	int d = max(256, int(clamp((z + 2.0) * (1.0 / 6.5), 0.0, 1.0) * 65535.0));
	gl_FragDepth = float(d) * (1.0 / 65536.0);

	vec2 lpos = is_stage ? (vpos * EV(7).z) : vpos;
	bool is_char = (flags & F_CHAR) != 0u;
	vec3 shaded;
	bool bevel_cand = false;
	vec2 water_off = is_stage ? vec2(0.0) : EV(6).xy;
	SHADE_SURFACE(shaded, bevel_cand, alb_rgb, n, ref_v, mat_id, is_cust, em, is_dim, lpos, water_off, z, is_char, true, is_stage, stage_rec, stg_cast, stg_ao, is_floor, is_cliff, false, false, false);
	vec3 enc_c;
	ENC_SCENE_COL(enc_c, shaded)
	uint cls = is_char ? 2u : (is_floor ? 1u : 0u);
	uint aux = (!is_char && !is_floor && ((em.r + em.g + em.b) > 0.06)) ? 64u : 0u;
	uint hi7 = (!is_char && bevel_cand) ? 128u : 0u;
	uint mpack = (mat_id & 15u) | (cls << 4) | aux | hi7;
	vec2 oct_n;
	PACK_OCT_NRM(oct_n, n)
	frag_color = vec4(enc_c, float(mpack) * (1.0 / 255.0));
	frag_geo = vec4(float(d >> 8) * (1.0 / 255.0), float(d & 255) * (1.0 / 255.0), oct_n);
}
@end

@vs ground_vs
@glsl_options fixup_clipspace
layout(binding=0) uniform vs_params {
	vec4 framesize;
	vec2 texsize;
	float depth;
	float dpi_scale;
};

in vec4 pos;
in vec2 p1;
in uvec2 pack;

out vec2 uv;
out vec2 vpos;
out float vz;
out float side_depth;
flat out ivec2 qbase;
flat out vec2 qcs;
flat out uint qpack;

const float VS_RISE = 43.4784429;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	uint gkind = (pack.y >> 24) & 7u;
	bool is_rot = (pack.y & 0x80000000u) != 0u;
	float pscale = p1.x > 0.001 ? p1.x : 1.0;
	vec2 q = c - 0.5;
	float z = (gkind == 1u) ? -0.46 : 0.0;
	side_depth = 0.0;
	if (gkind >= 2u) {
		int side = int(gkind - 2u);
		q = side < 2 ? vec2(side == 0 ? 0.5 : -0.5, q.x) : vec2(q.x, side == 2 ? 0.5 : -0.5);
		side_depth = c.y;
		z = -0.49 * c.y;
	}
	vec2 rq = vec2(pos.z * q.x - pos.w * q.y, pos.w * q.x + pos.z * q.y);
	vec2 xy = pos.xy + vec2(35.5 * (rq.x - rq.y), 17.75 * (rq.x + rq.y) - VS_RISE * z) * pscale;
	float z_w = z + p1.y;
	float d_v = max(256.0, floor(clamp((z_w + 2.0) * (1.0 / 6.5), 0.0, 1.0) * 65535.0));
	float hw_d = d_v * (1.0 / 65536.0);
	vec2 clip_xy = is_rot ? xy.yx : xy;
	gl_Position = vec4(clip_xy * framesize.xy + framesize.zw, hw_d, 1.0);
	uv = q;
	vpos = xy;
	vz = z_w;
	qbase = ivec2(int(pack.x & 65535u), int(pack.x >> 16));
	qcs = pos.zw;
	qpack = pack.y;
}
@end

@fs ground_fs
#define LIT_STAGE_CHAR 0
#define LIT_GROUND_ONLY 1
@include_block lit_common
@include_block lit_shade
layout(binding=0) uniform texture2D t0;
layout(binding=2) readonly buffer lit_env {
	env_block eb[];
};
layout(binding=3) readonly buffer lit_lights {
	lights_block lbuf[];
};
layout(binding=4) uniform texture2D shd_tex;
layout(binding=0) uniform sampler smp;
layout(binding=1) uniform sampler shd_smp;

in vec2 uv;
in vec2 vpos;
in float vz;
in float side_depth;
flat in ivec2 qbase;
flat in vec2 qcs;
flat in uint qpack;

layout(location=0) out vec4 frag_color;
layout(location=1) out vec4 frag_geo;

void main() {
	// Dedicated Hardware Early-Z steady Play ground & cliff shader (0 gl_FragDepth, 0 discard, 0 stage/char/water).
	uint gkind = (qpack >> 24) & 7u;
	vec3 alb_rgb;
	vec3 n;
	float ref_v;
	uint mat_id;
	bool is_floor;
	bool is_cliff;

	if (gkind >= 2u) {
		is_floor = false;
		is_cliff = true;
		int edge = int(gkind - 2u);
		float lip = side_depth * 21.3;
		vec3 daub = vec3(104.0, 114.0, 136.0);
		if (lip < 2.0) daub = vec3(167.0, 138.0, 111.0);
		else if (lip < 3.3) daub = vec3(120.0, 97.0, 90.0);
		else if (lip < 4.0) daub = vec3(114.0, 113.0, 131.0);
		else if (lip > 19.5) daub = vec3(98.0, 105.0, 125.0);
		alb_rgb = daub * (1.0 / 255.0);
		vec2 wn = edge < 2 ? vec2(edge == 0 ? 1.0 : -1.0, 0.0) : vec2(0.0, edge == 2 ? 1.0 : -1.0);
		n = vec3(qcs.x * wn.x - qcs.y * wn.y, qcs.y * wn.x + qcs.x * wn.y, 0.0);
		ref_v = 0.45;
		mat_id = MAT_STONE;
	} else {
		is_floor = true;
		is_cliff = false;
		int tidx;
		if (gkind == 1u) {
			int mask = int(qpack & 4095u);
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
			int wpack = int((qpack >> 12) & 4095u);
			vec2 wpos = (vec2(float(wpack & 63), float((wpack >> 6) & 63)) + uv + 0.5) * 4.5;
			vec2 vi = floor(wpos);
			vec2 vf = fract(wpos);
			vec2 vu = vf * vf * (3.0 - 2.0 * vf);
			vec4 hx = fract(vec4(vi.x, vi.x + 1.0, vi.x, vi.x + 1.0) * 123.34);
			vec4 hy = fract(vec4(vi.y, vi.y, vi.y + 1.0, vi.y + 1.0) * 456.21);
			vec4 hd = hx * (hx + 45.32) + hy * (hy + 45.32);
			vec4 hv = fract((hx + hd) * (hy + hd));
			float jit = (mix(mix(hv.x, hv.y, vu.x), mix(hv.z, hv.w, vu.x), vu.y) - 0.5) * 0.24;
			w1 += jit;
			w2 -= jit * 0.5;
			int best = (w1 >= w0 && w1 >= w2) ? 1 : (w2 >= w0 ? 2 : 0);
			tidx = 8 + best;
		} else {
			tidx = int(qpack & 4095u);
		}
		int ix = clamp(int(floor((uv.x + 0.5) * 128.0)), -4, 131);
		int iy = clamp(int(floor((0.5 - uv.y) * 128.0)), -4, 131);
		ivec2 p_alb = qbase + ivec2(tidx * 272 + 4 + ix, 4 + iy);
		vec4 alb = texelFetch(sampler2D(t0, smp), p_alb, 0);
		alb_rgb = alb.rgb;
		mat_id = uint(int(alb.a * 255.0 + 0.5)) & 15u;
		vec4 nr = texelFetch(sampler2D(t0, smp), p_alb + ivec2(136, 0), 0);
		vec2 na = nr.xy * 2.0 - 1.0;
		n = normalize(vec3(qcs.x * na.x - qcs.y * na.y, qcs.y * na.x + qcs.x * na.y, nr.z * 2.0 - 1.0));
		ref_v = nr.a;
	}

	vec3 shaded;
	bool bevel_cand = false;
	SHADE_SURFACE(shaded, bevel_cand, alb_rgb, n, ref_v, mat_id, false, vec3(0.0), false, vpos, vec2(0.0), vz, false, false, false, false, 0.0, 0.0, is_floor, is_cliff, false, false, false);
	vec3 enc_c;
	ENC_SCENE_COL(enc_c, shaded)
	uint mpack = (mat_id & 15u) | (is_floor ? 16u : 0u);
	int d = max(256, int(clamp((vz + 2.0) * (1.0 / 6.5), 0.0, 1.0) * 65535.0));
	vec2 oct_n;
	PACK_OCT_NRM(oct_n, n)
	frag_color = vec4(enc_c, float(mpack) * (1.0 / 255.0));
	frag_geo = vec4(float(d >> 8) * (1.0 / 255.0), float(d & 255) * (1.0 / 255.0), oct_n);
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
out vec2 vpos;
flat out ivec4 qrect;
flat out vec4 qray;
flat out vec3 qcsz;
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
	bool is_rot = (pack.w & 0x80000000u) != 0u;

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
	float d16 = depth * 16.0;
	float fade_f = floor(d16);
	uint fade_q = uint(clamp(int(fade_f), 0, 15));
	float raw_d = d16 - fade_f;
	float base_z = raw_d * 6.5 - 2.0;
	float z_world = base_z + pos.z;
	vec2 p = q * m;
	vec2 xy = pos.xy + vec2(35.5 * (p.x - p.y), 17.75 * (p.x + p.y) - pos.z * pscale * SLICE_RISE);
	float d_base = max(256.0, floor(clamp((z_world + 2.0) / 6.5, 0.0, 1.0) * 65535.0));
	// Flat per-prop base-Y tie-break quantized to exact 2^-24 steps (<1 depth tick, identical across all layers)
	float inv_vh = abs(is_rot ? framesize.x : framesize.y) * 0.5;
	float base_sy = pos.y + base_z * SLICE_RISE * pscale;
	float norm_y = clamp((base_sy * inv_vh + 0.08) / (1.16 + 160.0 * pscale * inv_vh), 0.0, 1.0);
	float q_cam = floor(norm_y * 240.0) + 1.0;
	float hw_d = (d_base * 256.0 + q_cam) / 16777216.0;
	vec2 clip_xy = is_rot ? xy.yx : xy;
	gl_Position = vec4(clip_xy * framesize.xy + framesize.zw, hw_d, 1.0);
	vpos = xy;
	qrect = ivec4(base_x, base_y, w_raw >> 1, h_raw);
	qray = vec4(start_off, step_uv);
	qcsz = vec3(cs.x, cs.y, z_world);
	qflags = flags | (uint(inner_n) << 16) | (uint(leaf_trim) << 20) | (fade_q << 22);
}
@end

@fs slice_fs
#define LIT_STAGE_CHAR 0
#define LIT_GROUND_ONLY 0
@include_block lit_common
@include_block lit_shade
layout(binding=1) uniform texture2D stex;
layout(binding=2) readonly buffer lit_env {
	env_block eb[];
};
layout(binding=3) readonly buffer lit_lights {
	lights_block lbuf[];
};
layout(binding=4) uniform texture2D shd_tex;
layout(binding=0) uniform sampler smp;
layout(binding=1) uniform sampler shd_smp;

in vec2 uv;
in vec2 vpos;
flat in ivec4 qrect;
flat in vec4 qray;
flat in vec3 qcsz;
flat in uint qflags;

layout(location=0) out vec4 frag_color;
layout(location=1) out vec4 frag_geo;

const uint F_GATE = 1u;
const uint F_TREE = 2u;
const uint F_LOW_PLANT = 16u;
const uint F_FLOOR = 32u;
const uint F_STAIR_GVEG = 64u;
const uint F_CUSTOM = 128u;

void main() {
	uint fade_q = (qflags >> 22) & 15u;
	if (fade_q != 0u) {
		BAYER_FADE_CLIP(vpos, fade_q)
	}
	ivec2 base_tp = qrect.xy;
	ivec2 qzi = qrect.zw;
	uint inner_n = (qflags >> 16) & 7u;
	uint leaf_trim = (qflags >> 20) & 3u;
	vec2 p0 = uv + qray.xy;
	vec2 dp = qray.zw;
	ivec2 coord = ivec2(0);
	vec4 alb = vec4(0.0);
	vec4 nr = vec4(0.0);
	bool hit = false;
	bool has_alb = false;

	// Unrolled 3..8-tap anisotropic thickness raymarch (zero WGSL loop, zero helper ptr<function>).
	// Captures normal+ref_v directly from the odd texel during occupancy test (zero extra normal fetch).
	#define SLICE_TAP(k) \
		if (!hit) { \
			ivec2 c = ivec2(floor(p0 + float(k) * dp)); \
			if (all(greaterThanEqual(c, ivec2(0))) && all(lessThan(c, qzi))) { \
				vec4 n_t = texelFetch(sampler2D(stex, smp), base_tp + c * ivec2(2, 1) + ivec2(1, 0), 0); \
				if (n_t.a > 0.01) { \
					coord = c; \
					nr = n_t; \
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

	#define WOOD_TAP(k) \
		if (!hit) { \
			ivec2 c = ivec2(floor(p0 + float(k) * dp)); \
			if (all(greaterThanEqual(c, ivec2(0))) && all(lessThan(c, qzi))) { \
				ivec2 tp = base_tp + c * ivec2(2, 1); \
				vec4 n_t = texelFetch(sampler2D(stex, smp), tp + ivec2(1, 0), 0); \
				if (n_t.a > 0.01) { \
					vec4 a = texelFetch(sampler2D(stex, smp), tp, 0); \
					if ((uint(int(a.a * 255.0 + 0.5)) & 15u) == MAT_WOOD) { \
						coord = c; \
						nr = n_t; \
						alb = a; \
						hit = true; \
						has_alb = true; \
					} \
				} \
			} \
		}

	if (!hit && leaf_trim >= 1u) {
		if (leaf_trim >= 2u) { WOOD_TAP(-2) }
		WOOD_TAP(-1)
		int tail = int(inner_n);
		WOOD_TAP(tail + 1)
		if (leaf_trim >= 2u) { WOOD_TAP(tail + 2) }
	}
	if (!hit) discard;

	if (!has_alb) {
		alb = texelFetch(sampler2D(stex, smp), base_tp + coord * ivec2(2, 1), 0);
	}
	uint ab = uint(int(alb.a * 255.0 + 0.5));
	uint mat_id = ab & 15u;
	uint kind_e = ab >> 4;
	vec3 col = alb.rgb;
	vec3 em = vec3(0.0);
	if (mat_id == MAT_WATER) {
		float phase = fract(qcsz.z * 5.21 + dot(vec2(coord * ivec2(2, 1)), vec2(0.0355, 0.034)) + EV(5).y * 3.0);
		float crest = smoothstep(0.68, 0.84, phase);
		col = mix(vec3(43.0, 183.0, 205.0), vec3(172.0, 243.0, 235.0), crest) * (1.0 / 255.0);
		em = mix(vec3(0.0, 18.0, 22.0), vec3(60.0, 75.0, 61.0), crest) * (1.0 / 255.0);
	} else if (kind_e == 1u) {
		em = vec3(97.0, 80.0, 52.0) * (1.0 / 255.0);
	} else if (kind_e == 2u) {
		em = vec3(147.0, 44.0, 12.0) * (1.0 / 255.0);
	} else if (kind_e == 3u) {
		em = vec3(34.0, 22.0, 8.0) * (1.0 / 255.0);
	}

	vec2 na = nr.xy * 2.0 - 1.0;
	vec3 n = normalize(vec3(qcsz.x * na.x - qcsz.y * na.y, qcsz.y * na.x + qcsz.x * na.y, nr.z * 2.0 - 1.0));
	bool is_cust = (qflags & F_CUSTOM) != 0u;
	bool is_tree = (qflags & F_TREE) != 0u;
	bool is_plant = (qflags & F_LOW_PLANT) != 0u;
	bool is_floor_slice = (qflags & F_FLOOR) != 0u;
	bool is_stair_gveg = (qflags & F_STAIR_GVEG) != 0u;
	bool is_walk = is_floor_slice || is_stair_gveg || (((qflags & F_GATE) != 0u) && (qcsz.z < 0.08));
	vec3 shaded;
	bool bevel_cand = false;
	SHADE_SURFACE(shaded, bevel_cand, col, n, nr.a, mat_id, is_cust, em, false, vpos, EV(6).xy, qcsz.z, false, false, false, false, 0.0, 0.0, false, false, is_walk, is_tree, is_plant);
	vec3 enc_c;
	ENC_SCENE_COL(enc_c, shaded)
	uint cls = 0u;
	uint aux = 0u;
	uint hi7 = 0u;
	if (is_tree || is_plant) {
		cls = 3u;
		if (is_cust && (mat_id == MAT_LEAF || mat_id == MAT_PETAL)) aux = 64u;
		if (is_plant) hi7 = 128u;
	} else if (is_floor_slice) {
		cls = 1u;
	} else if (is_stair_gveg) {
		cls = 1u;
		aux = 64u;
		if (bevel_cand) hi7 = 128u;
	} else {
		if ((em.r + em.g + em.b) > 0.06) aux = 64u;
		else if (bevel_cand) hi7 = 128u;
	}
	uint mpack = (mat_id & 15u) | (cls << 4) | aux | hi7;
	int d = max(256, int(clamp((qcsz.z + 2.0) * (1.0 / 6.5), 0.0, 1.0) * 65535.0));
	vec2 oct_n;
	PACK_OCT_NRM(oct_n, n)
	frag_color = vec4(enc_c, float(mpack) * (1.0 / 255.0));
	frag_geo = vec4(float(d >> 8) * (1.0 / 255.0), float(d & 255) * (1.0 / 255.0), oct_n);
}
@end

@vs sky_vs
@glsl_options fixup_clipspace
layout(binding=0) uniform vs_params {
	vec4 framesize;
	vec2 texsize;
	float depth;
	float dpi_scale;
};

in vec4 pos;
out vec2 uv;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	bool is_rot = pos.z < 0.0;
	vec2 xy = pos.xy + c * vec2(abs(pos.z), pos.w);
	vec2 clip_xy = is_rot ? xy.yx : xy;
	gl_Position = vec4(clip_xy * framesize.xy + framesize.zw, 0.0, 1.0);
	uv = xy;
}
@end

@fs sky_fs
@include_block lit_common
layout(binding=2) readonly buffer lit_env {
	env_block eb[];
};

in vec2 uv;
layout(location=0) out vec4 frag_color;
layout(location=1) out vec4 frag_geo;

#define SQ(x) ((x) * (x))

#define HASH21(out_h, p_in) \
{ \
	vec2 _hp = fract((p_in) * vec2(123.34, 456.21)); \
	_hp += dot(_hp, _hp + 45.32); \
	(out_h) = fract(_hp.x * _hp.y); \
}

void main() {
	// Dedicated Early-Z CreateScreen 24h procedural mountain sky (zero textures, zero pow())
	vec2 lfrag_s = uv * EV(7).z;
	ivec2 frag_i = ivec2(floor(lfrag_s));
	float horizon_y = EV(6).x;
	float center_x = EV(6).y;
	float clock = EV(5).y;
	float dusk_w = clamp(EV(5).w, 0.0, 1.0);
	float day_w = clamp(EV(5).z * (1.0 - dusk_w), 0.0, 1.0);
	float night_w = clamp(1.0 - dusk_w - day_w, 0.0, 1.0);
	float yf = float(frag_i.y);

	vec3 col;
	if (yf > horizon_y + 160.0) {
		col = vec3(0.32, 0.35, 0.40) * day_w + vec3(0.22, 0.18, 0.27) * dusk_w + vec3(0.08, 0.07, 0.15) * night_w;
	} else {
		float t_raw = clamp((yf + 0.5) / max(horizon_y, 1.0), 0.0, 1.0);
		float tb = floor(t_raw * 7.0) * (1.0 / 6.0);
		vec3 c_top = vec3(0.31, 0.54, 0.78) * day_w + vec3(0.14, 0.14, 0.29) * dusk_w + vec3(0.04, 0.04, 0.11) * night_w;
		vec3 c_mid = vec3(0.58, 0.78, 0.90) * day_w + vec3(0.43, 0.28, 0.44) * dusk_w + vec3(0.11, 0.09, 0.21) * night_w;
		vec3 c_hor = vec3(0.86, 0.91, 0.93) * day_w + vec3(0.86, 0.56, 0.44) * dusk_w + vec3(0.20, 0.17, 0.32) * night_w;
		col = tb < 0.5 ? mix(c_top, c_mid, tb * 2.0) : mix(c_mid, c_hor, (tb - 0.5) * 2.0);

		if (night_w > 0.25 && t_raw < 0.58) {
			ivec2 cell = frag_i / 4;
			float sh;
			HASH21(sh, vec2(cell) + vec2(17.3, 41.9));
			if (sh > 0.986 && (frag_i.x & 3) == 1 && (frag_i.y & 3) == 1) {
				float tw = 0.72 + 0.28 * sin(clock * 2.4 + sh * 90.0);
				col = mix(col, vec3(0.88, 0.89, 0.98), night_w * tw * (1.0 - t_raw * 1.4));
			}
		}

		float sx = (float(frag_i.x) - center_x) * (1.0 / 800.0) + 0.5;
		float drift = clock * 0.0022;
		vec3 cloud_col = vec3(0.92, 0.95, 0.97) * day_w + vec3(0.68, 0.44, 0.47) * dusk_w + vec3(0.18, 0.16, 0.30) * night_w;
		float cy1 = horizon_y * 0.24 + floor(sin((sx + drift) * 14.0) * 4.0);
		float cy2 = horizon_y * 0.42 + floor(cos((sx - drift * 0.7) * 18.0 + 1.2) * 3.5);
		if ((abs(yf - cy1) < 2.2 && sin((sx + drift) * 23.0) > 0.15)
			|| (abs(yf - cy2) < 1.8 && cos((sx - drift * 0.7) * 19.0) > 0.25)) {
			col = mix(col, cloud_col, 0.62);
		}

		if (yf >= horizon_y - 110.0) {
			float e_p1 = exp(-SQ((sx - 0.51) * (1.0 / 0.068)));
			float e_p2 = exp(-SQ((sx - 0.67) * (1.0 / 0.046)));
			float e_p3 = exp(-SQ((sx - 0.18) * (1.0 / 0.082)));
			float e_p4 = exp(-SQ((sx - 0.86) * (1.0 / 0.075)));
			float h_back = horizon_y - floor(12.0 + 14.0 * max(0.0, sin(sx * 11.0 + 0.5)) + e_p1 * 58.0 + e_p2 * 78.0 + e_p3 * 46.0 + e_p4 * 40.0);
			if (yf >= h_back) {
				float slope = cos(sx * 11.0 + 0.5) - (sx - 0.51) * 18.0 * e_p1 - (sx - 0.67) * 24.0 * e_p2;
				vec3 mb_lit = vec3(0.57, 0.69, 0.77) * day_w + vec3(0.45, 0.34, 0.49) * dusk_w + vec3(0.14, 0.12, 0.25) * night_w;
				vec3 mb_sh = vec3(0.45, 0.57, 0.69) * day_w + vec3(0.32, 0.25, 0.41) * dusk_w + vec3(0.09, 0.08, 0.18) * night_w;
				col = slope >= 0.0 ? mb_lit : mb_sh;
			}
		}

		if (yf >= horizon_y - 80.0) {
			float e_f1 = exp(-SQ((sx - 0.52) * (1.0 / 0.056)));
			float e_f2 = exp(-SQ((sx - 0.67) * (1.0 / 0.038)));
			float e_f3 = exp(-SQ((sx - 0.34) * (1.0 / 0.065)));
			float h_front = horizon_y - floor(4.0 + 12.0 * max(0.0, sin(sx * 15.0 + 2.1)) + e_f1 * 42.0 + e_f2 * 60.0 + e_f3 * 28.0);
			if (yf >= h_front) {
				float fslope = cos(sx * 15.0 + 2.1) - (sx - 0.67) * 26.0 * e_f2;
				vec3 mf_lit = vec3(0.44, 0.56, 0.64) * day_w + vec3(0.36, 0.27, 0.42) * dusk_w + vec3(0.10, 0.09, 0.20) * night_w;
				vec3 mf_sh = vec3(0.35, 0.46, 0.56) * day_w + vec3(0.24, 0.20, 0.34) * dusk_w + vec3(0.07, 0.06, 0.15) * night_w;
				col = fslope >= 0.0 ? mf_lit : mf_sh;
			}
		}

		if (yf >= horizon_y - 22.0) {
			float mist_top = horizon_y - 18.0 + floor(sin(sx * 24.0 + 0.9) * 3.0);
			if (yf >= mist_top) {
				float mt = clamp((yf - mist_top) * (1.0 / 26.0), 0.0, 1.0);
				float m_step = mt < 0.38 ? 0.34 : (mt < 0.72 ? 0.64 : 0.88);
				vec3 mist_c = vec3(0.84, 0.89, 0.91) * day_w + vec3(0.76, 0.59, 0.54) * dusk_w + vec3(0.19, 0.17, 0.31) * night_w;
				col = mix(col, mist_c, m_step);
			}
		}
	}

	vec3 enc_c;
	ENC_SCENE_COL(enc_c, col)
	frag_color = vec4(enc_c, 0.0);
	frag_geo = vec4(0.0);
}
@end

@vs bloom_vs
@glsl_options fixup_clipspace
layout(binding=0) uniform vs_params {
	vec4 framesize;
	vec2 texsize;
	float depth;
	float dpi_scale;
};

in vec4 pos;
in vec4 lim;

flat out vec3 qlim;
flat out float qdpi;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	float inv_bs = 1.0 / max(1.0, dpi_scale);
	vec2 xy = (pos.xy + c * pos.zw) * inv_bs;
	gl_Position = vec4(xy * framesize.xy + framesize.zw, 0.0, 1.0);
	qlim = lim.xyz;
	qdpi = dpi_scale;
}
@end

@fs bloom_fs
@include_block lit_common
layout(binding=0) uniform texture2D bsrc;
layout(binding=0) uniform sampler bsmp;

flat in vec3 qlim;
flat in float qdpi;

layout(location=0) out vec4 frag_color;

// Bilinear-paired 11-tap continuous 2-Gaussian bloom kernel (21-texel support [-10..+10] at half-CSS resolution)
const float BLOOM_W[6] = float[6](
	0.1542350, 0.2332298, 0.1115627, 0.0523605, 0.0200126, 0.0057170
);
const float BLOOM_OFF[6] = float[6](
	0.0, 1.418549, 3.409118, 5.396921, 7.362852, 9.328919
);

void main() {
	ivec2 frag = ivec2(floor(gl_FragCoord.xy));
	int mode = int(qlim.z + 0.5);
	float bscale = max(1.0, qdpi);
	if (mode == 0) {
		// Half-CSS-res 2x2 emissive + water glint + highlight bloom extract (single texture read via color0.a mpack)
		ivec2 hi = max(ivec2(0), ivec2(floor(qlim.xy * qdpi + 0.5)) - 1);
		vec2 p0 = vec2(frag) * (2.0 * bscale);
		int o0 = int(floor(0.5 * bscale));
		int o1 = int(floor(1.5 * bscale - 0.25));
		ivec2 base = ivec2(floor(p0 + 0.5));
		vec3 sum = vec3(0.0);
		#define BRIGHT_TAP(ox, oy) \
		{ \
			vec4 _c4 = texelFetch(sampler2D(bsrc, bsmp), min(base + ivec2(ox, oy), hi), 0); \
			vec3 _sc; \
			DEC_SCENE_COL(_sc, _c4.rgb) \
			vec3 _lin = _sc * _sc; \
			float _lum = dot(_lin, LUMA); \
			if (_lum > 0.25) { \
				uint _mp = uint(_c4.a * 255.0 + 0.5); \
				bool _eow = ((_mp & 0x70u) == 0x40u) || ((_mp & 15u) == MAT_WATER); \
				float _w = _eow ? clamp((_lum - 0.25) * (1.0 / 0.55), 0.0, 1.0) : clamp((_lum - 0.92) * (1.0 / 0.55), 0.0, 1.0); \
				sum += _lin * _w; \
			} \
		}
		BRIGHT_TAP(o0, o0)
		BRIGHT_TAP(o1, o0)
		BRIGHT_TAP(o0, o1)
		BRIGHT_TAP(o1, o1)
		vec3 enc;
		ENC_BLOOM(enc, sum * 0.25)
		frag_color = vec4(enc, 1.0);
		return;
	}
	// Separable 11-tap bilinear Gaussian blur at DPI-invariant half-CSS resolution (mode 1 = H, mode 2 = V)
	vec2 b_phys = vec2(textureSize(sampler2D(bsrc, bsmp), 0));
	vec2 bh_sz = max(vec2(1.0), floor(qlim.xy * (qdpi / bscale) + 0.5));
	vec2 uv_min = vec2(0.5) / b_phys;
	vec2 uv_max = max(uv_min, (bh_sz - 0.5) / b_phys);
	vec2 base_uv = clamp((vec2(frag) + 0.5) / b_phys, uv_min, uv_max);
	vec2 axis = mode == 1 ? vec2(1.0 / b_phys.x, 0.0) : vec2(0.0, 1.0 / b_phys.y);
	vec3 c0;
	DEC_BLOOM(c0, textureLod(sampler2D(bsrc, bsmp), base_uv, 0.0).rgb)
	vec3 acc = c0 * BLOOM_W[0];
	for (int i = 1; i <= 5; i++) {
		vec2 off = axis * BLOOM_OFF[i];
		vec3 s0, s1;
		DEC_BLOOM(s0, textureLod(sampler2D(bsrc, bsmp), clamp(base_uv - off, uv_min, uv_max), 0.0).rgb)
		DEC_BLOOM(s1, textureLod(sampler2D(bsrc, bsmp), clamp(base_uv + off, uv_min, uv_max), 0.0).rgb)
		acc += (s0 + s1) * BLOOM_W[i];
	}
	vec3 enc;
	ENC_BLOOM(enc, acc)
	frag_color = vec4(enc, 1.0);
}
@end

@vs post_vs
@glsl_options fixup_clipspace
layout(binding=0) uniform vs_params {
	vec4 framesize;
	vec2 texsize;
	float depth;
	float dpi_scale;
};

in vec4 pos;
in vec4 src;

out vec2 vpos;
flat out vec2 qorg;
flat out vec3 qsrc;
flat out float qdpi;

void main() {
	vec2 c = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
	vec2 xy = pos.xy + c * pos.zw;
	gl_Position = vec4(xy * framesize.xy + framesize.zw, 0.0, 1.0);
	vpos = xy;
	qorg = pos.xy;
	qsrc = src.xyz;
	qdpi = dpi_scale;
}
@end

@fs post_fs
@include_block lit_common
@include_block lit_grade_fog
layout(binding=0) uniform texture2D scene_col;
layout(binding=1) uniform texture2D scene_geo;
layout(binding=2) readonly buffer lit_env {
	env_block eb[];
};
layout(binding=3) uniform texture2D fog_tex;
layout(binding=4) uniform texture2D bloom_tex;
layout(binding=0) uniform sampler smp;
layout(binding=1) uniform sampler fog_smp;

in vec2 vpos;
flat in vec2 qorg;
flat in vec3 qsrc;
flat in float qdpi;

layout(location=0) out vec4 frag_color;

const vec2 Z_DEC = vec2(256.0 * 6.5 / 257.0, 6.5 / 257.0);

void main() {
	vec2 src_sz = qsrc.xy;
	vec2 src_lfrag = clamp((vpos - qorg) * qsrc.z, vec2(0.0), src_sz - vec2(1e-3));
	ivec2 lim = max(ivec2(1), ivec2(floor(src_sz * qdpi + 0.5)));
	ivec2 hi = lim - 1;
	ivec2 sfrag = clamp(ivec2(floor(src_lfrag * qdpi)), ivec2(0), hi);
	uint ev7w = uint(EV(7).w + 0.5);
	bool is_rot = (ev7w & 512u) != 0u;
	bool is_stage = EV(2).w < 0.0;
	bool has_fog = !is_stage && (EV(9).w > 0.5);
	vec2 vig_q = src_lfrag / src_sz - 0.5;
	ivec2 shi = is_rot ? hi.yx : hi;
	ivec2 sp = is_rot ? sfrag.yx : sfrag;
	ivec2 ax = is_rot ? ivec2(0, 1) : ivec2(1, 0);
	ivec2 ay = is_rot ? ivec2(1, 0) : ivec2(0, 1);

	vec4 g0 = texelFetch(sampler2D(scene_geo, smp), sp, 0);
	bool has_geo = g0.r > 0.0;
	float z = has_geo ? (dot(g0.rg, Z_DEC) - 2.0) : 0.0;
	vec2 fog_ve = vec2(1.0);
	if (has_fog) {
		SAMPLE_WORLD_FOG(fog_ve, src_lfrag, z)
		if (fog_ve.g < 0.025) {
			vec3 outer_c;
			OUTER_FOG_RGB(outer_c)
			frag_color = vec4(outer_c, 1.0);
			return;
		}
	}

	vec3 toned;
	if (has_fog && (ev7w & 1024u) != 0u && fog_ve.g < (EV(5).z > 0.999 ? 0.035 : 0.028)) {
		toned = vec3(0.0);
	} else {
	vec3 col;
	if (!has_geo) {
		if (has_fog) {
			float bg_lum = clamp((EV(11).w - 0.45) * (1.0 / 0.35), 0.0, 1.0);
			col = vec3(17.0, 26.0, 39.0) * ((1.0 / 255.0) * bg_lum);
		} else {
			vec4 c_sky = texelFetch(sampler2D(scene_col, smp), sp, 0);
			DEC_SCENE_COL(col, c_sky.rgb)
		}
	} else {
		vec4 c0 = texelFetch(sampler2D(scene_col, smp), sp, 0);
		DEC_SCENE_COL(col, c0.rgb)
		uint mpack = uint(c0.a * 255.0 + 0.5);
		uint mat = mpack & 15u;
		uint cls = (mpack >> 4) & 3u;
		bool aux = (mpack & 64u) != 0u;
		bool hi7 = (mpack & 128u) != 0u;
		bool is_floor = (cls == 1u) && !aux;
		bool is_walk = (cls == 1u) && aux;
		bool is_char = (cls == 2u);
		bool is_foliage = (cls == 3u);
		bool is_cust_lf = is_foliage && aux;
		bool is_emi = (cls == 0u) && aux;
		bool can_bevel = !is_foliage && !is_char && hi7;
		uint pf = (ev7w >> 5) & 15u;
		int st = max(1, int(floor(qdpi + 0.5)));
		ivec2 sax = ax * st;
		ivec2 say = ay * st;

		vec3 n = vec3(0.0, 0.0, 1.0);
		bool need_n = ((pf & 4u) != 0u && can_bevel)
			|| ((pf & 2u) != 0u && !is_stage && !is_char && !is_emi && !is_floor && !is_cust_lf && mat != MAT_WATER && z > 0.035);
		if (need_n) {
			UNPACK_OCT_NRM(n, g0.ba)
		}

		// 1. Specular highlight bevels on sunlit MAT_ROOF / MAT_METAL / MAT_STONE edges (Play + CreateScreen)
		if ((pf & 4u) != 0u && can_bevel) {
			ivec2 nbp = max(sp - ivec2(st), ivec2(0));
			vec4 g_nb = texelFetch(sampler2D(scene_geo, smp), nbp, 0);
			float z_nb = g_nb.r > 0.0 ? (dot(g_nb.rg, Z_DEC) - 2.0) : -10.0;
			uint m_nb = g_nb.r > 0.0 ? (uint(texelFetch(sampler2D(scene_col, smp), nbp, 0).a * 255.0 + 0.5) & 15u) : 0u;
			vec3 n_nb;
			UNPACK_OCT_NRM(n_nb, g_nb.ba)
			if (m_nb != mat || dot(n, n_nb) < 0.92 || z_nb < z - 0.08) {
				float v_mul = (mat == MAT_METAL) ? (1.55 / 1.08) : ((mat == MAT_ROOF) ? (1.44 / 1.08) : (1.19 / 1.03));
				float s_mul = (mat == MAT_METAL) ? 0.55 : ((mat == MAT_ROOF) ? 0.68 : 0.84);
				float w_mix = (mat == MAT_STONE) ? (4.0 / 85.0) : (10.0 / 85.0);
				vec3 bc = col * v_mul;
				float bmx = max(bc.r, max(bc.g, bc.b));
				bc = mix(vec3(bmx), bc, s_mul);
				float blum = dot(bc, LUMA);
				col = mix(bc, WARM * blum, w_mix);
			}
		}

		// 2. Screen-space contact crevice AO (floors/stairs) + 5-step roof-overhang eave AO (walls)
		if ((pf & 8u) != 0u && !is_stage && !is_char && !is_emi) {
			float _ssao = 0.0;
			if (is_floor || is_walk) {
				const ivec2 _offs[8] = ivec2[8](
					ivec2(0, -1), ivec2(-1, 0), ivec2(1, 0), ivec2(0, 1),
					ivec2(-1, -1), ivec2(1, -1), ivec2(0, -2), ivec2(-2, 0)
				);
				const float _wts[8] = float[8](0.56, 0.46, 0.30, 0.22, 0.42, 0.28, 0.28, 0.22);
				for (int _k = 0; _k < 8; _k++) {
					ivec2 _qp = clamp(sp + _offs[_k].x * sax + _offs[_k].y * say, ivec2(0), shi);
					vec2 _gq = texelFetch(sampler2D(scene_geo, smp), _qp, 0).rg;
					if (_gq.r > 0.0) {
						float _dzq = dot(_gq - g0.rg, Z_DEC);
						if (_dzq > 0.015) {
							uint _qm = uint(texelFetch(sampler2D(scene_col, smp), _qp, 0).a * 255.0 + 0.5);
							uint _qcls = (_qm >> 4) & 3u;
							if (_qcls != 2u) {
								if (_qcls == 3u) {
									if (is_floor && (_qm & 128u) != 0u) _ssao = max(_ssao, _wts[_k] * 0.72);
								} else if (_dzq > 0.09) {
									_ssao = max(_ssao, _wts[_k]);
								}
							}
						}
					}
				}
				// Residual 1-2px crevice contact boost on top of Pass 1 world-space lit-shd AO
				_ssao *= 0.45;
			} else if (cls == 0u && (mat == MAT_PLASTER || mat == MAT_WOOD || mat == MAT_STONE)) {
				for (int _dy = 1; _dy <= 5; _dy++) {
					float _ew = _dy <= 2 ? 0.78 : (_dy <= 4 ? 0.50 : 0.28);
					ivec2 _ep = sp - say * _dy;
					if (_ep.x >= 0 && _ep.y >= 0) {
						vec2 _gq = texelFetch(sampler2D(scene_geo, smp), _ep, 0).rg;
						if (_gq.r > 0.0 && dot(_gq - g0.rg, Z_DEC) > 0.05) {
							uint _qmat = uint(texelFetch(sampler2D(scene_col, smp), _ep, 0).a * 255.0 + 0.5) & 15u;
							if (_qmat == MAT_ROOF) {
								_ssao = _ew;
								break;
							}
						}
					}
				}
			}
			if (_ssao > 0.001) {
				if (mat == MAT_WATER) _ssao *= 0.35;
				float _sh_a = _ssao * EV(11).w;
				if (EV(5).z < 0.5) {
					_sh_a *= clamp(1.0 - max(0.0, dot(col, LUMA) - 0.55) * 0.6, 0.45, 1.0);
				}
				vec3 _sh_col;
				MAT_SHADOW_TINT(_sh_col, mat, EV(10).rgb)
				if (is_floor) {
					_sh_col *= vec3(0.76, 0.80, 0.85);
					if (z < -0.4) _sh_col *= vec3(0.90, 0.93, 0.96);
				}
				col *= (1.0 - _sh_a * (1.0 - _sh_col));
			}
		}

		// 3. Post-rotation pixel-art contour ink, farZ crease, interior crease, and roof ridge (Play voxels only)
		if ((pf & 3u) != 0u && !is_stage && !is_char && !is_emi && !is_floor && mat != MAT_WATER) {
			float dl = texelFetch(sampler2D(scene_geo, smp), max(sp - ax, ivec2(0)), 0).r;
			float dr = texelFetch(sampler2D(scene_geo, smp), min(sp + ax, shi), 0).r;
			vec4 gu = texelFetch(sampler2D(scene_geo, smp), max(sp - ay, ivec2(0)), 0);
			float dd = texelFetch(sampler2D(scene_geo, smp), min(sp + ay, shi), 0).r;
			float dz = (g0.r - min(min(dl, dr), min(gu.r, dd))) * 255.0;
			float farZ = (max(max(dl, dr), max(gu.r, dd)) - g0.r) * 255.0;
			if (dz > (is_cust_lf ? 7.5 : 4.5)) {
				if ((pf & 1u) != 0u) {
					col *= is_cust_lf ? vec3(0.42, 0.45, 0.52) : vec3(0.32, 0.34, 0.40);
				}
			} else if (!is_cust_lf && farZ > 2.5 && farZ < 10.0) {
				if ((pf & 1u) != 0u) {
					col *= vec3(0.58, 0.58, 0.68);
				}
			} else if (!is_cust_lf && z > 0.035 && (pf & 2u) != 0u && gu.r > 0.0) {
				vec3 up;
				UNPACK_OCT_NRM(up, gu.ba)
				if (n.z < 0.55 && up.z > 0.90) col *= 0.62;
				if (mat == MAT_ROOF && up.z < 0.58 && n.z > 0.72) col *= 1.15;
			}
		}
	}

	vec3 bl = vec3(0.0);
	if (EV(7).x > 0.001) {
		float bscale = max(1.0, qdpi);
		vec2 b_phys = vec2(textureSize(sampler2D(bloom_tex, fog_smp), 0));
		vec2 act_b_l = max(vec2(1.0), floor((is_rot ? src_sz.yx : src_sz) * 0.5));
		vec2 b_hi = max(vec2(1.0), floor(act_b_l * (qdpi / bscale) + 0.5));
		vec2 buv = clamp((vec2(sp) + 0.5) / (2.0 * bscale), vec2(0.5), b_hi - 0.5) / b_phys;
		vec3 be = textureLod(sampler2D(bloom_tex, fog_smp), buv, 0.0).rgb;
		DEC_BLOOM(bl, be)
	}

	GRADE_TONE(toned, col, bl, vig_q)
	}
	float dith_w = 1.0;
	if (has_fog) {
		APPLY_SCENIC_FOG(toned, fog_ve, src_lfrag)
		dith_w = smoothstep(0.025, 0.08, fog_ve.g);
	}
	vec3 graded;
	BAYER_DITHER(graded, toned, dith_w, gl_FragCoord.xy)
	frag_color = vec4(graded, 1.0);
}
@end

@program gbuf vs gfs
@program ground ground_vs ground_fs
@program slices slice_vs slice_fs
@program sky sky_vs sky_fs
@program bloom bloom_vs bloom_fs
@program post post_vs post_fs
