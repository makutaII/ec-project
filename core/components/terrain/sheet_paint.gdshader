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

void fragment() {
	vec3 q = (v_p - lo) / size;
	vec3 n = normalize(v_n);
	vec4 c = vec4(0.0);
	float index = 0.0;
	// проекция в ю и оси мира для u и v текстуры (v вниз по картинке: на стенках это -Y)
	vec2 uv = v_p.xz;
	vec3 du = vec3(1.0, 0.0, 0.0);
	vec3 dv = vec3(0.0, 0.0, 1.0);
	if (n.y > 0.75) {
		c = texture(t0, q.xz);
		index = texture(i0, q.xz).r;
	} else if (n.y > -0.75) {
		if (abs(n.x) > abs(n.z)) {
			c = n.x > 0.0 ? texture(t1, q.zy) : texture(t2, q.zy);
			index = n.x > 0.0 ? texture(i1, q.zy).r : texture(i2, q.zy).r;
			uv = vec2(v_p.z, -v_p.y);
			du = vec3(0.0, 0.0, 1.0);
		} else {
			c = n.z > 0.0 ? texture(t3, q.xy) : texture(t4, q.xy);
			index = n.z > 0.0 ? texture(i3, q.xy).r : texture(i4, q.xy).r;
			uv = vec2(v_p.x, -v_p.y);
		}
		dv = vec3(0.0, -1.0, 0.0);
	}
	int m = clamp(int(index * 255.0 + 0.5), 0, 7);
	float layer = float(mat_layer[m]);
	vec2 st = uv / mat_tile[m];
	vec2 t = texture(nrms, vec3(st, layer)).rg * 2.0 - 1.0;
	// зелёный канал карты смотрит против v
	vec3 nn = normalize(n + (du * t.x - dv * t.y) * (m > 0 ? normal_strength : 0.0));
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(nn, 0.0)).xyz);
	ALBEDO = c.rgb * texture(mats, vec3(st, layer)).rgb;
	ALPHA = c.a;
	ROUGHNESS = roughs[mat_layer[m]];
}
