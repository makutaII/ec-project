extends Node

# XX claude-wire W10j (новый файл)
## ATTN_23 W10j: у источника питания может быть несколько управляющих. Запуск: открыть tests/power_source_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: источник занимает первый управляющий (хозяин), второй подключается к тому же источнику; отключение хозяина передаёт роль
## следующему; свободен источник только без управляющих, и только такой забирает register_source; освобождённый объект в списке не мешает;
## к удалённому источнику подключиться нельзя; в сейв управляющие не пишутся, номер источника переживает сохранение и загрузку.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### power_source_test")
	PGM.reset_state()
	var a := Node.new()
	var b := Node.new()
	var c := Node.new()

	print("== 1. Хозяин и второй управляющий")
	var src := PGM.register_source(PowerModels.MULTI, a)
	check("источник занят хозяином", src.host() == a and not src.is_free())
	check("второй подключился", PGM.attach_controller(src, b) and src.has_controller(b) and src.host() == a)
	check("повторное подключение не дублирует", PGM.attach_controller(src, b) and src.controllers.size() == 2)
	PGM.set_command(src.outputs[0].label, 40, src)
	check("команда в общем источнике", src.outputs[0].command == 40)

	print("== 2. Занятый источник не забирают")
	var other := PGM.register_source(PowerModels.MULTI, c)
	check("создан новый", other != src and other.host() == c)

	print("== 3. Отключение")
	PGM.detach_controller(src, a)
	check("хозяином стал второй", src.host() == b and not src.is_free())
	PGM.detach_controller(src, a)
	check("отключить чужого: ничего не меняется", src.host() == b)
	PGM.detach_controller(src, b)
	check("без управляющих свободен, команда на месте", src.is_free() and src.outputs[0].command == 40)
	check("свободный забирает register_source", PGM.register_source(PowerModels.MULTI, a) == src)

	print("== 4. Освобождённый объект и чужой источник")
	PGM.attach_controller(src, b)
	a.free()
	check("удалённый хозяин пропускается", src.host() == b and not src.is_free())
	PGM.attach_controller(src, c)
	check("из списка он убран", src.controllers.size() == 2)
	check("пустой управляющий не подключается", not PGM.attach_controller(src, null))
	PGM.remove_source(other)
	check("к удалённому источнику не подключиться", not PGM.attach_controller(other, b))

	print("== 5. Сейв")
	var id := src.id
	var saved := PGM.save_state()
	check("управляющие в сейв не пишутся", not (saved["sources"][0] as Dictionary).has("controllers"))
	PGM.load_state(saved)
	var found: PowerSource = null
	for s in PGM.sources:
		if s.id == id:
			found = s
	check("источник с тем же номером и управляющими", found == src and src.host() == b and src.outputs[0].command == 40)

	PGM.unregister_source(src)
	check("unregister_source отпускает всех", src.is_free() and src.controllers.is_empty())
	b.free()
	c.free()
	PGM.reset_state()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
