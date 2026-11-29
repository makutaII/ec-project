class_name C_SignalTerminal extends C_PowerInput

# XX claude-wire W8b (новый файл)
## Вход управления на объекте (сигнал, переезд, привод стрелки, реле): клемма SIGNAL, к ней идёт провод от выхода датчика, кнопки, геркона или
## декодера (источник вида SIGNAL, уровень PowerTerminal.level). signal_level() это ИЛИ по всем доступным выходам. Объект сам решает, что делать
## по фронту сигнала (импульс кнопки, занятость участка). Уровень источника меняется на лету, пересчёт графа не нужен.


func _init() -> void:
	kind = PowerTerminal.Kind.SIGNAL
	key = &"signal"
	demand = Demand.LOGIC


func _comp_name() -> String:
	return "C_SignalTerminal"
