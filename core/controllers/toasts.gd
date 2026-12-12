extends Node
# class_name не задаём: это синглтон Toasts (autoload)

###########################
## Toasts. Короткие сообщения сверху экрана (ATTN_17 §17.6.10, T1)
###########################
## Игровой код говорит сюда, узлов UI не знает (как Hints и InfoTips). Виджеты рисует ToastHost
## в слое Toasts (ui/hud/toast_host.gd), он сам регистрируется в _ready.
##
##   Toasts.say("Насыпь зафиксирована, узлов поля: 12", Toasts.OK)
##   Toasts.say("Авария: ...", Toasts.BAD, Toasts.DEFAULT_SECONDS, &"crash:12:15")   # повтор с тем же ключом обновляет живой тост
##   Toasts.nothing_to_undo()   # Ctrl+Z, когда отменять нечего: одно сообщение для всех инструментов
##   Toasts.clear(&"undo")   # снять тост по ключу; clear() без ключа снимает все
##
## Виды: INFO (без знака), OK (● зелёный), WARN (! на PanelWarn), BAD (× красный). Неизвестный вид это INFO.
## seconds <= 0: тост висит, пока его не снимут через clear.
## Тост не заменяет подсказки у курсора и не ставит игру на паузу.
## Пока хоста нет (загрузка, тест без UI), сообщения ждут в очереди (до MAX_PENDING, старые вытесняются).

const INFO := &"info"
const OK := &"ok"
const WARN := &"warn"
const BAD := &"bad"
const DEFAULT_SECONDS := 3.0
const MAX_PENDING := 8
## Ctrl+Z при пустой истории (инструменты рельефа, терморезак, вода, гипс, кисть, секции, выбор): один тост на всех
const NOTHING_TO_UNDO := "Нечего отменять"
const NOTHING_TO_UNDO_SECONDS := 2.0
const KEY_UNDO := &"undo"

var _host: ToastHost
var _pending: Array[Dictionary] = []


## Показать сообщение. key: тот же ключ у живого тоста обновляет его (текст, вид, таймер), а не добавляет новый;
## пустой ключ никогда не склеивается
func say(text: String, kind: StringName = INFO, seconds: float = DEFAULT_SECONDS, key: StringName = &"") -> void:
	if text == "":
		return
	if is_instance_valid(_host):
		_host.push(text, kind, seconds, key)
		return
	if _pending.size() >= MAX_PENDING:
		_pending.pop_front()
	_pending.append({"text": text, "kind": kind, "seconds": seconds, "key": key})


## Ctrl+Z, когда отменять нечего. Ключ общий: частые нажатия обновляют один тост
func nothing_to_undo() -> void:
	say(NOTHING_TO_UNDO, INFO, NOTHING_TO_UNDO_SECONDS, KEY_UNDO)


## Снять тост по ключу; пустой ключ снимает все
func clear(key: StringName = &"") -> void:
	if key == &"":
		_pending.clear()
	else:
		for i in range(_pending.size() - 1, -1, -1):
			if _pending[i]["key"] == key:
				_pending.remove_at(i)
	if is_instance_valid(_host):
		_host.clear(key)


## Хост зовёт сам из своего _ready
func register_host(host: ToastHost) -> void:
	_host = host
	var queued := _pending.duplicate()
	_pending.clear()
	for p: Dictionary in queued:
		host.push(p["text"], p["kind"], p["seconds"], p["key"])


func unregister_host(host: ToastHost) -> void:
	if _host == host:
		_host = null
