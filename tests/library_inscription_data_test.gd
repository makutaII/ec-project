extends Node

# XX claude-library (новый файл)
## Проверка: запись надписи исполнения (InscriptionData, ATTN_22 §22.7.2.1, этап D3a) и её хранение в ModelVariant.decals.
## Без рендера. Запуск: открыть tests/library_inscription_data_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL и «Library inscription data: n/m».

var _ok := 0
var _all := 0


func _ready() -> void:
	var rec := InscriptionData.make("ЕСТ 12345", "play", 30.0, 1.5, 90.0, Color(1, 0, 0), "Wagon_Body", Vector3(1.8, 0.5, -2.0), Vector3(2, 0, 0))
	_check("make: запись текста с полями и нормированной нормалью", not rec.is_empty() and rec["type"] == "text" and rec["text"] == "ЕСТ 12345" and rec["font"] == "play" and rec["mesh"] == "Wagon_Body"
		and is_equal_approx(float(rec["cap_cm"]), 30.0) and is_equal_approx(float(rec["angle"]), 90.0) and rec["color"] == "#ff0000" and InscriptionData.normal_of(rec).is_equal_approx(Vector3(1, 0, 0)))
	_check("pos_of и color_of читают запись обратно", InscriptionData.pos_of(rec).is_equal_approx(Vector3(1.8, 0.5, -2.0)) and InscriptionData.color_of(rec).is_equal_approx(Color(1, 0, 0)))
	_check("запись переживает JSON: разбор даёт ту же запись (после проверки)", _same(InscriptionData.sanitize_one(JSON.parse_string(JSON.stringify(rec))), rec))
	_check("ключ картинки не зависит от места, поворота и цвета", InscriptionData.key(rec) == InscriptionData.key(InscriptionData.make("ЕСТ 12345", "play", 30.0, 1.5, 0.0, Color.WHITE, "x", Vector3.ZERO, Vector3.UP))
		and InscriptionData.key(rec) != InscriptionData.key(InscriptionData.make("ЕСТ 12346", "play", 30.0, 1.5, 0.0, Color.WHITE, "x", Vector3.ZERO, Vector3.UP)))

	# негодные записи
	_check("пустой и пробельный текст, не словарь, чужой тип: запись отбрасывается", InscriptionData.sanitize_one({"text": "   ", "pos": [0, 0, 0], "n": [0, 1, 0]}).is_empty()
		and InscriptionData.sanitize_one("x").is_empty() and InscriptionData.sanitize_one({"type": "logo", "text": "a", "pos": [0, 0, 0], "n": [0, 1, 0]}).is_empty())
	_check("плохие координаты: не массив из трёх, строки, NaN, бесконечность, слишком далеко, нулевая нормаль",
		InscriptionData.sanitize_one({"text": "a", "pos": [0, 0], "n": [0, 1, 0]}).is_empty() and InscriptionData.sanitize_one({"text": "a", "pos": ["a", 0, 0], "n": [0, 1, 0]}).is_empty()
		and InscriptionData.sanitize_one({"text": "a", "pos": [NAN, 0, 0], "n": [0, 1, 0]}).is_empty() and InscriptionData.sanitize_one({"text": "a", "pos": [INF, 0, 0], "n": [0, 1, 0]}).is_empty()
		and InscriptionData.sanitize_one({"text": "a", "pos": [1e9, 0, 0], "n": [0, 1, 0]}).is_empty() and InscriptionData.sanitize_one({"text": "a", "pos": [0, 0, 0], "n": [0, 0, 0]}).is_empty())
	var wild := InscriptionData.sanitize_one({"text": "a", "pos": [0, 0, 0], "n": [0, 5, 0], "cap_cm": 99999, "mm": -4, "angle": 725, "color": "не цвет", "font": "f:../../x.ttf", "junk": 1})
	_check("числа зажимаются, поворот 725 это 5, плохой цвет белый, путь в шрифте убран, лишние ключи не переносятся",
		not wild.is_empty() and is_equal_approx(float(wild["cap_cm"]), InscriptionData.CAP_MAX_CM) and is_equal_approx(float(wild["mm"]), InscriptionData.MM_MIN) and is_equal_approx(float(wild["angle"]), 5.0)
		and wild["color"] == "#ffffff" and wild["font"] == "" and not wild.has("junk") and InscriptionData.normal_of(wild).is_equal_approx(Vector3.UP))
	_check("идентификатор шрифта: пусто, play, play_bold, f:имя годны; путь, обратный слеш, двоеточие, слишком длинный нет",
		InscriptionData.font_id("") == "" and InscriptionData.font_id("play") == "play" and InscriptionData.font_id("play_bold") == "play_bold" and InscriptionData.font_id("f:Narrow.ttf") == "f:Narrow.ttf"
		and InscriptionData.font_id("f:a/b.ttf") == "" and InscriptionData.font_id("f:a\\b.ttf") == "" and InscriptionData.font_id("f:C:x.ttf") == "" and InscriptionData.font_id("f:" + "a".repeat(100)) == "" and InscriptionData.font_id("arial") == "")
	var long_text := InscriptionData.sanitize_one({"text": "x".repeat(500) + "\n" + "y\n".repeat(20), "pos": [0, 0, 0], "n": [0, 1, 0]})
	_check("текст: не длиннее %d символов и %d строк, управляющие символы убраны" % [InscriptionData.MAX_TEXT, InscriptionData.MAX_LINES], not long_text.is_empty() and str(long_text["text"]).length() <= InscriptionData.MAX_TEXT
		and str(long_text["text"]).split("\n").size() <= InscriptionData.MAX_LINES and InscriptionData.sanitize_one({"text": "a\u0007b\r\nc", "pos": [0, 0, 0], "n": [0, 1, 0]})["text"] == "ab\nc")

	# массив записей
	var raw: Array = []
	for i in 40:
		raw.append({"text": "n%d" % i, "pos": [i, 0, 0], "n": [0, 1, 0]})
	raw.insert(3, "мусор")
	var idx := InscriptionData.sanitize_indexed(raw)
	_check("массив: не больше %d записей, негодная пропущена, индексы исходные (после пропуска сдвиг)" % InscriptionData.MAX_PER_VARIANT, idx.size() == InscriptionData.MAX_PER_VARIANT
		and int(idx[2]["i"]) == 2 and int(idx[3]["i"]) == 4 and InscriptionData.sanitize_indexed("не массив").is_empty() and InscriptionData.sanitize(raw).size() == InscriptionData.MAX_PER_VARIANT)

	# хранение в исполнении
	var v := ModelVariant.new()
	v.decals.append(rec)
	var round_trip := ModelVariant.from_dict(JSON.parse_string(JSON.stringify(v.to_dict())) as Dictionary)
	_check("ModelVariant.decals: запись сохраняется и читается из JSON, копия исполнения независима", round_trip.decals.size() == 1 and _same(InscriptionData.sanitize_one(round_trip.decals[0]), rec)
		and ModelVariant.from_dict(v.to_dict()).duplicate_variant().decals.size() == 1)
	var with_decals := {"paint": {}, "decals": [rec]}
	var painted := {}
	PaintData.set_zone(painted, PaintData.ALL, Color.RED)
	_check("is_plain: пустое исполнение и мусорные надписи простые, исполнение только с надписями (без покраски) нет, с покраской нет",
		ModelVariant.is_plain({}) and ModelVariant.is_plain({"paint": {}, "decals": []}) and ModelVariant.is_plain({"paint": {}, "decals": ["мусор", {"text": ""}]})
		and not ModelVariant.is_plain(with_decals) and not ModelVariant.is_plain(v.to_dict()) and not ModelVariant.is_plain({"paint": painted, "decals": []}))
	var weird := ModelVariant.from_dict({"decals": "x"})
	_check("ModelVariant: decals не массив даёт пустой список", weird.decals.is_empty())
	# картинка вместо текста (ATTN_22 I3)
	var img_rec := InscriptionData.make_image("star", 50.0, 15.0, Color(1, 0, 0), "Wagon_Body", Vector3(1, 2, 3), Vector3(0, 0, 2))
	_check("make_image: запись картинки с типом, идентификатором, шириной, тинтом и нормированной нормалью, без полей текста",
		not img_rec.is_empty() and img_rec["type"] == "image" and img_rec["decal"] == "star" and is_equal_approx(float(img_rec["width_cm"]), 50.0) and InscriptionData.is_image(img_rec)
		and InscriptionData.normal_of(img_rec).is_equal_approx(Vector3(0, 0, 1)) and img_rec["color"] == "#ff0000" and not img_rec.has("text") and not img_rec.has("font") and not InscriptionData.is_image(rec))
	_check("запись картинки переживает JSON; ключ зависит только от картинки (ширина и цвет не влияют), у текста ключ прежний",
		_same(InscriptionData.sanitize_one(JSON.parse_string(JSON.stringify(img_rec))), img_rec) and InscriptionData.key(img_rec) == "img|star"
		and InscriptionData.key(InscriptionData.make_image("star", 120.0, 0.0, Color.WHITE, "x", Vector3.ZERO, Vector3.UP)) == "img|star" and InscriptionData.key(rec).begins_with("ЕСТ 12345|"))
	_check("идентификатор картинки: star, star_2, f:Logo.png годны; пусто, заглавные, цифра в начале, пробел, слэш, двоеточие, «..», слишком длинный нет",
		InscriptionData.picture_id("star") == "star" and InscriptionData.picture_id("star_2") == "star_2" and InscriptionData.picture_id("f:Logo.png") == "f:Logo.png"
		and InscriptionData.picture_id("").is_empty() and InscriptionData.picture_id("Star").is_empty() and InscriptionData.picture_id("2star").is_empty()
		and InscriptionData.picture_id("a b").is_empty() and InscriptionData.picture_id("f:a/b.png").is_empty() and InscriptionData.picture_id("f:C:x.png").is_empty()
		and InscriptionData.picture_id("f:..png").is_empty() and InscriptionData.picture_id("f:" + "a".repeat(100)).is_empty())
	_check("запись картинки без идентификатора или с плохим отбрасывается; ширина зажимается в 2..600 см, поворот 725 это 5",
		InscriptionData.sanitize_one({"type": "image", "pos": [0, 0, 0], "n": [0, 1, 0]}).is_empty() and InscriptionData.sanitize_one({"type": "image", "decal": "../x", "pos": [0, 0, 0], "n": [0, 1, 0]}).is_empty()
		and is_equal_approx(float(InscriptionData.sanitize_one({"type": "image", "decal": "star", "width_cm": 99999, "pos": [0, 0, 0], "n": [0, 1, 0]})["width_cm"]), InscriptionData.WIDTH_MAX_CM)
		and is_equal_approx(float(InscriptionData.sanitize_one({"type": "image", "decal": "star", "width_cm": -5, "pos": [0, 0, 0], "n": [0, 1, 0]})["width_cm"]), InscriptionData.WIDTH_MIN_CM)
		and is_equal_approx(float(InscriptionData.sanitize_one({"type": "image", "decal": "star", "angle": 725, "pos": [0, 0, 0], "n": [0, 1, 0]})["angle"]), 5.0))
	var mixed := InscriptionData.sanitize_indexed([rec, "мусор", img_rec])
	_check("текст и картинка в одном массиве: оба годны, номера исходные (0 и 2)", mixed.size() == 2 and int(mixed[0]["i"]) == 0 and int(mixed[1]["i"]) == 2 and InscriptionData.is_image(mixed[1]["rec"]) and not InscriptionData.is_image(mixed[0]["rec"]))
	_check("исполнение только с картинкой не простое (уходит в игру)", not ModelVariant.is_plain({"paint": {}, "decals": [img_rec]}))
	print("Library inscription data: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _same(a: Variant, b: Variant) -> bool:
	return JSON.stringify(a) == JSON.stringify(b)


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
