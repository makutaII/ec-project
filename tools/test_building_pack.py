#!/usr/bin/env python3
"""Проверка правил пакета блоков зданий (tools/blender/ec_building_tools.py) без Blender:  python tools/test_building_pack.py

1. Эталон проходит все семь шагов без ERROR и WARN; каждое правило ловит свою поломку.
2. Разбор ролей, сборка роли из шаблона, путь экспорта, чтение .glb и сверка ролей.
3. Часть для Blender загружается с подставным bpy: у каждого свойства, оператора и пункта списка есть подсказка (tooltip),
   подпанели закрыты по умолчанию и привязаны к существующим родителям.
"""
import copy
import importlib.util
import json
import os
import struct
import sys
import tempfile
import types

HERE = os.path.dirname(os.path.abspath(__file__))
MODULE_PATH = os.path.join(HERE, "blender", "ec_building_tools.py")
fails = []


def check(label, ok, extra=""):
    print(("PASS " if ok else "FAIL ") + label + ("" if ok else "  " + str(extra)))
    if not ok:
        fails.append(label)


def load(fake_bpy=None):
    if fake_bpy is not None:
        sys.modules["bpy"] = fake_bpy
    else:
        sys.modules.pop("bpy", None)
    spec = importlib.util.spec_from_file_location("ec_building_tools_t", MODULE_PATH)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


B = load()


def counts(items):
    return B.summarize(items)


def obj(snap, name):
    return next(o for o in snap["objects"] if o["name"] == name)


def mutate(fn):
    s = B.blueprint_snapshot()
    fn(s)
    return s


def has(items, level, frag):
    return any(lv == level and frag in tx for lv, tx, _ in items)


# ---------------------------------------------------------------- эталон
ref = B.blueprint_snapshot()
res = B.run_steps(ref)
for n, items in res.items():
    e, w, i = counts(items)
    check("эталон, шаг %d: нет ERROR и WARN" % n, e == 0 and w == 0, B.format_report(items))
check("эталон: семь шагов", sorted(res) == [1, 2, 3, 4, 5, 6, 7], sorted(res))
ref_wide = B.blueprint_snapshot(floor_h=3.5, wall_t=1.0)
e, w, _ = counts(B.check_pack(ref_wide))
check("эталон с этажом 3.5 и стеной 1.0 тоже чист", e == 0 and w == 0, B.format_report(B.check_pack(ref_wide)))

# ---------------------------------------------------------------- шаг 1
s = mutate(lambda s: s["objects"].remove(obj(s, "pack_root")))
check("1: нет корня", has(B.step_structure(s), "ERROR", "Нет корня пакета"))
s = mutate(lambda s: s["objects"].append(dict(obj(s, "pack_root"), name="pack_root2")))
check("1: два корня", has(B.step_structure(s), "ERROR", "Корней пакета 2"))
s = mutate(lambda s: s["objects"][0]["props"].pop("style"))
check("1: нет style", has(B.step_structure(s), "ERROR", "style"))
s = mutate(lambda s: s["objects"][0]["props"].update(style="Brick Style"))
check("1: плохой style", has(B.step_structure(s), "ERROR", "style 'Brick Style'"))
s = mutate(lambda s: s["objects"][0]["props"].update(module=1.0))
check("1: module не 0.5", has(B.step_structure(s), "ERROR", "module = 1.0"))
s = mutate(lambda s: s["objects"][0]["props"].pop("module"))
check("1: module не задан это INFO", has(B.step_structure(s), "INFO", "module") and counts(B.step_structure(s))[0] == 0)
s = mutate(lambda s: s.update(unit_scale=0.01))
check("1: Unit Scale", has(B.step_structure(s), "ERROR", "Unit Scale"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(parent=None))
check("1: блок вне корня", has(B.step_structure(s), "WARN", "вне корня"))
s = mutate(lambda s: obj(s, "slot_window").update(parent="pack_root"))
check("1: слот не в блоке", has(B.step_structure(s), "ERROR", "Слот должен быть ребёнком блока"))
s = mutate(lambda s: obj(s, "blk_roof_slope").update(parent="blk_wall_corner_up"))
check("1: блок не прямой ребёнок корня", has(B.step_structure(s), "ERROR", "прямыми детьми"))

# ---------------------------------------------------------------- шаг 2
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(name="blk wall up"))
check("2: пробел в имени", has(B.step_names(s), "ERROR", "только A-Z"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(name="blk_wall_corner_up.001"))
check("2: хвост .001", has(B.step_names(s), "ERROR", ".001"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(name="Cube"))
check("2: имя Cube", has(B.step_names(s), "WARN", "Имя по умолчанию"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(role="blk_wall_corner_top"))
check("2: неизвестная роль", has(B.step_names(s), "ERROR", "Неизвестная роль"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(role="Blk-Wall"))
check("2: роль с заглавными", has(B.step_names(s), "ERROR", "только a-z"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(role=None))
check("2: меш без роли", has(B.step_names(s), "WARN", "нет роли"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(role="blk_wall_corner_low"))
check("2: две части с одной ролью", has(B.step_names(s), "ERROR", "Две части с ролью"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(role="blk_wall_corner_up_v2"))
check("2: вариант без основного", has(B.step_names(s), "WARN", "нет основного блока"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(role="blk_wall_corner_up_v1"))
check("2: суффикс _v1 запрещён", has(B.step_names(s), "ERROR", "Неизвестная роль"))
s = mutate(lambda s: obj(s, "slot_window").update(type="MESH"))
check("2: слот не пустышка", has(B.step_names(s), "ERROR", "Слот это пустышка"))
check("2: список недостающих блоков это INFO", has(B.step_names(ref), "INFO", "В пакете нет блоков"))

# ---------------------------------------------------------------- шаг 3
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(scale=(2.0, 1.0, 1.0)))
check("3: масштаб не 1", has(B.step_transforms(s), "ERROR", "Масштаб"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(scale=(-1.0, 1.0, 1.0)))
check("3: отрицательный масштаб", has(B.step_transforms(s), "ERROR", "Отрицательный"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(rot=(0.0, 0.0, 90.0)))
check("3: поворот", has(B.step_transforms(s), "ERROR", "Поворот"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(bmin=(-0.5, 0.0, 0.0), bmax=(0.5, 1.0, 3.0)))
check("3: origin блока не в углу", has(B.step_transforms(s), "ERROR", "Origin блока"))
s = mutate(lambda s: obj(s, "det_window_1").update(bmin=(0.0, -0.1, -0.7), bmax=(1.2, 0.0, 0.7)))
check("3: origin детали не в центре", has(B.step_transforms(s), "ERROR", "Origin детали"))
s = mutate(lambda s: obj(s, "det_window_1").update(bmin=(-0.6, 0.0, -0.7), bmax=(0.6, 0.1, 0.7)))
check("3: деталь уходит внутрь стены", has(B.step_transforms(s), "ERROR", "Origin детали"))

# ---------------------------------------------------------------- шаг 4
s = mutate(lambda s: obj(s, "blk_wall_span_low").update(bmax=(2.3, 0.5, 3.0)))
check("4: размер не кратен 0.5", has(B.step_grid(s), "ERROR", "не кратен модулю"))
s = mutate(lambda s: obj(s, "blk_wall_span_low").update(bmax=(2.0, 0.5, 2.99)))
check("4: допуск 0.01 принят", counts(B.step_grid(s))[0] == 0)
s = mutate(lambda s: obj(s, "blk_wall_span_low").update(bmax=(2.0, 0.5, 2.9)))
check("4: 0.1 мимо сетки это ошибка", counts(B.step_grid(s))[0] == 1)
s = mutate(lambda s: obj(s, "det_window_1").update(bmin=(-5.0, -0.1, -0.7), bmax=(5.0, 0.0, 0.7)))
check("4: слишком крупная деталь", has(B.step_grid(s), "WARN", "крупнее 4"))

# ---------------------------------------------------------------- шаг 5
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(bmax=(1.0, 1.0, 2.5)))
check("5: разная высота стены", has(B.step_joins(s), "ERROR", "Высота стеновых блоков разная"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(bmax=(0.5, 0.5, 3.0)))
check("5: угол не тоньше стены (равен)", counts(B.step_joins(s))[0] == 0)
s = mutate(lambda s: obj(s, "blk_wall_span_low").update(bmax=(2.0, 1.5, 3.0)))
check("5: угол тоньше стены", has(B.step_joins(s), "ERROR", "тоньше стены"))
s = mutate(lambda s: obj(s, "blk_found_span").update(bmax=(2.0, 0.0 + 0.0001, 0.5)))
check("5: фундамент уже стены", has(B.step_joins(s), "WARN", "уже стены"))
s = mutate(lambda s: s["objects"].append(dict(obj(s, "blk_wall_span_low"), name="blk_wall_span_low_v2", role="blk_wall_span_low_v2", bmax=(2.0, 1.0, 3.0))))
check("5: разная толщина между углов", has(B.step_joins(s), "ERROR", "Толщина стеновых блоков"))
check("5: ширины блоков это INFO", has(B.step_joins(ref), "INFO", "Ширины"))

# ---------------------------------------------------------------- шаг 6
s = mutate(lambda s: obj(s, "slot_window")["props"].pop("w"))
check("6: слот без w", has(B.step_slots(s), "ERROR", "нет размеров"))
s = mutate(lambda s: obj(s, "slot_window").update(ploc=(1.8, 0.0, 1.5)))
check("6: проём выходит за блок", has(B.step_slots(s), "ERROR", "выходит за габарит"))
s = mutate(lambda s: obj(s, "slot_window").update(ploc=(1.0, 0.3, 1.5)))
check("6: слот не на наружной грани", has(B.step_slots(s), "WARN", "Y = 0.300"))
s = mutate(lambda s: obj(s, "slot_window").update(parent="blk_roof_slope"))
check("6: окно на крыше", has(B.step_slots(s), "ERROR", "только на стеновых"))
s = mutate(lambda s: obj(s, "slot_window").update(role="slot_chimney"))
check("6: труба на стене", has(B.step_slots(s), "ERROR", "только на блоках крыши"))
s = mutate(lambda s: obj(s, "slot_window").update(role="slot_door"))
check("6: дверь не на нижнем этаже нет претензий на _low", not has(B.step_slots(s), "WARN", "нижнем этаже"))
s = mutate(lambda s: (obj(s, "slot_window").update(role="slot_door", parent="blk_wall_span_low")))
s["objects"].append(dict(obj(s, "blk_wall_span_low"), name="blk_wall_span_up", role="blk_wall_span_up"))
s["objects"].append(dict(obj(s, "slot_window"), name="slot_door_up", parent="blk_wall_span_up", role="slot_door"))
check("6: дверь на верхнем этаже", has(B.step_slots(s), "WARN", "нижнем этаже"))
s = mutate(lambda s: obj(s, "slot_window")["props"].update(w=1.05))
check("6: размер слота не кратен 0.1", has(B.step_slots(s), "WARN", "не кратен"))
s = mutate(lambda s: obj(s, "det_window_1").update(bmin=(-1.5, -0.1, -0.7), bmax=(1.5, 0.0, 0.7)))
check("6: деталь не подходит слоту", has(B.step_slots(s), "WARN", "не подходит ни к одному слоту"))
s = mutate(lambda s: s["objects"].remove(obj(s, "det_window_1")))
check("6: слоты есть, детали нет", has(B.step_slots(s), "WARN", "нет детали det_window"))
s = mutate(lambda s: s["objects"].remove(obj(s, "slot_window")))
check("6: деталь без слота это INFO", has(B.step_slots(s), "INFO", "нет ни одного слота"))

# ---------------------------------------------------------------- шаг 7
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(mats=[]))
check("7: нет материала", has(B.step_materials(s), "ERROR", "нет материала"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(mats=[{"name": "paint_wall", "principled": False, "image": False}]))
check("7: не Principled", has(B.step_materials(s), "ERROR", "не Principled"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(mats=[{"name": "Material", "principled": True, "image": False}]))
check("7: материал вне пяти групп", has(B.step_materials(s), "WARN", "не входит ни в одну"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(mats=[{"name": "paint_wall.001", "principled": True, "image": False}]))
check("7: материал с хвостом .001", has(B.step_materials(s), "WARN", ".001"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(tris=700))
check("7: блок сверх бюджета", has(B.step_materials(s), "WARN", "бюджет 600"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(tris=2500))
check("7: блок сверх предела", has(B.step_materials(s), "ERROR", "предел 2000"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(tris=500, mats=[{"name": "paint_wall", "principled": True, "image": True}], uv=0))
check("7: текстура без UV", has(B.step_materials(s), "ERROR", "нет UV"))
s = mutate(lambda s: [o.update(tris=600) for o in s["objects"] if o["type"] == "MESH"] and None)
check("7: пакет сверх бюджета не срабатывает на малом числе", not has(B.step_materials(s), "WARN", "в пакете"))
big = B.blueprint_snapshot()
for o in big["objects"]:
    if o["type"] == "MESH":
        o["tris"] = 400 if o["role"].startswith("blk") else 100
for k in range(120):
    big["objects"].append(dict(obj(big, "blk_roof_slope"), name="x%d" % k, role="blk_roof_slope_v%d" % (k + 2), tris=400))
check("7: пакет сверх бюджета", has(B.step_materials(big), "WARN", "в пакете"))
s = mutate(lambda s: obj(s, "blk_wall_corner_up").update(anim=True))
check("7: анимация в блоке", has(B.step_materials(s), "WARN", "анимация"))

# ---------------------------------------------------------------- роли
cases = {
    "bld_pack": ("pack", "bld_pack", 1, "pack"),
    "blk_wall_span_low": ("block", "blk_wall_span_low", 1, "wall"),
    "blk_wall_span_low_v3": ("block", "blk_wall_span_low", 3, "wall"),
    "blk_found_corner": ("block", "blk_found_corner", 1, "found"),
    "blk_roof_ridge_end_v2": ("block", "blk_roof_ridge_end", 2, "roof"),
    "det_window_2": ("detail", "det_window", 2, "window"),
    "det_chimney_1": ("detail", "det_chimney", 1, "chimney"),
    "slot_door": ("slot", "slot_door", 1, "door"),
}
for r, exp in cases.items():
    check("parse_role %s" % r, B.parse_role(r) == exp, B.parse_role(r))
for r in ("blk_wall", "det_window", "det_window_x", "slot_shutter", "blk_wall_span_low_v1", "BLK", "", None, 5):
    check("parse_role отвергает %r" % (r,), B.parse_role(r) is None)
check("compose_role блок", B.compose_role("blk_wall_span_low", 1) == "blk_wall_span_low" and B.compose_role("blk_wall_span_low", 2) == "blk_wall_span_low_v2")
check("compose_role деталь", B.compose_role("det_window", 3) == "det_window_3")
check("compose_role слот и корень", B.compose_role("slot_door", 5) == "slot_door" and B.compose_role("bld_pack", 5) == "bld_pack")
ids = [p[0] for p in B.ROLE_PRESETS]
check("список ролей: id без повторов", len(ids) == len(set(ids)))
check("список ролей: подсказка у каждого пункта", all(len(p) == 3 and p[2] for p in B.ROLE_PRESETS))
check("список ролей: все блоки на месте", all(r in ids for r in B.BLOCK_ROLES))
check("compose_role даёт разбираемую роль для всех пунктов", all(B.parse_role(B.compose_role(i, 1)) for i in ids))

# ---------------------------------------------------------------- пути и glb
p = B.resolve_export_path
check("путь: пусто", p("", "D:/packs", "brick").replace("\\", "/") == "D:/packs/brick/brick.glb")
check("путь: файл .glb", p("C:/x/a.glb", "D:/packs", "brick") == "C:/x/a.glb")
check("путь: голое имя", p("timber", "D:/packs", "brick").replace("\\", "/") == "D:/packs/timber/timber.glb")
check("путь: папка", p("C:/out/timber", "D:/packs", "brick").replace("\\", "/") == "C:/out/timber/timber.glb")


def write_glb(path, nodes):
    js = json.dumps({"asset": {"version": "2.0"}, "nodes": nodes}).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    with open(path, "wb") as f:
        f.write(b"glTF" + struct.pack("<II", 2, 12 + 8 + len(js)) + struct.pack("<II", len(js), 0x4E4F534A) + js)


with tempfile.TemporaryDirectory() as td:
    g = os.path.join(td, "t.glb")
    write_glb(g, [{"name": "pack_root", "extras": {"role": "bld_pack", "style": "brick"}}, {"name": "blk_wall_span_low", "extras": {"role": "blk_wall_span_low"}}, {"name": "slot_window", "extras": {"role": "slot_window", "w": 1.0}}, {"name": "extra", "extras": {"role": "blk_roof_slope"}}])
    nodes = B.read_glb_nodes(g)
    check("glb: узлы читаются", len(nodes) == 4 and nodes[1][0] == "blk_wall_span_low")
    it = B.verify_glb(nodes, {"bld_pack", "blk_wall_span_low", "slot_window", "det_window_1"})
    check("glb: потерянная роль", has(it, "ERROR", "'det_window_1' не дошла"))
    check("glb: лишняя роль это WARN", has(it, "WARN", "'blk_roof_slope'"))
    it = B.verify_glb(nodes, {"bld_pack", "blk_wall_span_low", "slot_window", "blk_roof_slope"})
    check("glb: всё совпало", counts(it)[0] == 0 and counts(it)[1] == 0)
    bad = os.path.join(td, "bad.glb")
    open(bad, "wb").write(b"not a glb file at all")
    try:
        B.read_glb_nodes(bad)
        check("glb: не glb даёт ValueError", False)
    except ValueError:
        check("glb: не glb даёт ValueError", True)

# ---------------------------------------------------------------- эталонный .glb (tools/building_pack_fixture.py, его читает Godot: BuildingCatalog)
sys.path.insert(0, HERE)
import building_pack_fixture as FX   # noqa: E402

with tempfile.TemporaryDirectory() as td:
    g = os.path.join(td, "ref.glb")
    open(g, "wb").write(FX.to_glb())
    raw = open(g, "rb").read()
    check("fixture: сигнатура и длина glb", raw[:4] == b"glTF" and struct.unpack("<I", raw[8:12])[0] == len(raw), len(raw))
    jlen = struct.unpack("<I", raw[12:16])[0]
    gl = json.loads(raw[20:20 + jlen].decode("utf-8"))
    blen = struct.unpack("<I", raw[20 + jlen:24 + jlen])[0]
    check("fixture: двоичный блок совпадает с buffers[0]", gl["buffers"][0]["byteLength"] == blen)
    ok = all(v["byteOffset"] + v["byteLength"] <= blen and v["byteOffset"] % 4 == 0 for v in gl["bufferViews"])
    check("fixture: bufferViews внутри блока и выровнены", ok)
    nodes = B.read_glb_nodes(g)
    roles = {ex.get("role") for _, ex in nodes if isinstance(ex, dict) and ex.get("role")}
    expected = {"bld_pack", "slot_window"} | {p_["role"] for p_ in B.ref_blueprint()}
    check("fixture: роли из эталона плагина на месте", roles == expected, roles ^ expected)
    check("fixture: проверка ролей glb без ERROR", counts(B.verify_glb(nodes, expected))[0] == 0)
    root = next(ex for _, ex in nodes if ex.get("role") == "bld_pack")
    check("fixture: у корня style и module 0.5", root.get("style") == "ref" and root.get("module") == 0.5, root)
    slot = next(ex for _, ex in nodes if ex.get("role") == "slot_window")
    check("fixture: у слота w и h", slot.get("w") == 1.0 and slot.get("h") == 1.2, slot)
    # габариты мешей в осях glTF: блок x 0..W, y 0..H, z -T..0 (Blender y -> glTF -z); деталь по центру, тело в +Z
    by_name = {n["name"]: n for n in gl["nodes"]}
    for part in B.ref_blueprint():
        nd = by_name[part["role"]]
        mesh = gl["meshes"][nd["mesh"]]
        lo = [min(gl["accessors"][pr["attributes"]["POSITION"]]["min"][i] for pr in mesh["primitives"]) for i in range(3)]
        hi = [max(gl["accessors"][pr["attributes"]["POSITION"]]["max"][i] for pr in mesh["primitives"]) for i in range(3)]
        bl, bh = part["bmin"], part["bmax"]
        want_lo, want_hi = (bl[0], bl[2], -bh[1]), (bh[0], bh[2], -bl[1])
        check("fixture: габарит %s" % part["role"], all(abs(lo[i] - want_lo[i]) < 1e-6 and abs(hi[i] - want_hi[i]) < 1e-6 for i in range(3)), (lo, hi, want_lo, want_hi))
    win = by_name["det_window_1"]
    check("fixture: у окна два материала", len(gl["meshes"][win["mesh"]]["primitives"]) == 2)
    sw = by_name["slot_window"]
    check("fixture: слот в оси glTF (x 1.0, y 1.5, z 0)", [round(v, 6) for v in sw["translation"]] == [1.0, 1.5, 0.0], sw["translation"])
    mats = {m["name"] for m in gl["materials"]}
    check("fixture: материалы из пяти групп", mats == set(B.REF_MATERIALS) and all(B.mat_group(m) for m in mats), mats)
    check("fixture: индексы вершин не выходят за счётчики", all(max(struct.unpack("<%dH" % gl["accessors"][pr["indices"]]["count"], raw[20 + jlen + 8 + gl["bufferViews"][gl["accessors"][pr["indices"]]["bufferView"]]["byteOffset"]:][:gl["accessors"][pr["indices"]]["count"] * 2])) < gl["accessors"][pr["attributes"]["POSITION"]]["count"] for m_ in gl["meshes"] for pr in m_["primitives"]))
repo_glb = os.path.join(HERE, "..", "data", "buildings", "packs", "ref", "ref.glb")
if os.path.exists(repo_glb):
    check("fixture: файл в репозитории совпадает с генератором (пересоберите building_pack_fixture.py)", open(repo_glb, "rb").read() == FX.to_glb())

# ---------------------------------------------------------------- часть для Blender с подставным bpy: подсказки и панели


class _Base:
    pass


def make_fake_bpy():
    m = types.ModuleType("bpy")
    t = types.SimpleNamespace(PropertyGroup=type("PropertyGroup", (_Base,), {}), Operator=type("Operator", (_Base,), {}), Panel=type("Panel", (_Base,), {}),
                              Scene=type("Scene", (), {}))
    m.types = t
    pr = types.ModuleType("bpy.props")
    for nm in ("BoolProperty", "EnumProperty", "FloatProperty", "IntProperty", "PointerProperty", "StringProperty"):
        setattr(pr, nm, (lambda nm: lambda **kw: dict(kw, _kind=nm))(nm))
    m.props = pr
    sys.modules["bpy.props"] = pr
    m.utils = types.SimpleNamespace(register_class=lambda c: None, unregister_class=lambda c: None)
    m.app = types.SimpleNamespace(background=False)
    return m


try:
    F = load(make_fake_bpy())
    check("Blender-часть загружается с подставным bpy", True)
    classes = F.CLASSES
    names = [c.__name__ for c in classes]
    check("классы без повторов", len(names) == len(set(names)))
    props, ops, panels = [], [], []
    for c in classes:
        if issubclass(c, F.bpy.types.PropertyGroup):
            for k, v in c.__annotations__.items():
                props.append((c.__name__, k, v))
        elif issubclass(c, F.bpy.types.Operator):
            ops.append(c)
        elif issubclass(c, F.bpy.types.Panel):
            panels.append(c)
    check("свойства: у каждого есть description", all(v.get("description") for _, _, v in props), [(a, b) for a, b, v in props if not v.get("description")])
    check("свойства: у каждого есть name", all(v.get("name") for _, _, v in props))
    check("свойства: по умолчанию допустимо (enum)", all(v["default"] in [i[0] for i in v["items"]] for _, _, v in props if v["_kind"] == "EnumProperty"))
    opprops = []
    for o in ops:
        for k, v in getattr(o, "__annotations__", {}).items():
            opprops.append((o.__name__, k, v))
    check("операторы: у каждого есть bl_description", all(getattr(o, "bl_description", "") for o in ops), [o.__name__ for o in ops if not getattr(o, "bl_description", "")])
    check("операторы: у каждого есть bl_label и bl_idname", all(o.bl_label and o.bl_idname.startswith("ecbuild.") for o in ops))
    check("операторы: idname без повторов", len({o.bl_idname for o in ops}) == len(ops))
    check("параметры операторов: у каждого есть description", all(v.get("description") for _, _, v in opprops))
    pids = {p.bl_idname for p in panels}
    check("панели: idname совпадает с именем класса", all(p.bl_idname == p.__name__ for p in panels), [(p.bl_idname, p.__name__) for p in panels if p.bl_idname != p.__name__])
    subs = [p for p in panels if getattr(p, "bl_parent_id", "")]
    check("панели: родители существуют", all(p.bl_parent_id in pids for p in subs))
    check("панели: все подпанели закрыты по умолчанию", all("DEFAULT_CLOSED" in p.bl_options for p in subs), [p.__name__ for p in subs if "DEFAULT_CLOSED" not in p.bl_options])
    check("панели: семь шагов проверки", len([p for p in panels if p.__name__.startswith("ECB_PT_step")]) == 7)
    order = {n: i for i, n in enumerate(names)}
    check("панели: родитель регистрируется раньше ребёнка", all(order[p.bl_parent_id] < order[p.__name__] for p in subs))
except Exception as e:   # noqa: BLE001
    import traceback
    traceback.print_exc()
    check("Blender-часть загружается с подставным bpy", False, repr(e))

print()
print("Итог: %d проверок не прошло" % len(fails) if fails else "Итог: все проверки прошли")
sys.exit(1 if fails else 0)
