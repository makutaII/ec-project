extends Node

# T1 (ATTN_17 §17.6.10): новый файл
## Тест Toast без игры: свой ToastHost в слое 30, сервис Toasts, обе темы.
## Запуск: tests/toast_test.tscn, F6. Сначала автопроверки (Output: PASS / FAIL и итог), потом окно остаётся для глаз.
## Клавиши: 1 info, 2 ok, 3 warn, 4 bad, 5 пять разных подряд (стек до 3), 6 «Нечего отменять» (один ключ, обновляется на месте),
## 7 длинный текст (перенос), 8 висящий тост (снять клавишей 9), 9 снять все, T тема тёмная или светлая.

const DARK := "res://ui/themes/theme_hud_dark.tres"
const LIGHT := "res://ui/themes/theme_hud_light.tres"

var _host: ToastHost
var _fails := 0
var _light := false
var _spam := 0


func _ready() -> void:
	var back := CanvasLayer.new()
	back.layer = 0
	add_child(back)
	var bg := ColorRect.new()
	bg.color = Color(0.32, 0.36, 0.40)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	back.add_child(bg)
	var help := Label.new()
	help.position = Vector2(16, 120)
	help.text = "1 info   2 ok   3 warn   4 bad   5 стек   6 нечего отменять   7 длинный   8 висящий   9 снять   T тема"
	back.add_child(help)
	_host = _make_host()
	_run_checks()
	_host.clear()
	print("toast_test итог: %s" % ("PASS" if _fails == 0 else "FAIL (%d)" % _fails))


func _make_host() -> ToastHost:
	var layer := CanvasLayer.new()
	layer.layer = 30
	add_child(layer)
	var host := ToastHost.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.theme = load(LIGHT if _light else DARK) as Theme
	layer.add_child(host)
	return host


func _check(label: String, ok: bool) -> void:
	if ok:
		print("PASS  ", label)
	else:
		_fails += 1
		print("FAIL  ", label)


func _run_checks() -> void:
	# стек: четвёртый вытесняет самый старый
	Toasts.say("A", Toasts.INFO, 30.0)
	Toasts.say("B", Toasts.OK, 30.0)
	Toasts.say("C", Toasts.WARN, 30.0)
	Toasts.say("D", Toasts.BAD, 30.0)
	_check("стек: живых не больше 3", _host.live_count() == 3)
	_check("стек: ушёл самый старый (A)", _host.live_texts() == PackedStringArray(["B", "C", "D"]))
	_host.clear()
	_check("clear() снимает все", _host.live_count() == 0)

	# один ключ: обновление на месте
	Toasts.say("x1", Toasts.INFO, 30.0, &"k")
	Toasts.say("x2", Toasts.WARN, 30.0, &"k")
	_check("ключ: второй вызов не добавляет тост", _host.live_count() == 1)
	_check("ключ: текст и вид обновились", _host.live_texts() == PackedStringArray(["x2"]) and _host.live_kind(&"k") == Toasts.WARN)
	Toasts.clear(&"k")
	_check("clear(ключ) снимает тост", _host.live_count() == 0)

	# без ключа не склеивается, пустой текст игнорируется, неизвестный вид это info
	Toasts.say("p", Toasts.INFO, 30.0)
	Toasts.say("p", Toasts.INFO, 30.0)
	Toasts.say("", Toasts.INFO, 30.0)
	_check("без ключа два тоста, пустой текст игнорируется", _host.live_count() == 2)
	_host.clear()
	Toasts.say("v", &"нет_такого", 30.0, &"unk")
	_check("неизвестный вид становится info", _host.live_kind(&"unk") == Toasts.INFO)
	_host.clear()

	# «Нечего отменять»: частые нажатия обновляют один тост
	Toasts.nothing_to_undo()
	Toasts.nothing_to_undo()
	_check("отмена: два вызова дают один тост «Нечего отменять»",
			_host.live_count() == 1 and _host.live_texts() == PackedStringArray([Toasts.NOTHING_TO_UNDO]))
	_host.clear()

	# BuildRefusal без призрака отдаёт запасной текст, а не пустую строку
	_check("BuildRefusal: без призрака запасной текст", BuildRefusal.reason(null) == BuildRefusal.FALLBACK)

	# нет хоста: сообщение ждёт в очереди и показывается, когда хост появился
	_host.get_parent().free()
	Toasts.say("в очереди", Toasts.OK, 30.0)
	_host = _make_host()
	_check("очередь: сообщение дошло до нового хоста", _host.live_texts() == PackedStringArray(["в очереди"]))


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.physical_keycode:
		KEY_1:
			Toasts.say("Информационное сообщение", Toasts.INFO)
		KEY_2:
			Toasts.say("Насыпь зафиксирована, узлов поля: 12 (Ctrl+Z отменит)", Toasts.OK)
		KEY_3:
			Toasts.say("Здесь нет пенопласта", Toasts.WARN)
		KEY_4:
			Toasts.say("Налезает на другой лист", Toasts.BAD)
		KEY_5:
			var kinds := [Toasts.INFO, Toasts.OK, Toasts.WARN, Toasts.BAD, Toasts.INFO]
			for k: StringName in kinds:
				_spam += 1
				Toasts.say("Сообщение %d" % _spam, k, 4.0)
		KEY_6:
			Toasts.nothing_to_undo()
		KEY_7:
			Toasts.say("Длинное сообщение: итог по насыпи, узлов поля 128, пропущено 4, причина первого пропуска выше трака слишком большая высота, вторая часть текста нужна для проверки переноса строк в тосте", Toasts.WARN, 6.0)
		KEY_8:
			Toasts.say("Висит, пока не снимут (клавиша 9)", Toasts.INFO, 0.0, &"sticky")
		KEY_9:
			Toasts.clear()
		KEY_T:
			_light = not _light
			_host.theme = load(LIGHT if _light else DARK) as Theme
