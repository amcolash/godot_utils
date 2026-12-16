@icon("res://addons/godot_utils/icons/arrow_right_arrow_left.svg")

class_name OptionStepper
extends HBoxContainer

signal value_changed(index: int)

@export var left_arrow_texture: Texture2D
@export var right_arrow_texture: Texture2D
@export var separation: int = 16
@export var active_index: int = 0:
  set(val):
    active_index = val
    if options_node:
      update_option()

@export var disabled: bool = false:
  set(val):
    disabled = val
    _update_disabled()

const STEP_REPEAT_INTERVAL_MS: int = 350

var options_node: PanelContainer
var total: int = 0
var _focus_style: StyleBox
var _empty_style: StyleBoxEmpty = StyleBoxEmpty.new()
var _pending_options: Array[String] = []
var _arrow_left: TextureButton
var _arrow_right: TextureButton
var _last_step_msec: int = 0


func _ready() -> void:
  focus_mode = Control.FOCUS_ALL
  add_theme_constant_override("separation", separation)

  if not options_node:
    options_node = PanelContainer.new()
    options_node.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
    options_node.custom_minimum_size = Vector2(32, 32)
    options_node.add_theme_stylebox_override("panel", _empty_style)

    total = get_child_count()
    for child in get_children():
      child.reparent(options_node)

    _arrow_left = _setup_button(left_arrow_texture, _on_left)
    _arrow_right = _setup_button(right_arrow_texture, _on_right)

    add_child(_arrow_left)
    add_child(options_node)
    add_child(_arrow_right)

    focus_entered.connect(_update_focus)
    focus_exited.connect(_update_focus)

  if not _pending_options.is_empty():
    var opts = _pending_options.duplicate()
    _pending_options.clear()
    set_options(opts)
  else:
    update_option()
    _update_focus()

  _update_disabled()


func _update_disabled() -> void:
  focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
  modulate.a = 0.5 if disabled else 1.0
  if _arrow_left:
    _arrow_left.disabled = disabled
  if _arrow_right:
    _arrow_right.disabled = disabled
  if disabled and has_focus():
    release_focus()


func _setup_button(texture: Texture2D, callback: Callable) -> TextureButton:
  var button = TextureButton.new()
  button.texture_normal = texture
  button.focus_mode = Control.FOCUS_NONE
  button.custom_minimum_size = Vector2(24, 24)
  button.custom_maximum_size = Vector2(24, 24)
  button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT
  button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
  button.pressed.connect(callback)

  return button


func set_options(option_names: Array[String]) -> void:
  if not is_node_ready() or not options_node:
    _pending_options = option_names.duplicate()
    return
  for child in options_node.get_children():
    options_node.remove_child(child)
    child.queue_free()
  for opt_name in option_names:
    var lbl = Label.new()
    lbl.text = opt_name
    options_node.add_child(lbl)
  total = option_names.size()
  active_index = clampi(active_index, 0, maxi(0, total - 1))
  update_option()


func update_option() -> void:
  var i = 0
  for child in options_node.get_children():
    child.visible = i == active_index
    i += 1


func _get_focus_style() -> StyleBox:
  if not _focus_style:
    var base_style = get_theme_stylebox("focus", "Button")
    if base_style:
      var style = base_style.duplicate()
      if style is StyleBoxFlat:
        style.content_margin_left = 0.0
        style.content_margin_top = 0.0
        style.content_margin_right = 0.0
        style.content_margin_bottom = 0.0
        style.expand_margin_left = separation / 2
        style.expand_margin_top = separation / 2
        style.expand_margin_right = separation / 2
        style.expand_margin_bottom = separation / 2
      _focus_style = style
  return _focus_style


func _update_focus() -> void:
  if not options_node:
    return
  if has_focus():
    var style = _get_focus_style()
    options_node.add_theme_stylebox_override("panel", style)
  else:
    options_node.add_theme_stylebox_override("panel", _empty_style)


func _on_left() -> void:
  if disabled or total <= 0:
    return
  active_index = posmod(active_index - 1, total)
  update_option()
  grab_focus()

  value_changed.emit(active_index)


func _on_right() -> void:
  if disabled or total <= 0:
    return
  active_index = posmod(active_index + 1, total)
  update_option()
  grab_focus()

  value_changed.emit(active_index)


func _gui_input(event: InputEvent) -> void:
  if disabled:
    return
  if event.is_action_pressed("ui_left", true):
    accept_event()
    if _can_step(event.is_echo()):
      _on_left()
  elif event.is_action_pressed("ui_right", true):
    accept_event()
    if _can_step(event.is_echo()):
      _on_right()


func _can_step(is_echo: bool) -> bool:
  var now := Time.get_ticks_msec()
  if is_echo and now - _last_step_msec < STEP_REPEAT_INTERVAL_MS:
    return false
  _last_step_msec = now
  return true
