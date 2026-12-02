class_name Coaster extends RefCounted

###########################
## 🎢 Coaster. Константы режима «горки» (ATTN_27)
###########################
## Дорога без электроприводов: деревянные лотки, вагоны катятся по инерции.
## Весь код режима живёт в core/coaster/, данные в data/coaster/ (правило выноса, ATTN_27 §27.10).
## Общие файлы проекта знают о режиме только по строкам-ключам (режим, категории, папка объектов) и
## помечены «XX claude-coaster»: список этих мест это то, что надо будет унести или заменить при выносе.
## Эти константы нужны коду самого Coaster, общие файлы их не используют.

## Режим игры (Global.current_mode, кнопка «CoasterButton» в TopBar)
const MODE := &"coaster"
## Категории каталога режима
const CAT_TRACK := &"coaster_track"
const CAT_CAR := &"coaster_car"
## Папка объектов (входит в Global.object_dirs)
const OBJECTS_DIR := "res://data/coaster/objects/"
## Профиль заезда: числа физики и пинка (правится в инспекторе)
const PROFILE: RideProfile = preload("res://data/coaster/ride_profile.tres")


## Группа вагонов горок (в неё входит C_RideCar, по ней вагоны находит RideSession)
const GROUP_CARS := &"coaster_ride_cars"
## Группа линий финиша горок (C_RideGate)
const GROUP_GATES := &"coaster_ride_gates"

## Идёт заезд (состояние «Заезд» RideSession): стройка заблокирована. Ставит только RideSession.
## Общие файлы (ToolController, SelectTool) спрашивают только это поле
static var ride_active := false


## Стройка закрыта: идёт заезд в режиме Coaster. Спрашивают ToolController и SelectTool (переключение на инструменты стройки, драг, Del)
static func build_locked() -> bool:
	return ride_active and Global.current_mode == MODE


## Сейчас включён режим Coaster
static func is_active() -> bool:
	return Global.current_mode == MODE


## Профиль заезда (единый ресурс на все вагоны горок)
static func profile() -> RideProfile:
	return PROFILE
