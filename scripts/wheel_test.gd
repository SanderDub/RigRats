extends Control
## Wheel test screen (milestone M0).
##
## Shows what the game reads from the wheel: the physical angle, the final
## steering value for the current driver mode, every raw axis and button.
## The left panel is the parent's setup: pick the device, auto-detect the
## steering axis, set the rotation range to match FanaLab, choose the mode.

const BG := Color("#1b2a4a")
const PANEL := Color("#22355c")
const INK := Color("#ffffff")
const QUIET := Color("#9fb3d9")
const ACCENT := Color("#ffd93b")
const RED := Color("#e63946")
const GREEN := Color("#2ecc71")

const PANEL_W := 440.0
const SHOW_BUTTONS := 48

var _device_opt: OptionButton
var _axis_spin: SpinBox
var _invert_chk: CheckBox
var _rot_spin: SpinBox
var _mode_opt: OptionButton
var _detect_btn: Button
var _status: Label
var _ffb_status: Label
var _ffb_chk: CheckBox
var _ffb_inv: CheckBox
var _ffb_slider: HSlider
var _honk_flash := 0.0
var _honk_player: AudioStreamPlayer
var _font: Font
var _events: Array[String] = []   ## Last raw joypad events Godot received


func _ready() -> void:
	_font = ThemeDB.fallback_font
	_build_panel()
	_build_honk_sound()
	WheelInput.honk.connect(_on_honk)
	WheelInput.axis_detected.connect(_on_axis_detected)
	WheelInput.settings_changed.connect(_sync_panel)
	_sync_panel()


## Log every joypad event Godot delivers, whatever the device or mapping.
func _input(event: InputEvent) -> void:
	var line := ""
	if event is InputEventJoypadMotion:
		var mo := event as InputEventJoypadMotion
		if absf(mo.axis_value) < 0.02:
			return
		line = "%s · axis %d · %+.2f" % [WheelInput.device_label(mo.device), mo.axis, mo.axis_value]
	elif event is InputEventJoypadButton:
		var bt := event as InputEventJoypadButton
		line = "%s · button %d %s" % [WheelInput.device_label(bt.device), bt.button_index, "down" if bt.pressed else "up"]
	else:
		return
	if _events.is_empty() or _events[0] != line:
		_events.push_front(line)
		if _events.size() > 8:
			_events.resize(8)
		print("[joy] ", line)


func _process(delta: float) -> void:
	if WheelInput.ffb != null:
		_ffb_status.text = "%s · strength %d%% · force now %+.2f (%s)" % [WheelInput.ffb.status, roundi(WheelInput.ffb_strength * 100.0), WheelInput.ffb.force, WheelInput.ffb.state]
	_honk_flash = maxf(0.0, _honk_flash - delta * 3.0)
	queue_redraw()


# --- Setup panel ----------------------------------------------------------------

func _build_panel() -> void:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.set_content_margin_all(24)
	panel.add_theme_stylebox_override("panel", sb)
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	panel.offset_right = PANEL_W

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	box.add_child(_label("Wheel setup", 30, INK))
	var drive := Button.new()
	drive.text = "Drive!  (F1 comes back here)"
	drive.add_theme_font_size_override("font_size", 22)
	drive.pressed.connect(func() -> void: get_tree().change_scene_to_file("res://scenes/game.tscn"))
	box.add_child(drive)
	box.add_child(_label("For grown-ups. Settings save automatically.", 16, QUIET))

	box.add_child(_label("Device", 18, QUIET))
	_device_opt = OptionButton.new()
	_device_opt.item_selected.connect(_on_device_selected)
	box.add_child(_device_opt)

	_detect_btn = Button.new()
	_detect_btn.text = "Find my wheel (then turn it RIGHT)"
	_detect_btn.pressed.connect(_on_detect_pressed)
	box.add_child(_detect_btn)

	box.add_child(_label("Steering axis", 18, QUIET))
	_axis_spin = SpinBox.new()
	_axis_spin.min_value = 0
	_axis_spin.max_value = WheelInput.MAX_AXES - 1
	_axis_spin.value_changed.connect(func(v: float) -> void: WheelInput.set_setting("steer_axis", int(v)))
	box.add_child(_axis_spin)

	_invert_chk = CheckBox.new()
	_invert_chk.text = "Invert steering"
	_invert_chk.toggled.connect(func(on: bool) -> void: WheelInput.set_setting("invert", on))
	box.add_child(_invert_chk)

	box.add_child(_label("Wheel rotation, lock to lock (match FanaLab)", 18, QUIET))
	_rot_spin = SpinBox.new()
	_rot_spin.min_value = 180
	_rot_spin.max_value = 2520
	_rot_spin.step = 10
	_rot_spin.suffix = "°"
	_rot_spin.value_changed.connect(func(v: float) -> void: WheelInput.set_setting("wheel_rotation_deg", v))
	box.add_child(_rot_spin)

	box.add_child(_label("Driver mode", 18, QUIET))
	_mode_opt = OptionButton.new()
	_mode_opt.add_item("Little driver (full steer at 90°)")
	_mode_opt.add_item("Big driver (full steer at 180°)")
	_mode_opt.item_selected.connect(func(i: int) -> void: WheelInput.set_setting("mode", "little" if i == 0 else "big"))
	box.add_child(_mode_opt)

	box.add_child(_label("Force feedback (centering spring + soft lock)", 18, QUIET))
	_ffb_status = _label("", 14, QUIET)
	_ffb_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ffb_status.custom_minimum_size = Vector2(PANEL_W - 48, 0)
	box.add_child(_ffb_status)
	var ffb_row := HBoxContainer.new()
	_ffb_chk = CheckBox.new()
	_ffb_chk.text = "On"
	_ffb_chk.toggled.connect(func(on: bool) -> void: WheelInput.set_setting("ffb_enabled", on))
	ffb_row.add_child(_ffb_chk)
	_ffb_inv = CheckBox.new()
	_ffb_inv.text = "Invert"
	_ffb_inv.toggled.connect(func(on: bool) -> void: WheelInput.set_setting("ffb_invert", on))
	ffb_row.add_child(_ffb_inv)
	var nudge := Button.new()
	nudge.text = "Test: push right"
	nudge.pressed.connect(func() -> void:
		WheelInput.ffb.nudge_test()
		_status.text = "The wheel should turn a little to the RIGHT. If it went left, tick Invert.")
	ffb_row.add_child(nudge)
	box.add_child(ffb_row)
	_ffb_slider = HSlider.new()
	_ffb_slider.min_value = 0.0
	_ffb_slider.max_value = 1.0
	_ffb_slider.step = 0.05
	_ffb_slider.custom_minimum_size = Vector2(0, 28)
	_ffb_slider.value_changed.connect(func(v: float) -> void: WheelInput.set_setting("ffb_strength", v))
	box.add_child(_ffb_slider)

	_status = _label("", 16, ACCENT)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(PANEL_W - 48, 0)
	box.add_child(_status)

	var map_btn := Button.new()
	map_btn.text = "Try fix: generic mapping for this device"
	map_btn.pressed.connect(func() -> void:
		var m: String = WheelInput.apply_generic_mapping(WheelInput.active_device)
		_status.text = "Mapping added. Turn the wheel and watch the event log." if m != "" else "Pick a device first.")
	box.add_child(map_btn)

	var clear_btn := Button.new()
	clear_btn.text = "Undo mapping fixes"
	clear_btn.pressed.connect(func() -> void:
		WheelInput.clear_custom_mappings()
		_status.text = "Mapping fixes removed. Restart the game (F5).")
	box.add_child(clear_btn)

	var help := _label("Keyboard: ← → steer, Space honks.\nAny wheel button honks.", 16, QUIET)
	box.add_child(help)


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _sync_panel() -> void:
	_device_opt.clear()
	_device_opt.add_item("Automatic")
	var selected := 0
	var devices := WheelInput.connected_devices()
	for i in devices.size():
		_device_opt.add_item(devices[i]["label"])
		_device_opt.set_item_metadata(i + 1, devices[i]["key"])
		if devices[i]["key"] == WheelInput.device_key:
			selected = i + 1
	_device_opt.select(selected)
	_axis_spin.set_value_no_signal(WheelInput.steer_axis)
	_invert_chk.set_pressed_no_signal(WheelInput.invert)
	_rot_spin.set_value_no_signal(WheelInput.wheel_rotation_deg)
	_mode_opt.select(0 if WheelInput.mode == "little" else 1)
	_ffb_chk.set_pressed_no_signal(WheelInput.ffb_enabled)
	_ffb_inv.set_pressed_no_signal(WheelInput.ffb_invert)
	_ffb_slider.set_value_no_signal(WheelInput.ffb_strength)
	if devices.is_empty():
		_status.text = "No wheel found. Check it's on and plugged in; keyboard works meanwhile."


func _on_device_selected(i: int) -> void:
	WheelInput.use_device_key("" if i == 0 else str(_device_opt.get_item_metadata(i)))


func _on_detect_pressed() -> void:
	_status.text = "Centre the wheel, then turn it slowly to the RIGHT…"
	WheelInput.start_axis_detect()


func _on_axis_detected(axis: int, ok: bool) -> void:
	if ok:
		_status.text = "Found it: %s, axis %d." % [WheelInput.device_label(WheelInput.active_device), axis]
	elif WheelInput.active_device < 0:
		_status.text = "No wheel connected."
	else:
		_status.text = "Didn't see the wheel move. Try again and turn it further."


# --- Honk ------------------------------------------------------------------------

func _build_honk_sound() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = 44100.0
	gen.buffer_length = 0.5
	_honk_player = AudioStreamPlayer.new()
	_honk_player.stream = gen
	add_child(_honk_player)
	_honk_player.play()


func _on_honk() -> void:
	_honk_flash = 1.0
	var pb := _honk_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if pb == null:
		return
	var rate := 44100.0
	var frames := mini(int(rate * 0.3), pb.get_frames_available())
	for i in frames:
		var t := i / rate
		var env := 1.0 - t / 0.3
		var v := (signf(sin(TAU * 370.0 * t)) + signf(sin(TAU * 466.0 * t))) * 0.07 * env
		pb.push_frame(Vector2(v, v))


# --- Drawing ---------------------------------------------------------------------

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	var left := PANEL_W + 48.0
	var w := size.x - left - 48.0
	var mode_deg := WheelInput.mode_range_deg()

	# Header
	var dev := WheelInput.device_label(WheelInput.active_device)
	_text(Vector2(left, 64), "Wheel test", 40, INK)
	_text(Vector2(left, 100), dev if dev != "" else "No wheel connected (keyboard only)", 20, QUIET)

	# Every connected device; the dot lights up when it moves
	var lx := left + w - 340.0
	_text(Vector2(lx, 40), "Devices (dot lights when it moves)", 16, QUIET)
	var row := 0
	for d in WheelInput.connected_devices():
		var id: int = d["id"]
		var lvl: float = WheelInput.activity.get(id, 0.0)
		var py := 66.0 + row * 24.0
		draw_circle(Vector2(lx + 8, py - 5), 7, Color(GREEN, 0.2 + 0.8 * lvl))
		var c_txt := ACCENT if id == WheelInput.active_device else INK
		var known := "mapped" if Input.is_joy_known(id) else "raw"
		_text(Vector2(lx + 24, py), "%s  [%s]%s" % [d["label"], known, "  ← in use" if id == WheelInput.active_device else ""], 16, c_txt)
		row += 1

	# Raw event log: what Godot actually receives
	var ey := 90.0 + row * 24.0
	_text(Vector2(lx, ey), "Event log (turn the wheel, press buttons)", 16, QUIET)
	if _events.is_empty():
		_text(Vector2(lx, ey + 24), "Nothing received yet", 16, RED)
	for i in _events.size():
		_text(Vector2(lx, ey + 24 + i * 22), _events[i], 15, INK)
	if WheelInput.active_device >= 0:
		_text(Vector2(left, 126), WheelInput.device_debug(WheelInput.active_device), 13, QUIET)

	# The wheel, drawn at its real angle
	var c := Vector2(left + w * 0.5, 330)
	var r := 170.0
	var ang := deg_to_rad(WheelInput.wheel_angle_deg)
	draw_arc(c, r, 0, TAU, 96, INK, 26, true)
	var spokes := [0.0, PI, PI * 0.5]  # right, left, down
	for s in spokes:
		var d := Vector2.from_angle(s + ang)
		draw_line(c + d * 30, c + d * (r - 10), INK, 18, true)
	draw_circle(c, 40, INK)
	# Top marker shows centre
	draw_circle(c + Vector2.from_angle(-PI * 0.5 + ang) * r, 15, ACCENT)
	_text_c(c + Vector2(0, r + 70), "%+.0f°" % WheelInput.wheel_angle_deg, 40, INK)

	# Final steering value with the mode's soft-lock range
	var by := 640.0
	_text(Vector2(left, by - 16), "Game steering  (%s driver: full at ±%.0f°)" % [WheelInput.mode.capitalize(), mode_deg], 20, QUIET)
	var bar := Rect2(left, by, w, 28)
	draw_rect(bar, Color(1, 1, 1, 0.12))
	var mid := left + w * 0.5
	var fill_w := WheelInput.steer * w * 0.5
	var fill_col := RED if absf(WheelInput.steer) >= 1.0 else GREEN
	draw_rect(Rect2(mid + minf(0.0, fill_w), by, absf(fill_w), 28), fill_col)
	draw_line(Vector2(mid, by - 6), Vector2(mid, by + 34), INK, 2)
	_text(Vector2(left, by + 58), "%+.2f" % WheelInput.steer, 22, INK)
	if absf(WheelInput.steer) >= 1.0:
		_text(Vector2(left + 120, by + 58), "At the limit: soft lock will hold the wheel here (M4)", 18, RED)

	# Raw axes
	var ay := 760.0
	_text(Vector2(left, ay - 12), "Raw axes  (yellow = steering)", 20, QUIET)
	var col_w := w / 5.0
	for a in WheelInput.MAX_AXES:
		var cx := left + (a % 5) * col_w
		var cy := ay + floorf(a / 5.0) * 54.0
		var v := WheelInput.raw_axis(a)
		var bw := col_w - 24.0
		draw_rect(Rect2(cx, cy + 8, bw, 14), Color(1, 1, 1, 0.12))
		var col := ACCENT if a == WheelInput.steer_axis else QUIET
		draw_rect(Rect2(cx + bw * 0.5 + minf(0.0, v * bw * 0.5), cy + 8, absf(v * bw * 0.5), 14), col)
		_text(Vector2(cx, cy + 42), "Axis %d  %+.2f" % [a, v], 15, col)

	# Buttons
	var bty := 900.0
	_text(Vector2(left, bty - 12), "Buttons (any one honks)", 20, QUIET)
	var per_row := 24
	var step := minf(w / per_row, 44.0)
	for b in SHOW_BUTTONS:
		var p := Vector2(left + (b % per_row) * step + 16, bty + 18 + floorf(b / float(per_row)) * step)
		var down := WheelInput.is_button_down(b)
		draw_circle(p, 14, ACCENT if down else Color(1, 1, 1, 0.15))
		_text_c(p + Vector2(0, 5), str(b), 12, BG if down else QUIET)

	# Honk flash
	if _honk_flash > 0.0:
		_text_c(Vector2(left + w * 0.5, 150), "HONK!", 56, Color(ACCENT, _honk_flash))


func _text(pos: Vector2, s: String, sz: int, col: Color) -> void:
	draw_string(_font, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)


func _text_c(pos: Vector2, s: String, sz: int, col: Color) -> void:
	var tw := _font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
	draw_string(_font, pos - Vector2(tw * 0.5, 0), s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
