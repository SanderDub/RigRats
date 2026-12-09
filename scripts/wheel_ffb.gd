class_name WheelFFB
extends Node
## Force feedback for the wheel: a centering spring plus a soft lock at the
## driver mode's steering range. Uses the godot-force-feedback add-on
## (addons/force_feedback); if that isn't installed, this does nothing.
##
## How the spring behaves:
## - While the kid keeps turning the wheel further out, the spring eases off
##   so they aren't fighting it.
## - As soon as they stop turning further, the spring comes back and returns
##   the wheel to the middle.
## - Past full steering (90° Little / 180° Big) a firmer soft lock pushes back.
## - When the car is put back in the middle, the wheel is returned to centre.
## Every force is capped, and the cap is low on purpose: kids' wrists.

## Hard cap per mode, as a fraction of the wheel's maximum torque.
## On an 8 Nm base: Little 0.2 = 1.6 Nm, Big 0.3 = 2.4 Nm (before the strength slider).
const MAX_FORCE := {"little": 0.2, "big": 0.3}
const MIN_SPRING := 0.5        ## Spring force just off-centre, as a fraction of the cap (beats wheel friction)
const SPRING_WHILE_TURNING := 0.25  ## Fraction of the spring left while turning outward
const TURNING_SPEED := 20.0    ## deg/s outward that counts as "still turning"
const DEADBAND_DEG := 1.5      ## No spring this close to centre (stops buzzing)
const LOCK_RAMP_DEG := 8.0     ## Soft lock builds to full over this many degrees
const DAMPING := 0.0004        ## Per deg/s: calms the return so the wheel doesn't overshoot

var available := false         ## Add-on installed
var opened := false            ## Wheel opened for force feedback
var status := "Force feedback add-on not installed"
var force := 0.0               ## Last force sent, -1..1 (+ = push right), for the setup screen

var _ffb: Object
var _paused := false
var _prev_angle := 0.0
var _vel := 0.0
var _ease := 0.0               ## 0 = full spring, 1 = kid is turning outward
var _nudge_time := 0.0


func _ready() -> void:
	if not ClassDB.class_exists("ForceFeedback"):
		return
	_ffb = ClassDB.instantiate("ForceFeedback")
	if _ffb is Node:
		add_child(_ffb as Node)
	available = true
	reopen()


func reopen() -> void:
	if _ffb == null:
		return
	if opened:
		_ffb.call("stop_all")
		_ffb.call("close")
	opened = bool(_ffb.call("open_by_name", "fanatec"))
	if not opened and int(_ffb.call("get_device_count")) > 0:
		opened = bool(_ffb.call("open", 0))
	if opened:
		_ffb.call("set_autocenter", 0.0)   # the game supplies all forces
		_ffb.call("set_gain", 1.0)
		_ffb.call("set_damper", 0.1)
		status = "Force feedback on: %s" % str(_ffb.call("get_device_name"))
	else:
		var names: PackedStringArray = _ffb.call("list_devices")
		status = "No force feedback wheel found. Seen: %s" % (", ".join(names) if names.size() > 0 else "nothing")


## Short push to the right, so the parent can check the direction is correct.
func nudge_test() -> void:
	_nudge_time = 0.35


func _physics_process(dt: float) -> void:
	if not opened:
		return
	var a := WheelInput.wheel_angle_deg
	var v := (a - _prev_angle) / maxf(dt, 0.001)
	_prev_angle = a
	_vel = lerpf(_vel, v, 0.3)

	if _nudge_time > 0.0:
		_nudge_time -= dt
		_send(0.12)
		return
	if _paused or not WheelInput.ffb_enabled or WheelInput.using_keyboard \
			or WheelInput.active_device < 0 or WheelInput.is_detecting():
		_send(0.0)
		return

	var cap: float = float(MAX_FORCE.get(WheelInput.mode, 0.2)) * WheelInput.ffb_strength
	var range_deg := WheelInput.mode_range_deg()
	var abs_a := absf(a)
	var off_centre := smoothstep(DEADBAND_DEG, DEADBAND_DEG + 3.0, abs_a)

	# Car is being put back in the middle: firmly return the wheel to centre too.
	if WheelInput.recentering:
		_ease = 0.0
		var r := -signf(a) * cap * minf(abs_a / 10.0, 1.0) * off_centre - _vel * DAMPING
		_send(clampf(r, -cap, cap))
		return

	# Turning further out = angle growing away from centre. Ease off while that happens.
	var outward := signf(a) * _vel
	var turning_out := outward > TURNING_SPEED and abs_a > 2.0
	_ease = move_toward(_ease, 1.0 if turning_out else 0.0, dt * (12.0 if turning_out else 6.0))

	var n := clampf(abs_a / range_deg, 0.0, 1.0)
	var mag := lerpf(MIN_SPRING, 1.0, n) * off_centre * lerpf(1.0, SPRING_WHILE_TURNING, _ease)
	var f := -signf(a) * mag * cap - _vel * DAMPING
	var over := abs_a - range_deg
	if over > 0.0:
		# Soft lock: firm push back toward full steering, up to 1.5x the cap.
		f -= signf(a) * minf(over / LOCK_RAMP_DEG, 1.0) * cap * 0.5
		_send(clampf(f, -cap * 1.5, cap * 1.5))
		return
	_send(clampf(f, -cap, cap))


func _send(f: float) -> void:
	force = f
	if _ffb == null or not opened:
		return
	_ffb.call("set_constant_force", -f if WheelInput.ffb_invert else f)


func stop() -> void:
	force = 0.0
	if _ffb != null and opened:
		_ffb.call("set_constant_force", 0.0)
		_ffb.call("stop_all")


# Never leave torque on the motor when the game isn't in front.
func _notification(what: int) -> void:
	match what:
		# Not on focus loss: when the game runs inside the editor, focus is unreliable.
		NOTIFICATION_APPLICATION_PAUSED:
			_paused = true
			stop()
		NOTIFICATION_APPLICATION_RESUMED:
			_paused = false
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_PREDELETE:
			stop()
			if _ffb != null and opened:
				_ffb.call("close")
				opened = false


func _exit_tree() -> void:
	stop()
