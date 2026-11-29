shader_type spatial;
render_mode cull_disabled;

// Цепь подъёмника горок (ATTN_27 §27.6, шаг C7.2). Лента вдоль кривой трака: UV.x поперёк (0..1), UV.y расстояние вдоль кривой в ю.
// Звенья это полосы с шагом pitch, ход привязан к скорости цепи: ничего не считается скриптом, сдвиг идёт от TIME.
// speed: ю/с вдоль +UV.y (к концу кривой), со знаком направления привода.

uniform float speed = 3.5;
uniform float pitch = 0.5;
uniform vec3 steel : source_color = vec3(0.46, 0.47, 0.52);
uniform vec3 dark : source_color = vec3(0.10, 0.10, 0.12);

void fragment() {
	float p = fract((UV.y - TIME * speed) / pitch);
	float link = smoothstep(0.12, 0.2, p) * (1.0 - smoothstep(0.88, 0.96, p));
	float edge = smoothstep(0.0, 0.18, UV.x) * (1.0 - smoothstep(0.82, 1.0, UV.x));
	float k = link * edge;
	ALBEDO = mix(dark, steel, k);
	METALLIC = 0.6 * k;
	ROUGHNESS = mix(0.9, 0.45, k);
}
