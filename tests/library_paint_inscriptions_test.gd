extends Node3D

# XX claude-library (новый файл)
## Проверка: надписи узлами Decal (ATTN_22 §22.7.2.1, этапы D1 и D2): PaintInscriptions (кегль по чёткости и высоте буквы, шрифты,
## картинка текста из SubViewport без обработки пикселей, многострочный текст, постановка узла Decal с нужной ориентацией,
## выбор по точке, перестановка, перекраска, снятие, затухание по расстоянию).
## Запуск: открыть tests/library_paint_inscriptions_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL и «Library paint inscriptions: n/m».

var _ok := 0
var _all := 0


func _ready() -> void:
	_test_math()
	_test_fonts()
	await _test_render()
	_test_nodes()
	print("Library paint inscriptions: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _test_math() -> void:
	var small := PaintInscriptions.plan_font_px(0.1, 1.5, 300.0)
	var big := PaintInscriptions.plan_font_px(0.3, 1.5, 300.0)
	_check("кегль по чёткости: знак 10 см при 1.5 мм/px около 93 px, 30 см упирается в 256 px (%d и %d)" % [small, big], small >= 90 and small <= 95 and big == PaintInscriptions.MAX_FONT_PX)
	_check("кегль: очень длинная строка ограничена шириной картинки (не меньше 16 px), короткая крупная буква не выходит за 256",
		PaintInscriptions.plan_font_px(0.3, 1.5, 100000.0) == PaintInscriptions.MIN_FONT_PX and PaintInscriptions.plan_font_px(3.0, 0.5, 300.0) == PaintInscriptions.MAX_FONT_PX
		and PaintInscriptions.plan_font_px(0.3, 1.5, 4000.0) < big)
	var mpp := PaintInscriptions.meters_per_px(0.3, 256)
	_check("пиксель надписи при букве 30 см и кегле 256 px около 1.6 мм (%.2f мм)" % (mpp * 1000.0), absf(mpp * 1000.0 - 1.64) < 0.05)
	var s1 := PaintInscriptions.world_size(1000, 200, 100, 0.3, 1.0)
	var s2 := PaintInscriptions.world_size(1000, 200, 100, 0.3, 2.0)
	_check("размер в мире: масштаб модели 2 даёт вдвое больше, пропорции картинки сохранены (%.3f x %.3f)" % [s1.x, s1.y],
		absf(s2.x - 2.0 * s1.x) < 0.0001 and absf(s1.x / s1.y - 5.0) < 0.0001)
	_check("лимит кластерных элементов читается из настроек проекта и положителен (%d)" % PaintInscriptions.cluster_limit(), PaintInscriptions.cluster_limit() > 0)


func _test_fonts() -> void:
	var ids := PaintInscriptions.font_ids()
	_check("шрифты: встроенные стандартный, Play, Play Bold идут первыми с названиями", ids.size() >= 3 and ids[0] == "" and ids[1] == "play" and ids[2] == "play_bold"
		and PaintInscriptions.font_title("play") == "Play" and PaintInscriptions.font_title("f:Arial Narrow.ttf") == "Arial Narrow")
	_check("шрифт Play загружается, неизвестный шрифт и файл вне папок дают стандартный",
		PaintInscriptions.font_for("play") != null and PaintInscriptions.font_for("play") != ThemeDB.fallback_font
		and PaintInscriptions.font_for("nope") == ThemeDB.fallback_font and PaintInscriptions.font_for("f:нет_такого.ttf") == ThemeDB.fallback_font)


func _test_render() -> void:
	var d: Dictionary = await PaintInscriptions.render_text(self, "ЕСТ 12345", "", 0.3, 1.5)
	_check("картинка текста построена: текстура, размеры, кегль, параметры", not d.is_empty() and d["tex"] is ImageTexture and int(d["w"]) > 0 and int(d["h"]) > 0
		and int(d["font_px"]) >= PaintInscriptions.MIN_FONT_PX and is_equal_approx(float(d["cap_m"]), 0.3))
	if d.is_empty():
		return
	var img: Image = (d["tex"] as ImageTexture).get_image()
	var solid := 0
	var all_white := true
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a > 0.5:
				solid += 1
			if c.r < 0.99 or c.g < 0.99 or c.b < 0.99:
				all_white = false
	_check("в картинке есть буквы (%d непрозрачных px), фон прозрачный, весь рисунок белый (в мипах нет тёмной каймы)" % solid, solid > 100 and img.get_pixel(0, 0).a < 0.05 and all_white)
	_check("размер текстуры совпадает с размером картинки (%dx%d)" % [int(d["w"]), int(d["h"])], (d["tex"] as ImageTexture).get_width() == int(d["w"]) and (d["tex"] as ImageTexture).get_height() == int(d["h"]))
	var two: Dictionary = await PaintInscriptions.render_text(self, "ЕСТ\n12345", "", 0.3, 1.5)
	_check("две строки: картинка выше однострочной (%d и %d px)" % [int(two.get("h", 0)), int(d["h"])], not two.is_empty() and int(two["h"]) > int(d["h"]) * 1.6)
	var play: Dictionary = await PaintInscriptions.render_text(self, "ЕСТ 12345", "play", 0.3, 1.5)
	_check("другой шрифт строится (Play, %d x %d px)" % [int(play.get("w", 0)), int(play.get("h", 0))], not play.is_empty() and (int(play["w"]) != int(d["w"]) or int(play["h"]) != int(d["h"])))
	var low: Dictionary = await PaintInscriptions.render_text(self, "ЕСТ 12345", "", 0.1, 1.5)
	_check("знак 10 см строится мельче знака 30 см при той же чёткости (%d и %d px)" % [int(low.get("font_px", 0)), int(d["font_px"])], not low.is_empty() and int(low["font_px"]) < int(d["font_px"]))
	_check("пустой текст не строится", (await PaintInscriptions.render_text(self, "   ")).is_empty())


func _test_nodes() -> void:
	var node := PaintInscriptions.new()
	add_child(node)
	var tex := PaintDecals.texture("cross")
	var d := node.place(Vector3(1, 2, 3), Vector3(0, 0, 1), Vector3(1, 0, 0), tex, Vector2(2.0, 0.5), Color(1, 0, 0))
	var b := d.global_transform.basis
	_check("надпись на поверхности с нормалью +Z: ось Y декали это нормаль, X вдоль строки", b.y.is_equal_approx(Vector3(0, 0, 1)) and b.x.is_equal_approx(Vector3(1, 0, 0)))
	_check("«вверх» картинки это +Y мира (читается снаружи, не зеркально)", (-b.z).is_equal_approx(Vector3.UP))
	_check("позиция и размер: центр (1, 2, 3), ширина 2, высота 0.5, глубина в пределах", d.global_position.is_equal_approx(Vector3(1, 2, 3)) and is_equal_approx(d.size.x, 2.0) and is_equal_approx(d.size.z, 0.5)
		and d.size.y >= PaintInscriptions.DEPTH_MIN and d.size.y <= PaintInscriptions.DEPTH_MAX)
	_check("цвет букв это modulate декали, затухание по расстоянию включено (%.0f, %.0f м)" % [d.distance_fade_begin, d.distance_fade_length], d.modulate.is_equal_approx(Color(1, 0, 0)) and d.distance_fade_enabled
		and is_equal_approx(d.distance_fade_begin, PaintInscriptions.FADE_BEGIN))
	var tilted := node.place(Vector3(10, 0, 0), Vector3(0, 0, 1), Vector3(1, 0, 1), tex, Vector2(1, 1), Color.WHITE)
	_check("направление строки с составляющей вдоль нормали проецируется в касательную плоскость (ось X перпендикулярна нормали)", absf(tilted.global_transform.basis.x.dot(Vector3(0, 0, 1))) < 0.0001)

	# выбор по точке, рамка
	_check("pick: точка внутри первой надписи даёт 0, внутри второй 1, снаружи -1", node.pick(Vector3(1.5, 2.1, 3.0)) == 0 and node.pick(Vector3(10.2, 0.1, 0.0)) == 1 and node.pick(Vector3(5, 5, 5)) == -1)
	_check("pick: вне глубины коробки (далеко от поверхности) -1", node.pick(Vector3(1.0, 2.0, 5.0)) == -1)
	node.select(0)
	_check("выбор: рамка видна, размер чуть больше надписи, место то же", node.selected == 0 and node._frame != null and node._frame.visible and node._frame.size.x > d.size.x and node._frame.global_position.is_equal_approx(d.global_position))
	node.select(5)
	_check("выбор несуществующей надписи снимает выбор и прячет рамку", node.selected == -1 and not node._frame.visible)

	# перекраска, перестановка
	node.select(0)
	node.restyle(0, tex, Vector2(4.0, 1.0), Color(0, 1, 0))
	_check("restyle: размер, цвет и рамка следуют за надписью", is_equal_approx(d.size.x, 4.0) and d.modulate.is_equal_approx(Color(0, 1, 0)) and is_equal_approx(node._frame.size.x, 4.0 * PaintInscriptions.FRAME_SCALE))
	node.reorient(0, Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, 1))
	_check("reorient: место и нормаль новые, рамка переехала вместе", d.global_position.is_equal_approx(Vector3.ZERO) and d.global_transform.basis.y.is_equal_approx(Vector3(1, 0, 0)) and node._frame.global_position.is_equal_approx(Vector3.ZERO))

	# снятие
	node.select(1)
	var removed := node.remove(0)
	_check("remove: у оставшейся надписи индекс сдвинулся, выбор остался на ней", removed and node.count() == 1 and node.selected == 0)
	_check("remove выбранной снимает выбор и прячет рамку, remove вне диапазона ложь", node.remove(0) and node.selected == -1 and not node._frame.visible and node.count() == 0 and not node.remove(0) and not node.remove_last())
	node.place(Vector3.ZERO, Vector3.UP, Vector3.RIGHT, tex, Vector2(1, 1), Color.WHITE)
	node.place(Vector3.ZERO, Vector3.UP, Vector3.RIGHT, tex, Vector2(1, 1), Color.WHITE)
	var two := node.count() == 2
	node.clear()
	_check("clear: все надписи сняты, выбор снят", two and node.count() == 0 and node.selected == -1)
	node.queue_free()


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
