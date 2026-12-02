class_name EmitterConfig extends Resource

########################
## Описание одного излучателя дыма или пара вагона/локо. Массив лежит в WagonConfig.emitters.
## Исполняет C_Emitters (ATTN_24 §24.13): частицы создаются КОДОМ в точке из этого конфига, в модели ставится только якорь
## emit_<имя> (пустышка), его числа печатает glb_preflight, сам узел в игре не нужен (как у LightConfig).
########################
## Координаты, как у LightConfig: если anchor_role пусто, позиция в системе корня сцены модели (instance), -Z нос, +Z хвост,
## +Y вверх, +X вправо по ходу. Единицы: 1 юнит = 1 см модели.
## Частицы летят в мировых координатах: дым остаётся позади движущегося локо.

## Что управляет силой. THROTTLE: напряжение контроллера (0..100) от idle до полной; нет питания, нет излучения.
## ALWAYS: всегда на полную. STARTING: пар из цилиндровых кранов при трогании: есть тяга и скорость ниже speed_cutoff
enum Drive { THROTTLE, ALWAYS, STARTING }

@export var id: StringName = &"chimney"
## Подпись (F3, InfoPanel)
@export var title: String = "Труба"

@export_category("Где")
## Роль узла-родителя (Custom Property "role" либо имя узла). Пусто: корень сцены модели
@export var anchor_role: StringName = &""
@export var anchor_aliases: PackedStringArray = []
## Позиция в системе родителя
@export var position: Vector3 = Vector3.ZERO
## Куда летят частицы (в системе родителя). По умолчанию вверх
@export var direction: Vector3 = Vector3.UP

@export_category("Когда")
@export var drive: Drive = Drive.THROTTLE
## THROTTLE: сила при нулевой тяге, пока локо запитано (дым на холостом ходу), 0..1
@export_range(0.0, 1.0, 0.01) var idle: float = 0.25
## STARTING: скорость, юнит/с, с которой пар гаснет (на полпути ослабевает)
@export var speed_cutoff: float = 10.0
## Время, за которое сила меняется от нуля до полной, с (дым не включается рывком)
@export var response: float = 0.6

@export_category("Частицы")
## Частиц при полной силе (качество умножает: QualityPreset.emitter_scale)
@export_range(1, 300) var amount: int = 40
## Время жизни, с
@export var lifetime: float = 2.5
## Размер в начале и в конце жизни: клуб растёт, юнит
@export var size_start: float = 0.25
@export var size_end: float = 1.4
## Скорость вылета, юнит/с
@export var speed_min: float = 3.0
@export var speed_max: float = 6.0
## Разброс направления, °
@export var spread_deg: float = 12.0
## Подъём: ускорение вверх (тёплый дым и пар всплывают), юнит/с²
@export var rise: float = 2.0
## Торможение частиц воздухом
@export var damping: float = 0.3
## Цвет и непрозрачность в разгаре жизни (альфа)
@export var color: Color = Color(0.18, 0.18, 0.18, 0.75)
## Дальше от камеры не рисуется, юнит
@export var visible_range: float = 150.0

@export_category("Выхлопы в такт колеса")
## Выхлопов за оборот ведущего колеса (паровоз с двумя цилиндрами двойного действия: 4). 0: непрерывная струя без такта.
## С тактом частицы выпускаются кодом порциями (GPUParticles3D.emit_particle) по фазе C_Bogie.wheel_phase
@export_range(0, 12) var chuffs_per_rev: int = 0
## Сдвиг такта относительно фазы колеса (доля оборота 0..1): подгоняется под положение поршня и дышел
@export_range(0.0, 1.0, 0.01) var chuff_phase: float = 0.0
## Частиц в одном выхлопе при полной силе (качество умножает)
@export_range(1, 30) var puff_count: int = 4
## Не чаще стольких выхлопов в секунду: на большой скорости такт сливается в ровную струю
@export var max_puffs_per_sec: float = 8.0
## Выхлопов в секунду, когда колёса стоят (холостой ход под парами), по таймеру
@export var idle_puffs_per_sec: float = 2.0
