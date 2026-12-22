"""Самопроверка логики ec_road_tools.py без Blender: python tools/blender/ec_road_tools_selftest.py
Прогоняет проверку машины на синтетических снимках сцены (хороший и испорченный) и печатает итог. Код возврата 1 при расхождении."""
import importlib.util
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("ec_road_tools", os.path.join(here, "ec_road_tools.py"))
m = importlib.util.module_from_spec(spec)
sys.modules["ec_road_tools"] = m
spec.loader.exec_module(m)

fails = 0


def check(title, ok):
    global fails
    if not ok:
        fails += 1
    print(("  OK    " if ok else "  FAIL  "), title)


def mesh(name, role, parent, loc, bmin, bmax, props=None, mats=("paint_body",), tris=800, uv=2):
    return {"name": name, "type": "MESH", "role": role, "parent": parent, "loc": loc, "rot": (0, 0, 0), "scale": (1, 1, 1),
            "bmin": bmin, "bmax": bmax, "tris": tris, "mats": list(mats), "uv": uv, "props": props or {}, "actions": []}


def empty(name, role, parent, loc):
    return {"name": name, "type": "EMPTY", "role": role, "parent": parent, "loc": loc, "rot": (0, 0, 0), "scale": (1, 1, 1),
            "bmin": loc, "bmax": loc, "tris": 0, "mats": [], "uv": 0, "props": {}, "actions": []}


def wheel(i, x, y, r=0.45, steer=0, driven=0):
    return mesh("Wheel_%d" % i, "wheel_%d" % i, "Car_Body", (x, y, r), (x - 0.2, y - r, 0.0), (x + 0.2, y + r, 2 * r),
                {"radius": r, "steer": steer, "driven": driven}, ("rubber_tire",), 200)


def good():
    s = [mesh("Car_Body", "body", None, (0, 0, 0), (-1.0, -2.4, 0.0), (1.0, 2.4, 1.6), mats=("paint_body", "glass_window"), tris=6000)]
    s += [wheel(1, -0.9, 1.5, steer=1), wheel(2, 0.9, 1.5, steer=1), wheel(3, -0.9, -1.5, driven=1), wheel(4, 0.9, -1.5, driven=1)]
    for role, x, y in (("headlight_l", -0.6, 2.4), ("headlight_r", 0.6, 2.4), ("taillight_l", -0.6, -2.4), ("taillight_r", 0.6, -2.4)):
        s.append(empty("pt_" + role, role, "Car_Body", (x, y, 0.5)))
    s.append(empty("pt_guide", "guide_point", "Car_Body", (0, 1.5, 0)))
    return s


def counts(snap, opts=None):
    lines, nums, errs = m.run_check("car", snap, opts or {"unit_scale": 1.0})
    return lines, nums, errs, sum(1 for lv, _ in lines if lv == "WARN")


print("== Хорошая модель")
lines, nums, errs, warns = counts(good())
check("ошибок нет (получилось %d)" % errs, errs == 0)
check("предупреждений нет (получилось %d)" % warns, warns == 0)
check("числа: длина 4.8, ширина 2.2 (колёса выступают), высота 1.6, радиус 0.45, база 3.0", abs(nums["length"] - 4.8) < 0.01 and abs(nums["width"] - 2.2) < 0.01
      and abs(nums["height"] - 1.6) < 0.01 and abs(nums["wheel_radius"] - 0.45) < 0.001 and abs(nums["wheelbase"] - 3.0) < 0.001)

print("== Испорченные")
s = good()
s = [o for o in s if o["role"] != "body"]
check("нет кузова: ошибка", counts(s)[2] >= 1)
s = good()
for o in s:
    if o["type"] == "MESH":
        o["bmin"] = (o["bmin"][0], o["bmin"][1], o["bmin"][2] + 0.5)
check("низ модели выше Z = 0: ошибка", counts(s)[2] >= 1)
s = good()
s = [o for o in s if o["role"] not in ("wheel_3", "wheel_4")]
check("колёс меньше четырёх: ошибка", counts(s)[2] >= 1)
s = good()
del s[1]["props"]["radius"]
check("у колеса нет radius: ошибка", counts(s)[2] >= 1)
s = good()
s[1]["loc"] = (-0.9, 1.5, 0.1)
check("ось колеса на неверной высоте: ошибка", counts(s)[2] >= 1)
s = good()
s[1]["parent"] = None
check("колесо не в кузове: ошибка", counts(s)[2] >= 1)
s = good()
for o in s:
    if o["role"] in ("wheel_1", "wheel_2"):
        o["props"]["steer"] = 0
check("нет рулевых колёс: предупреждение", counts(s)[3] >= 1)
s = good()
s[5]["loc"] = (0.6, 2.4, 0.5)   # headlight_l справа
check("левая фара справа: предупреждение", counts(s)[3] >= 1)
s = good()
s = [o for o in s if o["role"] != "guide_point"]
check("нет guide_point: предупреждение", counts(s)[3] >= 1)
s = good()
s[0]["mats"] = ["Material.001"]
check("плохой материал: предупреждение", counts(s)[3] >= 1)
check("Unit Scale не 1: ошибка", counts(good(), {"unit_scale": 0.01})[2] >= 1)
s = good()
s[0]["tris"] = 50000
check("слишком много треугольников: ошибка", counts(s)[2] >= 1)
s = good()
s[0]["rot"] = (0.5, 0, 0)
check("кузов не применён: ошибка", counts(s)[2] >= 1)

print("== Итого: %s" % ("всё прошло" if fails == 0 else "провалено проверок: %d" % fails))
sys.exit(1 if fails else 0)
