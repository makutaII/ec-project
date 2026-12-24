// ATTN_31 TM7a. Краска поверх листа: копия меша, чуть отодвинутая по нормали. Проекции те же, что в SheetPaint.
shader_type spatial;
render_mode blend_mix, depth_draw_never;

uniform sampler2D t0 : source_color, filter_linear, repeat_disable, hint_default_transparent; // верх
uniform sampler2D t1 : source_color, filter_linear, repeat_disable, hint_default_transparent; // +X
uniform sampler2D t2 : source_color, filter_linear, repeat_disable, hint_default_transparent; // -X
uniform sampler2D t3 : source_color, filter_linear, repeat_disable, hint_default_transparent; // +Z
uniform sampler2D t4 : source_color, filter_linear, repeat_disable, hint_default_transparent; // -Z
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
	if (n.y > 0.75) {
		c = texture(t0, q.xz);
	} else if (n.y > -0.75) {
		if (abs(n.x) > abs(n.z)) {
			c = n.x > 0.0 ? texture(t1, q.zy) : texture(t2, q.zy);
		} else {
			c = n.z > 0.0 ? texture(t3, q.xy) : texture(t4, q.xy);
		}
	}
	ALBEDO = c.rgb;
	ALPHA = c.a;
	ROUGHNESS = 0.9;
}
