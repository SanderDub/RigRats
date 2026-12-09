class_name Car
extends Node3D
## The kid's car. It rides along the Track: `s` = metres along the loop,
## `x` = metres right of the centre line. Throttle and braking are automatic;
## the only input is WheelInput.steer.

signal lap_completed(lap: int)
signal bumped
signal landed
signal streak_lost(level: float)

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
		"auto_steer": 0.0,       # 1 = car follows bends by itself, 0 = you steer every bend
		"straighten": 0.0,       # per second: car lines up with the road when the wheel is centred
		"star_boost": 0.01,      # +1% speed per star collected since the last reset
		"streak_max": 2.0,       # never more than 2x the base speed
		"wall": 2.0,             # soft wall distance beyond the kerb
	},
	"big": {
		"top_speed": 21.0,       # ~75 km/h
		"corner_grip": 5.0,
		"wheel_lock_deg": 12.0,  # (180° on the wheel)
		"auto_steer": 0.0,
		"straighten": 0.0,
		"star_boost": 0.01,
		"streak_max": 2.0,
		"wall": 4.0,
	},
}
const WHEELBASE := 2.6
const GRAVITY := 16.0
const BOOST_FACTOR := 1.45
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
var streak := 1.0        ## Speed multiplier from stars collected since the last reset
var stars_since_reset := 0
var recovering := 0.0    ## Seconds left gliding back to the middle (0 = driving normally)
var pickups: Pickups
var air := 0.0           ## Height above the road (jumps)
var vy := 0.0            ## Vertical speed while jumping
var ground_y := 0.0      ## Road surface height under the car (ramps raise it)
var on_ramp := false
var boost_time := 0.0
var color := Color("#e63946")

var _body: Node3D
var _wheels: Array[Node3D] = []
var _front_pivots: Array[Node3D] = []
var _brake_mat: StandardMaterial3D
var _flames: Array[CPUParticles3D] = []
var _squash := 0.0


func _ready() -> void:
	_build_model()


func params() -> Dictionary:
	return MODES.get(WheelInput.mode, MODES["little"])


## Put the car back in the middle of the road (and the wheel back to centre).
func start_recover() -> void:
	if recovering <= 0.0:
		recovering = 2.5
		WheelInput.recentering = true
		if stars_since_reset > 0:
			streak_lost.emit(streak)
		stars_since_reset = 0   # speed back to the start


func launch(up_speed: float) -> void:
	vy = up_speed


func on_grass() -> bool:
	return absf(x) > Track.ROAD_HALF + Track.KERB


func _physics_process(dt: float) -> void:
	if track == null:
		return
	var p := params()
	if pickups != null:
		pickups.update(self)

	# --- Automatic throttle and brake: look ahead for the sharpest bend.
	var sharpest := 0.0
	for ahead in range(8, 70, 4):
		sharpest = maxf(sharpest, absf(track.turn_rate(s + ahead)))
	# --- Speed streak: every star since the last reset adds a little speed.
	streak = minf(1.0 + stars_since_reset * float(p.star_boost), float(p.streak_max))

	var corner_speed := sqrt(float(p.corner_grip) * streak / maxf(sharpest, 0.0001))
	target_speed = minf(float(p.top_speed) * streak, corner_speed)
	if on_grass():
		target_speed *= GRASS_SLOWDOWN
	if boost_time > 0.0:
		boost_time -= dt
		target_speed = maxf(target_speed, minf(float(p.top_speed) * BOOST_FACTOR, corner_speed * 1.35))
	braking = speed > target_speed + 0.5
	var accel := ACCEL * (2.5 if boost_time > 0.0 else 1.0)
	speed = move_toward(speed, target_speed, (BRAKE if braking else accel) * dt)

	# --- Jumps: ramps raise ground_y; launch() sends the car up.
	if air > ground_y or vy > 0.0:
		vy -= GRAVITY * dt
		air += vy * dt
		if air <= ground_y:
			if vy < -4.0:
				landed.emit()
				_squash = 1.0
			air = ground_y
			vy = 0.0
	else:
		air = ground_y
		vy = 0.0

	if recovering > 0.0:
		# --- Out of bounds: glide back to the middle, pointing down the road.
		# Steering is ignored until the wheel is back near centre (force feedback returns it).
		recovering -= dt
		x = lerpf(x, 0.0, 1.0 - exp(-dt * 3.0))
		heading = lerpf(heading, 0.0, 1.0 - exp(-dt * 6.0))
		var settled := absf(x) < 0.3 and absf(WheelInput.wheel_angle_deg) < 5.0
		if settled or recovering <= 0.0:
			recovering = 0.0
		WheelInput.recentering = recovering > 0.0
	else:
		# --- Steering: a simple bicycle model relative to the road.
		var steer_angle := WheelInput.steer * deg_to_rad(float(p.wheel_lock_deg))
		var turn := speed * tan(steer_angle) / WHEELBASE          # rad/s, + = turning right
		if air > ground_y + 0.3:
			turn *= 0.3   # less grip in the air
		# The road bending left makes the car point right relative to it, unless auto-steer follows the bend.
		turn += speed * track.turn_rate(s) * (1.0 - float(p.auto_steer))
		heading += turn * dt
		# Gentle help: with the wheel near centre, the car lines up with the road.
		heading -= heading * float(p.straighten) * (1.0 - absf(WheelInput.steer)) * dt
		heading = clampf(heading, -MAX_HEADING, MAX_HEADING)
		x += speed * sin(heading) * dt

	lat_vel = speed * sin(heading)
	s += speed * cos(heading) * dt
	if s >= track.length:
		s -= track.length
		lap += 1
		lap_completed.emit(lap)

	# Out of bounds: hit the soft wall, then glide back to the middle.
	var limit := Track.ROAD_HALF + Track.KERB + float(p.wall)
	if absf(x) > limit:
		x = signf(x) * limit
		bumped.emit()
		start_recover()

	_place(dt)


func _place(dt: float) -> void:
	var f := track.frame(s)
	var yaw := -heading
	global_transform = Transform3D(f.basis * Basis(Vector3.UP, yaw), f.origin + f.basis.x * x + f.basis.y * air)
	_body.rotation.x = lerpf(_body.rotation.x, clampf(vy * 0.03, -0.25, 0.25), dt * 6.0)
	_squash = maxf(0.0, _squash - dt * 4.0)
	_body.scale = Vector3(1.0 + 0.12 * _squash, 1.0 - 0.2 * _squash, 1.0 + 0.12 * _squash)
	for fl in _flames:
		fl.emitting = boost_time > 0.0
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

	var flame_mesh := SphereMesh.new()
	flame_mesh.radius = 0.2
	flame_mesh.height = 0.4
	var flame_mat := StandardMaterial3D.new()
	flame_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flame_mat.albedo_color = Color("#ffb020")
	flame_mat.vertex_color_use_as_albedo = true
	flame_mesh.material = flame_mat
	var fire := Gradient.new()
	fire.set_color(0, Color("#fff3a8"))
	fire.set_color(1, Color("#ff3a1a"))
	for side in [-0.5, 0.5]:
		var fl := CPUParticles3D.new()
		fl.mesh = flame_mesh
		fl.amount = 30
		fl.lifetime = 0.3
		fl.emitting = false
		fl.direction = Vector3(0, 0, 1)
		fl.spread = 12.0
		fl.gravity = Vector3.ZERO
		fl.initial_velocity_min = 5.0
		fl.initial_velocity_max = 8.0
		fl.scale_amount_min = 0.6
		fl.scale_amount_max = 1.3
		fl.color_ramp = fire
		fl.position = Vector3(side, 0.5, 2.1)
		_body.add_child(fl)
		_flames.append(fl)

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
