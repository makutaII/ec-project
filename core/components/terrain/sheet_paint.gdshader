// ATTN_31 TM7a. Краска поверх листа: копия меша, чуть отодвинутая по нормали. Проекции те же, что в SheetPaint.
shader_type spatial;
render_mode blend_mix, depth_draw_never;

uniform sampler2D t0 : source_color, filter_linear, repeat_disable, hint_default_transparent; // верх
uniform sampler2D t1 : source_color, filter_linear, repeat_disable, hint_default_transparent; // +X
uniform sampler2D t2 : source_color, filter_linear, repeat_disable, hint_default_transparent; // -X
uniform sampler2D t3 : source_color, filter_linear, repeat_disable, hint_default_transparent; // +Z
uniform sampler2D t4 : source_color, filter_linear, repeat_disable, hint_default_transparent; // -Z
// TM7b: номер материала пикселя, общие массивы текстур и таблицы материалов листа
uniform sampler2D i0 : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D i1 : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D i2 : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D i3 : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D i4 : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2DArray mats : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray nrms : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float roughs[32];
uniform int mat_layer[8];
uniform float mat_tile[8];
uniform float normal_strength = 1.0;
uniform vec3 lo;
uniform vec3 size;

varying vec3 v_p;
varying vec3 v_n;

void vertex() {
	v_p = VERTEX;
	v_n = NORMAL;
	VERTEX += NORMAL * 0.003;
}

// Картинка проекции двойной ширины: слева верхний слой краски, справа нижний
void pick(sampler2D t, sampler2D i, vec2 q, out vec4 top, out vec4 low, out vec2 ids) {
	float half_texel = 1.0 / float(textureSize(t, 0).x); // половина пикселя в долях одной половины картинки
	float x = clamp(q.x, half_texel, 1.0 - half_texel) * 0.5;
	top = texture(t, vec2(x, q.y));
	low = texture(t, vec2(x + 0.5, q.y));
	ids = texture(i, q).rg;
}

void fragment() {
	vec3 q = (v_p - lo) / size;
	vec3 n = normalize(v_n);
	vec4 top = vec4(0.0);
	vec4 low = vec4(0.0);
	vec2 ids = vec2(0.0);
	// проекция в ю и оси мира для u и v текстуры (v вниз по картинке: на стенках это -Y)
	vec2 uv = v_p.xz;
	vec3 du = vec3(1.0, 0.0, 0.0);
	vec3 dv = vec3(0.0, 0.0, 1.0);
	if (n.y > 0.75) {
		pick(t0, i0, q.xz, top, low, ids);
	} else if (n.y > -0.75) {
		if (abs(n.x) > abs(n.z)) {
			if (n.x > 0.0) {
				pick(t1, i1, q.zy, top, low, ids);
			} else {
				pick(t2, i2, q.zy, top, low, ids);
			}
			uv = vec2(v_p.z, -v_p.y);
			du = vec3(0.0, 0.0, 1.0);
		} else {
			if (n.z > 0.0) {
				pick(t3, i3, q.xy, top, low, ids);
			} else {
				pick(t4, i4, q.xy, top, low, ids);
			}
			uv = vec2(v_p.x, -v_p.y);
		}
		dv = vec3(0.0, -1.0, 0.0);
	}
	int mt = clamp(int(ids.r * 255.0 + 0.5), 0, 7);
	int mu = clamp(int(ids.g * 255.0 + 0.5), 0, 7);
	vec3 st_top = vec3(uv / mat_tile[mt], float(mat_layer[mt]));
	vec3 st_low = vec3(uv / mat_tile[mu], float(mat_layer[mu]));
	// верхний слой поверх нижнего поверх листа
	float wt = top.a;
	float wl = low.a * (1.0 - top.a);
	float a = wt + wl;
	float ft = a > 0.0001 ? wt / a : 1.0;
	vec3 col = mix(low.rgb * texture(mats, st_low).rgb, top.rgb * texture(mats, st_top).rgb, ft);
	vec2 t_top = (texture(nrms, st_top).rg * 2.0 - 1.0) * (mt > 0 ? 1.0 : 0.0);
	vec2 t_low = (texture(nrms, st_low).rg * 2.0 - 1.0) * (mu > 0 ? 1.0 : 0.0);
	vec2 t = mix(t_low, t_top, ft) * normal_strength;
	// зелёный канал карты смотрит против v
	vec3 nn = normalize(n + du * t.x - dv * t.y);
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(nn, 0.0)).xyz);
	ALBEDO = col;
	ALPHA = a;
	ROUGHNESS = mix(roughs[mat_layer[mu]], roughs[mat_layer[mt]], ft);
}
