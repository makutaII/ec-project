bl_info = {
    "name": "Text Object to Texture (Blender 5.2)",
    "author": "AI Collaborator",
    "version": (1, 1, 1),
    "blender": (5, 2, 0),
    "location": "View3D > Sidebar (N) > Text to Tex",
    "description": "Renders a Blender Text object (or custom string) onto a texture image",
    "category": "Object",
}

import os
import bpy
import blf
import gpu
from mathutils.bvhtree import BVHTree
from gpu_extras.batch import batch_for_shader


def _project_object_to_uv(
    source_obj: bpy.types.Object,
    target_obj: bpy.types.Object,
) -> tuple[float, float] | None:
    """Проецирует центр объекта source_obj на ближайшую точку поверхности target_obj и возвращает UV (u, v)."""
    if target_obj is None or target_obj.type != "MESH" or target_obj.data is None:
        return None

    mesh = target_obj.data
    if not mesh.uv_layers.active:
        return None

    depsgraph = bpy.context.evaluated_depsgraph_get()
    eval_target = target_obj.evaluated_get(depsgraph)
    eval_mesh = eval_target.to_mesh()
    if eval_mesh is None:
        return None

    try:
        eval_mesh.calc_loop_triangles()
        if not eval_mesh.loop_triangles:
            return None

        inv_mat = target_obj.matrix_world.inverted()
        local_pt = inv_mat @ source_obj.matrix_world.translation

        verts = [v.co for v in eval_mesh.vertices]
        polys = [p.vertices for p in eval_mesh.polygons]
        bvh = BVHTree.FromPolygons(verts, polys)
        loc, _, poly_idx, _ = bvh.find_nearest(local_pt)
        if loc is None or poly_idx is None:
            return None

        poly = eval_mesh.polygons[poly_idx]
        uv_layer = eval_mesh.uv_layers.active.data

        p_verts = [eval_mesh.vertices[i].co for i in poly.vertices]
        p_uvs = [uv_layer[loop_idx].uv for loop_idx in poly.loop_indices]

        if len(p_verts) < 3:
            return None

        best_uv = p_uvs[0]
        best_dist = float("inf")
        for i in range(1, len(p_verts) - 1):
            a, b, c = p_verts[0], p_verts[i], p_verts[i + 1]
            uva, uvb, uvc = p_uvs[0], p_uvs[i], p_uvs[i + 1]

            v0 = c - a
            v1 = b - a
            v2 = loc - a

            dot00 = v0.dot(v0)
            dot01 = v0.dot(v1)
            dot02 = v0.dot(v2)
            dot11 = v1.dot(v1)
            dot12 = v1.dot(v2)

            denom = dot00 * dot11 - dot01 * dot01
            if abs(denom) < 1e-12:
                continue
            inv_denom = 1.0 / denom
            u = (dot11 * dot02 - dot01 * dot12) * inv_denom
            v = (dot00 * dot12 - dot01 * dot02) * inv_denom
            w = 1.0 - u - v

            interp_uv = uva * w + uvb * u + uvc * v
            tri_center = (a + b + c) / 3.0
            d = (loc - tri_center).length
            if 0.0 <= u <= 1.0 and 0.0 <= v <= 1.0 and w >= 0.0:
                return (float(interp_uv.x % 1.0), float(interp_uv.y % 1.0))
            if d < best_dist:
                best_dist = d
                best_uv = interp_uv

        return (float(best_uv.x % 1.0), float(best_uv.y % 1.0))
    finally:
        eval_target.to_mesh_clear()


def _render_text_to_image(
    img_name: str,
    width: int,
    height: int,
    text: str,
    font_size: int,
    pos_x_norm: float,
    pos_y_norm: float,
    text_color: tuple[float, float, float, float],
    bg_color: tuple[float, float, float, float],
    font_path: str = "",
    base_image: bpy.types.Image | None = None,
) -> bpy.types.Image:
    """Рендерит текст в offscreen-буфер и записывает результат в bpy.types.Image."""
    w = float(width)
    h = float(height)
    offscreen = gpu.types.GPUOffScreen(width, height, format="RGBA8")
    try:
        with offscreen.bind():
            fb = gpu.state.active_framebuffer_get()
            fb.clear(color=bg_color)

            if base_image is not None:
                try:
                    base_image.gl_load()
                except Exception:
                    pass
                tex = gpu.texture.from_image(base_image)
                shader = gpu.shader.from_builtin("IMAGE")
                coords = (
                    (0.0, 0.0),
                    (w, 0.0),
                    (w, h),
                    (0.0, h),
                )
                uvs = (
                    (0.0, 0.0),
                    (1.0, 0.0),
                    (1.0, 1.0),
                    (0.0, 1.0),
                )
                batch = batch_for_shader(shader, "TRI_FAN", {"pos": coords, "texCoord": uvs})
                gpu.state.blend_set("ALPHA")
                gpu.state.depth_test_set("NONE")
                gpu.matrix.push()
                gpu.matrix.push_projection()
                gpu.matrix.load_identity()
                gpu.matrix.load_orthographic_projection(0.0, w, 0.0, h, -1.0, 1.0)
                shader.bind()
                shader.uniform_sampler("image", tex)
                batch.draw(shader)
                gpu.matrix.pop_projection()
                gpu.matrix.pop()
                gpu.state.blend_set("NONE")

            font_id = 0
            loaded_custom = False
            resolved_font = bpy.path.abspath(font_path) if font_path else ""
            if resolved_font and os.path.isfile(resolved_font):
                try:
                    font_id = blf.load(resolved_font)
                    loaded_custom = True
                except Exception:
                    font_id = 0

            blf.size(font_id, float(font_size))
            blf.color(font_id, *text_color)

            px_x = max(0.0, min(w, pos_x_norm * w))
            px_y = max(0.0, min(h, pos_y_norm * h))

            gpu.state.blend_set("ALPHA")
            gpu.state.depth_test_set("NONE")
            gpu.matrix.push()
            gpu.matrix.push_projection()
            gpu.matrix.load_identity()
            gpu.matrix.load_orthographic_projection(0.0, w, 0.0, h, -1.0, 1.0)

            lines = text.splitlines() if text else [""]
            line_height = max(blf.dimensions(font_id, "Hg")[1] * 1.25, font_size * 1.25)

            for idx, line in enumerate(lines):
                y_pos = px_y - idx * line_height
                blf.position(font_id, px_x, y_pos, 0.0)
                blf.draw(font_id, line)

            gpu.matrix.pop_projection()
            gpu.matrix.pop()
            gpu.state.blend_set("NONE")

            if loaded_custom:
                try:
                    blf.unload(resolved_font)
                except Exception:
                    pass

            buffer = fb.read_color(0, 0, width, height, 4, 0, "FLOAT")

        img = bpy.data.images.get(img_name)
        if img is None or img.size[0] != width or img.size[1] != height:
            if img is not None:
                bpy.data.images.remove(img)
            img = bpy.data.images.new(name=img_name, width=width, height=height, alpha=True)

        flat_pixels = [v for row in buffer for pixel in row for v in pixel]
        img.pixels.foreach_set(flat_pixels)
        img.update()
        return img
    finally:
        offscreen.free()


def _attach_image_to_material(obj: bpy.types.Object, img: bpy.types.Image) -> None:
    """Подключает изображение к Base Color активного материала объекта."""
    if obj is None or obj.type != "MESH":
        return

    mat = obj.active_material
    if mat is None:
        mat = bpy.data.materials.new(name=f"{obj.name}_TextMat")
        obj.data.materials.append(mat)

    mat.use_nodes = True
    nt = mat.node_tree
    nodes = nt.nodes
    links = nt.links

    bsdf = next((n for n in nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is None:
        bsdf = nodes.new("ShaderNodeBsdfPrincipled")

    tex_node = next(
        (n for n in nodes if n.type == "TEX_IMAGE" and n.label == "TextToTex_Node"),
        None,
    )
    if tex_node is None:
        tex_node = nodes.new("ShaderNodeTexImage")
        tex_node.label = "TextToTex_Node"
        tex_node.location = (bsdf.location.x - 320, bsdf.location.y)

    tex_node.image = img

    base_input = bsdf.inputs.get("Base Color")
    if base_input is not None:
        for link in list(links):
            if link.to_socket == base_input and link.from_node == tex_node:
                links.remove(link)
        if not any(link.to_socket == base_input for link in links):
            links.new(tex_node.outputs["Color"], base_input)

    nodes.active = tex_node


def _is_font_object(self, obj: bpy.types.Object) -> bool:
    return obj is not None and obj.type == "FONT"


def _is_mesh_object(self, obj: bpy.types.Object) -> bool:
    return obj is not None and obj.type == "MESH"


class TEXTTOTEX_Properties(bpy.types.PropertyGroup):
    source_mode: bpy.props.EnumProperty(
        name="Источник текста",
        items=[
            ("TEXT_OBJ", "Объект Text", "Взять строку и шрифт из 3D-объекта Text"),
            ("MANUAL", "Ручной ввод", "Ввести текст вручную в панели"),
        ],
        default="TEXT_OBJ",
    )
    text_object: bpy.props.PointerProperty(
        name="Объект Text",
        type=bpy.types.Object,
        poll=_is_font_object,
        description="Выберите 3D-объект Text (type == FONT)",
    )
    target_object: bpy.props.PointerProperty(
        name="Целевой меш",
        type=bpy.types.Object,
        poll=_is_mesh_object,
        description="Меш, к которому подключается текстура (и по UV которого можно спроецировать позицию)",
    )
    auto_uv_pos: bpy.props.BoolProperty(
        name="Позиция по UV объекта Text",
        description="Автоматически вычислить X и Y на текстуре по проекции объекта Text на UV целевого меша",
        default=True,
    )
    text: bpy.props.StringProperty(
        name="Текст",
        description="Строка текста при ручном вводе (для переноса строк используйте \\n)",
        default="№ 042",
    )
    image_name: bpy.props.StringProperty(
        name="Имя текстуры",
        default="TextOverlay_Tex",
    )
    width: bpy.props.IntProperty(
        name="Ширина (px)",
        default=1024,
        min=64,
        max=8192,
    )
    height: bpy.props.IntProperty(
        name="Высота (px)",
        default=1024,
        min=64,
        max=8192,
    )
    font_size: bpy.props.IntProperty(
        name="Размер шрифта (px)",
        default=96,
        min=8,
        max=1024,
    )
    font_path: bpy.props.StringProperty(
        name="Запасной шрифт (.ttf/.otf)",
        subtype="FILE_PATH",
        default="",
    )
    pos_x: bpy.props.FloatProperty(
        name="Позиция X (0..1)",
        default=0.1,
        min=0.0,
        max=1.0,
    )
    pos_y: bpy.props.FloatProperty(
        name="Позиция Y (0..1)",
        default=0.5,
        min=0.0,
        max=1.0,
    )
    text_color: bpy.props.FloatVectorProperty(
        name="Цвет текста",
        subtype="COLOR",
        size=4,
        min=0.0,
        max=1.0,
        default=(1.0, 0.9, 0.1, 1.0),
    )
    bg_color: bpy.props.FloatVectorProperty(
        name="Цвет фона",
        subtype="COLOR",
        size=4,
        min=0.0,
        max=1.0,
        default=(0.0, 0.0, 0.0, 0.0),
    )
    overlay_existing: bpy.props.BoolProperty(
        name="Поверх текущей текстуры",
        default=True,
    )
    assign_to_target: bpy.props.BoolProperty(
        name="Подключить к целевому мешу",
        default=True,
    )
    save_path: bpy.props.StringProperty(
        name="Сохранить как (.png)",
        subtype="FILE_PATH",
        default="",
    )


class TEXTTOTEX_OT_Generate(bpy.types.Operator):
    """Переносит текст из объекта Text (или строки) в текстуру"""
    bl_idname = "texttotex.generate"
    bl_label = "Перегнать текст в текстуру"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context: bpy.types.Context):
        props = context.scene.text_to_tex_props
        font_path = props.font_path
        pos_x = props.pos_x
        pos_y = props.pos_y

        if props.source_mode == "TEXT_OBJ":
            txt_obj = props.text_object
            if txt_obj is None or txt_obj.type != "FONT" or txt_obj.data is None:
                self.report({"ERROR"}, "Выберите объект типа Text (FONT)")
                return {"CANCELLED"}
            display_text = txt_obj.data.body
            if txt_obj.data.font and txt_obj.data.font.filepath:
                font_path = txt_obj.data.font.filepath

            if props.auto_uv_pos and props.target_object is not None:
                uv_pos = _project_object_to_uv(txt_obj, props.target_object)
                if uv_pos is not None:
                    pos_x, pos_y = uv_pos
        else:
            display_text = props.text.replace("\\n", "\n")

        existing = bpy.data.images.get(props.image_name)
        base_img = existing if (props.overlay_existing and existing is not None) else None

        try:
            img = _render_text_to_image(
                img_name=props.image_name,
                width=props.width,
                height=props.height,
                text=display_text,
                font_size=props.font_size,
                pos_x_norm=pos_x,
                pos_y_norm=pos_y,
                text_color=tuple(props.text_color),
                bg_color=tuple(props.bg_color),
                font_path=font_path,
                base_image=base_img,
            )
        except Exception as exc:
            self.report({"ERROR"}, f"Ошибка рендера текста в текстуру: {exc}")
            return {"CANCELLED"}

        target_obj = props.target_object or (
            context.active_object if context.active_object and context.active_object.type == "MESH" else None
        )
        if props.assign_to_target and target_obj is not None:
            _attach_image_to_material(target_obj, img)

        if props.save_path.strip():
            filepath = bpy.path.abspath(props.save_path.strip())
            if not filepath.lower().endswith(".png"):
                filepath += ".png"
            try:
                img.filepath_raw = filepath
                img.file_format = "PNG"
                img.save()
            except Exception as exc:
                self.report({"WARNING"}, f"Текстура создана, но не сохранена в файл: {exc}")

        self.report({"INFO"}, f"Текст записан в '{img.name}' в позиции ({pos_x:.2f}, {pos_y:.2f})")
        return {"FINISHED"}


class TEXTTOTEX_PT_Panel(bpy.types.Panel):
    """Выдвижная панель справа для переноса объекта Text в текстуру"""
    bl_label = "Text to Texture"
    bl_idname = "TEXTTOTEX_PT_Panel"
    bl_space_type = "VIEW_3D"
    bl_region_type = "UI"
    bl_category = "Text to Tex"

    def draw(self, context: bpy.types.Context):
        layout = self.layout
        props = context.scene.text_to_tex_props

        box = layout.box()
        box.label(text="Источник текста", icon="FONT_DATA")
        box.prop(props, "source_mode", expand=True)

        col = box.column(align=True)
        if props.source_mode == "TEXT_OBJ":
            col.prop(props, "text_object")
            col.prop(props, "target_object")
            col.prop(props, "auto_uv_pos")
        else:
            col.prop(props, "text")

        col.prop(props, "font_size")
        col.prop(props, "font_path")
        col.prop(props, "text_color")

        if not (props.source_mode == "TEXT_OBJ" and props.auto_uv_pos and props.target_object):
            box = layout.box()
            box.label(text="Положение на текстуре", icon="UV_DATA")
            col = box.column(align=True)
            col.prop(props, "pos_x", slider=True)
            col.prop(props, "pos_y", slider=True)

        box = layout.box()
        box.label(text="Текстура и экспорт", icon="IMAGE_DATA")
        col = box.column(align=True)
        col.prop(props, "image_name")
        col.prop(props, "width")
        col.prop(props, "height")
        col.prop(props, "bg_color")
        col.prop(props, "overlay_existing")
        col.prop(props, "assign_to_target")
        col.prop(props, "save_path")

        layout.separator()
        row = layout.row()
        row.scale_y = 1.4
        row.operator("texttotex.generate", icon="BRUSH_DATA")


classes = (
    TEXTTOTEX_Properties,
    TEXTTOTEX_OT_Generate,
    TEXTTOTEX_PT_Panel,
)


def register():
    for cls in classes:
        bpy.utils.register_class(cls)
    bpy.types.Scene.text_to_tex_props = bpy.props.PointerProperty(type=TEXTTOTEX_Properties)


def unregister():
    del bpy.types.Scene.text_to_tex_props
    for cls in reversed(classes):
        bpy.utils.unregister_class(cls)


if __name__ == "__main__":
    register()