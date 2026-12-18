@tool
extends MarginContainer

var _plugin: EditorPlugin
var _is_2d_mode: bool = false

# Live viewport preview nodes
var _preview_mesh_instance: MeshInstance3D
var _preview_canvas_item: Node2D
var _preview_2d_lines: Array[Dictionary] = []

@onready var selection_label: Label = %SelectionLabel
@onready var axis_option: OptionButton = %AxisOption
@onready var spacing_spinbox: SpinBox = %SpacingSpinBox
@onready var measure_button: Button = %MeasureButton
@onready var copies_label: Label = %CopiesLabel
@onready var copies_spinbox: SpinBox = %CopiesSpinBox
@onready var span_label: Label = %SpanLabel
@onready var execute_button: Button = %ExecuteButton


func setup(p_plugin: EditorPlugin) -> void:
  _plugin = p_plugin


func _ready() -> void:
  _rebuild_axis_options(false)

  if axis_option:
    axis_option.item_selected.connect(
      func(_idx):
        _update_span_info()
        update_preview(),
    )
  if spacing_spinbox:
    spacing_spinbox.value_changed.connect(
      func(_val):
        _update_span_info()
        update_preview(),
    )
  if copies_spinbox:
    copies_spinbox.value_changed.connect(
      func(_val):
        _update_span_info()
        update_preview(),
    )
  if execute_button:
    execute_button.pressed.connect(_on_execute_pressed)
  if measure_button:
    measure_button.pressed.connect(_on_measure_pressed)

  refresh_ui()


func _exit_tree() -> void:
  clear_preview()


func _rebuild_axis_options(is_2d: bool) -> void:
  if not axis_option:
    return
  _is_2d_mode = is_2d
  var prev_selected = axis_option.selected
  axis_option.clear()

  if is_2d:
    axis_option.add_item("+X Axis (Right)", 0)
    axis_option.add_item("-X Axis (Left)", 1)
    axis_option.add_item("+Y Axis (Down)", 2)
    axis_option.add_item("-Y Axis (Up)", 3)
    if spacing_spinbox:
      spacing_spinbox.suffix = "px"
      if spacing_spinbox.value == 5.0:
        spacing_spinbox.value = 50.0
  else:
    axis_option.add_item("+X Axis", 0)
    axis_option.add_item("-X Axis", 1)
    axis_option.add_item("+Y Axis", 2)
    axis_option.add_item("-Y Axis", 3)
    axis_option.add_item("+Z Axis", 4)
    axis_option.add_item("-Z Axis", 5)
    if spacing_spinbox:
      spacing_spinbox.suffix = "m"
      if spacing_spinbox.value == 50.0:
        spacing_spinbox.value = 5.0

  axis_option.selected = mini(prev_selected, axis_option.item_count - 1) if prev_selected >= 0 else 0


func _set_copies_visible(v: bool) -> void:
  if copies_label:
    copies_label.visible = v
  if copies_spinbox:
    copies_spinbox.visible = v


func refresh_ui() -> void:
  if not is_inside_tree() or not _plugin:
    return

  var nodes = _get_spatial_or_canvas_nodes()
  var count = nodes.size()

  if count == 0:
    selection_label.text = "No Node2D / Node3D selected"
    selection_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7, 1.0))
    _set_copies_visible(false)
    span_label.text = "Select 1 node to duplicate & array, or multiple nodes to distribute."
    execute_button.disabled = true
    if measure_button:
      measure_button.disabled = true
    execute_button.text = "Distribute / Array"
    clear_preview()
    return

  if measure_button:
    measure_button.disabled = false

  var is_2d = (nodes[0] is Node2D or nodes[0] is Control)
  if is_2d != _is_2d_mode:
    _rebuild_axis_options(is_2d)

  if count == 1:
    selection_label.text = "1 node selected ('%s')" % nodes[0].name
    selection_label.add_theme_color_override("font_color", Color(0.4, 0.85, 1.0, 1.0))
    _set_copies_visible(true)
    execute_button.disabled = false
    _auto_detect_spacing(nodes[0])
    _update_span_info()
  else:
    selection_label.text = "%d %s objects selected" % [count, "2D" if is_2d else "3D"]
    selection_label.add_theme_color_override("font_color", Color(0.4, 0.95, 0.6, 1.0))
    _set_copies_visible(false)
    execute_button.disabled = false
    _update_span_info()

  update_preview()


func _auto_detect_spacing(node: Node) -> void:
  var parent = node.get_parent()
  if not parent or not axis_option or not spacing_spinbox:
    return

  var siblings = _get_matching_siblings(node, parent)
  if siblings.size() < 2:
    return

  const EPS: float = 0.005

  if _is_2d_mode:
    var node_pos: Vector2 = node.position if node is Node2D else (node as Control).position
    var positions: Array[Vector2] = []
    for s in siblings:
      if s is Node2D or s is Control:
        positions.append(s.position)
    if positions.size() < 2:
      return

    for axis_idx in range(2):
      var other_idx = 1 - axis_idx
      var ref_other = positions[0][other_idx]
      var aligned = true
      var coords: Array[float] = []
      for p in positions:
        if absf(p[other_idx] - ref_other) > EPS:
          aligned = false
          break
        coords.append(p[axis_idx])
      if not aligned:
        continue

      var detected = _check_uniform_spacing(coords, EPS)
      if detected > 0.0:
        var node_coord = node_pos[axis_idx]
        var is_min_end = absf(node_coord - coords[0]) <= EPS
        var is_max_end = absf(node_coord - coords[coords.size() - 1]) <= EPS
        var base_option = axis_idx * 2
        if is_min_end and not is_max_end:
          axis_option.selected = base_option + 1
        elif is_max_end and not is_min_end:
          axis_option.selected = base_option
        else:
          axis_option.selected = base_option
        spacing_spinbox.value = snappedf(detected, 0.001)
        return
  else:
    var node_3d = node as Node3D
    if not node_3d:
      return
    var positions: Array[Vector3] = []
    for s in siblings:
      if s is Node3D:
        positions.append((s as Node3D).position)
    if positions.size() < 2:
      return

    for axis_idx in range(3):
      var other_a = (axis_idx + 1) % 3
      var other_b = (axis_idx + 2) % 3
      var ref_a = positions[0][other_a]
      var ref_b = positions[0][other_b]
      var aligned = true
      var coords: Array[float] = []
      for p in positions:
        if absf(p[other_a] - ref_a) > EPS or absf(p[other_b] - ref_b) > EPS:
          aligned = false
          break
        coords.append(p[axis_idx])
      if not aligned:
        continue

      var detected = _check_uniform_spacing(coords, EPS)
      if detected > 0.0:
        var node_coord = node_3d.position[axis_idx]
        var is_min_end = absf(node_coord - coords[0]) <= EPS
        var is_max_end = absf(node_coord - coords[coords.size() - 1]) <= EPS
        var base_option = axis_idx * 2
        if is_min_end and not is_max_end:
          axis_option.selected = base_option + 1
        elif is_max_end and not is_min_end:
          axis_option.selected = base_option
        else:
          axis_option.selected = base_option
        spacing_spinbox.value = snappedf(detected, 0.001)
        return


func _check_uniform_spacing(coords: Array[float], eps: float) -> float:
  if coords.size() < 2:
    return -1.0
  coords.sort()
  var first_step = coords[1] - coords[0]
  if first_step <= eps:
    return -1.0
  for i in range(1, coords.size() - 1):
    var step = coords[i + 1] - coords[i]
    if absf(step - first_step) > eps:
      return -1.0
  return first_step


func _get_matching_siblings(node: Node, parent: Node) -> Array[Node]:
  var result: Array[Node] = []
  var scene_path = node.scene_file_path
  var base_name = _get_base_node_name(node.name)

  for child in parent.get_children():
    if not scene_path.is_empty():
      if child.scene_file_path == scene_path:
        result.append(child)
    elif node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
      if (
        child is MeshInstance3D
        and child.scene_file_path.is_empty()
        and (child as MeshInstance3D).mesh == (node as MeshInstance3D).mesh
      ):
        result.append(child)
    elif node is Sprite2D and (node as Sprite2D).texture != null:
      if (
        child is Sprite2D
        and child.scene_file_path.is_empty()
        and (child as Sprite2D).texture == (node as Sprite2D).texture
      ):
        result.append(child)
    else:
      if (
        child.scene_file_path.is_empty()
        and child.get_class() == node.get_class()
        and _get_base_node_name(child.name) == base_name
      ):
        result.append(child)

  return result


func _get_base_node_name(node_name: String) -> String:
  var idx = node_name.length() - 1
  while idx >= 0 and node_name[idx].is_valid_int():
    idx -= 1
  if idx >= 0 and (node_name[idx] == "_" or node_name[idx] == " "):
    idx -= 1
  return node_name.substr(0, idx + 1)


func _update_span_info() -> void:
  var nodes = _get_spatial_or_canvas_nodes()
  var count = nodes.size()
  if count == 0 or not spacing_spinbox or not axis_option:
    return

  var spacing = spacing_spinbox.value
  var axis_name = axis_option.get_item_text(axis_option.selected)
  var unit = "px" if _is_2d_mode else "m"

  if count == 1:
    var copies = int(copies_spinbox.value) if copies_spinbox else 20
    var total_span = (copies - 1) * abs(spacing)
    span_label.text = "%d nodes @ %.2f%s step (%s) = %.2f%s total span" % [
      copies,
      spacing,
      unit,
      axis_name,
      total_span,
      unit,
    ]
    execute_button.text = "Duplicate & Array (%d Nodes)" % copies
  elif count > 1:
    var total_span = (count - 1) * abs(spacing)
    span_label.text = "%d nodes @ %.2f%s step (%s) = %.2f%s total span" % [
      count,
      spacing,
      unit,
      axis_name,
      total_span,
      unit,
    ]
    execute_button.text = "Distribute %d Nodes" % count


func _get_spatial_or_canvas_nodes() -> Array[Node]:
  var result: Array[Node] = []
  if not _plugin:
    return result
  var sel = _plugin.get_editor_interface().get_selection()
  if not sel:
    return result
  for node in sel.get_selected_nodes():
    if node is Node3D or node is Node2D or node is Control:
      result.append(node)
  return result


func _on_measure_pressed() -> void:
  var nodes = _get_spatial_or_canvas_nodes()
  if nodes.is_empty() or not spacing_spinbox:
    return

  var node = nodes[0]
  var measured: float = 0.0

  if _is_2d_mode:
    var axis_vec = _get_axis_vector_2d().normalized()
    var rect = _get_node_2d_rect(node)
    var xform: Transform2D = (node as CanvasItem).get_transform() if node is CanvasItem else Transform2D.IDENTITY
    var min_proj := INF
    var max_proj := -INF
    for corner in [
      rect.position,
      Vector2(rect.end.x, rect.position.y),
      rect.end,
      Vector2(rect.position.x, rect.end.y),
    ]:
      var in_parent = xform.x * corner.x + xform.y * corner.y
      var proj = in_parent.dot(axis_vec)
      min_proj = minf(min_proj, proj)
      max_proj = maxf(max_proj, proj)
    measured = max_proj - min_proj
  else:
    var node_3d = node as Node3D
    if not node_3d:
      return
    var axis_vec = _get_axis_vector_3d().normalized()
    var local_aabb = _calculate_node_aabb_local(node_3d)
    var p = local_aabb.position
    var s = local_aabb.size
    var min_proj := INF
    var max_proj := -INF
    for corner in [
      p,
      p + Vector3(s.x, 0, 0),
      p + Vector3(0, s.y, 0),
      p + Vector3(0, 0, s.z),
      p + Vector3(s.x, s.y, 0),
      p + Vector3(s.x, 0, s.z),
      p + Vector3(0, s.y, s.z),
      p + s,
    ]:
      var in_parent = node_3d.transform.basis * corner
      var proj = in_parent.dot(axis_vec)
      min_proj = minf(min_proj, proj)
      max_proj = maxf(max_proj, proj)
    measured = max_proj - min_proj

  if measured > 0.0:
    spacing_spinbox.value = snappedf(measured, 0.001)


func _on_execute_pressed() -> void:
  clear_preview()
  var nodes = _get_spatial_or_canvas_nodes()
  if nodes.is_empty():
    return

  var spacing = spacing_spinbox.value
  var ur = _plugin.get_undo_redo()

  if _is_2d_mode:
    var axis_vec_2d = _get_axis_vector_2d()
    if nodes.size() > 1:
      _distribute_2d_nodes(nodes, axis_vec_2d, spacing, ur)
    elif nodes.size() == 1:
      var copies = int(copies_spinbox.value)
      _duplicate_and_array_2d(nodes[0], axis_vec_2d, spacing, copies, ur)
  else:
    var axis_vec_3d = _get_axis_vector_3d()
    if nodes.size() > 1:
      _distribute_3d_nodes(nodes, axis_vec_3d, spacing, ur)
    elif nodes.size() == 1:
      var copies = int(copies_spinbox.value)
      _duplicate_and_array_3d(nodes[0], axis_vec_3d, spacing, copies, ur)

  var parent_popup = get_parent()
  if parent_popup is PopupPanel:
    parent_popup.hide()


func _get_axis_vector_3d() -> Vector3:
  match axis_option.selected:
    0:
      return Vector3(1, 0, 0)
    1:
      return Vector3(-1, 0, 0)
    2:
      return Vector3(0, 1, 0)
    3:
      return Vector3(0, -1, 0)
    4:
      return Vector3(0, 0, 1)
    5:
      return Vector3(0, 0, -1)
    _:
      return Vector3(1, 0, 0)


func _get_axis_vector_2d() -> Vector2:
  match axis_option.selected:
    0:
      return Vector2(1, 0)
    1:
      return Vector2(-1, 0)
    2:
      return Vector2(0, 1)
    3:
      return Vector2(0, -1)
    _:
      return Vector2(1, 0)

# ==============================================================================
# Live Viewport Preview (3D & 2D Bounding Boxes)
# ==============================================================================


func update_preview() -> void:
  var parent_popup = get_parent()
  var is_popup_visible = false
  if parent_popup is Window:
    is_popup_visible = parent_popup.visible
  elif parent_popup is CanvasItem:
    is_popup_visible = parent_popup.is_visible_in_tree()

  if not is_popup_visible:
    clear_preview()
    return

  var nodes = _get_spatial_or_canvas_nodes()
  if nodes.is_empty() or not _plugin:
    clear_preview()
    return

  var scene_root = _plugin.get_editor_interface().get_edited_scene_root()
  if not scene_root:
    clear_preview()
    return

  var spacing = spacing_spinbox.value if spacing_spinbox else 5.0

  if _is_2d_mode:
    _update_preview_2d(nodes, scene_root, spacing)
  else:
    _update_preview_3d(nodes, scene_root, spacing)


func clear_preview() -> void:
  if is_instance_valid(_preview_mesh_instance):
    _preview_mesh_instance.queue_free()
    _preview_mesh_instance = null

  if is_instance_valid(_preview_canvas_item):
    _preview_canvas_item.queue_free()
    _preview_canvas_item = null
  _preview_2d_lines.clear()


func _update_preview_3d(nodes: Array[Node], scene_root: Node, spacing: float) -> void:
  if is_instance_valid(_preview_canvas_item):
    _preview_canvas_item.queue_free()
    _preview_canvas_item = null
  _preview_2d_lines.clear()

  if is_instance_valid(_preview_mesh_instance) and _preview_mesh_instance.get_parent() != scene_root:
    _preview_mesh_instance.queue_free()
    _preview_mesh_instance = null

  if not is_instance_valid(_preview_mesh_instance):
    _preview_mesh_instance = MeshInstance3D.new()
    _preview_mesh_instance.name = "__ArrayToolPreview3D__"
    _preview_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    _preview_mesh_instance.top_level = true
    scene_root.add_child(_preview_mesh_instance)
  _preview_mesh_instance.global_transform = Transform3D.IDENTITY

  var im = ImmediateMesh.new()
  im.surface_begin(Mesh.PRIMITIVE_LINES)

  var axis_vec = _get_axis_vector_3d()

  if nodes.size() == 1:
    var node = nodes[0] as Node3D
    if node:
      var local_aabb = _calculate_node_aabb_local(node)
      var copies = int(copies_spinbox.value) if copies_spinbox else 20
      var parent_3d = node.get_parent_node_3d()
      var parent_xform = parent_3d.global_transform if parent_3d else Transform3D.IDENTITY
      var base_pos = node.global_position

      for i in range(1, copies):
        var target_local_pos = node.position + (axis_vec * (i * spacing))
        var target_pos = parent_xform * target_local_pos
        var xform = Transform3D(node.global_transform.basis, target_pos)
        _draw_wireframe_box_3d(im, local_aabb, xform, Color(0.2, 0.85, 1.0, 0.9))

      # Span line
      if copies > 1:
        var end_local_pos = node.position + (axis_vec * ((copies - 1) * spacing))
        var end_world_pos = parent_xform * end_local_pos
        im.surface_set_color(Color(1.0, 0.85, 0.2, 0.75))
        im.surface_add_vertex(base_pos)
        im.surface_add_vertex(end_world_pos)

  elif nodes.size() > 1:
    var sorted_nodes = nodes.duplicate()
    if abs(axis_vec.x) > 0.001:
      sorted_nodes.sort_custom(
        func(a, b):
          return (a as Node3D).position.x < (b as Node3D).position.x,
      )
    elif abs(axis_vec.y) > 0.001:
      sorted_nodes.sort_custom(
        func(a, b):
          return (a as Node3D).position.y < (b as Node3D).position.y,
      )
    elif abs(axis_vec.z) > 0.001:
      sorted_nodes.sort_custom(
        func(a, b):
          return (a as Node3D).position.z < (b as Node3D).position.z,
      )

    var first_node = sorted_nodes[0] as Node3D
    var start_pos = first_node.position

    for i in range(sorted_nodes.size()):
      var node = sorted_nodes[i] as Node3D
      if not node:
        continue
      var local_aabb = _calculate_node_aabb_local(node)
      var target_pos = start_pos + (axis_vec * (i * spacing))
      if abs(axis_vec.x) < 0.001:
        target_pos.x = node.position.x
      if abs(axis_vec.y) < 0.001:
        target_pos.y = node.position.y
      if abs(axis_vec.z) < 0.001:
        target_pos.z = node.position.z

      var parent_xform = node.get_parent_node_3d().global_transform if node.get_parent_node_3d() else Transform3D.IDENTITY
      var global_target_pos = parent_xform * target_pos
      var xform = Transform3D(node.global_transform.basis, global_target_pos)
      _draw_wireframe_box_3d(im, local_aabb, xform, Color(0.2, 0.95, 0.6, 0.9))

  im.surface_end()

  if im.get_surface_count() > 0:
    var mat = StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.vertex_color_use_as_albedo = true
    mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    mat.no_depth_test = true
    im.surface_set_material(0, mat)

  _preview_mesh_instance.mesh = im


func _calculate_node_aabb_local(node: Node3D) -> AABB:
  var aabb = AABB()
  var has_mesh = false
  var meshes: Array[MeshInstance3D] = []
  _find_mesh_instances(node, meshes)

  for mi in meshes:
    if mi.mesh:
      var mesh_aabb = mi.get_aabb()
      var rel_xform = node.global_transform.affine_inverse() * mi.global_transform
      var transformed_aabb = rel_xform * mesh_aabb
      if not has_mesh:
        aabb = transformed_aabb
        has_mesh = true
      else:
        aabb = aabb.merge(transformed_aabb)

  if not has_mesh:
    aabb = AABB(Vector3(-0.5, -0.5, -0.5), Vector3(1.0, 1.0, 1.0))

  return aabb


func _find_mesh_instances(node: Node, out_meshes: Array[MeshInstance3D]) -> void:
  if node is MeshInstance3D:
    out_meshes.append(node)
  for child in node.get_children():
    _find_mesh_instances(child, out_meshes)


func _draw_wireframe_box_3d(
  im: ImmediateMesh,
  aabb: AABB,
  xform: Transform3D,
  color: Color,
) -> void:
  var p = aabb.position
  var s = aabb.size

  var v = [
    xform * (p),
    xform * (p + Vector3(s.x, 0, 0)),
    xform * (p + Vector3(s.x, 0, s.z)),
    xform * (p + Vector3(0, 0, s.z)),
    xform * (p + Vector3(0, s.y, 0)),
    xform * (p + Vector3(s.x, s.y, 0)),
    xform * (p + Vector3(s.x, s.y, s.z)),
    xform * (p + Vector3(0, s.y, s.z)),
  ]

  im.surface_set_color(color)
  # Bottom
  im.surface_add_vertex(v[0])
  im.surface_add_vertex(v[1])
  im.surface_add_vertex(v[1])
  im.surface_add_vertex(v[2])
  im.surface_add_vertex(v[2])
  im.surface_add_vertex(v[3])
  im.surface_add_vertex(v[3])
  im.surface_add_vertex(v[0])
  # Top
  im.surface_add_vertex(v[4])
  im.surface_add_vertex(v[5])
  im.surface_add_vertex(v[5])
  im.surface_add_vertex(v[6])
  im.surface_add_vertex(v[6])
  im.surface_add_vertex(v[7])
  im.surface_add_vertex(v[7])
  im.surface_add_vertex(v[4])
  # Verticals
  im.surface_add_vertex(v[0])
  im.surface_add_vertex(v[4])
  im.surface_add_vertex(v[1])
  im.surface_add_vertex(v[5])
  im.surface_add_vertex(v[2])
  im.surface_add_vertex(v[6])
  im.surface_add_vertex(v[3])
  im.surface_add_vertex(v[7])


func _update_preview_2d(nodes: Array[Node], scene_root: Node, spacing: float) -> void:
  if is_instance_valid(_preview_mesh_instance):
    _preview_mesh_instance.queue_free()
    _preview_mesh_instance = null

  if is_instance_valid(_preview_canvas_item) and _preview_canvas_item.get_parent() != scene_root:
    _preview_canvas_item.queue_free()
    _preview_canvas_item = null

  if not is_instance_valid(_preview_canvas_item):
    _preview_canvas_item = Node2D.new()
    _preview_canvas_item.name = "__ArrayToolPreview2D__"
    _preview_canvas_item.top_level = true
    scene_root.add_child(_preview_canvas_item)
    _preview_canvas_item.draw.connect(_on_preview_2d_draw)
  _preview_canvas_item.global_transform = Transform2D.IDENTITY

  var axis_vec = _get_axis_vector_2d()
  _preview_2d_lines.clear()

  if nodes.size() == 1:
    var node = nodes[0]
    var parent_node = node.get_parent()
    var parent_xform = (
      parent_node.get_global_transform()
      if parent_node is CanvasItem
      else Transform2D.IDENTITY
    )
    var node_pos: Vector2 = node.position if node is Node2D else (node as Control).position
    var node_rect = _get_node_2d_rect(node)
    var node_global_xform: Transform2D = (
      node.get_global_transform() if node is CanvasItem else Transform2D.IDENTITY
    )
    var copies = int(copies_spinbox.value) if copies_spinbox else 20

    for i in range(1, copies):
      var target_local_pos = node_pos + (axis_vec * (i * spacing))
      var global_target = parent_xform * target_local_pos
      var box_xform = Transform2D(node_global_xform.x, node_global_xform.y, global_target)
      _append_wireframe_box_2d(node_rect, box_xform, Color(0.2, 0.85, 1.0, 0.9))

    if copies > 1:
      var start_global = parent_xform * node_pos
      var end_global = parent_xform * (node_pos + (axis_vec * ((copies - 1) * spacing)))
      _preview_2d_lines.append({
        "from": start_global,
        "to": end_global,
        "color": Color(1.0, 0.85, 0.2, 0.75),
      })

  elif nodes.size() > 1:
    var sorted_nodes = nodes.duplicate()
    if abs(axis_vec.x) > 0.001:
      sorted_nodes.sort_custom(
        func(a, b):
          return a.position.x < b.position.x,
      )
    elif abs(axis_vec.y) > 0.001:
      sorted_nodes.sort_custom(
        func(a, b):
          return a.position.y < b.position.y,
      )

    var first_pos: Vector2 = sorted_nodes[0].position
    for i in range(sorted_nodes.size()):
      var node = sorted_nodes[i]
      var node_rect = _get_node_2d_rect(node)
      var target_pos = first_pos + (axis_vec * (i * spacing))
      if abs(axis_vec.x) < 0.001:
        target_pos.x = node.position.x
      if abs(axis_vec.y) < 0.001:
        target_pos.y = node.position.y

      var parent_node = node.get_parent()
      var global_target = (
        parent_node.get_global_transform() * target_pos
        if parent_node is CanvasItem
        else target_pos
      )
      var node_global_xform: Transform2D = (
        node.get_global_transform() if node is CanvasItem else Transform2D.IDENTITY
      )
      var box_xform = Transform2D(node_global_xform.x, node_global_xform.y, global_target)
      _append_wireframe_box_2d(node_rect, box_xform, Color(0.2, 0.95, 0.6, 0.9))

  _preview_canvas_item.queue_redraw()


func _append_wireframe_box_2d(rect: Rect2, xform: Transform2D, color: Color) -> void:
  var p0 = xform * rect.position
  var p1 = xform * Vector2(rect.end.x, rect.position.y)
  var p2 = xform * rect.end
  var p3 = xform * Vector2(rect.position.x, rect.end.y)
  _preview_2d_lines.append({ "from": p0, "to": p1, "color": color })
  _preview_2d_lines.append({ "from": p1, "to": p2, "color": color })
  _preview_2d_lines.append({ "from": p2, "to": p3, "color": color })
  _preview_2d_lines.append({ "from": p3, "to": p0, "color": color })


func _on_preview_2d_draw() -> void:
  if not is_instance_valid(_preview_canvas_item):
    return
  for line in _preview_2d_lines:
    _preview_canvas_item.draw_line(line["from"], line["to"], line["color"], 2.0)


func _get_node_2d_rect(node: Node) -> Rect2:
  if node is Sprite2D and node.texture:
    var sz = node.texture.get_size()
    return Rect2(-sz * 0.5, sz)
  elif node is Control:
    return Rect2(Vector2.ZERO, node.size)
  return Rect2(Vector2(-16, -16), Vector2(32, 32))

# ==============================================================================
# Execution & Recursive Ownership Cloning
# ==============================================================================


func _distribute_3d_nodes(
  nodes: Array[Node],
  axis_vec: Vector3,
  spacing: float,
  ur: EditorUndoRedoManager,
) -> void:
  var sorted_nodes = nodes.duplicate()

  if abs(axis_vec.x) > 0.001:
    sorted_nodes.sort_custom(
      func(a, b):
        return a.position.x < b.position.x,
    )
  elif abs(axis_vec.y) > 0.001:
    sorted_nodes.sort_custom(
      func(a, b):
        return a.position.y < b.position.y,
    )
  elif abs(axis_vec.z) > 0.001:
    sorted_nodes.sort_custom(
      func(a, b):
        return a.position.z < b.position.z,
    )

  var start_pos: Vector3 = sorted_nodes[0].position
  var old_positions: Array[Vector3] = []
  var new_positions: Array[Vector3] = []

  for i in range(sorted_nodes.size()):
    var node: Node3D = sorted_nodes[i]
    old_positions.append(node.position)
    var target_pos = start_pos + (axis_vec * (i * spacing))
    if abs(axis_vec.x) < 0.001:
      target_pos.x = node.position.x
    if abs(axis_vec.y) < 0.001:
      target_pos.y = node.position.y
    if abs(axis_vec.z) < 0.001:
      target_pos.z = node.position.z
    new_positions.append(target_pos)

  ur.create_action("Distribute %d 3D Nodes" % sorted_nodes.size())
  for i in range(sorted_nodes.size()):
    ur.add_do_property(sorted_nodes[i], "position", new_positions[i])
    ur.add_undo_property(sorted_nodes[i], "position", old_positions[i])
  ur.commit_action()


func _duplicate_and_array_3d(
  orig_node: Node,
  axis_vec: Vector3,
  spacing: float,
  copies: int,
  ur: EditorUndoRedoManager,
) -> void:
  var parent = orig_node.get_parent()
  if not parent:
    return

  var scene_root = _plugin.get_editor_interface().get_edited_scene_root()
  var created_nodes: Array[Node3D] = []

  for i in range(1, copies):
    var dup = orig_node.duplicate(7) as Node3D
    dup.name = "%s_%d" % [orig_node.name, i + 1]
    dup.position = (orig_node as Node3D).position + (axis_vec * (i * spacing))
    created_nodes.append(dup)

  ur.create_action("Duplicate & Array %d 3D Nodes" % copies)
  for dup in created_nodes:
    ur.add_do_method(parent, "add_child", dup)
    ur.add_do_method(self, "_set_owner_recursive", dup, scene_root)
    ur.add_undo_method(parent, "remove_child", dup)
  ur.commit_action()

  var sel = _plugin.get_editor_interface().get_selection()
  if sel:
    sel.clear()
    sel.add_node(orig_node)
    for dup in created_nodes:
      sel.add_node(dup)


func _distribute_2d_nodes(
  nodes: Array[Node],
  axis_vec: Vector2,
  spacing: float,
  ur: EditorUndoRedoManager,
) -> void:
  var sorted_nodes = nodes.duplicate()

  if abs(axis_vec.x) > 0.001:
    sorted_nodes.sort_custom(
      func(a, b):
        return a.position.x < b.position.x,
    )
  elif abs(axis_vec.y) > 0.001:
    sorted_nodes.sort_custom(
      func(a, b):
        return a.position.y < b.position.y,
    )

  var start_pos: Vector2 = sorted_nodes[0].position
  var old_positions: Array[Vector2] = []
  var new_positions: Array[Vector2] = []

  for i in range(sorted_nodes.size()):
    var node = sorted_nodes[i]
    old_positions.append(node.position)
    var target_pos = start_pos + (axis_vec * (i * spacing))
    if abs(axis_vec.x) < 0.001:
      target_pos.x = node.position.x
    if abs(axis_vec.y) < 0.001:
      target_pos.y = node.position.y
    new_positions.append(target_pos)

  ur.create_action("Distribute %d 2D Nodes" % sorted_nodes.size())
  for i in range(sorted_nodes.size()):
    ur.add_do_property(sorted_nodes[i], "position", new_positions[i])
    ur.add_undo_property(sorted_nodes[i], "position", old_positions[i])
  ur.commit_action()


func _duplicate_and_array_2d(
  orig_node: Node,
  axis_vec: Vector2,
  spacing: float,
  copies: int,
  ur: EditorUndoRedoManager,
) -> void:
  var parent = orig_node.get_parent()
  if not parent:
    return

  var scene_root = _plugin.get_editor_interface().get_edited_scene_root()
  var created_nodes: Array[Node] = []

  for i in range(1, copies):
    var dup = orig_node.duplicate(7)
    dup.name = "%s_%d" % [orig_node.name, i + 1]
    dup.position = orig_node.position + (axis_vec * (i * spacing))
    created_nodes.append(dup)

  ur.create_action("Duplicate & Array %d 2D Nodes" % copies)
  for dup in created_nodes:
    ur.add_do_method(parent, "add_child", dup)
    ur.add_do_method(self, "_set_owner_recursive", dup, scene_root)
    ur.add_undo_method(parent, "remove_child", dup)
  ur.commit_action()

  var sel = _plugin.get_editor_interface().get_selection()
  if sel:
    sel.clear()
    sel.add_node(orig_node)
    for dup in created_nodes:
      sel.add_node(dup)


func _set_owner_recursive(node: Node, scene_root: Node) -> void:
  if not is_instance_valid(node) or not is_instance_valid(scene_root):
    return
  node.owner = scene_root
  for child in node.get_children():
    if node.scene_file_path.is_empty():
      _set_owner_recursive(child, scene_root)
