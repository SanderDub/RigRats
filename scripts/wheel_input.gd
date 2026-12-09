extends Node
## WheelInput (autoload)
##
## Turns a steering wheel (or the keyboard) into ONE steering value from -1 to 1,
## plus a `honk` signal for any button. Everything else in the game reads only this,
## so switching wheels or tuning sensitivity never touches gameplay code.
##
## Settings are saved to user://settings.cfg
## (on Windows: %APPDATA%\Godot\app_userdata\RigRats\settings.cfg).

signal honk
signal settings_changed

const SETTINGS_PATH := "user://settings.cfg"
const MAX_AXES := 10
const MAX_BUTTONS := 128

## Degrees of wheel turn (each way) that give full steering, per driver mode.
## Past this point the force feedback soft lock (milestone M4) will stop the wheel.
const MODE_RANGE_DEG := {"little": 90.0, "big": 180.0}

## Words that suggest a joypad is a steering wheel, used to auto-pick a device.
const WHEEL_HINTS := ["fanatec", "csl", "wheel", "moza", "simucube", "thrustmaster", "logitech g", "podium", "clubsport"]

# --- Saved settings ---------------------------------------------------------
var device_key := ""                ## "Name#n" (nth device with that name), "" = pick automatically
var steer_axis := 0                 ## Raw axis index used for steering
var invert := false
var wheel_rotation_deg := 900.0     ## Lock-to-lock rotation set in the wheel's own software (FanaLab)
var deadzone_deg := 1.0             ## Ignore tiny movements around centre
var mode := "little"                ## "little" or "big"
var custom_mappings: Array = []
var ffb_enabled := true             ## Centering spring + soft lock (needs the force feedback add-on)
var ffb_strength := 0.8             ## 0..1 of the per-mode safety cap
var ffb_invert := false             ## Flip if the spring pushes the wrong way     ## SDL mapping strings we added for devices Godot couldn't read

# --- Live state (read these from gameplay) ----------------------------------
var active_device := -1             ## Godot joypad id in use, -1 = none (keyboard only)
var wheel_angle_deg := 0.0          ## Physical wheel angle from centre, + = right
var steer := 0.0                    ## Final steering value, -1 (full left) .. 1 (full right)
var using_keyboard := false
var ffb: WheelFFB                   ## Force feedback driver (child node)
var recentering := false            ## Set by the car while it glides back to the middle

var _key_steer := 0.0
var _prev_buttons: Dictionary = {}
## Recent movement per joypad id (axes moving or buttons changing), for the setup screen.
var activity: Dictionary = {}
var _prev_axes: Dictionary = {}

# Axis auto-detect: player turns the wheel, we pick the axis that moved most.
var _detecting := false
var _detect_baseline: Dictionary = {}   # "id:axis" -> value when detection started
var _detect_time := 0.0
signal axis_detected(axis: int, ok: bool)


func _ready() -> void:
	load_settings()
	for m in custom_mappings:
		Input.add_joy_mapping(str(m), true)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_pick_device()
	ffb = WheelFFB.new()
	add_child(ffb)


func _process(delta: float) -> void:
	_track_activity(delta)
	_read_wheel()
	_read_keyboard(delta)
	_update_axis_detect(delta)
	_check_buttons()


# --- Public API ---------------------------------------------------------------

func mode_range_deg() -> float:
	return MODE_RANGE_DEG.get(mode, 90.0)


func device_name() -> String:
	return Input.get_joy_name(active_device) if active_device >= 0 else ""


## Every joypad with a stable key. Two devices can share a name
## (a Fanatec base shows up twice), so the key adds which one it is.
func connected_devices() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	var pads := Input.get_connected_joypads()
	pads.sort()
	for id in pads:
		var n := Input.get_joy_name(id)
		var k: int = seen.get(n, 0) + 1
		seen[n] = k
		out.append({"id": id, "name": n, "key": "%s#%d" % [n, k], "label": n if k == 1 else "%s (%d)" % [n, k]})
	return out


func device_label(id: int) -> String:
	for d in connected_devices():
		if d["id"] == id:
			return d["label"]
	return ""


func device_key_for(id: int) -> String:
	for d in connected_devices():
		if d["id"] == id:
			return d["key"]
	return ""


func raw_axis(axis: int, device := -2) -> float:
	var d := active_device if device == -2 else device
	if d < 0:
		return 0.0
	return Input.get_joy_axis(d, axis as JoyAxis)


func is_button_down(button: int) -> bool:
	if active_device < 0:
		return false
	return Input.is_joy_button_pressed(active_device, button as JoyButton)


func use_device_key(key: String) -> void:
	device_key = key
	_pick_device()
	save_settings()
	settings_changed.emit()


func start_axis_detect() -> void:
	# Watches EVERY device and axis, so it also finds the right device.
	if Input.get_connected_joypads().is_empty():
		axis_detected.emit(-1, false)
		return
	_detecting = true
	_detect_time = 0.0
	_detect_baseline.clear()
	for id in Input.get_connected_joypads():
		for a in MAX_AXES:
			_detect_baseline["%d:%d" % [id, a]] = raw_axis(a, id)


func is_detecting() -> bool:
	return _detecting


func set_setting(key: String, value: Variant) -> void:
	set(key, value)
	save_settings()
	settings_changed.emit()


# --- Settings -----------------------------------------------------------------

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	device_key = cfg.get_value("wheel", "device_key", device_key)
	steer_axis = cfg.get_value("wheel", "steer_axis", steer_axis)
	invert = cfg.get_value("wheel", "invert", invert)
	wheel_rotation_deg = cfg.get_value("wheel", "rotation_deg", wheel_rotation_deg)
	deadzone_deg = cfg.get_value("wheel", "deadzone_deg", deadzone_deg)
	mode = cfg.get_value("game", "mode", mode)
	custom_mappings = cfg.get_value("wheel", "custom_mappings", custom_mappings)
	ffb_enabled = cfg.get_value("ffb", "enabled", ffb_enabled)
	ffb_strength = cfg.get_value("ffb", "strength", ffb_strength)
	ffb_invert = cfg.get_value("ffb", "invert", ffb_invert)


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("wheel", "device_key", device_key)
	cfg.set_value("wheel", "steer_axis", steer_axis)
	cfg.set_value("wheel", "invert", invert)
	cfg.set_value("wheel", "rotation_deg", wheel_rotation_deg)
	cfg.set_value("wheel", "deadzone_deg", deadzone_deg)
	cfg.set_value("game", "mode", mode)
	cfg.set_value("wheel", "custom_mappings", custom_mappings)
	cfg.set_value("ffb", "enabled", ffb_enabled)
	cfg.set_value("ffb", "strength", ffb_strength)
	cfg.set_value("ffb", "invert", ffb_invert)
	cfg.save(SETTINGS_PATH)


# --- Internals ----------------------------------------------------------------

func _on_joy_connection_changed(_device: int, _connected: bool) -> void:
	_pick_device()
	settings_changed.emit()


func _pick_device() -> void:
	var pads := Input.get_connected_joypads()
	active_device = -1
	if pads.is_empty():
		return
	# 1. The device chosen before (by setup or by "Find steering axis").
	if device_key != "":
		for d in connected_devices():
			if d["key"] == device_key:
				active_device = d["id"]
				return
	# 2. Anything whose name sounds like a wheel.
	for id in pads:
		var n := Input.get_joy_name(id).to_lower()
		for hint in WHEEL_HINTS:
			if n.contains(hint):
				active_device = id
				return
	# 3. Otherwise the first joypad.
	active_device = pads[0]


func _read_wheel() -> void:
	var v := raw_axis(steer_axis)
	if invert:
		v = -v
	# Raw axis spans the full lock-to-lock rotation, so ±1 = ±half of it.
	wheel_angle_deg = v * wheel_rotation_deg * 0.5
	var a := wheel_angle_deg
	if absf(a) < deadzone_deg:
		a = 0.0
	steer = clampf(a / mode_range_deg(), -1.0, 1.0)


func _read_keyboard(delta: float) -> void:
	var target := 0.0
	if Input.is_physical_key_pressed(KEY_RIGHT) or Input.is_physical_key_pressed(KEY_D):
		target += 1.0
	if Input.is_physical_key_pressed(KEY_LEFT) or Input.is_physical_key_pressed(KEY_A):
		target -= 1.0
	# Ease toward the target so keyboard steering feels like a wheel, not a switch.
	_key_steer = move_toward(_key_steer, target, delta * 4.0)
	using_keyboard = absf(_key_steer) > 0.01
	if using_keyboard:
		steer = _key_steer
		wheel_angle_deg = _key_steer * mode_range_deg()


func _check_buttons() -> void:
	if active_device >= 0:
		for b in MAX_BUTTONS:
			var down := is_button_down(b)
			if down and not _prev_buttons.get(b, false):
				honk.emit()
			_prev_buttons[b] = down


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_SPACE:
		honk.emit()


func _update_axis_detect(delta: float) -> void:
	if not _detecting:
		return
	_detect_time += delta
	var best_id := -1
	var best_axis := -1
	var best_val := 0.0
	var best_delta := 0.0
	for key: String in _detect_baseline:
		var parts := key.split(":")
		var id := int(parts[0])
		var a := int(parts[1])
		var d := raw_axis(a, id) - float(_detect_baseline[key])
		if absf(d) > best_val:
			best_val = absf(d)
			best_delta = d
			best_id = id
			best_axis = a
	# Done once one axis has clearly moved (about 90° on a 900° wheel), or after 10 s.
	if best_val > 0.2:
		_detecting = false
		device_key = device_key_for(best_id)
		active_device = best_id
		steer_axis = best_axis
		# If turning right made the value go down, flip it.
		invert = best_delta < 0.0
		save_settings()
		settings_changed.emit()
		axis_detected.emit(best_axis, true)
	elif _detect_time > 10.0:
		_detecting = false
		axis_detected.emit(-1, false)


func _track_activity(delta: float) -> void:
	for id in Input.get_connected_joypads():
		var moved := 0.0
		for a in MAX_AXES:
			var k: String = "%d:%d" % [id, a]
			var v := Input.get_joy_axis(id, a as JoyAxis)
			moved += absf(v - float(_prev_axes.get(k, v)))
			_prev_axes[k] = v
		var level: float = maxf(float(activity.get(id, 0.0)) - delta * 2.0, 0.0)
		activity[id] = minf(level + moved * 20.0, 1.0)


## Diagnostic text for one device: GUID, whether Godot has a mapping for it, extra info.
func device_debug(id: int) -> String:
	return "guid %s · %s · %s" % [Input.get_joy_guid(id), "mapped" if Input.is_joy_known(id) else "no mapping", str(Input.get_joy_info(id))]


## Fix attempt: give the device a plain mapping where raw axis 0 (steering on
## almost every wheel) becomes the left stick X, then reload so it takes effect.
func apply_generic_mapping(id: int) -> String:
	if id < 0:
		return ""
	var guid := Input.get_joy_guid(id)
	var m: String = "%s,%s,a:b0,b:b1,x:b2,y:b3,back:b6,start:b7,leftshoulder:b4,rightshoulder:b5,leftx:a0,lefty:a1,rightx:a2,righty:a3,lefttrigger:a4,righttrigger:a5,platform:Windows" % [guid, Input.get_joy_name(id).replace(",", " ")]
	custom_mappings = custom_mappings.filter(func(x): return not str(x).begins_with(guid + ","))
	custom_mappings.append(m)
	Input.add_joy_mapping(m, true)
	save_settings()
	settings_changed.emit()
	return m


func clear_custom_mappings() -> void:
	for m in custom_mappings:
		Input.remove_joy_mapping(str(m).get_slice(",", 0))
	custom_mappings.clear()
	save_settings()
	settings_changed.emit()
