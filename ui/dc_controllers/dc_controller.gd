class_name DCController extends Panel

################################
## DC (Direct Current) Controller PWM
################################

## Базовый контроллер питания жд, все контроллеры дочерние от него
## DCC (Digital Command Control) будет потом
## 
## Ручка управляется родительской нодой HandlePower, 
## начальное положение и размер - Handle_texture
##
## Контроллер выдает питание в PowerControlleer, который занимается дальнейшей его обработкой
## Изначально предполагает pwm (ШИМ) структуру. То есть можно выбирать контур для регулировки мощностью. Однако простейшая реализация может быть только с общей регулировкой и наследуется из этого класса
## 
## Для каждого контроллера есть свой ресурс в папке object. Он используется при нажатии кнопки создания в меню лвл2


########################
##  Основные переменные
########################

## Ресурс с настройками экземпляра 
#var controller_setting :DCControllerSetting
var setting :DCControllerSetting

## Подача мощности в 0 - 100% с учетом направления +-. 
# текущий повер внутри контроллера
var power_local : int = 0 
#var power_memory : Dictionary[int, int] = {}

## Множитель мощности для умножения мощности. Не реализовано. Учитывать float!
var power_mult : float = 1.0

## Активный контур, в который передается питание. 0 - во все
var active_contour : int = -1

## Источник питания панели (PowerSource в PGM): команды, аварийный стоп и защита живут в нём, панель только ввод.
## Свой виртуальный пульт или 3D-пульт на столе, выбранный в SourceSelect (W10k)
var source: PowerSource
## XX claude-wire W10k: источник, который панель берёт при создании: 0 свой виртуальный пульт, иначе номер источника 3D-пульта.
## Задаёт DCPanelHost до add_child (смена дизайна, сейв)
var start_source_id := 0
## Панель управляет источником 3D-пульта (false: свой виртуальный)
var _on_pult := false
## Состояние источника, которое сейчас показывают ручка и слайдеры: чужие изменения (ручка 3D-пульта) панель замечает по отличию
var _seen: Array = []
## Панель сама шлёт команду: сигналы PGM в это время не повод догонять источник
var _sending := false
## Слайдер контура как в сцене (для виртуального пульта); у 3D-пульта он по числу его выводов
var _contour_max := 0.0
var _contour_ticks := 0
## Панель при создании открыта (true) или спрятана за левый край. Задает DCPanelHost до add_child (сейв, смена дизайна)
var open_on_start := true
## Идет синхронизация ручки с источником (загрузка, смена панели): команды в сеть не шлются
var _syncing := false

## Mаксимальный угол поворота ручки, чем меньше, тем надежней блокровка на крайних значениях
@export var handle_max_angle : int = 330
## Вращение ручки в обе стороны вместо переключателя полярности
@export var rotation_with_direction : bool = false


########################
##  Внутренние переменные и флаги 
########################

##REF проверить переменные, которые можно передавать через аргументы, чтобы не болтались в памяти
var sign_power = 1 # полярность 
var mouse_on_handle = false #мышь над ручкой
var mousepos # позиция мыши
var delta_a = 0 #дельта между углом мыши и ручки
var power_changing = false #идет изменение повер
var power_min = false #ручка в мин позиции
var power_max = false #ручка в макс позиции
var pre_a = 0 #предыдущее значение угла для расчетов



# ⚡Сигнал текущей power в обработчик powermanager
#signal change_power_pwm(power, contour)



########################
##   Переопределенные функции
########################

func _ready() -> void:
	_attach_source()
	
	# Имя контроллера на корпусе
	var _model_index = 'B' if rotation_with_direction else 'A'
	$ModelLabel.text += str(handle_max_angle) + _model_index
	
	# Открыта или скрыта панель: задает DCPanelHost из сейва или от прежней панели (U15)
	%ShowControllerButton.button_pressed = open_on_start
	_apply_visibility()
	_follow_tool_dock()
	
	# по умолчанию слайдер полярности есть, иначе настраиваем положение ручки
	if rotation_with_direction :
		%HandlePower.rotation_degrees = float (handle_max_angle) / 2
		$DirectionSliderLabels.visible = false
		$DirectionSlider.visible = false
	else:
		%HandlePower.rotation_degrees = 0 
	$HandlePower/Handle_texture.rotation_degrees = - float(handle_max_angle) / 2

	# Ручка по состоянию источника (смена дизайна панели, загрузка): питание не теряется
	sync_from_source()



## Берем источник из PGM: выбранный 3D-пульт (start_source_id), иначе свой виртуальный (свободный той же модели забираем,
## иначе создаем). Вызывается в начале _ready каждого дизайна
func _attach_source() -> void:
	_contour_max = %ContourSlider.max_value
	_contour_ticks = %ContourSlider.tick_count
	_take_source(start_source_id)
	# Новая или загруженная партия: ручка встает по источнику (ATTN_10 P5, D2)
	PGM.state_reset.connect(reset_handle)
	PGM.state_loaded.connect(sync_from_source)
	# XX claude-wire W10k: ручка и кнопки 3D-пульта, удаление пульта
	PGM.sources_changed.connect(_on_sources_changed)
	PGM.power_updated.connect(_on_power_updated)
	PGM.solver_stepped.connect(follow_source)
	var select := _source_select()
	if select != null:
		select.button_down.connect(fill_source_select)
		select.item_selected.connect(_on_source_selected)
		fill_source_select()


func _exit_tree() -> void:
	# Панель закрыта: источник остается на столе со своими командами, следующая панель его заберет
	PGM.detach_controller(source, self)
	# Снятая панель живет до конца кадра: сброс и загрузка сети ее больше не трогают
	for link: Array in [[PGM.state_reset, reset_handle], [PGM.state_loaded, sync_from_source], [PGM.sources_changed, _on_sources_changed],
			[PGM.power_updated, _on_power_updated], [PGM.solver_stepped, follow_source]]:
		var sig: Signal = link[0]
		if sig.is_connected(link[1]):
			sig.disconnect(link[1])


# ------ ВЫБОР ИСТОЧНИКА (W10k) ------

## Номер источника 3D-пульта, которым управляет панель; 0: свой виртуальный пульт
func bound_id() -> int:
	return source.id if _on_pult and source != null else 0


## Выбрать источник панели: 0 свой виртуальный пульт, иначе номер источника 3D-пульта. Прежний источник отпускается,
## его команды остаются
func bind_source(id: int) -> void:
	if id == bound_id() and source != null and PGM.sources.has(source):
		return
	PGM.detach_controller(source, self)
	_take_source(id)
	sync_from_source()
	fill_source_select()


func _take_source(id: int) -> void:
	var pult: PowerSource = PGM.pult_source(id) if id > 0 else null
	_on_pult = pult != null
	if _on_pult:
		source = pult
		PGM.attach_controller(source, self)
	else:
		var model: StringName = setting.model_id if setting != null else PowerModels.MULTI
		source = PGM.register_source(model, self)
	_apply_contour_range()


## У 3D-пульта слайдер контура по числу его выводов: -1 все, 0 никуда, дальше выводы
func _apply_contour_range() -> void:
	var slider := %ContourSlider as Slider
	var was := _syncing
	_syncing = true
	slider.max_value = float(source.outputs.size()) if _on_pult else _contour_max
	slider.tick_count = source.outputs.size() + 2 if _on_pult else _contour_ticks
	_syncing = was


func _source_select() -> OptionButton:
	return get_node_or_null("%SourceSelect") as OptionButton


## Список источников: свой виртуальный пульт и 3D-пульты на столе. Заполняется заново перед открытием списка
func fill_source_select() -> void:
	var select := _source_select()
	if select == null:
		return
	select.clear()
	select.add_item("Виртуальный пульт", 0)
	for s in PGM.pult_sources():
		select.add_item(_pult_title(s), s.id)
	select.select(maxi(select.get_item_index(bound_id()), 0))
	select.tooltip_text = select.text


## «Dual-cab №2 · выв. 3, 4 · x 35, z -20»: модель и номер источника (как в инфопанели пульта), выводы, место на столе
func _pult_title(s: PowerSource) -> String:
	var labels: PackedStringArray = []
	for o in s.outputs:
		labels.append(str(o.label))
	var title := "%s №%d · выв. %s" % [String(s.data().name), s.id, ", ".join(labels)]
	var pult := PGM.pult_of(s)
	if pult != null:
		var pos := pult.entity.global_position
		title += " · x %d, z %d" % [roundi(pos.x), roundi(pos.z)]
	return title


## Выбранный пульт передвинули: подпись закрытого списка догоняет
func _update_source_title() -> void:
	var select := _source_select()
	if select == null or not _on_pult or select.selected < 0 or select.get_item_id(select.selected) != source.id:
		return
	var title := _pult_title(source)
	if select.get_item_text(select.selected) != title:
		select.set_item_text(select.selected, title)
		select.tooltip_text = title


func _on_source_selected(index: int) -> void:
	bind_source(_source_select().get_item_id(index))


## Набор источников изменился. Выбранный 3D-пульт удалён: панель возвращается на свой виртуальный (D-8)
func _on_sources_changed() -> void:
	if _on_pult and PGM.pult_of(source) == null:
		PGM.detach_controller(source, self)
		_take_source(0)
		sync_from_source()
	fill_source_select.call_deferred()


func _on_power_updated(_label: int, _voltage: float) -> void:
	follow_source()


## Источник поменяли не с этой панели (ручка или «стоп» 3D-пульта): ручка и слайдеры догоняют.
## Пока игрок крутит ручку панели, не трогаем
func follow_source() -> void:
	if source == null or _syncing or _sending or power_changing:
		return
	if _source_state() != _seen:
		sync_from_source()
	_update_source_title()


func _source_state() -> Array:
	var res: Array = [source.id, source.estop, source.selected]
	for o in source.outputs:
		res.append_array([o.label, o.command])
	return res


## Открыта ли панель (кнопка у края экрана нажата)
func is_open() -> bool:
	return %ShowControllerButton.button_pressed


## Метка вывода по значению слайдера контура: -1 все, 0 никуда, дальше порядковый номер вывода источника
func _slider_to_label(v: int) -> int:
	if v <= 0 or source == null:
		return v
	return source.outputs[v - 1].label if v <= source.outputs.size() else v


func _label_to_slider(l: int) -> int:
	if l <= 0 or source == null:
		return l
	for i in source.outputs.size():
		if source.outputs[i].label == l:
			return i + 1
	return -1


## Команда, которую показывает ручка: у выбранного вывода, при «все» у первого с командой
func _shown_command() -> int:
	if source == null:
		return 0
	if source.selected > 0:
		var o := source.output_by_label(source.selected)
		if o != null:
			return o.command
	for o in source.outputs:
		if o.command != 0:
			return o.command
	return 0


## Ручка, слайдеры и кнопка по состоянию источника. Команды в сеть не шлются
func sync_from_source() -> void:
	if source == null:
		return
	_syncing = true
	power_changing = false
	var slider_v := _label_to_slider(source.selected)
	if %ContourSlider.max_value >= slider_v:
		%ContourSlider.set_value_no_signal(slider_v)
	active_contour = 0 if source.estop else _slider_to_label(int(%ContourSlider.value))
	var command := _shown_command()
	_apply_command_to_controls(command)
	current_power_local()
	# XX claude-wire W10k: подписи ровно по команде источника: угол ручки назад в проценты округляется вниз
	power_local = int(command * power_mult)
	_show_power()
	_syncing = false
	_seen = _source_state()


## Положение ручки (или слайдера) по команде в процентах со знаком
func _apply_command_to_controls(p: int) -> void:
	var angle: float
	if rotation_with_direction:
		angle = (float(p) / 2.0 + 50.0) / 100.0 * float(handle_max_angle)
	else:
		sign_power = -1 if p < 0 else 1
		$DirectionSlider.set_value_no_signal(sign_power)
		angle = absf(float(p)) / 100.0 * float(handle_max_angle)
	%HandlePower.rotation_degrees = angle
	# Ограничители ручки считают от нового положения, а не от того, где её оставила мышь
	pre_a = angle
	power_min = false
	power_max = false


## Сброс сети (PGM.state_reset): команды в источниках уже 0, ручка догоняет
func reset_handle() -> void:
	sync_from_source()


## Единственная точка отправки команды в сеть. При синхронизации молчит
func _send_power() -> void:
	if _syncing or source == null:
		return
	_sending = true
	PGM.set_command(active_contour, power_local, source)
	_sending = false
	_seen = _source_state()



## Контроль ручки
func _input(event) -> void:
	#освобождаем ручку
	if Input.is_action_just_released("lmb"):
		mousepos = get_viewport().get_mouse_position()
		power_changing = false

	# вращаем ручку
	if power_changing and event is InputEventMouseMotion:
		rotate_handle()



func _physics_process(_delta: float) -> void:
	# если ручку взяли, то смотрим позицию мыши
	if power_changing:
		mousepos = get_viewport().get_mouse_position()


########################
## Свои функции 
########################

## настройки передаются в объект перед реди
func new_setting(_setting: DCControllerSetting) -> void:
	setting = _setting 
	# Это нужно и для передачи туда текущего остояния питания
	rotation_with_direction = setting.rotation_with_direction
	handle_max_angle = setting.handle_max_angle
	name =  'DCControllerPanel'  # Имя не влияет ни на что пока



## Меняет текущее значение повер из положения ручки и позиции sign_power
## Вызывается при вращении ручки и смене полярности в слайдере
## Выдает сигнал для PowerController с контуром(только + ) питанием на нем
func current_power_local() -> void:
	var _handle_angle = %HandlePower.rotation_degrees
	#power_local  = int(power_mult * (round(_handle_angle / handle_max_angle*100) * sign_power))
	power_local  = int(power_mult * (_handle_angle / handle_max_angle * 100 * sign_power))
	# Пересчет если в обе стороны крутим
	if rotation_with_direction:
		power_local  =int(power_mult * (power_local - 50) * 2)
	_show_power()

	# Подача сигнала с питание в контур. -1 - во все выводы источника
	_send_power()


## Подписи и шкала по power_local. У дизайнов свои узлы
func _show_power() -> void:
	if power_local > 0 :
		%DirectionLabel.text = '🠊'
		%PowerProgressBar.fill_mode = 0
	elif power_local < 0 :
		%DirectionLabel.text = '🠈'
		%PowerProgressBar.fill_mode = 1
	else:
		%DirectionLabel.text = '-'
	
	%PowerProgressBar.value = abs(power_local)
	%ContourLabel.text = 'C: ' + str(active_contour)


## Обработка вращения ручки
func rotate_handle() -> void:
	# угол положения мыши относительно ручки в положении 0
	var mouse_a0 = floor( rad_to_deg(%HandlePower.global_position.angle_to_point(mousepos)))

	# угол положения мыши относительно ручки если ручка не в 0
	var mouse_a = mouse_a0 - delta_a
	
	# считаем угол в диапазоне 0-max_угол 
	var calibrating_a = calc_calibrating_angle(mouse_a)
	
	#фиксируем угол с учетом минмакс значений
	calibrating_a = check_minmax(calibrating_a, handle_max_angle) 
	%HandlePower.rotation_degrees = calibrating_a 
	
	# Выставляем значение power_local по углу ручки с учетом полярности и сигнал в повер контроллер
	current_power_local()




########################
## Служебные функции
########################

## Устанавливаем угол ручки с учетом диапазона и ограничителей
func check_minmax(calibrating_a, _max=270):
	if calibrating_a >= 0 and calibrating_a <= _max: # в диапазоне регулировки
		if power_min: #если завели в мин
			if calibrating_a < 20: # то пока не поставить в 20 и меньше ничего не будет
				power_min = false
			else:
				calibrating_a = 0
	
		elif power_max: #если завели в макс 
			if calibrating_a > _max - 20: # то пока не поставить в 250 и больше ничего не будет
				power_max = false
			else:
				calibrating_a = _max

	# если очень резко дергать, то проброс к минмакс в этом диапазоне
	elif pre_a <= 50:
		calibrating_a = 0
		power_min = true
		
	elif pre_a >= _max - 50:
		calibrating_a = _max
		power_max = true
		
	#если происходит перекидывание то обнуляем
	if calibrating_a > _max:
		printt('Error rortating handle! Set zero position.')
		calibrating_a = 0
		
	pre_a = calibrating_a
	return calibrating_a



## задаем угол в диапазоне 0-360
func calc_calibrating_angle(a)-> float:
	#устанавливаем а в 0-360
	if  a < 0:
		a += 360
	if a > 360:
		a -= floor(a / 360) * 360

	# Смещение на угол калибрате
	if a >= 360 :
		a -= 360 
	
	return a




########################
## Сигналы 
########################

## Переключатель слайдера направления 🠊🠈
func _on_direction_slider_value_changed(value: float) -> void:
	if rotation_with_direction:
		#направление подачи энергии - -1 +1
		match  int(value):
			1 : %DirectionLabel.text = '🠊'
			0 : %DirectionLabel.text = '-'
			-1 : %DirectionLabel.text = '🠈'
	sign_power = value
	current_power_local()



##Кнопка вкл\выкл видимости контроллера
func _on_show_controller_button_pressed() -> void:
	_apply_visibility()


## Положение над нижним рядом следует за его высотой и за размером окна. Зовут _ready базового класса
## и дизайнов со своим _ready (мини-дизайн базовый _ready не вызывает)
func _follow_tool_dock() -> void:
	get_viewport().size_changed.connect(_apply_visibility)
	var dock := get_tree().get_first_node_in_group(&"tool_dock_view") as ToolDockView
	if dock != null:
		dock.occupied_changed.connect(_apply_visibility)


## Положение панели: стоит над тем, что занимает нижний ряд у левого края (панель категорий или ToolDock),
## зазор 8 px; ряд спрятан: отступ от низа окна 12. Открытая или спрятанная за левый край.
## Индикаторы сетей живут отдельно (IndicatorDock над панелью), от панели не зависят (ATTN_23 W9f)
func _apply_visibility() -> void:
	var contr_size = $".".size
	var y_offset := 12.0
	var dock := get_tree().get_first_node_in_group(&"tool_dock_view") as ToolDockView
	if dock != null and dock.occupied_height() > 0.0:
		y_offset = dock.occupied_height() + 8.0
	var open: bool = %ShowControllerButton.button_pressed
	if open:
		$".".position = Vector2(5, get_viewport().get_visible_rect().size.y - contr_size.y - y_offset)
		%ShowControllerButton.text = '<'
	else :
		$".".position = Vector2( -contr_size.x , get_viewport().get_visible_rect().size.y - contr_size.y - y_offset)
		%ShowControllerButton.text = '>'



## мышь на ручке	
func _on_handle_texture_mouse_entered() -> void:
	mouse_on_handle = true



## мышь не на ручке
func _on_handle_texture_mouse_exited() -> void:
	mouse_on_handle = false



## События на ручке
func _on_handle_texture_gui_input(_event: InputEvent) -> void:
	#если мышь на ручке, нажата лкм повер не начали менять, то задаем старт
	if mouse_on_handle and Input.is_action_just_pressed("lmb") and !power_changing:
		mousepos = get_viewport().get_mouse_position()
		delta_a = floor(rad_to_deg(%HandlePower.global_position.angle_to_point(mousepos) - %HandlePower.rotation))
		power_changing = true
	
	# По пкм обнуляем ручку
	if mouse_on_handle and Input.is_action_just_pressed("rmb") and !power_changing:
		if rotation_with_direction :
			%HandlePower.rotation_degrees = float (handle_max_angle) / 2
		else:
			%HandlePower.rotation_degrees = 0 
		
		current_power_local()

## Слайдер для активного контура. -1 - питает все контуры
func _on_contour_slider_value_changed(value: float) -> void:
	if _syncing:
		return
	active_contour = _slider_to_label(int(value))
	if source != null:
		source.selected = active_contour
	%ContourLabel.text = 'C: ' + str(active_contour)
	# XX claude-wire W10k: у 3D-пульта ручка панели встаёт как ручка выбранного вывода
	if _on_pult:
		sync_from_source()
	elif source != null:
		_seen = _source_state()

	
