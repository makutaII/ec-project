bl_info = {
    "name": "Mesh Triangle Budget Reducer",
    "author": "AI Collaborator",
    "version": (1, 0, 0),
    "blender": (4, 0, 0),
    "location": "View3D > Sidebar (N) > Tri Budget",
    "description": "Brings selected or scene meshes down to a target triangle count",
    "category": "Mesh",
}

import bpy
import bmesh


def count_mesh_triangles(obj: bpy.types.Object) -> int:
    """Подсчитывает итоговое количество треугольников в объекте с учётом модификаторов."""
    if obj.type != "MESH" or obj.data is None:
        return 0
    depsgraph = bpy.context.evaluated_depsgraph_get()
    eval_obj = obj.evaluated_get(depsgraph)
    mesh = eval_obj.to_mesh()
    if mesh is None:
        return 0
    mesh.calc_loop_triangles()
    tri_count = len(mesh.loop_triangles)
    eval_obj.to_mesh_clear()
    return tri_count


def count_raw_triangles(obj: bpy.types.Object) -> int:
    """Подсчитывает количество треугольников в базовом меше без учёта модификаторов."""
    if obj.type != "MESH" or obj.data is None:
        return 0
    mesh = obj.data
    mesh.calc_loop_triangles()
    return len(mesh.loop_triangles)


def get_target_objects(context: bpy.types.Context, props) -> list[bpy.types.Object]:
    """Возвращает список подходящих меш-объектов согласно настройкам панели."""
    if props.scope == "SELECTED":
        candidates = [obj for obj in context.selected_objects if obj.type == "MESH"]
    else:
        candidates = [
            obj
            for obj in context.scene.objects
            if obj.type == "MESH" and not obj.hide_viewport and not obj.hide_get()
        ]

    result = []
    skip_prefix = props.skip_prefix.strip()
    for obj in candidates:
        if skip_prefix and obj.name.startswith(skip_prefix):
            continue
        result.append(obj)
    return result


def set_decimate_ratio(obj: bpy.types.Object, ratio: float, mod_name: str = "TriBudget_Decimate"):
    """Создаёт или обновляет модификатор DECIMATE с заданным ratio."""
    ratio = max(0.01, min(1.0, ratio))
    mod = obj.modifiers.get(mod_name)
    if mod is None or mod.type != "DECIMATE":
        mod = obj.modifiers.new(name=mod_name, type="DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = ratio
    mod.use_symmetry = False
    mod.use_collapse_triangulate = True
    return mod


class TRIBUDGET_Properties(bpy.types.PropertyGroup):
    target_tris: bpy.props.IntProperty(
        name="Лимит треугольников",
        description="Целевой суммарный бюджет треугольников",
        default=50000,
        min=100,
        max=5000000,
        step=1000,
    )
    scope: bpy.props.EnumProperty(
        name="Область",
        description="Какие меши учитывать и оптимизировать",
        items=[
            ("SELECTED", "Выделенные", "Только выделенные меш-объекты"),
            ("VISIBLE", "Видимые в сцене", "Все видимые меш-объекты сцены"),
        ],
        default="SELECTED",
    )
    skip_prefix: bpy.props.StringProperty(
        name="Пропускать префикс",
        description="Не трогать объекты, чьё имя начинается с этого префикса (например, coll_ или empty_)",
        default="coll_",
    )
    apply_modifiers: bpy.props.BoolProperty(
        name="Применить сразу",
        description="Сразу применить модификатор Decimate к мешам (иначе оставить для ручной проверки)",
        default=False,
    )
    min_object_tris: bpy.props.IntProperty(
        name="Мин. порог объекта",
        description="Не децимировать мелкие объекты, в которых меньше указанного числа треугольников",
        default=300,
        min=0,
        max=100000,
    )


class TRIBUDGET_OT_Reduce(bpy.types.Operator):
    """Доводит суммарное число треугольников до заданного лимита"""
    bl_idname = "tribudget.reduce_tris"
    bl_label = "Подогнать под бюджет"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context: bpy.types.Context):
        props = context.scene.tri_budget_props
        objs = get_target_objects(context, props)

        if not objs:
            self.report({"WARNING"}, "Не найдено подходящих меш-объектов")
            return {"CANCELLED"}

        # Считаем текущие треугольники по каждому объекту
        obj_tris = {}
        total_tris = 0
        for obj in objs:
            t = count_mesh_triangles(obj)
            obj_tris[obj] = t
            total_tris += t

        if total_tris <= props.target_tris:
            self.report(
                {"INFO"},
                f"Бюджет уже в норме: {total_tris} / {props.target_tris} треугольников",
            )
            return {"FINISHED"}

        # Определяем объекты, которые можно сжимать
        compressible = [
            obj for obj in objs if obj_tris[obj] > props.min_object_tris
        ]
        fixed_tris = total_tris - sum(obj_tris[obj] for obj in compressible)
        compressible_tris = sum(obj_tris[obj] for obj in compressible)

        if not compressible or compressible_tris <= 0:
            self.report(
                {"WARNING"},
                "Нет объектов выше минимального порога для сжатия",
            )
            return {"CANCELLED"}

        available_budget = max(1, props.target_tris - fixed_tris)
        # Пропорциональный коэффициент сжатия для сжимаемых мешей
        global_ratio = min(1.0, available_budget / compressible_tris)

        processed_count = 0
        for obj in compressible:
            orig_t = obj_tris[obj]
            # Для очень тяжёлых объектов даём чуть более сильное сжатие, для лёгких — мягче
            weight = (orig_t / compressible_tris)
            # Плавное смешивание пропорционального и взвешенного коэффициента
            obj_ratio = global_ratio * (1.0 - 0.15 * (weight - (1.0 / len(compressible))))
            obj_ratio = max(0.02, min(1.0, obj_ratio))

            mod = set_decimate_ratio(obj, obj_ratio)
            processed_count += 1

            if props.apply_modifiers:
                context.view_layer.objects.active = obj
                try:
                    bpy.ops.object.modifier_apply(modifier=mod.name)
                except RuntimeError as e:
                    self.report({"WARNING"}, f"Не удалось применить на '{obj.name}': {e}")

        # Финальный замер
        new_total = sum(count_mesh_triangles(obj) for obj in objs)
        self.report(
            {"INFO"},
            f"Обработано мешей: {processed_count}. Треугольников: {total_tris} -> {new_total} (цель: {props.target_tris})",
        )
        return {"FINISHED"}


class TRIBUDGET_OT_ClearModifiers(bpy.types.Operator):
    """Удаляет модификаторы TriBudget_Decimate с выбранных/видимых объектов"""
    bl_idname = "tribudget.clear_modifiers"
    bl_label = "Очистить модификаторы"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context: bpy.types.Context):
        props = context.scene.tri_budget_props
        objs = get_target_objects(context, props)
        removed = 0

        for obj in objs:
            mod = obj.modifiers.get("TriBudget_Decimate")
            if mod is not None:
                obj.modifiers.remove(mod)
                removed += 1

        self.report({"INFO"}, f"Удалено модификаторов: {removed}")
        return {"FINISHED"}


class TRIBUDGET_PT_Panel(bpy.types.Panel):
    """Выдвижная панель справа (N-панель) управления бюджетом треугольников"""
    bl_label = "Tri Budget"
    bl_idname = "TRIBUDGET_PT_Panel"
    bl_space_type = "VIEW_3D"
    bl_region_type = "UI"
    bl_category = "Tri Budget"

    def draw(self, context: bpy.types.Context):
        layout = self.layout
        props = context.scene.tri_budget_props
        objs = get_target_objects(context, props)

        current_tris = sum(count_mesh_triangles(obj) for obj in objs)
        target = props.target_tris
        diff = current_tris - target

        # Блок статистики
        box = layout.box()
        row = box.row()
        row.label(text=f"Мешей: {len(objs)}")
        row.label(text=f"Tris: {current_tris} / {target}")

        status_row = box.row()
        if current_tris == 0:
            status_row.label(text="Нет мешей для анализа", icon="INFO")
        elif diff > 0:
            pct = (diff / target) * 100
            status_row.label(text=f"Перерасход: +{diff} (+{pct:.1f}%)", icon="ERROR")
        else:
            status_row.label(text=f"В бюджете (запас: {abs(diff)})", icon="CHECKMARK")

        layout.separator()

        # Настройки бюджета и фильтрации
        col = layout.column(align=True)
        col.prop(props, "target_tris")
        col.prop(props, "scope")
        col.prop(props, "skip_prefix")
        col.prop(props, "min_object_tris")

        layout.separator()
        layout.prop(props, "apply_modifiers")

        # Кнопки действий
        layout.separator()
        row = layout.row(align=True)
        row.scale_y = 1.4
        row.operator("tribudget.reduce_tris", icon="MOD_DECIM")

        row_clear = layout.row(align=True)
        row_clear.operator("tribudget.clear_modifiers", icon="TRASH")


classes = (
    TRIBUDGET_Properties,
    TRIBUDGET_OT_Reduce,
    TRIBUDGET_OT_ClearModifiers,
    TRIBUDGET_PT_Panel,
)


def register():
    for cls in classes:
        bpy.utils.register_class(cls)
    bpy.types.Scene.tri_budget_props = bpy.props.PointerProperty(type=TRIBUDGET_Properties)


def unregister():
    del bpy.types.Scene.tri_budget_props
    for cls in reversed(classes):
        bpy.utils.unregister_class(cls)


if __name__ == "__main__":
    register()