extends Node

# XX claude-library (новый файл)
## Проверка: правка стоящего объекта в Library (ATTN_22, этап I2): байты слоя кисти внутри исполнения (VariantIO.layer_bytes)
## переживают круг «исполнение объекта -> буфер Library -> исполнение для игры», простое исполнение, настройка объекта.
## Без рендера. Запуск: открыть tests/library_edit_entity_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL и «Library edit entity: n/m».

var _ok := 0
var _all := 0


func _ready() -> void:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 0, 0, 1))
	var png := img.save_png_to_buffer()

	# слой с PNG внутри (так объект приходит из игры) и слой с файлом
	var paint := {}
	PaintData.set_texture_layer(paint, "p1", "Wagon_Body", 1024, "", png, ["Wagon_Body"])
	var embedded := PaintData.texture_layers(paint)[0]
	_check("слой с байтами внутри: layer_bytes отдаёт их без файла и без идентификатора исполнения", VariantIO.layer_bytes(embedded, "") == png)
	var file_only := {"id": "p1", "file": "p1.png"}
	_check("слой только с файлом и неверный идентификатор исполнения: пусто", VariantIO.layer_bytes(file_only, "!плохой!").is_empty() and VariantIO.layer_bytes({}, "x").is_empty())
	_check("байты внутри главнее файла (на этом ПК файла исполнения может не быть)", VariantIO.layer_bytes({"id": "p1", "file": "p1.png", "data": png}, "нет_такого") == png)

	# круг: entity.variant -> буфер Library -> исполнение для игры
	var entity_variant := ModelVariant.new()
	entity_variant.base = "train.wagon.wagon_coal_01"
	entity_variant.paint = paint
	entity_variant.decals.append(InscriptionData.make("ЕСТ 12345", "", 30.0, 1.5, 0.0, Color.WHITE, "Wagon_Body", Vector3(1, 0, 0), Vector3(1, 0, 0)))
	var game_dict := entity_variant.to_dict()
	var buffer := ModelVariant.from_dict(game_dict.duplicate(true))
	var buffer_layer := PaintData.texture_layers(buffer.paint)[0]
	_check("из исполнения объекта в буфер Library: байты слоя и надпись не потеряны", VariantIO.layer_bytes(buffer_layer, buffer.id) == png and buffer.decals.size() == 1 and buffer.base == "train.wagon.wagon_coal_01")
	var back := buffer.to_dict()
	_check("из буфера обратно в исполнение для игры: байты слоя те же, надпись та же, исполнение не простое",
		VariantIO.layer_bytes(PaintData.texture_layers(back["paint"])[0], "") == png and (back["decals"] as Array).size() == 1 and not ModelVariant.is_plain(back))
	_check("накладка слоя для игры строится из байтов внутри (PaintLayers.overlays_from видит меш Wagon_Body)", PaintLayers.overlays_from(back).has("Wagon_Body"))

	# простое исполнение
	var plain := ModelVariant.new()
	_check("исполнение без покраски, слоёв и надписей простое (в игру уходит {}), с надписями только нет", ModelVariant.is_plain(plain.to_dict())
		and not ModelVariant.is_plain({"paint": {}, "decals": InscriptionData.sanitize([game_dict["decals"][0]])}))

	# настройка объекта
	_check("InfoLibraryTab.setting_of: нет сущности, нет настройки", InfoLibraryTab.setting_of(null) == null)
	var entity := Entity.new()
	add_child(entity)
	_check("сущность без идентичности не открывается в Library", InfoLibraryTab.setting_of(entity) == null)
	entity.queue_free()

	print("Library edit entity: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
