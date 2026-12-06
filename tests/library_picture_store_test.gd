extends Node

# XX claude-library (новый файл)
## Проверка: картинки игрока внутри исполнения (PictureStore, ATTN_22 I4): идентификаторы и хэш, заголовок PNG, приведение к пределам
## (512 px, 64 КБ), добавление с лимитами (4 картинки, 192 КБ), чистка неиспользуемых, проверка недоверенного ввода, JSON (base64),
## хранение в ModelVariant и VariantIO, чтение вложенной картинки загрузчиком надписей.
## Без рендера. Запуск: открыть tests/library_picture_store_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL и «Library picture store: n/m». Временные файлы в user://library_picture_test.

const TMP := "user://library_picture_test"

var _ok := 0
var _all := 0


func _ready() -> void:
	_rm_tree(TMP)
	_test_ids_and_png()
	_test_normalize()
	_test_add_and_prune()
	_test_sanitize_and_json()
	_test_variant_io()
	_test_loader()
	_rm_tree(TMP)
	print("Library picture store: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _png(color: Color, w := 4, h := 4) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img.save_png_to_buffer()


func _noise_image(w: int, h: int) -> Image:
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, Crypto.new().generate_random_bytes(w * h * 4))


func _test_ids_and_png() -> void:
	var a := _png(Color.RED)
	var h := PictureStore.hash_of(a)
	_check("хэш: %d знаков, строчные шестнадцатеричные, одинаковые байты дают одинаковый хэш, разные разный" % PictureStore.HASH_LEN,
		h.length() == PictureStore.HASH_LEN and PictureStore.is_valid_hash(h) and h == PictureStore.hash_of(a) and h != PictureStore.hash_of(_png(Color.BLUE)))
	_check("идентификатор: h:<хэш> годен; заглавные, не та длина, нет префикса, мусор нет",
		PictureStore.is_embedded_id("h:" + h) and PictureStore.hash_of_id("h:" + h) == h and PictureStore.id_of(h) == "h:" + h
		and not PictureStore.is_embedded_id("h:" + h.to_upper()) and not PictureStore.is_embedded_id("h:abc") and not PictureStore.is_embedded_id(h)
		and not PictureStore.is_embedded_id("h:" + "z".repeat(PictureStore.HASH_LEN)) and PictureStore.hash_of_id("star") == "")
	_check("InscriptionData.picture_id: h:<хэш> проходит, h:мусор и h: без хэша отбрасываются, прежние форматы работают",
		InscriptionData.picture_id("h:" + h) == "h:" + h and InscriptionData.picture_id("h:abc").is_empty() and InscriptionData.picture_id("h:").is_empty()
		and InscriptionData.picture_id("star") == "star" and InscriptionData.picture_id("f:logo") == "f:logo")
	_check("запись-картинка с идентификатором h:<хэш> проходит проверку записи",
		not InscriptionData.make_image("h:" + h, 40.0, 0.0, Color.WHITE, "Body", Vector3.ZERO, Vector3.UP).is_empty()
		and InscriptionData.make_image("h:zzz", 40.0, 0.0, Color.WHITE, "Body", Vector3.ZERO, Vector3.UP).is_empty())
	var wide := _png(Color.GREEN, 40, 20)
	_check("png_size читает ширину и высоту из заголовка (40 x 20); обрезанный и чужой файл дают 0",
		PictureStore.png_size(wide) == Vector2i(40, 20) and PictureStore.png_size(wide.slice(0, 20)) == Vector2i.ZERO
		and PictureStore.png_size("не png, просто текст достаточной длины".to_utf8_buffer()) == Vector2i.ZERO and PictureStore.png_size(PackedByteArray()) == Vector2i.ZERO)
	_check("is_valid_png: обычный годен; пустой, не PNG, шире %d px нет" % PictureStore.MAX_PX,
		PictureStore.is_valid_png(wide) and not PictureStore.is_valid_png(PackedByteArray()) and not PictureStore.is_valid_png("мусор мусор мусор мусор мусор".to_utf8_buffer())
		and not PictureStore.is_valid_png(_png(Color.WHITE, PictureStore.MAX_PX + 1, 4)) and PictureStore.is_valid_png(_png(Color.WHITE, PictureStore.MAX_PX, 4)))
	var img := PictureStore.decode(wide)
	_check("decode: картинка 40 x 20 RGBA8 с тем же цветом; негодные байты дают null",
		img != null and img.get_width() == 40 and img.get_height() == 20 and img.get_format() == Image.FORMAT_RGBA8 and img.get_pixel(3, 3).is_equal_approx(Color.GREEN)
		and PictureStore.decode(PackedByteArray()) == null and PictureStore.decode(wide.slice(0, 30)) == null)


func _test_normalize() -> void:
	var flat := Image.create(1200, 600, false, Image.FORMAT_RGBA8)
	flat.fill(Color(0.1, 0.5, 0.9, 1.0))
	var n := PictureStore.normalize(flat)
	var s := PictureStore.png_size(n)
	_check("normalize: плоская 1200 x 600 уменьшена до %d px по большой стороне с сохранением пропорций 2:1, влезает в %d КБ" % [PictureStore.MAX_PX, int(PictureStore.MAX_BYTES / 1024.0)],
		not n.is_empty() and s.x == PictureStore.MAX_PX and s.y == PictureStore.MAX_PX / 2 and n.size() <= PictureStore.MAX_BYTES and PictureStore.is_valid_png(n))
	var noisy := PictureStore.normalize(_noise_image(600, 600))
	var ns := PictureStore.png_size(noisy)
	_check("normalize: шум 600 x 600 (не сжимается) уменьшается шагами, пока PNG не влезет в предел",
		not noisy.is_empty() and noisy.size() <= PictureStore.MAX_BYTES and ns.x < 600 and ns.x == ns.y and ns.x >= PictureStore.MIN_PX)
	var small := _noise_image(8, 8)
	_check("normalize: малая картинка остаётся как есть (8 x 8)", PictureStore.png_size(PictureStore.normalize(small)) == Vector2i(8, 8))
	_check("normalize: пустая картинка и null дают пустой массив", PictureStore.normalize(null).is_empty() and PictureStore.normalize(Image.new()).is_empty())
	var first := PictureStore.normalize(flat)
	_check("normalize: детерминирована (те же байты и тот же хэш при повторе: одну картинку не вложат дважды)", PictureStore.hash_of(first) == PictureStore.hash_of(PictureStore.normalize(flat)))
	# файл
	DirAccess.make_dir_recursive_absolute(TMP)
	flat.save_png(TMP + "/logo.png")
	var from := PictureStore.from_file(TMP + "/logo.png")
	_check("from_file: файл читается и приводится к пределам; нет файла даёт пустой массив", not from.is_empty() and PictureStore.is_valid_png(from) and PictureStore.from_file(TMP + "/нет.png").is_empty())


func _test_add_and_prune() -> void:
	var store := {}
	var ids: Array[String] = []
	var colors := [Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW, Color.BLACK]
	for i in PictureStore.MAX_PICTURES:
		var r := PictureStore.add(store, _png(colors[i]))
		ids.append(str(r["id"]))
		if not bool(r["ok"]):
			break
	_check("add: %d картинок помещаются, у каждой свой идентификатор h:<хэш>" % PictureStore.MAX_PICTURES, store.size() == PictureStore.MAX_PICTURES and PictureStore.is_embedded_id(ids[0]) and ids[0] != ids[1])
	var again := PictureStore.add(store, _png(Color.RED))
	_check("add: та же картинка второй раз не хранится дважды (по хэшу), идентификатор тот же", bool(again["ok"]) and str(again["id"]) == ids[0] and store.size() == PictureStore.MAX_PICTURES)
	var fifth := PictureStore.add(store, _png(colors[4]))
	_check("add: пятая картинка отклонена с причиной про предел", not bool(fifth["ok"]) and str(fifth["reason"]).contains("предел") and store.size() == PictureStore.MAX_PICTURES)
	var bad := PictureStore.add({}, "не png".to_utf8_buffer())
	_check("add: негодные байты отклонены", not bool(bad["ok"]) and not str(bad["reason"]).is_empty())
	# общий объём: три «тяжёлых» вложения по 60 000 байт, четвёртая картинка около 40 КБ не влезает
	var heavy := {}
	for k in 3:
		var fake := PackedByteArray()
		fake.resize(60000)
		heavy[PictureStore.hash_of(Crypto.new().generate_random_bytes(8))] = fake
	var big := PictureStore.normalize(_noise_image(100, 100))
	var over := PictureStore.add(heavy, big)
	_check("add: объём всех картинок исполнения не больше %d КБ (%d КБ + %d КБ отклонено)" % [int(PictureStore.MAX_TOTAL_BYTES / 1024.0), int(PictureStore.total_bytes(heavy) / 1024.0), int(big.size() / 1024.0)],
		big.size() > PictureStore.MAX_TOTAL_BYTES - 180000 and not bool(over["ok"]) and str(over["reason"]).contains("КБ") and heavy.size() == 3)
	# чистка
	var pics := {"aaaaaaaaaaaaaaaa": _png(Color.RED), "bbbbbbbbbbbbbbbb": _png(Color.BLUE)}
	var recs: Array = [InscriptionData.make_image("h:aaaaaaaaaaaaaaaa", 40.0, 0.0, Color.WHITE, "Body", Vector3.ZERO, Vector3.UP),
		InscriptionData.make("текст", "", 30.0, 1.5, 0.0, Color.WHITE, "Body", Vector3.ZERO, Vector3.UP)]
	var removed := PictureStore.prune(pics, recs)
	_check("prune: убирается картинка, на которую нет записи (1), используемая и текстовая запись остаются", removed == 1 and pics.has("aaaaaaaaaaaaaaaa") and not pics.has("bbbbbbbbbbbbbbbb"))
	_check("prune: без записей-картинок убирается всё; мусор в записях не мешает", PictureStore.prune(pics, ["мусор", 5, {}]) == 1 and pics.is_empty())
	var sm := PictureStore.summary({"a": _png(Color.RED)})
	_check("summary: число картинок и объём; предупреждение о тяжести от %d КБ" % int(PictureStore.WARN_TOTAL_BYTES / 1024.0),
		sm.contains("1 из %d" % PictureStore.MAX_PICTURES) and not sm.contains("тяжёлым") and PictureStore.summary({"a": heavy.values()[0], "b": heavy.values()[1], "c": heavy.values()[2]}).contains("тяжёлым"))


func _test_sanitize_and_json() -> void:
	var a := _png(Color.RED)
	var b := _png(Color.BLUE, 8, 8)
	var ha := PictureStore.hash_of(a)
	var hb := PictureStore.hash_of(b)
	var raw := {ha: a, hb: b}
	var clean := PictureStore.sanitize(raw)
	_check("sanitize: верные записи (хэш совпадает с байтами) проходят как есть", clean.size() == 2 and clean[ha] == a and clean[hb] == b)
	var json := PictureStore.to_json(clean)
	_check("to_json: значения строки base64; JSON-текст разбирается обратно и sanitize возвращает те же байты",
		json[ha] is String and PictureStore.sanitize(JSON.parse_string(JSON.stringify(json)))[hb] == b and PictureStore.sanitize(json)[ha] == a)
	_check("sanitize: хэш не совпадает с байтами, плохой ключ, не PNG, не словарь отбрасываются",
		PictureStore.sanitize({hb: a}).is_empty() and PictureStore.sanitize({"плохой_ключ": a}).is_empty() and PictureStore.sanitize({ha: "не base64 и не png"}).is_empty()
		and PictureStore.sanitize("x").is_empty() and PictureStore.sanitize(null).is_empty() and PictureStore.sanitize({ha: 5}).is_empty())
	var many := {}
	for i in 7:
		var png := _png(Color(i / 7.0, 0.5, 0.5), 4 + i, 4)
		many[PictureStore.hash_of(png)] = png
	_check("sanitize: не больше %d картинок" % PictureStore.MAX_PICTURES, PictureStore.sanitize(many).size() == PictureStore.MAX_PICTURES)
	var wide := _png(Color.WHITE, PictureStore.MAX_PX + 1, 4)
	_check("sanitize: PNG с заявленным размером больше %d px отбрасывается по заголовку, до декодирования" % PictureStore.MAX_PX, PictureStore.sanitize({PictureStore.hash_of(wide): wide}).is_empty())
	var huge := "A".repeat(PictureStore.MAX_BYTES * 3)
	_check("sanitize: слишком длинная строка base64 отбрасывается", PictureStore.sanitize({ha: huge}).is_empty())


func _test_variant_io() -> void:
	var png := PictureStore.normalize(_noise_image(64, 32))
	var v := ModelVariant.new()
	v.id = "pic_test_1"
	v.base = "train.wagon.wagon_coal_01"
	var added := PictureStore.add(v.pictures, png)
	v.decals.append(InscriptionData.make_image(str(added["id"]), 40.0, 0.0, Color.WHITE, "Body", Vector3(0, 0, 0.5), Vector3(0, 0, 1)))
	var d := v.to_dict()
	_check("ModelVariant.to_dict: картинки внутри (байты), записи ссылаются на хэш", d.has("pictures") and (d["pictures"] as Dictionary).size() == 1 and d["pictures"].values()[0] == png)
	var back := ModelVariant.from_dict(d)
	_check("ModelVariant.from_dict: картинки сохранены, копия независима", back.pictures.size() == 1 and back.pictures.values()[0] == png and back.duplicate_variant().pictures.size() == 1)
	_check("ModelVariant без картинок: ключа pictures в словаре нет (старые файлы и сейвы не меняются)", not ModelVariant.new().to_dict().has("pictures"))
	_check("ModelVariant.from_dict: подделка (хэш не тот) отбрасывается", ModelVariant.from_dict({"pictures": {"0123456789abcdef": png}}).pictures.is_empty())
	_check("ModelVariant: исполнение с одной надписью-картинкой не простое (уходит в игру)", not ModelVariant.is_plain(d))
	var err := VariantIO.save_variant(v, TMP)
	var text := FileAccess.get_file_as_string(VariantIO.variant_path(v.id, TMP))
	var parsed: Variant = JSON.parse_string(text)
	_check("VariantIO.save_variant: картинка в JSON строкой base64 (не пустой массив и не объект)", err == OK and parsed is Dictionary and (parsed as Dictionary)["pictures"] is Dictionary
		and ((parsed as Dictionary)["pictures"] as Dictionary).values()[0] is String)
	var loaded := VariantIO.load_variant(v.id, TMP)
	_check("VariantIO.load_variant: те же байты картинки и та же запись", loaded != null and loaded.pictures.size() == 1 and loaded.pictures.values()[0] == png and loaded.decals.size() == 1
		and str(loaded.decals[0]["decal"]) == str(added["id"]))
	var no_pics := ModelVariant.new()
	no_pics.id = "pic_test_2"
	VariantIO.save_variant(no_pics, TMP)
	_check("VariantIO: исполнение без картинок пишется без ключа pictures", not (JSON.parse_string(FileAccess.get_file_as_string(VariantIO.variant_path("pic_test_2", TMP))) as Dictionary).has("pictures"))


func _test_loader() -> void:
	InscriptionApplier.clear_cache()
	var png := PictureStore.normalize(_noise_image(64, 32))
	var store := {}
	var id := str(PictureStore.add(store, png)["id"])
	var pic := InscriptionApplier.picture_for(id, store)
	_check("загрузчик: вложенная картинка даёт текстуру 64 x 32 с ключом img|h:хэш", not pic.is_empty() and int(pic["w"]) == 64 and int(pic["h"]) == 32 and pic["tex"] is Texture2D
		and str(pic["key"]) == InscriptionData.picture_key(id) and str(pic["decal"]) == id)
	var again := InscriptionApplier.picture_for(id, store)
	_check("загрузчик: вторая надпись с той же картинкой берёт ту же текстуру из кэша по хэшу (даже без байтов)", again["tex"] == pic["tex"] and InscriptionApplier.picture_for(id, {})["tex"] == pic["tex"])
	InscriptionApplier.clear_cache()
	_check("загрузчик: байтов нет или лежат под другим хэшем: пусто", InscriptionApplier.picture_for(id, {}).is_empty() and InscriptionApplier.picture_for(id, {id.trim_prefix("h:"): _png(Color.RED)}).is_empty())
	var b64 := {id.trim_prefix("h:"): Marshalls.raw_to_base64(png)}
	_check("загрузчик: байты строкой base64 (сырой JSON) тоже читаются", int(InscriptionApplier.picture_for(id, b64)["w"]) == 64)
	InscriptionApplier.clear_cache()
	_check("загрузчик: идентификатор файла пользователя без разрешения в запись не берётся",
		InscriptionApplier.picture_for("f:нет_такого").is_empty() and InscriptionApplier.picture_for("h:плохой").is_empty())


func _rm_tree(path: String) -> void:
	var da := DirAccess.open(path)
	if da == null:
		return
	for f in da.get_files():
		da.remove(f)
	for d in da.get_directories():
		_rm_tree(path.path_join(d))
		da.remove(d)
	DirAccess.remove_absolute(path)


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
