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
// Резкий край при увеличении: слой хранит край шириной в тексель (значение альфы = доля покрытия), билинейное чтение
// размазывает его на несколько пикселей экрана. Если рядом с точкой в слое есть резкий перепад альфы, край берётся как контур
// 0.5 интерполированной альфы с шириной в один пиксель экрана. Мягкие мазки (аэрограф, мягкая кисть) перепада не имеют и не меняются.
// Вдали (тексель мельче пикселя экрана) остаётся обычное чтение с мипами
uniform bool crisp_edges = false;   // экспериментально, по умолчанию выключено: включать на материале накладки для проверки

float crisp_alpha(vec2 uv, float a) {
	ivec2 size = textureSize(layer, 0);
	vec2 ts = vec2(size);
	float foot = max(length(dFdx(uv * ts)), length(dFdy(uv * ts)));   // сколько текселей приходится на пиксель экрана
	float k = 1.0 - smoothstep(0.8, 1.2, foot);
	float w = max(fwidth(a), 0.02);   // производные считаем до ветвления
	if (k <= 0.0) {
		return a;
	}
	ivec2 n = clamp(ivec2(floor(uv * ts)), ivec2(1), size - ivec2(2));
	float lo = 1.0;
	float hi = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			float t = texelFetch(layer, n + ivec2(i, j), 0).a;
			lo = min(lo, t);
			hi = max(hi, t);
		}
	}
	float s = smoothstep(0.4, 0.7, hi - lo) * k;
	return mix(a, smoothstep(0.5 - w, 0.5 + w, a), s);
}

void fragment() {
	vec4 c = texture(layer, UV2);
	float ca = crisp_edges ? crisp_alpha(UV2, c.a) : c.a;
	vec3 col = c.rgb;
	if (premultiplied) {
		col = c.a > 0.0001 ? c.rgb / c.a : vec3(0.0);
	}
	if (srgb_decode) {
		col = pow(max(col, vec3(0.0)), vec3(2.2));
	}
	float a = ca;
	if (mask_show) {
		// закрытые маской участки красноватым: краска туда не ложится
		float m = texture(mask_tex, UV2).a;
		col = mix(col, vec3(1.0, 0.1, 0.1), clamp(m * 0.9, 0.0, 1.0) * (1.0 - c.a * 0.5));
		a = max(ca, m * 0.45);
	}
	ALBEDO = col;
	ALPHA = a;
	ROUGHNESS = rough;
	METALLIC = metal;
}
