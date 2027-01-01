extends Node

# XX claude-car R2 (новый файл)
## Тест вкладки «Дорога» Track Studio и заготовок зон (ATTN_28, R2). Запуск: tests/road_panel_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) пресеты; 2) перевод профиля балласта в зону; 3) рабочая копия стиля не делит зоны с оригиналом; 4) вкладка: добавить, удалить, сдвинуть,
## править ширину, высоту, скос и материал; 5) проверка стиля с зонами; 6) вкладка в самой студии.

const ASPHALT_PATH := "res://data/roads/styles/asphalt.tres"
const ZONES_PATH := "res://data/roads/styles/asphalt_zones.tres"

var _fails := 0


## Заглушка студии: те же три метода, что у track_studio.gd
class FakeStudio extends Node:
	var style: TrackStyle
	var changes := 0
	var last_say := ""

	func get_style() -> TrackStyle:
		return style

	func set_field(key: String, value: Variant) -> void:
		style.set(key, value)
		changes += 1

	func say(text: String, _error := false) -> void:
		last_say = text


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _ready() -> void:
	print("== 1. Пресеты")
	for p in RoadPresets.PRESETS:
		var zs := RoadPresets.preset(p)
		check("пресет «%s»: зоны есть, полос по названию" % p, not zs.is_empty() and _lanes(zs) == (2 if p.begins_with("Двусторонняя") else 1))
	check("«Бордюр и тротуар справа»: четыре зоны", RoadPresets.preset("Бордюр и тротуар справа").size() == 4)
	check("«Тротуары с двух сторон»: пять зон, полоса по центру", RoadPresets.preset("Тротуары с двух сторон").size() == 5 and RoadPresets.preset("Тротуары с двух сторон")[2].kind == RoadZone.Kind.LANE)
	check("материал полосы шейдер с кромочными линиями", (RoadPresets.lane().material as ShaderMaterial).get_shader_parameter("edge_line_enabled") == true)
	check("материал бордюра обычный", RoadPresets.curb().material is StandardMaterial3D)
	check("каждый вызов даёт новые зоны", RoadPresets.preset("Одна полоса")[0] != RoadPresets.preset("Одна полоса")[0])
	check("подпись зоны", RoadPresets.zone_title(RoadPresets.curb()) == "Бордюр 0.3 × 0.45")

	print("== 2. Из профиля балласта")
	var ap := load(ASPHALT_PATH) as TrackStyle
	var conv := RoadPresets.from_profile(ap)
	check("asphalt.tres даёт одну зону-полосу шириной профиля, высотой 0.3", conv.size() == 1 and conv[0].kind == RoadZone.Kind.LANE and is_equal_approx(conv[0].width, 5.0) and is_equal_approx(conv[0].height, 0.3))
	check("материал и тайл балласта перенесены копией", conv[0].material != null and conv[0].material != ap.ballast_material and conv[0].uv_tile == ap.ballast_uv_tile)
	var empty := TrackStyle.new()
	empty.ballast_profile = PackedVector2Array()
	check("пустой профиль: нечего переводить", RoadPresets.from_profile(empty).is_empty())

	print("== 3. Рабочая копия")
	var orig := load(ZONES_PATH) as TrackStyle
	var copy := TrackStyleIO.working_copy(orig)
	copy.road_zones[1].width = 9.0
	(copy.road_zones[1].material as ShaderMaterial).set_shader_parameter("edge_line_enabled", false)
	check("правка копии не меняет ширину оригинала", is_equal_approx(orig.road_zones[1].width, 5.0))
	check("и материал оригинала", (orig.road_zones[1].material as ShaderMaterial).get_shader_parameter("edge_line_enabled") == true)

	print("== 4. Вкладка")
	var fs := FakeStudio.new()
	fs.style = TrackStyleIO.working_copy(load(ASPHALT_PATH) as TrackStyle)
	fs.style.road_zones.clear()   # у самого asphalt зоны теперь есть, а проверяется пустой список
	add_child(fs)
	var panel := RoadPanel.new()
	add_child(panel)
	panel.setup(fs)
	check("зон нет, редактор скрыт", fs.style.road_zones.is_empty() and panel.selected_index() == -1)
	panel.convert_from_profile()
	check("перевод профиля: одна зона и выбрана", fs.style.road_zones.size() == 1 and panel.selected_index() == 0 and fs.changes >= 1)
	panel.apply_preset("Бордюр и тротуар справа")
	check("пресет заменил зоны: четыре", fs.style.road_zones.size() == 4 and fs.style.has_road_zones())
	panel.select(1)
	panel._on_width(6.0)
	panel._on_height(0.35)
	panel._on_bevel(0.0)
	check("ширина и высота выбранной зоны (полосы)", is_equal_approx(fs.style.road_zones[1].width, 6.0) and is_equal_approx(fs.style.road_zones[1].height, 0.35) and is_equal_approx(fs.style.head_height(), 0.35))
	panel.move_selected(1)
	check("сдвиг вправо: полоса стала третьей", fs.style.road_zones[2].kind == RoadZone.Kind.LANE and panel.selected_index() == 2)
	panel.move_selected(-1)
	panel.add_zone(RoadZone.Kind.SHOULDER)
	check("добавлена обочина после выбранной", fs.style.road_zones.size() == 5 and fs.style.road_zones[2].kind == RoadZone.Kind.SHOULDER)
	panel.remove_selected()
	check("удалена обочина", fs.style.road_zones.size() == 4 and _lanes(fs.style.road_zones) == 1)
	panel.select(1)
	panel._on_mat_type(1)
	check("материал полосы переключён на обычный", fs.style.road_zones[1].material is StandardMaterial3D)
	panel._on_plain_color(Color(0.3, 0.3, 0.3))
	panel._on_plain_rough(0.5)
	var sm := fs.style.road_zones[1].material as StandardMaterial3D
	check("цвет и шероховатость обычного материала", sm.albedo_color.is_equal_approx(Color(0.3, 0.3, 0.3)) and is_equal_approx(sm.roughness, 0.5))
	panel._on_mat_type(0)
	panel._on_shader_param(true, "line_enabled")
	panel._on_shader_param(false, "edge_line_left")
	var shm := fs.style.road_zones[1].material as ShaderMaterial
	check("параметры шейдера полосы", shm != null and shm.get_shader_parameter("line_enabled") == true and shm.get_shader_parameter("edge_line_left") == false)
	panel._on_tile(0.0)
	panel.clear_zones()
	check("убрать зоны: профиль балласта снова основной", not fs.style.has_road_zones())
	check("правки шли через студию", fs.changes >= 8)

	print("== 5. Проверка стиля с зонами")
	var vs := TrackStyleIO.working_copy(load(ZONES_PATH) as TrackStyle)
	check("стиль с зонами собирается", TrackStyleValidator.can_build(vs))
	var errs := 0
	for it in TrackStyleValidator.validate(vs):
		if it["level"] == TrackStyleValidator.Level.ERROR:
			errs += 1
	check("у asphalt_zones нет ошибок проверки", errs == 0)
	vs.road_zones[1].width = 0.0
	var bad := 0
	for it in TrackStyleValidator.validate(vs):
		if it["level"] == TrackStyleValidator.Level.ERROR:
			bad += 1
	check("нулевая ширина зоны это ошибка", bad >= 1)
	var nolane := TrackStyle.new()
	nolane.rail_enabled = false
	nolane.road_zones = [RoadPresets.curb()]
	var warns := 0
	for it in TrackStyleValidator.validate(nolane):
		if it["level"] == TrackStyleValidator.Level.WARN and String(it["text"]).contains("Нет зоны-полосы"):
			warns += 1
	check("без полосы предупреждение", warns == 1)

	print("== 6. Вкладка в студии")
	var studio_scene := load("res://core/library/track_studio/track_studio.tscn") as PackedScene
	var st := studio_scene.instantiate()
	add_child(st)
	await get_tree().process_frame
	var found := false
	for n in st.find_children("*", "RoadPanel", true, false):
		found = true
	check("в Track Studio есть вкладка «Дорога»", found)
	st.queue_free()

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)


func _lanes(zs: Array) -> int:
	var n := 0
	for z in zs:
		if z.kind == RoadZone.Kind.LANE:
			n += 1
	return n
