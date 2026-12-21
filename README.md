# GDD — Simulator of Tabletop Railway


**Simulator of Tabletop Railway** — cozy-симулятор создания и эксплуатации настольной железной дороги.

## Related Documents
- [ATTN_GDD.md](ATTN_GDD.md) — game vision, core loop, modes, progression.
- [ATTN_TDD.md](ATTN_TDD.md) — техническая архитектура и реализация.
- [ATTN_10_dc_power_system.md](docs/ATTN_10_dc_power_system.md) — DCS: электропитание, правила режимов.
- [ATTN_12_switches.md](docs/ATTN_12_switches.md) — Стрелки, кроссы и другие объекты.
- [ATTN_13_TerrainTools.md](ATTN_13_TerrainTools.md) — Конструктор рельефа (Terrain Tools)
- [ATTN_14_observe_room.md](ATTN_14_observe_room.md) — Observe: атмосфера, свет и комната
- [ATTN_15_track_styles.md](docs/ATTN_15_track_styles.md) — Track Styles:  Стили траков
- [ATTN_16_mechanisms.md](docs/ATTN_16_mechanisms.md) — Механизмы и свет.
- [ATTN_17_ui.md](ATTN_17_ui.md) — UI и контроллеры интерфейса: архитектура, раскладка, панели, хоткеи, тема, каталог траков, не начатые этапы.
- [ATTN_18_icon_studio.md](docs/ATTN_18_icon_studio.md) — Icon Studio: сцена-инструмент для генерации иконок и скриншотов объектов (реализовано).
- [ATTN_19_game_flow.md](ATTN_19_game_flow.md) — Цикл игры и экраны: меню, пауза, роутер сцен, быстрый запуск (набросок).
- [ATTN_20_track_studio.md](docs/ATTN_20_track_studio.md) — Track Studio: редактор стилей траков и ресурсов для них (материалы из PBR-наборов, шпалы, профили, хоткеи).
- [0_ATTN_21_dcc.md](0_ATTN_21_dcc.md) — DCC (заглушка).
- [ATTN_22_library.md](ATTN_22_library.md) — Library (Model Studio): коллекция, кастомизация, сборка и генерация зданий, план L0–L12.
- [ATTN_23_layout_table.md](docs/ATTN_23_layout_table.md) — Подмакетник (Layout Table): кастомизация, модули, крепление, задник, подстольный слой, план T0–T10; провода под столом: аудит и план W0–W9 (§23.9).
- [ATTN_24_model_pipeline.md](docs/ATTN_24_model_pipeline.md) — Модели из Blender: экспорт в `.glb`, роли, покраска, механизмы, свет.
- [ATTN_25_rooms.md](ATTN_25_rooms.md) — Комнаты: активная комната, Room Studio, Observe без комнаты, пайплайн Blender для комнат, инструкции.
- [ATTN_26_sound.md](ATTN_26_sound.md) — Звук: аудит, архитектура (`C_Sound`, `SND`), план S1–S4 (звук движения на DC, остальные объекты, интерфейс, музыка), минимальный набор звуковых файлов, декодер (DC как урезанный DCC) после основы DCC.
- [ATTN_27_coaster.md](docs/ATTN_27_coaster.md) — Coaster: дорога без электроприводов («американские горки»): режим, геометрия траков, физика и сход, привод (цепной подъёмник, бустеры), flex и крен, заезд на время.
- [ATTN_31_terrain_materials.md](ATTN_31_terrain_materials.md) — Рельеф и листы: удаление гипса, стены, единая кисть, материалы, тоннели (план TM1–TM8).
- [ATTN_30_difficulty.md](ATTN_30_difficulty.md) — Уровни сложности: общие пресеты Простой, Стандарт, Реалистичный, Пользовательский, ворота G1–G4, путь разработки сверху вниз, шаблон раздела системы, статус по системам.
- [ATTN_29_buildings.md](ATTN_29_buildings.md) — Генератор зданий: устройство v1 (`BuildingSpec`, раскладка, построитель, Library и Build), аудит v1, план v2 (стили, каталог сегментов из `.glb`).
- [ATTN_28_car_system.md](ATTN_28_car_system.md) — Car System: автодороги и машины (аналоговый уровень, справка по реальным системам Faller, Viessmann, Wunderland, план CS0–CS7).
- [PROMPT_DOC_TEMPLATE.md](docs/PROMPT_DOC_TEMPLATE.md) — Промпт и шаблон: как привести документ раздела к единому виду (принципы, инструкции для разработчика, ИИ и пользователя, замечания и доработки).
