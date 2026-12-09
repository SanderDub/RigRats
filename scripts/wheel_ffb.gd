class_name WheelFFB
extends Node
## Force feedback for the wheel: a centering spring plus a soft lock at the
## driver mode's steering range. Uses the godot-force-feedback add-on
## (addons/force_feedback); if that isn't installed, this does nothing.
##
## How it behaves:
## - Always: a soft spring nudges the wheel back toward the middle.
## - Past full steering (90° Little / 180° Big): a firmer soft lock pushes back.
## - While the car is put back in the middle after going out of bounds:
##   a firm spring turns the wheel back to centre.
## Every force is capped (fractions of the wheel's max torque, then scaled by
## the strength slider). On an 8 Nm base at strength 0.8: soft ~1.6-1.9 Nm,
## firm recenter ~3.2 Nm.

const SOFT_CAP := {"little": 0.25, "big": 0.3}   ## Soft centering spring at full steering
const FIRM_CAP := 0.5          ## Firm recentering
const MIN_SPRING := 0.5        ## Spring force just off-centre, as a fraction of the cap (beats wheel friction)
const DEADBAND_DEG := 1.5      ## No spring this close to centre (stops buzzing)
const LOCK_RAMP_DEG := 8.0     ## Soft lock builds to full over this many degrees
const DAMPING := 0.0004        ## Per deg/s: calms the return so the wheel doesn't overshoot

var available := false         ## Add-on installed
var opened := false            ## Wheel opened for force feedback
var status := "Force feedback add-on not installed"
var force := 0.0               ## Last force sent, -1..1 (+ = push right), for the setup screen
var state := "starting"        ## Why the force is what it is (shown in F3 and wheel setup)

var _ffb: Object
var _paused := false
var _prev_angle := 0.0
var _vel := 0.0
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
	if _paused:
		_off("paused")
		return
	if not WheelInput.ffb_enabled:
		_off("switched off in wheel setup")
		return
	if WheelInput.using_keyboard:
		_off("keyboard steering")
		return
	if WheelInput.active_device < 0:
		_off("no wheel selected")
		return
	if WheelInput.is_detecting():
		_off("finding wheel")
		return

	var strength := WheelInput.ffb_strength
	var abs_a := absf(a)
	var off_centre := smoothstep(DEADBAND_DEG, DEADBAND_DEG + 3.0, abs_a)

	# Car is being put back in the middle: firmly return the wheel to centre.
	if WheelInput.recentering:
		state = "firm recenter"
		var firm := FIRM_CAP * strength
		var r := -signf(a) * firm * minf(abs_a / 10.0, 1.0) * off_centre - _vel * DAMPING
		_send(clampf(r, -firm, firm))
		return

	# Always: soft spring toward the middle, stronger the further you turn.
	state = "soft spring"
	var cap: float = float(SOFT_CAP.get(WheelInput.mode, 0.25)) * strength
	var range_deg := WheelInput.mode_range_deg()
	var n := clampf(abs_a / range_deg, 0.0, 1.0)
	var f := -signf(a) * lerpf(MIN_SPRING, 1.0, n) * cap * off_centre - _vel * DAMPING
	var over := abs_a - range_deg
	if over > 0.0:
		# Soft lock past full steering: push back harder, up to 1.5x the cap.
		state = "soft lock"
		f -= signf(a) * minf(over / LOCK_RAMP_DEG, 1.0) * cap * 0.5
		_send(clampf(f, -cap * 1.5, cap * 1.5))
		return
	_send(clampf(f, -cap, cap))


func _off(why: String) -> void:
	state = why
	_send(0.0)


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
