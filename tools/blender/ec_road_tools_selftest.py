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
s[5]["loc"] = s[5]["bmin"] = s[5]["bmax"] = (0.6, 2.4, 0.5)   # headlight_l справа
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

print("== Классы и масштаб")
check("легковая в классе car без предупреждений", counts(good(), {"unit_scale": 1.0, "variant": "car"})[3] == 0)
check("легковая как автобус: предупреждения", counts(good(), {"unit_scale": 1.0, "variant": "bus"})[3] >= 3)
check("шире полосы: ошибка", any(lv == "ERROR" for lv, _ in m.check_envelope("car", {"width": 6.0})))
check("12.18 м натуры = 14.0 ед.", abs(m.size_in_units(12.18, "REAL") - 14.0) < 0.001)
check("50 мм модели = 5 ед.", m.size_in_units(50.0, "MM") == 5.0)
check("множитель до типовой длины автобуса", abs(m.scale_factor(7.0, m.class_target("bus", "LENGTH")) - 2.0) < 1e-9)
check("диаметр колеса класса", abs(m.class_target("truck", "WHEEL_D") - 1.2) < 1e-9)
check("у эталона автобуса 4 колеса и шасси", sum(1 for r in m.car_refs("bus") if r[1] == "wheel") == 4 and any(r[0] == "chassis" for r in m.car_refs("bus")))

print("== Свет, зеркала, роли")
s = good()
s += [box_m for box_m in (mesh("Mirror_L", "mirror_l", "Car_Body", (-1.4, 1.0, 1.0), (-1.55, 0.9, 0.9), (-1.25, 1.1, 1.1)),
                          mesh("Mirror_R", "mirror_r", "Car_Body", (1.4, 1.0, 1.0), (1.25, 0.9, 0.9), (1.55, 1.1, 1.1)))]
_l, _n, _e, _w = counts(s, {"unit_scale": 1.0, "variant": "car"})
check("зеркала не входят в ширину", abs(_n["width"] - 2.2) < 0.01 and _w == 0)
s = good()
s.append(mesh("Plafon", "marker_f_1", "Car_Body", (0, 0, 0), (-0.5, 2.3, 1.0), (-0.3, 2.4, 1.1), mats=("emit_marker",)))
check("плафон мешем с origin в нуле: без предупреждений", counts(s)[3] == 0)
s[-1]["role"] = "marker_r_1"
check("задний габарит спереди: предупреждение", counts(s)[3] == 1)
check("номера маяков идут по свободным", m.next_roles("beacon_1", {"beacon_1", "beacon_3"}, 3) == ["beacon_2", "beacon_4", "beacon_5"])
check("задний ход сзади", m.sign_for("reverse_1") == (0, -1) and m.next_roles("reverse_1", set(), 2) == ["reverse_1", "reverse_2"])
check("обычная роль не нумеруется", m.next_roles("body", set(), 2) == ["body", "body"])
check("подпись роли", "beacon_2" in m.role_text("car", "Lamp", "beacon_2") and "роли нет" in m.role_text("car", "Cube", None))

s = good()
s.append(mesh("marker_r_1", "marker_s_9", "Car_Body", (0.9, -2.3, 1.0), (0.8, -2.4, 0.9), (1.0, -2.2, 1.1), mats=("emit_marker",)))
s.append(empty("bumper_f", "bumper_f", "Car_Body", (0.0, 2.4, 0.7)))
s.append(empty("guide_point", "bumper_f", "Car_Body", (6.4, 1.0, 0.7)))
_text = " ".join(t for _, t in m.run_check("car", s, {"unit_scale": 1.0})[0])
check("имя не та роль, точка вне модели, роль дважды", "имя это роль" in _text and "вне габарита" in _text and "сразу у" in _text)

print("== Прицепы и эталон")


def trailer():
    body = mesh("Trailer_Body", "body", None, (0, 0, 0), (-1.45, -4.0, 0.5), (1.45, 4.0, 3.0), mats=("paint_body",))
    w = [mesh("Wheel_%d" % i, "wheel_%d" % i, "Trailer_Body", (x, -1.6, 0.6), (x - 0.25, -2.2, 0.0), (x + 0.25, -1.0, 1.2), mats=("rubber_t",),
              props={"radius": 0.6, "steer": 0, "driven": 0}) for i, x in ((1, -1.2), (2, 1.2))]
    return [body] + w + [empty("coupler", "coupler", "Trailer_Body", (0, 3.8, 0.8)),
                         empty("taillight_l", "taillight_l", "Trailer_Body", (-0.9, -4.0, 1.0)), empty("taillight_r", "taillight_r", "Trailer_Body", (0.9, -4.0, 1.0))]


_l, _n, _e, _w = counts(trailer(), {"unit_scale": 1.0, "variant": "trailer"})
check("прицеп с двумя колёсами без ошибок и предупреждений", _e == 0 and _w == 0)
s = trailer()
s[3] = empty("coupler", "coupler", "Trailer_Body", (0, 3.8, 1.4))
s[1]["props"]["driven"] = 1
check("высота сцепки и ведущее колесо: предупреждения", counts(s, {"unit_scale": 1.0, "variant": "trailer"})[3] == 2)
check("эталон полуприцепа: четыре колеса и шкворень", sum(1 for r in m.car_refs("semitrailer") if r[1] == "wheel") == 4
      and any(r[0] == "coupler" for r in m.car_refs("semitrailer")))
check("свой размер и диаметр колеса", any(r[0] == "wheel_fl" and abs(r[3][1] - 0.5) < 1e-9 for r in m.car_refs("car", {"wheel_radius": 0.5}))
      and abs(m.class_target("car", "LENGTH", {"length": 4.6}) - 4.6) < 1e-9)
check("точки прицепа без фар", "coupler" in m.KINDS["car"].default_points({"variant": "trailer", "width": 2.9, "length": 8, "height": 4, "center_y": 0})
      and "headlight_l" not in m.KINDS["car"].default_points({"variant": "trailer", "width": 2.9, "length": 8, "height": 4, "center_y": 0}))

print("== Индикаторы")


def box(name, role, parent, c, size):
    return mesh(name, role, parent, c, tuple(c[i] - size[i] * 0.5 for i in range(3)), tuple(c[i] + size[i] * 0.5 for i in range(3)), tris=100)


def signal():
    body = box("Signal_Body", "body", None, (0, 0, 2.4), (0.5, 0.4, 4.8))
    body["loc"] = (0, 0, 0)
    return [body, box("Lamp0", None, "Signal_Body", (0, -0.2, 4.5), (0.34, 0.34, 0.34)),
            box("Lamp1", None, "Signal_Body", (0, -0.2, 4.0), (0.34, 0.34, 0.34)), empty("Click", None, "Signal_Body", (0, 0, 4.25))]


def ind(snap, style="signal"):
    lines, nums, errs = m.run_check("indicator", snap, {"unit_scale": 1.0, "variant": style})
    return errs, sum(1 for lv, _ in lines if lv == "WARN"), lines


check("хороший светофор", ind(signal())[:2] == (0, 0))
check("Click переведён в координаты Godot", any("(0.00, 4.25, -0.00)" in t or "(0.00, 4.25, 0.00)" in t for _, t in ind(signal())[2]))
s = signal()
del s[2]
check("одна лампа у светофора: ошибка", ind(s)[0] >= 1)
s = signal()
s[1], s[2] = dict(s[1], name="Lamp1"), dict(s[2], name="Lamp0")
check("зелёная выше красной: ошибка", ind(s)[0] >= 1)
s = signal()
del s[3]
check("нет Click: предупреждение", ind(s)[1] >= 1)
for style in m.INDICATOR_STYLES:
    check("эталон «%s» строится" % style, len(m.indicator_refs(style)) >= 3)

print("== Итого: %s" % ("всё прошло" if fails == 0 else "провалено проверок: %d" % fails))
sys.exit(1 if fails else 0)
