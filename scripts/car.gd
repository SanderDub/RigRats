class_name Car
extends Node3D
## The kid's car. It rides along the Track: `s` = metres along the loop,
## `x` = metres right of the centre line. Throttle and braking are automatic;
## the only input is WheelInput.steer.

signal lap_completed(lap: int)
signal bumped

## Per driver mode. All numbers are the tuning knobs for "drive feel".
const MODES := {
	"little": {
		"top_speed": 13.0,     # m/s (~47 km/h)
		"corner_grip": 3.5,    # m/s² sideways the auto-brake allows in bends
		"steer_speed": 5.0,    # m/s sideways at full steering
		"centre_pull": 1.4,    # how hard the road pulls back to the middle
		"drift": 0.0,          # how much bends push the car outward
		"wall": 2.0,           # soft wall distance beyond the kerb
	},
	"big": {
		"top_speed": 21.0,     # ~75 km/h
		"corner_grip": 5.0,
		"steer_speed": 7.0,
		"centre_pull": 0.35,
		"drift": 0.22,
		"wall": 4.0,
	},
}
const ACCEL := 4.0
const BRAKE := 8.0
const GRASS_SLOWDOWN := 0.6

var track: Track
var s := 0.0
var x := 0.0
var speed := 0.0
var lat_vel := 0.0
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

	s += speed * dt
	if s >= track.length:
		s -= track.length
		lap += 1
		lap_completed.emit(lap)

	# --- Steering: sideways movement, softened by assists.
	var grip := clampf(speed / 10.0, 0.3, 1.2)
	var want := WheelInput.steer * float(p.steer_speed) * grip
	want -= x * float(p.centre_pull)
	want += track.turn_rate(s) * speed * speed * float(p.drift)   # bends push outward
	lat_vel = lerpf(lat_vel, want, minf(1.0, dt * 6.0))
	x += lat_vel * dt

	var limit := Track.ROAD_HALF + Track.KERB + float(p.wall)
	if absf(x) > limit:
		x = signf(x) * limit
		lat_vel = -lat_vel * 0.3
		bumped.emit()

	_place(dt)


func _place(dt: float) -> void:
	var f := track.frame(s)
	# Nose points where the car is heading: forward plus its sideways motion.
	var yaw := -atan2(lat_vel, maxf(speed, 2.0))
	global_transform = Transform3D(f.basis * Basis(Vector3.UP, yaw), f.origin + f.basis.x * x)
	_body.rotation.z = lerpf(_body.rotation.z, clampf(lat_vel * 0.03, -0.12, 0.12), dt * 5.0)
	for w in _wheels:
		w.rotation.x -= speed * dt / 0.38
	for fp in _front_pivots:
		fp.rotation.y = -WheelInput.steer * 0.45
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
