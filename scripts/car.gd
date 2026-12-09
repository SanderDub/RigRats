class_name Car
extends Node3D
## The kid's car. It rides along the Track: `s` = metres along the loop,
## `x` = metres right of the centre line. Throttle and braking are automatic;
## the only input is WheelInput.steer.

signal lap_completed(lap: int)
signal bumped

## Per driver mode. All numbers are the tuning knobs for "drive feel".
##
## Steering works like a real car: the wheel angle sets the front-wheel angle
## (full wheel lock = `wheel_lock_deg` at the tyres), the car turns while the
## wheel is turned, and drives straight when it is centred.
const MODES := {
	"little": {
		"top_speed": 13.0,       # m/s (~47 km/h)
		"corner_grip": 3.5,      # m/s² sideways the auto-brake allows in bends
		"wheel_lock_deg": 12.0,  # front-wheel angle at full steering (90° on the wheel)
		"auto_steer": 1.0,       # 1 = car follows bends by itself, 0 = you steer every bend
		"straighten": 0.8,       # per second: car lines up with the road when the wheel is centred
		"wall": 2.0,             # soft wall distance beyond the kerb
	},
	"big": {
		"top_speed": 21.0,       # ~75 km/h
		"corner_grip": 5.0,
		"wheel_lock_deg": 12.0,  # (180° on the wheel)
		"auto_steer": 0.4,
		"straighten": 0.2,
		"wall": 4.0,
	},
}
const WHEELBASE := 2.6
const MAX_HEADING := 1.0472   ## 60°, so the car can never face backwards
const ACCEL := 4.0
const BRAKE := 8.0
const GRASS_SLOWDOWN := 0.6

var track: Track
var s := 0.0
var x := 0.0
var speed := 0.0
var lat_vel := 0.0       ## Sideways speed relative to the road (for the tuning overlay)
var heading := 0.0       ## Car's angle relative to the road, radians, + = pointing right
var target_speed := 0.0
var braking := false
var lap := 1
var color := Color("#e63946")

var _body: Node3D
var _wheels: Array[Node3D] = []
var _front_pivots: Array[Node3D] = []
var _brake_mat: StandardMaterial3D


func _ready() -> void:
	_build_model()


func params() -> Dictionary:
	return MODES.get(WheelInput.mode, MODES["little"])


func on_grass() -> bool:
	return absf(x) > Track.ROAD_HALF


func _physics_process(dt: float) -> void:
	if track == null:
		return
	var p := params()

	# --- Automatic throttle and brake: look ahead for the sharpest bend.
	var sharpest := 0.0
	for ahead in range(8, 70, 4):
		sharpest = maxf(sharpest, absf(track.turn_rate(s + ahead)))
	var corner_speed := sqrt(float(p.corner_grip) / maxf(sharpest, 0.0001))
	target_speed = minf(float(p.top_speed), corner_speed)
	if on_grass():
		target_speed *= GRASS_SLOWDOWN
	braking = speed > target_speed + 0.5
	speed = move_toward(speed, target_speed, (BRAKE if braking else ACCEL) * dt)

	# --- Steering: a simple bicycle model relative to the road.
	var steer_angle := WheelInput.steer * deg_to_rad(float(p.wheel_lock_deg))
	var turn := speed * tan(steer_angle) / WHEELBASE          # rad/s, + = turning right
	# The road bending left makes the car point right relative to it, unless auto-steer follows the bend.
	turn += speed * track.turn_rate(s) * (1.0 - float(p.auto_steer))
	heading += turn * dt
	# Gentle help: with the wheel near centre, the car lines up with the road.
	heading -= heading * float(p.straighten) * (1.0 - absf(WheelInput.steer)) * dt
	heading = clampf(heading, -MAX_HEADING, MAX_HEADING)

	lat_vel = speed * sin(heading)
	x += lat_vel * dt
	s += speed * cos(heading) * dt
	if s >= track.length:
		s -= track.length
		lap += 1
		lap_completed.emit(lap)

	var limit := Track.ROAD_HALF + Track.KERB + float(p.wall)
	if absf(x) > limit:
		x = signf(x) * limit
		if signf(heading) == signf(x):
			heading = -heading * 0.3   # bounce off the soft wall
		bumped.emit()

	_place(dt)


func _place(dt: float) -> void:
	var f := track.frame(s)
	var yaw := -heading
	global_transform = Transform3D(f.basis * Basis(Vector3.UP, yaw), f.origin + f.basis.x * x)
	_body.rotation.z = lerpf(_body.rotation.z, clampf(-WheelInput.steer * speed * 0.006, -0.08, 0.08), dt * 5.0)
	for w in _wheels:
		w.rotation.x -= speed * dt / 0.38
	for fp in _front_pivots:
		fp.rotation.y = -WheelInput.steer * deg_to_rad(float(params().wheel_lock_deg))
	_brake_mat.emission_energy_multiplier = 3.0 if braking else 0.2


# --- Model: chunky toy car from boxes and cylinders, front = -Z ----------------

func _build_model() -> void:
	_body = Node3D.new()
	add_child(_body)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = color
	paint.roughness = 0.35
	_box(_body, Vector3(2.0, 0.7, 4.0), Vector3(0, 0.75, 0), paint)
	_box(_body, Vector3(1.6, 0.65, 2.0), Vector3(0, 1.4, 0.3), paint)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color("#9fd3ff")
	glass.roughness = 0.1
	_box(_body, Vector3(1.5, 0.5, 0.05), Vector3(0, 1.42, -0.72), glass)
	_box(_body, Vector3(1.5, 0.5, 0.05), Vector3(0, 1.42, 1.32), glass)
	_brake_mat = StandardMaterial3D.new()
	_brake_mat.albedo_color = Color("#7f1d1d")
	_brake_mat.emission_enabled = true
	_brake_mat.emission = Color("#ff2a2a")
	for side in [-0.7, 0.7]:
		_box(_body, Vector3(0.4, 0.2, 0.05), Vector3(side, 0.85, 2.01), _brake_mat)

	var tyre := CylinderMesh.new()
	tyre.top_radius = 0.38
	tyre.bottom_radius = 0.38
	tyre.height = 0.32
	var tyre_mat := StandardMaterial3D.new()
	tyre_mat.albedo_color = Color("#1f2937")
	var hub := BoxMesh.new()
	hub.size = Vector3(0.34, 0.5, 0.12)
	var hub_mat := StandardMaterial3D.new()
	hub_mat.albedo_color = Color("#d1d5db")
	for wz in [-1.3, 1.3]:
		for wx in [-1.0, 1.0]:
			var pivot := Node3D.new()
			pivot.position = Vector3(wx, 0.38, wz)
			add_child(pivot)
			if wz < 0.0:
				_front_pivots.append(pivot)
			var spin := Node3D.new()
			pivot.add_child(spin)
			_wheels.append(spin)
			var t := MeshInstance3D.new()
			t.mesh = tyre
			t.material_override = tyre_mat
			t.rotation.z = PI / 2.0
			spin.add_child(t)
			var h := MeshInstance3D.new()   # hub bar so you can see the wheel turn
			h.mesh = hub
			h.material_override = hub_mat
			spin.add_child(h)


func _box(parent: Node3D, size: Vector3, at: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = at
	mi.material_override = mat
	parent.add_child(mi)
