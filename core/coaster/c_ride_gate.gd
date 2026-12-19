class_name C_RideGate extends Component

###########################
## Линия финиша / старта-финиша горок (ATTN_27 §27.8, шаг C9.2)
###########################
## Висит на траке. Сама ничего не опрашивает: RideSession в «Заезде» каждый кадр смотрит, на какие треки стоят тележки вагонов,
## и по RideGateLogic понимает, что вагон пересёк линию. Проезд линии = круг (RideRun.lap); laps кругов = финиш заезда,
## поэтому «Финиш» это линия с laps = 1, а «Старт и финиш» это та же линия с несколькими кругами. Время идёт по головному вагону.
## Вид: две стойки и полотнище в клетку над трассой, подпись. Строится в on_entity_ready в системе кривой трака (как цепь привода).
## Число кругов меняется в инфопанели (вкладка «Вид», секция «Линия финиша»), пишется в сейв и идёт в дубль (V).

## Кругов до финиша: 1 это обычный финиш
var laps := 1
## Подпись на полотнище
var title := "ФИНИШ"
## Линия взведена (RideSession; не пишется в сейв)
var armed := true

const POST_HALF_X := 2.0     # стойки по бокам оси трака (лоток шириной 3,2 внутри)
const POST_H := 3.6
const POST_W := 0.3
const BANNER_H := 0.7
const CHECKER_COLS := 16
const CHECKER_ROWS := 2

static var _tex: ImageTexture

var _fitting: Node3D
var _label: Label3D


func _ready() -> void:
	add_to_group(Coaster.GROUP_GATES)


func on_entity_ready() -> void:
	_build_fitting()


func _build_fitting() -> void:
	var path := get_comp(C_Path) as C_Path
	var vis := get_comp(C_TrackVisual) as C_TrackVisual
	if path == null or path.curve == null or vis == null or vis.instance == null:
		return
	var curve := path.curve
	var L := curve.get_baked_length()
	if L < 0.01:
		return
	var fr := TrackMeshBuilder.frame(curve, L * 0.5, L)
	var top := path.head_height()
	var root := Node3D.new()
	root.name = "RideGateFitting"
	root.transform = Transform3D(Basis(fr.r, fr.u, fr.r.cross(fr.u)), fr.p + fr.u * top)
	vis.instance.add_child(root)
	_fitting = root
	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.92, 0.92, 0.92)
	post_mat.roughness = 0.8
	var post := BoxMesh.new()
	post.size = Vector3(POST_W, POST_H, POST_W)
	post.material = post_mat
	for side in [-1.0, 1.0]:
		var mi := MeshInstance3D.new()
		mi.mesh = post
		mi.position = Vector3(side * POST_HALF_X, POST_H * 0.5, 0.0)
		root.add_child(mi)
	var banner := QuadMesh.new()
	banner.size = Vector2(POST_HALF_X * 2.0, BANNER_H)
	var bm := StandardMaterial3D.new()
	bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.albedo_texture = _checker()
	bm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	bm.cull_mode = BaseMaterial3D.CULL_DISABLED
	banner.material = bm
	var bi := MeshInstance3D.new()
	bi.mesh = banner
	bi.position = Vector3(0.0, POST_H - BANNER_H * 0.5, 0.0)
	# Полотнище поперёк хода: нормаль квада (Z) вдоль хода, ход это −Z трака; поворот не нужен, видно с обеих сторон
	root.add_child(bi)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.font_size = 48
	_label.pixel_size = 0.02
	_label.position = Vector3(0.0, POST_H + 0.9, 0.0)
	_label.text = _label_text()
	root.add_child(_label)


func _label_text() -> String:
	return title if laps <= 1 else "%s ×%d" % [title, laps]


static func _checker() -> ImageTexture:
	if _tex == null:
		var img := Image.create(CHECKER_COLS, CHECKER_ROWS, false, Image.FORMAT_RGB8)
		for y in CHECKER_ROWS:
			for x in CHECKER_COLS:
				img.set_pixel(x, y, Color.WHITE if (x + y) % 2 == 0 else Color(0.08, 0.08, 0.08))
		_tex = ImageTexture.create_from_image(img)
	return _tex


## Тележки вагонов стоят на этом траке (вызывает RideSession)
func occupied_by(cars: Array[C_RideCar]) -> bool:
	for c in cars:
		if is_instance_valid(c) and c.tracks_under().has(entity):
			return true
	return false


func set_laps(n: int) -> void:
	laps = clampi(n, 1, 10)
	if _label != null:
		_label.text = _label_text()


func get_info_sections() -> Array[InfoSection]:
	return [InfoSection.make("Линия финиша", [
		InfoSection.slider("Кругов до финиша", 1.0, 10.0, 1.0,
			func() -> float: return float(laps),
			func(v: float) -> void: set_laps(int(v))),
		InfoSection.note("Один круг это обычный финиш. Время идёт по головному вагону. Круг засчитывается, когда линию пересёк вагон; стоящий на линии на старте не считается.", &"info"),
	], &"settings")]


func save_data() -> Dictionary:
	return {"laps": laps, "title": title, "comp_path": get_script().resource_path,
		"comp_name": get_script().resource_path.get_file().get_basename()}


func load_data(data: Dictionary) -> void:
	title = str(data.get("title", title))
	set_laps(int(data.get("laps", laps)))


func on_clone_state_to(data: Dictionary) -> void:
	var t: Entity = data.target
	t.send_event("on_receive_ride_gate_state", {"gate_state": save_data()})


func on_receive_ride_gate_state(data: Dictionary) -> void:
	load_data(data.get("gate_state", {}))
