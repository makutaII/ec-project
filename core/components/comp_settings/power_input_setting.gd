class_name PowerInputSetting extends ComponentSettings

# XX claude-wire W8b (новый файл)
## Входная клемма потребителя в паспорте объекта (C_PowerInput): шина аксессуаров, питающая сеть или управляющий сигнал.
## Профиль потребителя описывает, как объект реагирует на напряжение и полярность (подробно: C_PowerInput).

## Вид клеммы: ACCESSORY шина 12 В, SUPPLY сеть, SIGNAL управление
@export var kind: PowerTerminal.Kind = PowerTerminal.Kind.ACCESSORY
## Положение клеммы на объекте, u (локальные координаты)
@export var offset := Vector3(0.0, 1.0, 0.0)
## Рабочее напряжение, В. -1: по умолчанию вида (шина 12, сеть 230, сигнал 0)
@export var nominal_v := -1.0
## Полярность важна (светодиод, мотор)
@export var polarity_sensitive := false
## Как потребитель берёт питание: CONTINUOUS (лампа), MOTOR, PULSE (соленоид), LOGIC (вход управления). -1: по умолчанию вида (сигнал: LOGIC)
@export_enum("По умолчанию вида:-1", "CONTINUOUS:0", "MOTOR:1", "PULSE:2", "LOGIC:3") var demand := -1
## Рабочий ток, А (падение на резисторах цепи)
@export var current_a := 0.02


func create_component(entity: Entity) -> Component:
	var comp: C_PowerInput
	match kind:
		PowerTerminal.Kind.SUPPLY:
			comp = C_SupplyTerminal.new()
		PowerTerminal.Kind.SIGNAL:
			comp = C_SignalTerminal.new()
		_:
			comp = C_BusTerminal.new()
	comp.offset = offset
	comp.nominal_v = nominal_v
	comp.polarity_sensitive = polarity_sensitive
	if demand >= 0:
		comp.demand = demand as C_PowerInput.Demand
	comp.current_a = current_a
	entity.add_component(comp)
	return comp
