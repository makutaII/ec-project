#!/usr/bin/env python3
"""Проверка масштаба модели и эталонных плоскостей (tools/blender/ec_model_tools.py, блок scale-math) без Blender:  python tools/test_scale_tools.py

Блоки `pantograph-math` (единицы UNIT_MM) и `scale-math` вынимаются из файла и исполняются отдельно (модуль целиком требует bpy).
Проверяется: перевод известных размеров (мм модели H0, метры прототипа) в единицы игры, множитель масштаба, ошибки, сетка плоскости (число клеток,
грани вверх, высота), и свойство, на котором стоит scale_model: масштаб мира вокруг начала равен масштабу переносов всех матриц цепочки родителей
плюс масштаб мешей.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "blender", "ec_model_tools.py")
fails = []


def check(label, ok, extra=""):
    print(("PASS " if ok else "FAIL ") + label + ("" if ok else "  " + str(extra)))
    if not ok:
        fails.append(label)


def close(x, y, eps=1e-9):
    return abs(x - y) <= eps


text = open(SRC, encoding="utf-8").read()
ns = {"math": math}
for name in ("pantograph-math", "scale-math"):
    a = text.index("# >>> " + name)
    b = text.index("# <<< " + name)
    exec(compile(text[a:b], SRC + "#" + name, "exec"), ns)
P = type("P", (), ns)

# ---- известные размеры в единицах игры
check("колея 16.5 мм это 1.65 единицы (как у эталонных рельсов)", close(P.scale_target_units(16.5, "MM"), 1.65))
check("высота оси буфера 12.2 мм это 1.22 единицы", close(P.scale_target_units(12.2, "MM"), 1.22))
check("колея прототипа 1.435 м совпадает с 1.65 единицы (в пределах 0.1%)", abs(P.scale_target_units(1.435, "M") - 1.65) < 0.002, P.scale_target_units(1.435, "M"))
check("16 единиц это 160 мм модели и 13.92 м прототипа", close(P.scale_describe(16.0)[0], 160.0) and close(P.scale_describe(16.0)[1], 13.92))
check("шаблоны: колея и буфер заданы в мм модели", P.SCALE_PRESETS["GAUGE"][1:3] == (16.5, "MM") and P.SCALE_PRESETS["BUFFER"][1:3] == (12.2, "MM"))
check("шаблоны колёсной пары: B 14.4, по гребням B+2T 16.0, по ободам B+2N 20.0 мм", P.SCALE_PRESETS["WHEEL_B"][1] == 14.4 and close(P.SCALE_PRESETS["WHEEL_FLANGE"][1], 14.4 + 2 * 0.8) and close(P.SCALE_PRESETS["WHEEL_RIM"][1], 14.4 + 2 * 2.8))
check("шаблоны колёсной пары в единицах: 1.44, 1.60, 2.00", close(P.scale_target_units(14.4, "MM"), 1.44) and close(P.scale_target_units(16.0, "MM"), 1.6) and close(P.scale_target_units(20.0, "MM"), 2.0))
check("у каждого шаблона подпись, значение, единица и пояснение", all(len(v) == 4 and v[2] in ("MM", "M") and v[1] > 0 for v in P.SCALE_PRESETS.values()))

# ---- множитель
check("множитель: измерено 1.45, нужно 1.65", close(P.scale_factor(1.45, 1.65), 1.65 / 1.45))
check("множитель 1 при совпадении", close(P.scale_factor(1.65, 1.65), 1.0))


def raises(fn, *a):
    try:
        fn(*a)
    except ValueError:
        return True
    return False


check("ошибка: нулевой измеренный размер", raises(P.scale_factor, 0.0, 1.0))
check("ошибка: неположительный известный размер", raises(P.scale_target_units, 0.0, "MM") and raises(P.scale_target_units, -1.0, "M"))
check("ошибка: неизвестная единица", raises(P.scale_target_units, 1.0, "KM"))

# ---- расстояние между буферами и предельный габарит (NEM 303, NEM 301)
check("шаблон: расстояние между центрами буферов 20.0 мм это 2.00 единицы", P.SCALE_PRESETS["BUF_SPACING"][1:3] == (20.0, "MM") and close(P.scale_target_units(20.0, "MM"), 2.0))
check("шаблоны габарита: ширина B1 40 мм = 4.0, высота H4 55 мм = 5.5", P.SCALE_PRESETS["ENV_WIDTH"][1] == 40.0 and P.SCALE_PRESETS["ENV_HEIGHT"][1] == 55.0 and close(P.scale_target_units(55.0, "MM"), 5.5))
check("все шаблоны заданы в мм модели", all(v[2] == "MM" for v in P.SCALE_PRESETS.values()))
check("размах буферов: X = ±1.0 (по четыре буфера) даёт 2.0", close(P.buffer_span([-1.0, 1.0, -1.0, 1.0]), 2.0))
check("размах буферов: 1.05 и -0.95 даёт 2.0; множитель к 2.00 равен 1", close(P.buffer_span([1.05, -0.95]), 2.0) and close(P.scale_factor(2.0, P.scale_target_units(20.0, "MM")), 1.0))
check("ошибка: один буфер или буферы на одном X", raises(P.buffer_span, [0.5]) and raises(P.buffer_span, [1.0, 1.0]) and raises(P.buffer_span, []))

# ---- высота буфера над рельсом по модели
check("буфер над рельсом: центры буферов 0.0 и 0.02, низ колёс -1.2 и -1.22 даёт 1.23", close(P.buffer_rail_height([0.0, 0.02], [-1.2, -1.22]), 1.23))
check("буфер над рельсом: среднее по буферам, минимум по колёсам", close(P.buffer_rail_height([1.0, 1.0, 1.2, 1.2], [0.1, 0.3]), 1.0))
check("ошибка: нет буферов или нет колёс", raises(P.buffer_rail_height, [], [0.0]) and raises(P.buffer_rail_height, [0.0], []))
# множитель по высоте буфера: измерено 1.0622 (из жизни), известно 12.2 мм
check("множитель по буферу: измерено 1.0622, нужно 1.22 даёт 1.1486", abs(P.scale_factor(1.0622, P.scale_target_units(12.2, "MM")) - 1.1486) < 5e-5)

# ---- сетка плоскости
v, f = P.ref_grid(8.0, 25.0, 1.0, -1.061)
check("сетка 8 x 25: 9 x 26 вершин и 200 клеток", len(v) == 9 * 26 and len(f) == 200, (len(v), len(f)))
check("сетка: все вершины на заданной высоте, границы ±4 и ±12.5", all(close(q[2], -1.061) for q in v) and close(min(q[0] for q in v), -4.0) and close(max(q[1] for q in v), 12.5))
up = True
for q in f:
    a, b, c = v[q[0]], v[q[1]], v[q[2]]
    nz = (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])
    up = up and nz > 0
check("сетка: грани смотрят вверх", up)
check("сетка: клетка равна шагу", close(v[1][0] - v[0][0], 1.0) and close(v[9][1] - v[0][1], 1.0))
v2, f2 = P.ref_grid(0.4, 0.4, 1.0, 0.0)
check("сетка меньше шага: хотя бы одна клетка", len(f2) == 1)


# ---- свойство, на котором стоит scale_model
def mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def make(th, tx, ty, tz):
    c, s = math.cos(th), math.sin(th)
    return [[1, 0, 0, tx], [0, c, -s, ty], [0, s, c, tz], [0, 0, 0, 1]]


def scale_tr(m, f):
    return [[m[0][0], m[0][1], m[0][2], m[0][3] * f], [m[1][0], m[1][1], m[1][2], m[1][3] * f], [m[2][0], m[2][1], m[2][2], m[2][3] * f], [0, 0, 0, 1]]


f = 1.37
chain = [make(0.0, 0.0, 1.0, 3.0), make(0.4, 0.0, 0.2, 0.5), make(-0.7, 0.1, -0.3, 0.9), make(0.2, 0.0, 0.6, 0.0)]   # родитель > ... > деталь (положение и поворот)
pt = (0.2, 1.5, -0.8, 1.0)   # вершина меша детали (в осях детали)
w1 = chain[0]
for m in chain[1:]:
    w1 = mat_mul(w1, m)
w1 = [sum(w1[i][k] * pt[k] for k in range(4)) for i in range(3)]
w2 = scale_tr(chain[0], f)
for m in chain[1:]:
    w2 = mat_mul(w2, scale_tr(m, f))
w2 = [sum(w2[i][k] * (pt[k] * (f if k < 3 else 1.0)) for k in range(4)) for i in range(3)]
check("масштаб переносов цепочки и мешей равен масштабу мира вокруг начала", all(close(w2[i], w1[i] * f, 1e-9) for i in range(3)), (w1, w2))

print()
print("Все проверки пройдены" if not fails else "Провалено: %d" % len(fails))
sys.exit(1 if fails else 0)
