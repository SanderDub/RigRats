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
var preferred_device_name := ""     ## "" = pick automatically
var steer_axis := 0                 ## Raw axis index used for steering
var invert := false
var wheel_rotation_deg := 900.0     ## Lock-to-lock rotation set in the wheel's own software (FanaLab)
var deadzone_deg := 1.0             ## Ignore tiny movements around centre
var mode := "little"                ## "little" or "big"

# --- Live state (read these from gameplay) ----------------------------------
var active_device := -1             ## Godot joypad id in use, -1 = none (keyboard only)
var wheel_angle_deg := 0.0          ## Physical wheel angle from centre, + = right
var steer := 0.0                    ## Final steering value, -1 (full left) .. 1 (full right)
var using_keyboard := false

var _key_steer := 0.0
var _prev_buttons: Dictionary = {}

# Axis auto-detect: player turns the wheel, we pick the axis that moved most.
var _detecting := false
var _detect_baseline: Array[float] = []
var _detect_peak: Array[float] = []
var _detect_time := 0.0
signal axis_detected(axis: int, ok: bool)


func _ready() -> void:
	load_settings()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_pick_device()


func _process(delta: float) -> void:
	_read_wheel()
	_read_keyboard(delta)
	_update_axis_detect(delta)
	_check_buttons()


# --- Public API ---------------------------------------------------------------

func mode_range_deg() -> float:
	return MODE_RANGE_DEG.get(mode, 90.0)


func device_name() -> String:
	return Input.get_joy_name(active_device) if active_device >= 0 else ""


func connected_devices() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in Input.get_connected_joypads():
		out.append({"id": id, "name": Input.get_joy_name(id)})
	return out


func raw_axis(axis: int) -> float:
	if active_device < 0:
		return 0.0
	return Input.get_joy_axis(active_device, axis as JoyAxis)


func is_button_down(button: int) -> bool:
	if active_device < 0:
		return false
	return Input.is_joy_button_pressed(active_device, button as JoyButton)


func use_device_named(name: String) -> void:
	preferred_device_name = name
	_pick_device()
	save_settings()


func start_axis_detect() -> void:
	if active_device < 0:
		axis_detected.emit(-1, false)
		return
	_detecting = true
	_detect_time = 0.0
	_detect_baseline.clear()
	_detect_peak.clear()
	for a in MAX_AXES:
		_detect_baseline.append(raw_axis(a))
		_detect_peak.append(0.0)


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
	preferred_device_name = cfg.get_value("wheel", "device_name", preferred_device_name)
	steer_axis = cfg.get_value("wheel", "steer_axis", steer_axis)
	invert = cfg.get_value("wheel", "invert", invert)
	wheel_rotation_deg = cfg.get_value("wheel", "rotation_deg", wheel_rotation_deg)
	deadzone_deg = cfg.get_value("wheel", "deadzone_deg", deadzone_deg)
	mode = cfg.get_value("game", "mode", mode)


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("wheel", "device_name", preferred_device_name)
	cfg.set_value("wheel", "steer_axis", steer_axis)
	cfg.set_value("wheel", "invert", invert)
	cfg.set_value("wheel", "rotation_deg", wheel_rotation_deg)
	cfg.set_value("wheel", "deadzone_deg", deadzone_deg)
	cfg.set_value("game", "mode", mode)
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
	# 1. The device the parent chose before.
	if preferred_device_name != "":
		for id in pads:
			if Input.get_joy_name(id) == preferred_device_name:
				active_device = id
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
	for a in MAX_AXES:
		_detect_peak[a] = maxf(_detect_peak[a], absf(raw_axis(a) - _detect_baseline[a]))
	var best := -1
	var best_val := 0.0
	for a in MAX_AXES:
		if _detect_peak[a] > best_val:
			best_val = _detect_peak[a]
			best = a
	# Done once one axis has clearly moved (about 90° on a 900° wheel), or after 8 s.
	if best_val > 0.2:
		_detecting = false
		set_setting("steer_axis", best)
		# If turning right made the value go down, flip it.
		set_setting("invert", raw_axis(best) - _detect_baseline[best] < 0.0)
		axis_detected.emit(best, true)
	elif _detect_time > 8.0:
		_detecting = false
		axis_detected.emit(-1, false)
