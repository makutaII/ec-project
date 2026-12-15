#!/usr/bin/env python3
"""Проверка процедурного пантографа (tools/blender/ec_model_tools.py, блок pantograph-math) и правил glb_preflight без Blender и Godot:  python tools/test_pantograph.py

Блок между маркерами `# >>> pantograph-math` и `# <<< pantograph-math` вынимается из файла и исполняется отдельно (модуль целиком требует bpy).
Что проверяется:
1. Числа NEM H0 (201, 202, 301) в единицах игры.
2. Цепочка родителей (основание > нижний рычаг > верхний рычаг > полоз) даёт ту же позу, что и замкнутая формула: конец нижнего рычага совпадает
   с шарниром верхнего, конец верхнего с шарниром полоза, полоз остаётся над основанием и горизонтальным, высота контакта в рабочем положении
   равна заданной (одноплечевой с коленом в обе стороны, ромб, Breit и Schmal); положение детали в осях родителя на ходе не меняется.
3. Геометрия: нормали наружу (положительный объём у каждой детали), UV1 и UV2 на каждый угол грани, острова UV2 не перекрываются.
4. Габарит сложенного по NEM 301 (H4, B2) и запас хода до верха рабочей зоны NEM 202.
5. Ошибки параметров (слишком низкая крыша, короткий рычаг, малое основание).
6. Ключи: кадры растут, первый ключ это покой.
7. glb_preflight на синтетическом .glb: составной механизм (сдвиг и поворот вместе) без лишнего предупреждения, габарит и рабочая высота.
"""
import json
import math
import os
import struct
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "blender", "ec_model_tools.py")
PREFLIGHT = os.path.join(HERE, "glb_preflight.py")
fails = []


def check(label, ok, extra=""):
    print(("PASS " if ok else "FAIL ") + label + ("" if ok else "  " + str(extra)))
    if not ok:
        fails.append(label)


text = open(SRC, encoding="utf-8").read()
a = text.index("# >>> pantograph-math")
b = text.index("# <<< pantograph-math")
ns = {"math": math}
exec(compile(text[a:b], SRC + "#pantograph-math", "exec"), ns)
P = type("P", (), ns)   # обращение ns по имени как к атрибутам


def close(x, y, eps=1e-9):
    return abs(x - y) <= eps


def signed_volume(verts, faces):
    v = 0.0
    for f in faces:
        for k in range(1, len(f) - 1):
            p0, p1, p2 = verts[f[0]], verts[f[k]], verts[f[k + 1]]
            v += (p0[0] * (p1[1] * p2[2] - p1[2] * p2[1]) - p0[1] * (p1[0] * p2[2] - p1[2] * p2[0]) + p0[2] * (p1[0] * p2[1] - p1[1] * p2[0])) / 6.0
    return v


# ---- 1. нормы (1 единица = 10 мм модели)
import re as _re
_bh = float(_re.search(r"^BUFFER_H = ([0-9.]+)", text, _re.M).group(1))
_bt = float(_re.search(r"^BUFFER_TOL = ([0-9.]+)", text, _re.M).group(1))
_fd = float(_re.search(r"^FLANGE_DEPTH = ([0-9.]+)", text, _re.M).group(1))
check("высота буфера NEM 303: 12.2 мм модели = 1.22 единицы, допуск ±0.5 мм = ±0.05", close(_bh, 1.22) and close(_bt, 0.05) and close(_bh, P.nem_mm(12.2)), (_bh, _bt))
check("высота гребня колеса по NEM 310: до 1.2 мм = 0.12 единицы", close(_fd, 0.12), _fd)
_pre = open(os.path.join(HERE, "glb_preflight.py"), encoding="utf-8").read()
check("glb_preflight держит те же буфер и гребень, что скрипт Blender", close(float(_re.search(r"^BUFFER_H = ([0-9.]+)", _pre, _re.M).group(1)), _bh) and close(float(_re.search(r"^BUFFER_TOL = ([0-9.]+)", _pre, _re.M).group(1)), _bt)
      and close(float(_re.search(r"^FLANGE_DEPTH = ([0-9.]+)", _pre, _re.M).group(1)), _fd) and close(float(_re.search(r"^UNIT_MM = ([0-9.]+)", _pre, _re.M).group(1)), P.UNIT_MM))
check("pan_params по умолчанию берёт буфер 12.2 мм", close(P.pan_params()["buffer_h"], 1.22))
check("масштаб проекта: 1 единица = 10 мм модели, 0.87 м прототипа", close(P.UNIT_MM, 10.0) and close(P.PROTO_M_PER_UNIT, 0.87) and close(P.PK * 0.87, 1.0))
check("NEM H0: провод 60/69/73 мм", close(P.NEM_WIRE[0], 6.0) and close(P.NEM_WIRE[1], 6.9) and close(P.NEM_WIRE[2], 7.3), P.NEM_WIRE)
check("NEM H0: рабочая зона 60..75 мм", close(P.NEM_WORK[0], 6.0) and close(P.NEM_WORK[1], 7.5), P.NEM_WORK)
check("NEM H0: габарит B2 27 мм, H4 55 мм", close(P.NEM_ENV_W, 2.7) and close(P.NEM_ENV_H, 5.5), (P.NEM_ENV_W, P.NEM_ENV_H))
check("NEM H0: нужная ширина вставки Breit 18 мм, Schmal 10 мм", close(P.NEM_USABLE["WIDE"], 1.8) and close(P.NEM_USABLE["NARROW"], 1.0))

# ---- 2. кинематика: цепочка родителей против замкнутой формулы
def rot(th, v):
    c, s = math.cos(th), math.sin(th)
    return (v[0], v[1] * c - v[2] * s, v[1] * s + v[2] * c)


def chain_world(p, u):
    """Мировые origin и повороты деталей по цепочке родителей: положение в осях родителя постоянно, поворот ключом"""
    locs, rots, par = P.pan_rest_locals(p), P.pan_local_rots(p, u), P.pan_parents(p)
    out = {}
    for key in P.pan_part_keys(p):   # родители раньше детей
        if par[key] is None:
            out[key] = (locs[key], rots[key])
        else:
            po, pr = out[par[key]]
            r = rot(pr, locs[key])
            out[key] = ((po[0] + r[0], po[1] + r[1], po[2] + r[2]), pr + rots[key])
    return out


CASES = [dict(kind="SINGLE", knee=-1), dict(kind="SINGLE", knee=1), dict(kind="DIAMOND"), dict(kind="SINGLE", system="NARROW", y0=2.5, roof_z=3.0),
         dict(kind="DIAMOND", system="NARROW", y0=-3.0, arm_len=1.5, db=0.5)]
for kw in CASES:
    p = P.pan_params(**kw)
    tag = "%s %s" % (p["kind"], kw)
    worst, level, drift = 0.0, 0.0, 0.0
    for i in range(0, 41):
        u = i / 40.0
        pose = P.pan_pose(p, u)
        ch = chain_world(p, u)
        for key in P.pan_part_keys(p):
            drift = max(drift, sum(abs(ch[key][0][j] - pose[key][0][j]) for j in range(3)) + abs(ch[key][1] - pose[key][1]))
        head = ch["head"][0]
        hy = p["y0"] + (p["db"] if p["kind"] == "DIAMOND" else 0.0)   # origin полоза в переднем шарнире ромба
        level = max(level, abs(head[1] - hy), abs(ch["head"][1]))
        sides = [("", p["knee"])] if p["kind"] == "SINGLE" else [("_f", 1), ("_r", -1)]
        for suf, s in sides:
            lo, up = ch["lower" + suf], ch["upper" + suf]
            phi_l = P._phi_lower(p["a_rest"], s) + lo[1]
            phi_u = P._phi_upper(p["a_rest"], s) + up[1]
            k_end = (lo[0][1] + p["L"] * math.cos(phi_l), lo[0][2] + p["L"] * math.sin(phi_l))
            worst = max(worst, abs(k_end[0] - up[0][1]) + abs(k_end[1] - up[0][2]))
            h_end = (up[0][1] + p["L"] * math.cos(phi_u), up[0][2] + p["L"] * math.sin(phi_u))
            hinge = (head[1] + ((s - 1) * p["db"] if p["kind"] == "DIAMOND" else 0.0), head[2])
            worst = max(worst, abs(h_end[0] - hinge[0]) + abs(h_end[1] - hinge[1]))
    check("цепочка родителей совпадает с замкнутой позой: " + tag, drift < 1e-9, drift)
    check("замыкание рычагов на всём ходе: " + tag, worst < 1e-9, worst)
    check("полоз над основанием и без поворота: " + tag, level < 1e-9, level)
    check("рабочая высота контакта равна заданной: " + tag, close(P.pan_contact_z(p, 1.0) + p["buffer_h"], p["work_rail"], 1e-9), (P.pan_contact_z(p, 1.0) + p["buffer_h"], p["work_rail"]))
    check("высота контакта растёт от покоя к рабочему: " + tag, P.pan_contact_z(p, 0.0) < P.pan_contact_z(p, 0.5) < P.pan_contact_z(p, 1.0))
    # по повороту нижнего рычага в конце хода проверка восстанавливает рабочую высоту
    lk = "lower" if p["kind"] == "SINGLE" else "lower_f"
    dphi = P.pan_local_rots(p, 1.0)[lk]
    check("рабочая высота по ключу нижнего рычага: " + tag, close(P.pan_contact_z_from_lower(p, dphi, 1 if lk == "lower_f" else None), P.pan_contact_z(p, 1.0), 1e-9))
    parts = P.pan_build(p)
    check("положение детали в осях родителя постоянно, родители раньше детей: " + tag,
          all(parts[k]["local"] == P.pan_rest_locals(p)[k] for k in parts) and list(parts).index("head") > list(parts).index(parts["head"]["parent"]))
    check("у каждого подвижного есть родитель, у основания нет: " + tag, parts["base"]["parent"] is None and all(parts[k]["parent"] for k in parts if k != "base"))

# ---- 3. геометрия
for kw in CASES:
    p = P.pan_params(**kw)
    parts = P.pan_build(p)
    tag = "%s %s" % (p["kind"], kw)
    vols = {k: signed_volume(pt["mesh"].verts, pt["mesh"].faces) for k, pt in parts.items()}
    check("нормали наружу, объём больше 0 у всех деталей: " + tag, all(v > 1e-4 for v in vols.values()), vols)
    check("роли без повторов и по схеме: " + tag, len({pt["role"] for pt in parts.values()}) == len(parts) and all(P.re_ok(pt["role"]) if hasattr(P, "re_ok") else True for pt in parts.values()))
    for k, pt in parts.items():
        m = pt["mesh"]
        loops = sum(len(f) for f in m.faces)
        u1, u2 = P.pan_uv1(m.verts, m.faces), P.pan_uv2(m.faces)
        if len(u1) != loops or len(u2) != loops:
            check("UV на каждый угол граней: %s %s" % (tag, k), False, (loops, len(u1), len(u2)))
            break
        # острова UV2: грани в разных ячейках, габариты островов не пересекаются
        boxes, pos = [], 0
        for f in m.faces:
            pts = u2[pos:pos + len(f)]
            pos += len(f)
            boxes.append((min(q[0] for q in pts), max(q[0] for q in pts), min(q[1] for q in pts), max(q[1] for q in pts)))
        inside = all(0.0 <= bx[0] and bx[1] <= 1.0 and 0.0 <= bx[2] and bx[3] <= 1.0 for bx in boxes)
        over = any(boxes[i][0] < boxes[j][1] and boxes[j][0] < boxes[i][1] and boxes[i][2] < boxes[j][3] and boxes[j][2] < boxes[i][3]
                   for i in range(len(boxes)) for j in range(i + 1, len(boxes)))
        if not inside or over:
            check("UV2 в листе без перекрытий: %s %s" % (tag, k), False, (inside, over))
            break
    else:
        check("UV1 и UV2 на каждый угол граней, острова UV2 без перекрытий: " + tag, True)
    tris = sum(len(f) - 2 for pt in parts.values() for f in pt["mesh"].faces)
    check("число треугольников небольшое (до 1500): %s" % tag, tris <= 1500, tris)

# ---- 4. габарит и запас хода
for system in ("WIDE", "NARROW"):
    p = P.pan_params(system=system)
    parts = P.pan_build(p)
    top, width = P.pan_rest_envelope(parts)
    rep = P.pan_report(p, parts)
    check("сложенный пантограф в габарите NEM 301 (крыша 3.0): " + system, top + p["buffer_h"] <= P.NEM_ENV_H and width <= P.NEM_ENV_W and not any(lv == "WARN" for lv, _ in rep), (top + p["buffer_h"], width, rep))
high = P.pan_params(roof_z=3.5)
hp = P.pan_build(high)
check("высокая крыша: отчёт предупреждает о габарите H4", any(lv == "WARN" and "NEM 301" in tx for lv, tx in P.pan_report(high, hp)))
check("запас хода достигает HS2 при подборе по углу 30°", P.pan_reach(P.pan_params()) >= P.NEM_WORK[1], P.pan_reach(P.pan_params()))
short = P.pan_params(arm_len=1.05)
check("короткий рычаг: предупреждение о запасе хода", any(lv == "WARN" and "не достают" in tx for lv, tx in P.pan_report(short, P.pan_build(short))), P.pan_report(short, P.pan_build(short)))

# ---- 5. ошибки параметров
def raises(**kw):
    try:
        P.pan_params(**kw)
    except ValueError:
        return True
    return False

check("ошибка: основание ниже 0.32", raises(base_h=0.2))
check("ошибка: контакт ниже оси шарниров", raises(roof_z=5.0))
check("ошибка: рычаг не достаёт до высоты", raises(arm_len=0.9, roof_z=1.2))
check("ошибка: неизвестный тип и система", raises(kind="X") and raises(system="Y"))
check("ошибка: рабочий угол не больше угла покоя", raises(a_rest_deg=40.0))

# ---- 6. ключи
p = P.pan_params()
kf = P.pan_keyframes(p, 24, 12)
check("ключи: 13 отсчётов, кадры 0..24 растут", len(kf) == 13 and kf[0][0] == 0 and kf[-1][0] == 24 and all(kf[i][0] < kf[i + 1][0] for i in range(12)), [k[0] for k in kf])
check("ключи: у основания поворота нет, у подвижных есть", abs(kf[-1][1]["base"]) < 1e-12 and all(abs(kf[-1][1][k]) > 0.01 for k in kf[-1][1] if k != "base"), kf[-1][1])
check("ключи: первый это покой (повороты нулевые)", all(abs(v) < 1e-12 for v in kf[0][1].values()))
q = P.pan_quat_x(math.radians(40.0))
check("кватернион поворота вокруг X единичный", close(sum(c * c for c in q), 1.0))
check("роли: pantograph_1, pantograph_lower_1, pantograph_upper_f_2", P.pan_role("base", 1) == "pantograph_1" and P.pan_role("lower", 1) == "pantograph_lower_1" and P.pan_role("upper_f", 2) == "pantograph_upper_f_2")


# ---- 7. glb_preflight на синтетической модели
def pad4(b, fill=b"\0"):
    return b + fill * ((4 - len(b) % 4) % 4)


def build_glb(path, parts, kfs, body_box, pan_p, anim_name="mech_pantograph_1", compound="pantograph_1"):
    """Мини-glTF: кузов (коробка) и детали пантографа детьми; анимация по ключам kfs. Оси Blender (x, y, z) переводятся в glTF (x, z, -y)"""
    binb = bytearray()
    views, accs, meshes, nodes = [], [], [], []

    def add_acc(data_bytes, ctype, count, atype, mn=None, mx=None, target=None):
        off = len(binb)
        binb.extend(pad4(data_bytes))
        views.append({"buffer": 0, "byteOffset": off, "byteLength": len(data_bytes)})
        acc = {"bufferView": len(views) - 1, "componentType": ctype, "count": count, "type": atype}
        if mn is not None:
            acc["min"], acc["max"] = mn, mx
        accs.append(acc)
        return len(accs) - 1

    def add_mesh(verts, faces):
        pos = [(v[0], v[2], -v[1]) for v in verts]
        tri = []
        for f in faces:
            for k in range(1, len(f) - 1):
                tri.extend((f[0], f[k], f[k + 1]))
        pa = add_acc(b"".join(struct.pack("<3f", *v) for v in pos), 5126, len(pos), "VEC3", [min(v[i] for v in pos) for i in range(3)], [max(v[i] for v in pos) for i in range(3)])
        ia = add_acc(struct.pack("<%dI" % len(tri), *tri), 5125, len(tri), "SCALAR")
        meshes.append({"primitives": [{"attributes": {"POSITION": pa}, "indices": ia}]})
        return len(meshes) - 1

    bv = [(sx * body_box[0] / 2, sy * body_box[1] / 2, z) for sx in (-1, 1) for sy in (-1, 1) for z in (body_box[2], body_box[3])]
    bf = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    nodes.append({"name": "Wagon_Body", "mesh": add_mesh(bv, bf), "children": [], "extras": {"role": "body"}})
    idx = {}
    for key, pt in parts.items():   # родитель раньше ребёнка
        m = pt["mesh"]
        o = pt["local"] if pt["parent"] else pt["origin"]
        ex = {"role": pt["role"]}
        if pt["moving"]:
            ex["ec_compound"] = compound
            ex["mech_id"] = compound
        if key == "base":
            ex["ec_pan"] = json.dumps(pan_p)
        nodes.append({"name": pt["role"], "mesh": add_mesh(m.verts, m.faces), "translation": [o[0], o[2], -o[1]], "extras": ex})
        idx[key] = len(nodes) - 1
        (nodes[idx[pt["parent"]]].setdefault("children", []) if pt["parent"] else nodes[0]["children"]).append(idx[key])
    times = struct.pack("<%df" % len(kfs), *[k[0] / 24.0 for k in kfs])
    tacc = add_acc(times, 5126, len(kfs), "SCALAR", [kfs[0][0] / 24.0], [kfs[-1][0] / 24.0])
    samplers, channels = [], []
    for key, pt in parts.items():
        if not pt["moving"]:
            continue
        rot = [(math.sin(k[1][key] / 2.0), 0.0, 0.0, math.cos(k[1][key] / 2.0)) for k in kfs]
        flat = [c for v in rot for c in v]
        oacc = add_acc(struct.pack("<%df" % len(flat), *flat), 5126, len(rot), "VEC4")
        samplers.append({"input": tacc, "output": oacc, "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": idx[key], "path": "rotation"}})
    j = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": nodes, "meshes": meshes, "accessors": accs, "bufferViews": views,
         "buffers": [{"byteLength": len(binb)}], "animations": [{"name": anim_name, "samplers": samplers, "channels": channels}]}
    js = pad4(json.dumps(j, separators=(",", ":")).encode("utf-8"), b" ")
    bb = pad4(bytes(binb))
    out = b"glTF" + struct.pack("<II", 2, 12 + 8 + len(js) + 8 + len(bb)) + struct.pack("<I4s", len(js), b"JSON") + js + struct.pack("<I4s", len(bb), b"BIN\0") + bb
    open(path, "wb").write(out)


def run_preflight(path):
    env = dict(os.environ, PYTHONIOENCODING="utf-8", PYTHONUTF8="1")
    r = subprocess.run([sys.executable, PREFLIGHT, path, "--kind", "loco"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
    return r.stdout.decode("utf-8", errors="replace")


with tempfile.TemporaryDirectory() as td:
    DEBUG = os.environ.get("PAN_DEBUG")
    for label, roof, kw in (("одноплечевой", 3.0, {}), ("ромб", 3.0, {"kind": "DIAMOND"})):
        p = P.pan_params(roof_z=roof, **kw)
        parts = P.pan_build(p)
        kfs = P.pan_keyframes(p, 24, 12)
        path = os.path.join(td, "pan.glb")
        build_glb(path, parts, kfs, (3.0, 14.0, -1.0, roof), p)
        out = run_preflight(path)
        pan_lines = [l for l in out.splitlines() if "антограф" in l or "Составной" in l or "pantograph" in l]
        check("preflight %s: составной механизм распознан" % label, any("Составной механизм 'mech_pantograph_1'" in l for l in pan_lines), "\n".join(pan_lines))
        check("preflight %s: нет предупреждения «и сдвиг, и поворот»" % label, not any("и сдвиг, и поворот" in l for l in out.splitlines()), out)
        check("preflight %s: нет ERROR про анимацию без role" % label, not any("без role" in l for l in out.splitlines()))
        check("preflight %s: габарит в покое в норме" % label, any("Пантограф в покое: верх" in l for l in out.splitlines()) and not any(l.startswith("[WARN]") and "габарит" in l for l in out.splitlines()), "\n".join(pan_lines))
        check("preflight %s: рабочая высота в зоне NEM 202" % label, any("рабочем положении на 69.0 мм" in l for l in out.splitlines()) and not any(l.startswith("[WARN]") and "рабочей зоны" in l for l in out.splitlines()), "\n".join(pan_lines))
    # высокая крыша: габарит H4 превышен (параметры считаем как для 2.7, но кузов и детали выше)
    p = P.pan_params(roof_z=3.5)
    path = os.path.join(td, "pan_high.glb")
    build_glb(path, P.pan_build(p), P.pan_keyframes(p, 24, 12), (3.0, 14.0, -1.0, 3.7), p)
    out = run_preflight(path)
    check("preflight: высокая крыша даёт WARN о габарите NEM 301", any(l.startswith("[WARN]") and "NEM 301" in l for l in out.splitlines()), out)
    # имя анимации не совпало с ec_compound
    p = P.pan_params()
    path = os.path.join(td, "pan_name.glb")
    build_glb(path, P.pan_build(p), P.pan_keyframes(p, 24, 12), (3.0, 14.0, -1.0, 3.0), p, anim_name="mech_other")
    out = run_preflight(path)
    check("preflight: имя анимации не mech_<ec_compound> даёт WARN", any(l.startswith("[WARN]") and "ожидается mech_<ec_compound>" in l for l in out.splitlines()), out)
    # чужая роль pantograph*
    p = P.pan_params()
    parts = P.pan_build(p)
    parts["head"]["role"] = "pantograph_top"
    path = os.path.join(td, "pan_role.glb")
    build_glb(path, parts, P.pan_keyframes(p, 24, 12), (3.0, 14.0, -1.0, 3.0), p)
    out = run_preflight(path)
    check("preflight: роль не по схеме даёт WARN", any(l.startswith("[WARN]") and "не по схеме pantograph" in l for l in out.splitlines()), out)

print()
print("Все проверки пройдены" if not fails else "Провалено: %d" % len(fails))
sys.exit(1 if fails else 0)
