class_name C_RideDrive extends Component

###########################
## Привод трака горок: цепной подъёмник и колёсный бустер (ATTN_27 §27.6, шаг C7.1)
###########################
## Висит на траке. Сам ничего не считает каждый кадр: параметры читает C_Chassis вагона через C_RideDrive.sample().
## Режимы:
##  chain: Chain Lift Hill. Тянет вагон к скорости цепи target_speed ускорением не больше accel_max; вагон быстрее цепи
##         не тормозит (ускорение 0); собачка не даёт откатиться назад (скорость вдоль привода не ниже 0);
##  boost: Tire Booster. Колёса разгоняют вагон до target_speed; собачки нет, встречный вагон тормозится и выталкивается
##         (бустер, развёрнутый на 180°, это тормоз).
## Привод действует на всё, что стоит на этом траке (вся кривая). Направление direction относительно кривой трака:
## +1 к концу кривой, −1 к началу. Разворот трака на 180° (Q/E) разворачивает и привод.
## Параметры приходят из RideDriveSetting (.tres объекта), в сейв не пишутся.
## Кэш: тележка запоминает привод своего трака (BogieData.drive_track, BogieData.drive), get_comp идёт один раз на смену трака.
## Визуал (шаг C7.2): компонент владеет своими нодами (RideDriveFitting в instance визуала трака, как у упора).
##  chain: лента цепи вдоль кривой (в кожухе), звенья рисует шейдер data/coaster/shaders/ride_chain.gdshader, ход привязан к
##         скорости цепи и направлению привода, скрипт ничего не считает;
##  boost: две пары резиновых колёс (по бокам оси, ободом внутрь) на 30% и 70% длины, крутятся в _process со скоростью обода target / R.
## Размеры в константах ниже (единицы модели): правятся по ощущению в редакторе, если вагон цепляет колёса или цепь.

const MODE_CHAIN := &"chain"
const MODE_BOOST := &"boost"

const CHAIN_SHADER := "res://data/coaster/shaders/ride_chain.gdshader"
## Цепь: половина ширины ленты, подъём над дном лотка, шаг звеньев; кожух шире и ниже
const CHAIN_HALF_W := 0.30
const CHAIN_LIFT := 0.08
const CHAIN_PITCH := 0.5
const HOUSING_HALF_W := 0.42
const HOUSING_LIFT := 0.04
## Шаг сечений ленты вдоль кривой (на дугах лента следует кривой с этим шагом)
const RIBBON_STEP := 0.5
## Колесо бустера (вертикальная ось): радиус, высота обода, смещение центра от оси трака и над дном лотка. Зазор между ободами
## 2·(WHEEL_X − WHEEL_R) = 0,3 это плавник под вагоном. Верх колеса над дном WHEEL_LIFT + WHEEL_H/2 = 0,45
const WHEEL_R := 0.35
const WHEEL_H := 0.4
const WHEEL_X := 0.5
const WHEEL_LIFT := 0.25
## Где стоят пары колёс, доли длины кривой
const WHEEL_SPOTS := [0.3, 0.7]

var mode: StringName = MODE_CHAIN
var direction := 1.0
## Целевая скорость цепи или колёс, ю/с
var target_speed := 3.5
## Предел ускорения, ю/с². Должен быть больше, чем тянет уклон: G · grade_k · sin(θ) (при grade_k 2 и 15° около 5, при 35° около 11)
var accel_max := 12.0
## Жёсткость разгона, 1/с: ускорение = gain · (target − u). Под нагрузкой скорость чуть ниже цели на (уклон + трение) / gain.
## Цепь жёсткая (20), колёса бустера мягче (6)
var gain := 20.0


## Колёса бустера: {node: Node3D, omega: рад/с вокруг «верха» трака}
var _wheels: Array[Dictionary] = []


func _ready() -> void:
	set_process(false)   # _process нужен только бустеру с колёсами


func has_pawl() -> bool:
	return mode == MODE_CHAIN


## Привод под тележками вагона. Возвращает Vector3:
##  x: ускорение вагона в знаке current_speed (ю/с², на единицу массы), сумма по тележкам на приводах, делённая на число тележек;
##  y: знак собачки (RideDriveMath.sign_to_chassis) или 0, если собачки нет;
##  z: 1, если хоть одна тележка стоит на приводе, иначе 0.
static func sample(bogie_comp: C_Bogie, speed: float) -> Vector3:
	var out := Vector3.ZERO
	if bogie_comp == null:
		return out
	var n := bogie_comp.bogies_data.size()
	if n == 0:
		return out
	for b in bogie_comp.bogies_data:
		var track: Entity = b.current_track
		if not is_instance_valid(track):
			continue
		if b.drive_track != track:   # смена трака: один поиск компонента, дальше кэш
			b.drive_track = track
			b.drive = track.get_comp(C_RideDrive)
		var d := b.drive as C_RideDrive
		if d == null:
			continue
		var sgn := RideDriveMath.sign_to_chassis(d.direction, bogie_comp.dir_of(b))
		out.x += RideDriveMath.accel(speed * sgn, d.target_speed, d.gain, d.accel_max) * sgn / float(n)
		if d.has_pawl():
			out.y = sgn
		out.z = 1.0
	return out


# ==========================================
# Визуал: цепь и колёса
# ==========================================

## Путь и визуал трака готовы к on_entity_ready (кривая у C_Path, ноды у C_StyleVisual). Ноды кладём в instance визуала, как упор
func on_entity_ready() -> void:
	var path := get_comp(C_Path) as C_Path
	var vis := get_comp(C_TrackVisual) as C_TrackVisual
	if path == null or path.curve == null or vis == null or vis.instance == null:
		return
	var curve := path.curve
	var L := curve.get_baked_length()
	if L < 0.01:
		return
	var root := Node3D.new()
	root.name = "RideDriveFitting"
	vis.instance.add_child(root)
	var top := path.head_height()   # дно лотка (поверхность катания)
	if mode == MODE_BOOST:
		_build_wheels(root, curve, L, top)
	else:
		_build_chain(root, curve, L, top)


func _process(delta: float) -> void:
	for w in _wheels:
		var node := w["node"] as Node3D
		if is_instance_valid(node):
			node.rotate_object_local(Vector3.UP, float(w["omega"]) * delta)


## Лента цепи в кожухе. Кожух: тёмная полоса пошире и пониже, цепь: полоса с шейдером звеньев
func _build_chain(root: Node3D, curve: Curve3D, L: float, top: float) -> void:
	var n := RideDriveMath.ribbon_steps(L, RIBBON_STEP)
	var housing_mat := StandardMaterial3D.new()
	housing_mat.albedo_color = Color(0.16, 0.14, 0.13)
	housing_mat.roughness = 0.9
	housing_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var chain_mat: Material
	var sh := load(CHAIN_SHADER) as Shader
	if sh != null:
		var sm := ShaderMaterial.new()
		sm.shader = sh
		sm.set_shader_parameter("speed", target_speed * direction)   # + к концу кривой, как рост UV.y
		sm.set_shader_parameter("pitch", CHAIN_PITCH)
		chain_mat = sm
	else:
		push_warning("C_RideDrive: нет шейдера цепи %s, цепь без анимации" % CHAIN_SHADER)
		var fm := StandardMaterial3D.new()
		fm.albedo_color = Color(0.46, 0.47, 0.52)
		fm.cull_mode = BaseMaterial3D.CULL_DISABLED
		chain_mat = fm
	var am := ArrayMesh.new()
	_add_ribbon(am, curve, L, n, top + HOUSING_LIFT, HOUSING_HALF_W)
	am.surface_set_material(0, housing_mat)
	_add_ribbon(am, curve, L, n, top + CHAIN_LIFT, CHAIN_HALF_W)
	am.surface_set_material(1, chain_mat)
	var mi := MeshInstance3D.new()
	mi.name = "Chain"
	mi.mesh = am
	root.add_child(mi)


## Одна поверхность: лента шириной 2·half_w на высоте lift над origin вдоль кривой. UV.x поперёк 0..1, UV.y расстояние вдоль, ю
func _add_ribbon(am: ArrayMesh, curve: Curve3D, L: float, n: int, lift: float, half_w: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var left: Array[Vector3] = []
	var right: Array[Vector3] = []
	var ups: Array[Vector3] = []
	var dist: Array[float] = []
	for i in n:
		var s := L * float(i) / float(n - 1)
		var fr := TrackMeshBuilder.frame(curve, s, L)   # репер с учётом крена
		left.append(fr.p - fr.r * half_w + fr.u * lift)
		right.append(fr.p + fr.r * half_w + fr.u * lift)
		ups.append(fr.u)
		dist.append(s)
	for i in n - 1:
		var j := i + 1
		_vert(st, left[i], ups[i], Vector2(0.0, dist[i]))
		_vert(st, right[i], ups[i], Vector2(1.0, dist[i]))
		_vert(st, left[j], ups[j], Vector2(0.0, dist[j]))
		_vert(st, right[i], ups[i], Vector2(1.0, dist[i]))
		_vert(st, right[j], ups[j], Vector2(1.0, dist[j]))
		_vert(st, left[j], ups[j], Vector2(0.0, dist[j]))
	st.commit(am)


func _vert(st: SurfaceTool, p: Vector3, nrm: Vector3, uv: Vector2) -> void:
	st.set_normal(nrm)
	st.set_uv(uv)
	st.add_vertex(p)


## Две пары колёс по бокам оси трака. Обод прижат внутрь, на верхней грани метка, чтобы вращение было видно
func _build_wheels(root: Node3D, curve: Curve3D, L: float, top: float) -> void:
	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color(0.09, 0.09, 0.10)
	rubber.roughness = 0.95
	var mark := StandardMaterial3D.new()
	mark.albedo_color = Color(0.9, 0.78, 0.2)
	mark.roughness = 0.7
	var cyl := CylinderMesh.new()
	cyl.top_radius = WHEEL_R
	cyl.bottom_radius = WHEEL_R
	cyl.height = WHEEL_H
	cyl.radial_segments = 20
	cyl.rings = 1
	cyl.material = rubber
	var bar := BoxMesh.new()
	bar.size = Vector3(WHEEL_R * 1.5, 0.04, 0.08)
	bar.material = mark
	for spot in WHEEL_SPOTS:
		var fr := TrackMeshBuilder.frame(curve, L * float(spot), L)
		var bas := Basis(fr.r, fr.u, fr.r.cross(fr.u))
		for side in [-1.0, 1.0]:
			var node := Node3D.new()
			node.name = "BoostWheel"
			node.transform = Transform3D(bas, fr.p + fr.r * (side * WHEEL_X) + fr.u * (top + WHEEL_LIFT))
			var rim := MeshInstance3D.new()
			rim.mesh = cyl
			node.add_child(rim)
			var stripe := MeshInstance3D.new()
			stripe.mesh = bar
			stripe.position = Vector3(0.0, WHEEL_H * 0.5 + 0.005, 0.0)
			node.add_child(stripe)
			root.add_child(node)
			_wheels.append({"node": node, "omega": RideDriveMath.wheel_omega(target_speed, direction, WHEEL_R, side)})
	set_process(not _wheels.is_empty())
