extends Node3D

# XX claude-library (новый файл)
## Проверка: надписи исполнения на мешах (InscriptionApplier, ATTN_22 §22.7.2.1, этапы D3b и D3c): узлы Decal дочерними мешу,
## общий кэш картинок, идемпотентность, замена без накопления, масштаб меша, выбор по точке, бюджет, выключение, обрыв устаревшего применения,
## связка с VariantApplier. Нужен рендер (картинки текста строятся в SubViewport).
## Запуск: открыть tests/library_inscription_applier_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL и «Library inscription applier: n/m».

var _ok := 0
var _all := 0


func _ready() -> void:
	InscriptionApplier.clear_cache()
	await _run()
	InscriptionApplier.enabled = true
	InscriptionApplier.budget_override = -1
	print("Library inscription applier: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _mesh(mesh_name: String, scale_factor := 1.0) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = mesh_name
	m.mesh = BoxMesh.new()
	m.scale = Vector3.ONE * scale_factor
	add_child(m)
	return m


func _rec(text: String, pos: Vector3, mesh_name := "Body", angle := 0.0) -> Dictionary:
	return InscriptionData.make(text, "", 30.0, 1.5, angle, Color(1, 0, 0), mesh_name, pos, Vector3(0, 0, 1))


## Ждёт, пока у меша появится n узлов надписей (не больше 120 кадров)
func _wait(mesh: Node, n: int) -> bool:
	for i in 120:
		if InscriptionApplier.decals_of(mesh).size() == n:
			return true
		await get_tree().process_frame
	return InscriptionApplier.decals_of(mesh).size() == n


func _run() -> void:
	var body := _mesh("Body")
	var other := _mesh("Other")
	var r0 := _rec("ЕСТ 12345", Vector3(0.1, 0.2, 0.5))
	var r1 := _rec("СЕВЕР", Vector3(-0.2, 0.0, 0.5), "Body", 90.0)
	var ok := await _apply_wait([body, other], [r0, r1], body, 2)
	var ds := InscriptionApplier.decals_of(body)
	_check("две записи: два узла Decal дочерними мешу Body, у Other ничего (%d и %d)" % [ds.size(), InscriptionApplier.decals_of(other).size()], ok and ds.size() == 2 and InscriptionApplier.decals_of(other).is_empty())
	if ds.size() != 2:
		return
	var d0 := InscriptionApplier.decal_of(body, 0)
	var d1 := InscriptionApplier.decal_of(body, 1)
	_check("узлы найдены по номеру записи, место локальное (pos в координатах меша), цвет и затухание", d0 != null and d1 != null and d0.position.is_equal_approx(Vector3(0.1, 0.2, 0.5))
		and d0.modulate.is_equal_approx(Color(1, 0, 0)) and d0.distance_fade_enabled and d0.texture_albedo != null)
	_check("ориентация: нормаль записи это ось Y узла, поворот 90 даёт другую ось X", d0.transform.basis.y.is_equal_approx(Vector3(0, 0, 1)) and d0.transform.basis.x.is_equal_approx(Vector3(1, 0, 0))
		and not d1.transform.basis.x.is_equal_approx(d0.transform.basis.x))

	# идемпотентность и общий кэш
	var ok2 := await _apply_wait([body, other], [r0, r1], body, 2)
	_check("повторное применение тех же записей не накапливает узлы (2)", ok2 and InscriptionApplier.decals_of(body).size() == 2)
	var same := _rec("ЕСТ 12345", Vector3(0.3, 0.1, 0.5))
	await _apply_wait([body, other], [r0, same], body, 2)
	var a := InscriptionApplier.decal_of(body, 0)
	var b := InscriptionApplier.decal_of(body, 1)
	_check("две надписи с одним текстом делят одну текстуру (общий кэш)", a != null and b != null and a.texture_albedo == b.texture_albedo)

	# замена записей
	await _apply_wait([body, other], [r1], body, 1)
	_check("записей стало меньше: лишние узлы сняты, остался номер 0", InscriptionApplier.decals_of(body).size() == 1 and InscriptionApplier.decal_of(body, 0) != null)

	# выбор по точке
	var rp := _rec("ЕСТ 12345", Vector3(0, 0, 0.5))
	await _apply_wait([body], [rp], body, 1)
	var node := InscriptionApplier.decal_of(body, 0)
	var world_pt := body.global_transform * Vector3(0.02, 0.01, 0.5)
	_check("pick: точка внутри надписи даёт её номер 0, точка далеко -1", InscriptionApplier.pick(body, world_pt) == 0 and InscriptionApplier.pick(body, body.global_transform * Vector3(50, 50, 50)) == -1 and node != null)

	# масштаб меша
	var big := _mesh("Big", 2.0)
	await _apply_wait([big], [_rec("ЕСТ 12345", Vector3.ZERO, "Big")], big, 1)
	var db := InscriptionApplier.decal_of(big, 0)
	var ratio := db.size.x * 2.0 / maxf(node.size.x, 0.0001)
	_check("меш с масштабом 2: размер узла в единицах модели тот же, в мире вдвое больше (%.2f)" % ratio, db != null and absf(ratio - 2.0) < 0.01 and absf(db.global_transform.basis.x.length() - 2.0) < 0.01)

	# запись для другого меша и негодная запись
	await _apply_wait([body], [_rec("ЕСТ 12345", Vector3.ZERO, "НетТакого"), "мусор", {"text": ""}], body, 0)
	for i in 40:
		await get_tree().process_frame     # узлы строятся через несколько кадров: ждём, что они и правда не появятся
	_check("запись для несуществующего меша и негодные записи не создают узлов", InscriptionApplier.decals_of(body).is_empty())

	# обрыв устаревшего применения
	InscriptionApplier.clear_cache()
	InscriptionApplier.apply([body], [_rec("ПЕРВАЯ", Vector3.ZERO)])
	InscriptionApplier.apply([body], [_rec("ВТОРАЯ", Vector3(0.1, 0.1, 0.5)), _rec("ТРЕТЬЯ", Vector3(-0.1, 0.1, 0.5))])
	var settled := await _wait(body, 2)
	for i in 20:
		await get_tree().process_frame
	_check("два применения подряд: в итоге узлы второго (2), первое оборвано (не добавило свой)", settled and InscriptionApplier.decals_of(body).size() == 2)

	# бюджет (узлы других мешей тоже живые и входят в бюджет сцены: сначала снимаем надписи Big)
	InscriptionApplier.apply([big], [])
	InscriptionApplier.budget_override = 1
	await _apply_wait([body, other], [_rec("А", Vector3(0, 0, 0.5)), _rec("Б", Vector3(0.1, 0, 0.5)), _rec("В", Vector3(-0.1, 0, 0.5))], body, 1)
	_check("бюджет 1: построено 1 из 3 (всего живых %d)" % InscriptionApplier.live_count(), InscriptionApplier.decals_of(body).size() == 1)
	InscriptionApplier.budget_override = -1

	# выключение и очистка
	InscriptionApplier.enabled = false
	InscriptionApplier.apply([body], [_rec("ЕСТ 12345", Vector3.ZERO)])
	_check("надписи выключены: узлы сняты, новые не строятся", InscriptionApplier.decals_of(body).is_empty() and InscriptionApplier.budget() == 0)
	InscriptionApplier.enabled = true
	await _apply_wait([body], [_rec("ЕСТ 12345", Vector3.ZERO)], body, 1)
	InscriptionApplier.apply([body], [])
	_check("пустой список записей снимает надписи", InscriptionApplier.decals_of(body).is_empty())

	# картинки-декали (ATTN_22 I3)
	var star_img := PaintDecals.image("star")
	var expect_ratio := float(star_img.get_height()) / float(star_img.get_width())
	var pic_a := InscriptionData.make_image("star", 40.0, 0.0, Color(1, 1, 1), "Body", Vector3(0, 0, 0.5), Vector3(0, 0, 1))
	var pic_b := InscriptionData.make_image("star", 80.0, 0.0, Color(1, 0, 0), "Body", Vector3(0.3, 0, 0.5), Vector3(0, 0, 1))
	await _apply_wait([body], [_rec("ЕСТ 12345", Vector3(-0.3, 0, 0.5)), pic_a, pic_b], body, 3)
	var da := InscriptionApplier.decal_of(body, 1)
	var db2 := InscriptionApplier.decal_of(body, 2)
	_check("картинка-декаль: текст и две звезды дали три узла, ширина 40 и 80 см, высота по пропорциям картинки, тинт, общая текстура",
		da != null and db2 != null and InscriptionApplier.decals_of(body).size() == 3 and absf(da.size.x - 0.4) < 0.001 and absf(db2.size.x - 0.8) < 0.001
		and absf(da.size.z - 0.4 * expect_ratio) < 0.001 and da.modulate.is_equal_approx(Color(1, 1, 1)) and db2.modulate.is_equal_approx(Color(1, 0, 0)) and da.texture_albedo == db2.texture_albedo)
	await _apply_wait([body], [InscriptionData.make_image("f:нет_такой_картинки", 40.0, 0.0, Color.WHITE, "Body", Vector3(0, 0, 0.5), Vector3(0, 0, 1))], body, 0)
	for i in 30:
		await get_tree().process_frame
	_check("картинка, которой нет в папке игры, пропускается без узла", InscriptionApplier.decals_of(body).is_empty())
	PaintDecals._files["f:test_user"] = "user://library/paint_decals/test_user.png"
	PaintDecals._files["f:test_res"] = "res://data/models/loco_blue_baby/loco_blue_baby_Image_1.png"
	var res_pic := InscriptionApplier.picture_for("f:test_res")
	_check("картинка из папки игры (res://) годна и читается; из папки пользователя (user://) выбирается, но в запись напрямую не берётся (вкладывается, I4); встроенная годна",
		InscriptionApplier.picture_allowed("f:test_res") and not res_pic.is_empty() and int(res_pic["w"]) > 0 and InscriptionApplier.picture_allowed("f:test_user") and InscriptionApplier.picture_is_user_file("f:test_user")
		and not InscriptionApplier.picture_is_user_file("f:test_res") and InscriptionApplier.picture_for("f:test_user").is_empty() and InscriptionApplier.picture_allowed("star") and not InscriptionApplier.picture_allowed("нет_такой"))
	PaintDecals._cache.erase("f:test_res")
	PaintDecals.refresh()

	# связка с VariantApplier (общий код Library и игры)
	var variant := {"decals": [_rec("ЕСТ 12345", Vector3(0, 0, 0.5))]}
	VariantApplier.apply([body], variant)
	var via := await _wait(body, 1)
	VariantApplier.clear([body])
	_check("VariantApplier.apply ставит надписи из variant.decals, VariantApplier.clear снимает", via and InscriptionApplier.decals_of(body).is_empty())

	# картинка игрока внутри исполнения (ATTN_22 I4): байты в variant.pictures, в записи идентификатор "h:<хэш>"
	var emb_img := Image.create(64, 32, false, Image.FORMAT_RGBA8)
	emb_img.fill(Color(0.2, 0.6, 1.0, 1.0))
	var store := {}
	var added := PictureStore.add(store, PictureStore.normalize(emb_img))
	var emb := InscriptionData.make_image(str(added["id"]), 40.0, 0.0, Color.WHITE, "Body", Vector3(0, 0, 0.5), Vector3(0, 0, 1))
	VariantApplier.apply([body], {"decals": [emb], "pictures": store})
	var emb_ok := await _wait(body, 1)
	var emb_dec := InscriptionApplier.decal_of(body, 0)
	_check("картинка игрока внутри исполнения (h:хэш) строит узел: ширина 40 см, высота 20 см по пропорциям 64 x 32",
		emb_ok and emb_dec != null and absf(emb_dec.size.x - 0.4) < 0.001 and absf(emb_dec.size.z - 0.2) < 0.001)
	VariantApplier.apply([body], {"decals": [emb]})      # байтов картинки в исполнении нет: запись пропускается, прежние узлы снимаются
	for i in 30:
		await get_tree().process_frame
	_check("запись h:хэш без байтов в исполнении пропускается без узла", InscriptionApplier.decals_of(body).is_empty())
	VariantApplier.clear([body])


## Применяет записи и ждёт n узлов у проверяемого меша
func _apply_wait(meshes: Array, records: Array, watch: Node, n: int) -> bool:
	InscriptionApplier.apply(meshes, records)
	return await _wait(watch, n)


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
