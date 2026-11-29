// XX claude-library (новый файл)
// Накладка краски поверх материала модели (ATTN_22 §22.7.2.1, шаг C2.1): читает слой краски по UV2.
// Слой хранит цвет, умноженный на альфу (так складывается blend_mix в пустой буфер), и значения sRGB, потому что
// 2D рисует в sRGB: для ALBEDO их надо разделить на альфу и перевести в линейные. Прототип C2.0 это подтверждает:
// next_pass не мерцает, сдвиг по нормали не нужен.
shader_type spatial;
render_mode blend_mix, cull_back;

uniform sampler2D layer : filter_linear_mipmap, repeat_disable;
uniform bool premultiplied = true;
uniform bool srgb_decode = true;
uniform float rough : hint_range(0.0, 1.0) = 0.6;
uniform float metal : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D mask_tex : filter_linear, repeat_disable, hint_default_transparent;   // маска Library: A закрыта
uniform bool mask_show = false;
// Бикубическое (Catmull-Rom) чтение слоя там, где тексель крупнее пикселя экрана: билинейное размывает край на лишний тексель.
// Вдали (тексель мельче пикселя) остаётся билинейное с мипами
uniform bool cubic_filter = true;

vec4 layer_cubic(vec2 uv) {
	vec2 ts = vec2(textureSize(layer, 0));
	vec2 pos = uv * ts;
	vec2 c = floor(pos - 0.5) + 0.5;
	vec2 f = pos - c;
	vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
	vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
	vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
	vec2 w3 = f * f * (-0.5 + 0.5 * f);
	vec2 w12 = w1 + w2;
	vec2 t12 = (c + w2 / w12) / ts;
	vec2 t0 = (c - 1.0) / ts;
	vec2 t3 = (c + 2.0) / ts;
	vec4 r = textureLod(layer, vec2(t12.x, t0.y), 0.0) * (w12.x * w0.y)
		+ textureLod(layer, vec2(t0.x, t12.y), 0.0) * (w0.x * w12.y)
		+ textureLod(layer, vec2(t12.x, t12.y), 0.0) * (w12.x * w12.y)
		+ textureLod(layer, vec2(t3.x, t12.y), 0.0) * (w3.x * w12.y)
		+ textureLod(layer, vec2(t12.x, t3.y), 0.0) * (w12.x * w3.y);
	float wsum = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
	return r / wsum;
}

void fragment() {
	vec4 c = texture(layer, UV2);
	if (cubic_filter) {
		vec2 ts = vec2(textureSize(layer, 0));
		float foot = max(length(dFdx(UV2 * ts)), length(dFdy(UV2 * ts)));   // сколько текселей приходится на пиксель экрана
		float k = 1.0 - smoothstep(0.8, 1.2, foot);
		if (k > 0.0) {
			vec4 cc = layer_cubic(UV2);
			cc.a = clamp(cc.a, 0.0, 1.0);
			cc.rgb = clamp(cc.rgb, vec3(0.0), premultiplied ? vec3(cc.a) : vec3(1.0));   // кубическая выборка даёт выбросы за пределы
			c = mix(c, cc, k);
		}
	}
	vec3 col = c.rgb;
	if (premultiplied) {
		col = c.a > 0.0001 ? c.rgb / c.a : vec3(0.0);
	}
	if (srgb_decode) {
		col = pow(max(col, vec3(0.0)), vec3(2.2));
	}
	float a = c.a;
	if (mask_show) {
		// закрытые маской участки красноватым: краска туда не ложится
		float m = texture(mask_tex, UV2).a;
		col = mix(col, vec3(1.0, 0.1, 0.1), clamp(m * 0.9, 0.0, 1.0) * (1.0 - c.a * 0.5));
		a = max(c.a, m * 0.45);
	}
	ALBEDO = col;
	ALPHA = a;
	ROUGHNESS = rough;
	METALLIC = metal;
}
