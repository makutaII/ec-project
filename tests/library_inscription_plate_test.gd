extends Node3D

# XX claude-library (новый файл)
## Проверка: таблички надписей (ATTN_22 I8): данные (plate в записи, проверка границ, готовые цвета, ключ картинки) и картинка таблички
## из SubViewport (плашка с рамкой и скруглением, цвет текста, прозрачные углы с цветом рамки), кэш, узел Decal с белым modulate.
## Запуск: tests/library_inscription_plate_test.tscn, F6 (нужен рендер, как у library_paint_inscriptions_test).
## Итог в Output: строки PASS/FAIL и «Library inscription plate: n/m».

var _ok := 0
var _all := 0


func _ready() -> void:
	_test_data()
	await _test_render()
	await _test_node()
	print("Library inscription plate: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _mk(plate := {}, color := Color.BLACK) -> Dictionary:
	return InscriptionData.make("ЕСТ 12345", "", 10.0, 1.5, 0.0, color, "Body", Vector3(0, 0, 0.5), Vector3(0, 0, 1), plate)


func _test_data() -> void:
	_check("sanitize_plate: не словарь это нет таблички; пустой словарь даёт табличку по умолчанию (белый фон, чёрная рамка 1 см, поля 3 см, радиус 2 см)",
		InscriptionData.sanitize_plate(null).is_empty() and InscriptionData.sanitize_plate("x").is_empty()
		and InscriptionData.sanitize_plate({}) == {"bg": "#ffffff", "frame": "#000000", "frame_mm": 10.0, "pad_cm": 3.0, "radius_cm": 2.0}
		and InscriptionData.DEFAULT_CAP_CM == 10.0)
	var nofill := InscriptionData.sanitize_plate({"bg": "", "frame": "#ff0000"})
	_check("табличка без фона: bg пустая строка (или none, transparent) означает «только рамка»; отсутствие bg это белый фон; plate_has_fill различает",
		nofill["bg"] == "" and InscriptionData.sanitize_plate({"bg": "none"})["bg"] == "" and InscriptionData.sanitize_plate({"bg": "Transparent"})["bg"] == ""
		and InscriptionData.sanitize_plate({"frame": "#ff0000"})["bg"] == "#ffffff" and not InscriptionData.plate_has_fill(nofill)
		and InscriptionData.plate_has_fill(InscriptionData.sanitize_plate({})) and not InscriptionData.plate_has_fill({}))
	_check("запись с табличкой без фона проходит повторную проверку (как после JSON), ключ картинки отличается от таблички с фоном",
		InscriptionData.sanitize_one(JSON.parse_string(JSON.stringify(_mk(nofill, Color.BLACK)))) == _mk(nofill, Color.BLACK)
		and InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, nofill, Color.BLACK) != InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, InscriptionData.sanitize_plate({"frame": "#ff0000"}), Color.BLACK))
	var wild := InscriptionData.sanitize_plate({"bg": "#ff0000", "frame": "мусор", "frame_mm": 999.0, "pad_cm": -5.0, "radius_cm": "строка"})
	_check("sanitize_plate: числа зажимаются (рамка не больше 50 мм, поля не меньше 0, не число даёт значение по умолчанию), плохой цвет даёт цвет по умолчанию",
		wild["bg"] == "#ff0000" and wild["frame"] == "#000000" and wild["frame_mm"] == InscriptionData.FRAME_MM_MAX and wild["pad_cm"] == 0.0 and wild["radius_cm"] == InscriptionData.DEFAULT_RADIUS_CM)
	var light := InscriptionData.plate_from_preset("light", 3.0, 1.5, 1.0)
	var dark := InscriptionData.plate_from_preset("dark", 2.0, 1.0, 0.5)
	_check("пресеты: белая (белый фон, чёрная рамка, чёрный текст), чёрная (чёрный фон, белая рамка, белый текст); неизвестный и пустой id дают {}",
		light["bg"] == "#ffffff" and light["frame"] == "#000000" and InscriptionData.preset_text_color("light") == Color.BLACK
		and dark["bg"] == "#000000" and dark["frame"] == "#ffffff" and dark["frame_mm"] == 2.0 and InscriptionData.preset_text_color("dark") == Color.WHITE
		and InscriptionData.plate_from_preset("", 3.0, 1.5, 1.0).is_empty() and InscriptionData.plate_from_preset("нет", 3.0, 1.5, 1.0).is_empty())
	_check("список пресетов для интерфейса: id и названия совпадают по числу, первый это «Нет»",
		InscriptionData.PLATE_PRESET_IDS.size() == InscriptionData.PLATE_PRESET_TITLES.size() and InscriptionData.PLATE_PRESET_IDS[0] == "")
	_check("«Свои цвета»: последний пункт списка с id custom; это не готовый набор (plate_from_preset даёт {})",
		InscriptionData.PLATE_PRESET_IDS[InscriptionData.PLATE_PRESET_IDS.size() - 1] == "custom" and InscriptionData.plate_from_preset("custom", 3.0, 1.5, 1.0).is_empty())
	_check("preset_for_colors: цвета набора дают его id (белая, чёрная), любые другие custom",
		InscriptionData.preset_for_colors(Color.WHITE, Color.BLACK, Color.BLACK) == "light" and InscriptionData.preset_for_colors(Color.BLACK, Color.WHITE, Color.WHITE) == "dark"
		and InscriptionData.preset_for_colors(Color.WHITE, Color.BLACK, Color.RED) == "custom" and InscriptionData.preset_for_colors(Color.BLUE, Color.WHITE, Color.WHITE) == "custom")
	_check("читаемость: чёрное на белом и белое на синем читается, светло-серое на белом и красное на красном нет",
		InscriptionData.legible(Color.WHITE, Color.BLACK) and InscriptionData.legible(Color(0.1, 0.2, 0.7), Color.WHITE)
		and not InscriptionData.legible(Color.WHITE, Color(0.85, 0.85, 0.85)) and not InscriptionData.legible(Color.RED, Color.RED))
	var custom := InscriptionData.sanitize_plate({"bg": "#2255aa", "frame": "#ffd400", "frame_mm": 4.0, "pad_cm": 2.0, "radius_cm": 1.5})
	var crec := _mk(custom, Color.WHITE)
	_check("свои цвета: запись хранит выбранные фон и рамку, цвет текста в color; набор не определяется (preset_of пусто), ключ картинки зависит от каждого цвета",
		crec["plate"]["bg"] == "#2255aa" and crec["plate"]["frame"] == "#ffd400" and crec["color"] == "#ffffff" and InscriptionData.preset_of(crec) == ""
		and InscriptionData.key(crec) != InscriptionData.key(_mk(InscriptionData.sanitize_plate({"bg": "#2255ab", "frame": "#ffd400", "frame_mm": 4.0, "pad_cm": 2.0, "radius_cm": 1.5}), Color.WHITE))
		and InscriptionData.sanitize_one(JSON.parse_string(JSON.stringify(crec))) == crec)
	var rec := _mk(light, InscriptionData.preset_text_color("light"))
	_check("make с табличкой: запись хранит plate и цвет текста; без таблички ключа plate нет",
		InscriptionData.has_plate(rec) and rec["plate"] == light and rec["color"] == "#000000" and not _mk().has("plate") and not InscriptionData.has_plate(_mk()))
	_check("запись с табличкой проходит повторную проверку без изменений (как после чтения из JSON)",
		InscriptionData.sanitize_one(JSON.parse_string(JSON.stringify(rec))) == rec and InscriptionData.sanitize(JSON.parse_string(JSON.stringify([rec]))).size() == 1)
	_check("preset_of: по цветам записи находит пресет; своя табличка и запись без таблички это пустая строка",
		InscriptionData.preset_of(rec) == "light" and InscriptionData.preset_of(_mk(dark, Color.WHITE)) == "dark"
		and InscriptionData.preset_of(_mk({"bg": "#123456"})) == "" and InscriptionData.preset_of(_mk()) == "")
	var img := InscriptionData.make_image("star", 40.0, 0.0, Color.WHITE, "Body", Vector3.ZERO, Vector3.UP)
	img["plate"] = light
	_check("у записи-картинки таблички нет: ключ plate отбрасывается проверкой", not InscriptionData.sanitize_one(img).has("plate") and not InscriptionData.has_plate(InscriptionData.sanitize_one(img)))
	var k_plain := InscriptionData.key_of("ЕСТ", "", 0.1, 1.5)
	var k_light := InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, light, Color.BLACK)
	_check("ключ картинки: без таблички прежний (старый кэш и тесты не меняются), с табличкой отличается; меняют ключ цвет текста, рамка, поля, радиус",
		k_plain == "ЕСТ||0.1000|1.50" and k_light != k_plain and k_light == InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, light, Color.BLACK)
		and k_light != InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, light, Color.RED)
		and k_light != InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, InscriptionData.plate_from_preset("light", 4.0, 1.5, 1.0), Color.BLACK)
		and k_light != InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, InscriptionData.plate_from_preset("light", 3.0, 2.5, 1.0), Color.BLACK)
		and k_light != InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, InscriptionData.plate_from_preset("light", 3.0, 1.5, 2.0), Color.BLACK))
	_check("InscriptionData.key(запись) совпадает с key_of по её полям (с табличкой и без)",
		InscriptionData.key(rec) == InscriptionData.key_of("ЕСТ 12345", "", 0.1, 1.5, light, Color.BLACK) and InscriptionData.key(_mk()) == InscriptionData.key_of("ЕСТ 12345", "", 0.1, 1.5))
	_check("без таблички цвет текста в ключ не входит (одна картинка на любой цвет, как раньше)",
		InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, {}, Color.RED) == InscriptionData.key_of("ЕСТ", "", 0.1, 1.5, {}, Color.BLUE))


func _pixel(d: Dictionary, x: int, y: int) -> Color:
	return (d["tex"] as ImageTexture).get_image().get_pixel(x, y)


## Сколько непрозрачных пикселей внутренней области (без рамки и полей) близко к цвету c
func _count_near(d: Dictionary, margin: int, c: Color) -> int:
	var im := (d["tex"] as ImageTexture).get_image()
	var n := 0
	for y in range(margin, int(d["h"]) - margin):
		for x in range(margin, int(d["w"]) - margin):
			var p := im.get_pixel(x, y)
			if p.a > 0.9 and absf(p.r - c.r) < 0.25 and absf(p.g - c.g) < 0.25 and absf(p.b - c.b) < 0.25:
				n += 1
	return n


func _test_render() -> void:
	var light := InscriptionData.plate_from_preset("light", 3.0, 1.5, 1.0)
	var dark := InscriptionData.plate_from_preset("dark", 3.0, 1.5, 1.0)
	var plain: Dictionary = await PaintInscriptions.render_text(self, "ЕСТ 12345", "", 0.1, 1.5)
	var d: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.1, 1.5, Color.BLACK, light)
	_check("табличка построена: текстура, размеры, признак plate; шире картинки того же текста без таблички (поля и рамка; по высоте не сравниваем: поля считаются от букв, а у обычной надписи в кадре высота строки шрифта)",
		not d.is_empty() and d["tex"] is ImageTexture and bool(d["plate"]) and int(d["w"]) > int(plain["w"]))
	var mpp := PaintInscriptions.meters_per_px(0.1, int(d["font_px"]))
	var frame_px := maxi(roundi(0.003 / mpp), 1)
	var w := int(d["w"])
	var h := int(d["h"])
	var corner := _pixel(d, 0, 0)
	_check("скруглённый угол прозрачный, но цвет рамки сохранён (мипы без тёмной каймы): альфа 0, цвет чёрный (рамка белой таблички)", corner.a < 0.05 and corner.r < 0.1 and corner.g < 0.1 and corner.b < 0.1)
	var top := _pixel(d, w / 2, 0)
	var field := _pixel(d, w / 2, frame_px + 2)
	_check("белая табличка: верх это чёрная рамка, под рамкой поле белое непрозрачное", top.a > 0.95 and top.r < 0.1 and field.a > 0.95 and field.r > 0.95 and field.g > 0.95 and field.b > 0.95)
	var margin := int(round((0.003 + 0.015) / mpp))
	_check("белая табличка: чёрные буквы внутри (не меньше 100 тёмных пикселей)", _count_near(d, margin, Color.BLACK) >= 100)
	var dk: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.1, 1.5, Color.WHITE, dark)
	var dtop := _pixel(dk, int(dk["w"]) / 2, 0)
	var dfield := _pixel(dk, int(dk["w"]) / 2, frame_px + 2)
	_check("чёрная табличка: верх это белая рамка, поле чёрное, белые буквы внутри",
		dtop.a > 0.95 and dtop.r > 0.95 and dfield.a > 0.95 and dfield.r < 0.1 and _count_near(dk, margin, Color.WHITE) >= 100)
	var dcorner := _pixel(dk, 0, 0)
	_check("чёрная табличка: прозрачный угол хранит белый цвет рамки (без тёмной каймы в мипах): альфа 0, цвет белый", dcorner.a < 0.05 and dcorner.r > 0.9 and dcorner.g > 0.9 and dcorner.b > 0.9)
	var blue: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.1, 1.5, Color.WHITE, InscriptionData.sanitize_plate({"bg": "#2255aa", "frame": "#ffd400"}))
	var bfield := _pixel(blue, int(blue["w"]) / 2, frame_px + 2)
	var btop := _pixel(blue, int(blue["w"]) / 2, 0)
	_check("свои цвета: синяя плашка с жёлтой рамкой (верх жёлтый, поле синее), белые буквы внутри",
		not blue.is_empty() and btop.a > 0.95 and absf(btop.r - 1.0) < 0.05 and absf(btop.g - 0.83) < 0.06 and btop.b < 0.1
		and absf(bfield.r - 0.133) < 0.05 and absf(bfield.g - 0.333) < 0.05 and absf(bfield.b - 0.667) < 0.05 and _count_near(blue, margin, Color.WHITE) >= 100)
	var flat: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.1, 1.5, Color.BLACK, InscriptionData.plate_from_preset("light", 0.0, 0.0, 0.0))
	var fc := _pixel(flat, 0, 0)
	_check("без рамки, полей и скругления: угол непрозрачный белый (плашка во весь кадр), картинка меньше, чем с рамкой и полями",
		not flat.is_empty() and fc.a > 0.95 and fc.r > 0.95 and int(flat["w"]) < w and int(flat["h"]) < h)
	var tall: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ\n12345", "", 0.1, 1.5, Color.BLACK, light)
	_check("две строки: табличка выше однострочной", not tall.is_empty() and int(tall["h"]) > h)
	_check("пустой текст и пустая табличка не строятся",
		(await PaintInscriptions.render_plate(self, "  ", "", 0.1, 1.5, Color.BLACK, light)).is_empty() and (await PaintInscriptions.render_plate(self, "ЕСТ", "", 0.1, 1.5, Color.BLACK, {})).is_empty())
	var huge: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.3, 0.5, Color.BLACK, InscriptionData.plate_from_preset("light", 50.0, 50.0, 30.0))
	_check("огромные поля и рамка не рвут размер картинки (картинка строится и не шире %d px с запасом на поля)" % (PaintInscriptions.MAX_TEX_W + 2 * PaintInscriptions.PLATE_MARGIN_MAX),
		not huge.is_empty() and int(huge["w"]) <= PaintInscriptions.MAX_TEX_W + 2 * PaintInscriptions.PLATE_MARGIN_MAX)
	# поля от букв: без фона и рамки картинка это сами буквы (используемый прямоугольник = весь кадр), с полями отступы со всех сторон равны
	var bare: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.1, 1.5, Color.BLACK, InscriptionData.sanitize_plate({"bg": "", "frame_mm": 0.0, "pad_cm": 0.0, "radius_cm": 0.0}))
	var bu := (bare["tex"] as ImageTexture).get_image().get_used_rect()
	_check("поля 0 и без рамки: буквы вплотную к краям картинки со всех сторон (сверху и снизу нет лишних полей строки шрифта)",
		not bare.is_empty() and bu.position.x <= 1 and bu.position.y <= 1 and int(bare["w"]) - bu.end.x <= 1 and int(bare["h"]) - bu.end.y <= 1)
	var padded: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.1, 1.5, Color.BLACK, InscriptionData.sanitize_plate({"bg": "", "frame_mm": 0.0, "pad_cm": 3.0, "radius_cm": 0.0}))
	var pu := (padded["tex"] as ImageTexture).get_image().get_used_rect()
	var ml := pu.position.x
	var mr := int(padded["w"]) - pu.end.x
	var mt := pu.position.y
	var mb := int(padded["h"]) - pu.end.y
	_check("поля 3 см: отступ от букв до края одинаков сверху, снизу, слева и справа (расхождение не больше 2 px) и равен 3 см в пикселях",
		absi(ml - mr) <= 2 and absi(mt - mb) <= 2 and absi(ml - mt) <= 2 and absi(ml - roundi(0.03 / mpp)) <= 2)
	# без фона: внутри прозрачно, рамка непрозрачна, буквы цветом текста
	var nf: Dictionary = await PaintInscriptions.render_plate(self, "ЕСТ 12345", "", 0.1, 1.5, Color.RED, InscriptionData.sanitize_plate({"bg": "", "frame": "#0000ff", "frame_mm": 10.0, "pad_cm": 2.0, "radius_cm": 2.0}))
	var nfi := (nf["tex"] as ImageTexture).get_image()
	var nf_frame_px := maxi(roundi(0.01 / mpp), 1)
	var inner := nfi.get_pixel(int(nf["w"]) / 2, nf_frame_px + 3)
	var ring := nfi.get_pixel(int(nf["w"]) / 2, 0)
	_check("табличка без фона: внутри рамки прозрачно (над и под буквами), рамка синяя непрозрачная, угол прозрачный",
		not nf.is_empty() and inner.a < 0.05 and ring.a > 0.95 and ring.b > 0.9 and ring.r < 0.1 and nfi.get_pixel(0, 0).a < 0.05)
	_check("табличка без фона: буквы красные (цвет текста), без каймы чужого цвета", _count_near(nf, int(round((0.01 + 0.02) / mpp)), Color.RED) >= 100)
	# кэш
	InscriptionApplier.clear_cache()
	var a1: Dictionary = await InscriptionApplier.image_for(self, "ЕСТ", "", 0.1, 1.5, light, Color.BLACK)
	var a2: Dictionary = await InscriptionApplier.image_for(self, "ЕСТ", "", 0.1, 1.5, light, Color.BLACK)
	var a3: Dictionary = await InscriptionApplier.image_for(self, "ЕСТ", "", 0.1, 1.5)
	_check("кэш: та же табличка даёт ту же текстуру, то же слово без таблички другую картинку с другим ключом",
		not a1.is_empty() and a1["tex"] == a2["tex"] and not a3.is_empty() and a3["tex"] != a1["tex"] and str(a3["key"]) != str(a1["key"]) and bool(a1["plate"]) and not a3.has("plate"))
	InscriptionApplier.clear_cache()


func _test_node() -> void:
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = BoxMesh.new()
	add_child(body)
	var light := InscriptionData.plate_from_preset("light", 3.0, 1.5, 1.0)
	var plated := _mk(light, Color.BLACK)
	var plain := _mk({}, Color8(51, 102, 230))
	InscriptionApplier.apply([body], [plated, plain])
	for i in 90:
		if InscriptionApplier.decals_of(body).size() == 2:
			break
		await get_tree().process_frame
	var d0 := InscriptionApplier.decal_of(body, 0)
	var d1 := InscriptionApplier.decal_of(body, 1)
	_check("узлы построены: у таблички modulate белый (цвета в картинке), у обычной надписи цвет записи",
		d0 != null and d1 != null and d0.modulate == Color.WHITE and d1.modulate.is_equal_approx(Color8(51, 102, 230)))
	_check("ширина узла таблички больше узла того же текста без таблички (поля и рамка)", d0 != null and d1 != null and d0.size.x > d1.size.x)
	var via := {"decals": [plated]}
	VariantApplier.apply([body], via)
	for i in 90:
		if InscriptionApplier.decals_of(body).size() == 1 and InscriptionApplier.decal_of(body, 0) != null and InscriptionApplier.decal_of(body, 0).modulate == Color.WHITE:
			break
		await get_tree().process_frame
	_check("через VariantApplier (путь игры): табличка строится, узел один", InscriptionApplier.decals_of(body).size() == 1 and InscriptionApplier.decal_of(body, 0).modulate == Color.WHITE)
	VariantApplier.clear([body])
	body.queue_free()
	await get_tree().process_frame


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
