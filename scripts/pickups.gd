class_name Pickups
extends Node3D
## Everything to steer toward: star trails, boost pads and ramps.
##
## Items live in track coordinates (s = metres along the loop, x = metres right
## of centre). The car calls `update()` every physics frame; this node handles
## collecting, boosting and launching. Everything comes back each lap.

signal star_collected(world_pos: Vector3, total: int)
signal boost_hit
signal ramp_launched

const STAR_SPACING := 4.5       ## metres between stars in a trail
const RAMP_LENGTH := 6.0
const RAMP_HEIGHT := 1.2
const RAMP_WIDTH := 4.0
const PAD_LENGTH := 5.0
const PAD_WIDTH := 3.2

## How close (sideways) the car must be to grab a star, per driver mode.
const GRAB := {"little": 1.7, "big": 1.2}

var track: Track
var stars_total := 0
var items: Array[Dictionary] = []   # {kind, s, x, y, node, got}
var _star_mesh: ArrayMesh
var _star_mat: StandardMaterial3D
var _t := 0.0


func build(t: Track) -> void:
	track = t
	_star_mesh = flat_mesh(_star_polygon(0.75, 0.32), 0.22)
	_star_mat = StandardMaterial3D.new()
	_star_mat.albedo_color = Color("#ffd93b")
	_star_mat.emission_enabled = true
	_star_mat.emission = Color("#ffb800")
	_star_mat.emission_energy_multiplier = 0.6
	_star_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var ramps := _find_straights(5, 120.0, 40, 0.01)
	var boosts := _find_straights(10, 90.0, 30, 0.012)
	for rs: float in ramps:
		_add_ramp(rs, rng.randf_range(-2.0, 2.0))
	for bs: float in boosts:
		if _near(bs, ramps, 30.0):
			continue
		_add_pad(bs, rng.randf_range(-2.5, 2.5))

	# Star trails everywhere else: six stars weaving from one lane to another.
	var s := 40.0
	while s < track.length - 40.0:
		if _near(s, ramps, 35.0) or _near(s, boosts, 12.0):
			s += 10.0
			continue
		var a := rng.randf_range(-3.5, 3.5)
		var b := rng.randf_range(-3.5, 3.5)
		for k in 6:
			var u := k / 5.0
			_add_star(s + k * STAR_SPACING, lerpf(a, b, smoothstep(0.0, 1.0, u)), 0.0)
		s += 6 * STAR_SPACING + rng.randf_range(15.0, 30.0)


func reset_lap() -> void:
	for it in items:
		it.got = false
		(it.node as Node3D).visible = true


func update(car: Car) -> void:
	var grab: float = GRAB.get(WheelInput.mode, 1.7)
	car.ground_y = 0.0
	for it in items:
		var ds := _delta_s(car.s, float(it.s))
		var dx := absf(car.x - float(it.x))
		match it.kind:
			"star":
				if it.got or absf(ds) > 1.4 or dx > grab:
					continue
				if absf(car.air - float(it.y)) > 2.0:
					continue
				it.got = true
				(it.node as Node3D).visible = false
				stars_total += 1
				star_collected.emit((it.node as Node3D).global_position, stars_total)
			"pad":
				if ds >= 0.0 and ds <= PAD_LENGTH and dx < PAD_WIDTH * 0.5 + 0.6 and car.air < 0.2:
					if car.boost_time <= 0.5:
						boost_hit.emit()
					car.boost_time = 2.2
			"ramp":
				if dx > RAMP_WIDTH * 0.5 + 0.4:
					continue
				if ds >= 0.0 and ds <= RAMP_LENGTH:
					car.ground_y = maxf(car.ground_y, ds / RAMP_LENGTH * RAMP_HEIGHT)
					car.on_ramp = true
				elif ds > RAMP_LENGTH and ds < RAMP_LENGTH + 1.5 and car.on_ramp:
					car.on_ramp = false
					car.launch(3.0 + car.speed * RAMP_HEIGHT / RAMP_LENGTH)
					ramp_launched.emit()


func _process(dt: float) -> void:
	_t += dt
	for it in items:
		if it.kind == "star" and not it.got:
			var n := it.node as Node3D
			n.rotation.y = _t * 3.0 + float(it.s) * 0.3


# --- Placement -------------------------------------------------------------------

func _delta_s(car_s: float, item_s: float) -> float:
	var d := car_s - item_s
	return wrapf(d, -track.length * 0.5, track.length * 0.5)


func _near(s: float, list: Array[float], dist: float) -> bool:
	for v in list:
		if absf(_delta_s(s, v)) < dist:
			return true
	return false


## Up to `count` spots where the road is straight for the next `run` metres.
func _find_straights(count: int, min_gap := 200.0, run := 60, max_turn := 0.006) -> Array[float]:
	var found: Array[float] = []
	var s := 30.0
	while s < track.length - 80.0 and found.size() < count:
		var straight := true
		for d in range(0, run, 5):
			if absf(track.turn_rate(s + d)) > max_turn:
				straight = false
				break
		if straight and not _near(s, found, min_gap):
			found.append(s)
			s += min_gap
		else:
			s += 10.0
	return found


func _place(node: Node3D, s: float, x: float, y: float) -> void:
	var f := track.frame(s)
	node.global_transform = Transform3D(f.basis, f.origin + f.basis.x * x + f.basis.y * y)


func _add_star(s: float, x: float, y: float) -> void:
	var holder := Node3D.new()
	add_child(holder)
	_place(holder, s, x, y + 1.3)
	var mi := MeshInstance3D.new()
	mi.mesh = _star_mesh
	mi.material_override = _star_mat
	holder.add_child(mi)
	items.append({"kind": "star", "s": s, "x": x, "y": y, "node": holder, "got": false})


func _add_pad(s: float, x: float) -> void:
	var holder := Node3D.new()
	add_child(holder)
	_place(holder, s, x, 0.03)
	var plate := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(PAD_WIDTH, 0.04, PAD_LENGTH)
	plate.mesh = bm
	plate.position.z = -PAD_LENGTH * 0.5
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color("#ff7a1a")
	pm.emission_enabled = true
	pm.emission = Color("#ff5a00")
	pm.emission_energy_multiplier = 0.5
	plate.material_override = pm
	holder.add_child(plate)
	var chev := flat_mesh(_chevron_polygon(), 0.02)
	var cm := StandardMaterial3D.new()
	cm.albedo_color = Color("#fff3a8")
	cm.emission_enabled = true
	cm.emission = Color("#ffe066")
	cm.cull_mode = BaseMaterial3D.CULL_DISABLED
	for k in 3:
		var c := MeshInstance3D.new()
		c.mesh = chev
		c.material_override = cm
		c.rotation.x = -PI / 2.0       # lie flat, pointing forward (-Z)
		c.position = Vector3(0, 0.05, -0.9 - k * 1.5)
		holder.add_child(c)
	items.append({"kind": "pad", "s": s, "x": x, "y": 0.0, "node": holder, "got": false})


func _add_ramp(s: float, x: float) -> void:
	var holder := Node3D.new()
	add_child(holder)
	_place(holder, s, x, 0.0)
	var mi := MeshInstance3D.new()
	mi.mesh = _wedge_mesh(RAMP_WIDTH, RAMP_LENGTH, RAMP_HEIGHT)
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	holder.add_child(mi)
	items.append({"kind": "ramp", "s": s, "x": x, "y": 0.0, "node": holder, "got": false})
	# An arc of stars to catch in the air.
	for k in 5:
		var d := RAMP_LENGTH + 3.0 + k * 3.0
		var h := RAMP_HEIGHT + 2.4 * sin(PI * (k + 0.5) / 5.0)
		_add_star(s + d, x, h)


# --- Meshes ----------------------------------------------------------------------

func _star_polygon(r_out: float, r_in: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 10:
		var a := -PI / 2.0 + i * PI / 5.0
		var r := r_out if i % 2 == 0 else r_in
		pts.append(Vector2(cos(a), sin(a)) * r)
	return pts


func _chevron_polygon() -> PackedVector2Array:
	# Points "up" in its own plane; rotated flat it points forward.
	return PackedVector2Array([
		Vector2(-1.2, -0.5), Vector2(0.0, 0.5), Vector2(1.2, -0.5),
		Vector2(1.2, -0.05), Vector2(0.0, 0.95), Vector2(-1.2, -0.05),
	])


## Extrude a 2D polygon (XY plane) into a slab `depth` thick along Z.
static func flat_mesh(poly: PackedVector2Array, depth: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	var idx := Geometry2D.triangulate_polygon(poly)
	var hz := depth * 0.5
	for z: float in [hz, -hz]:
		for i in idx:
			st.add_vertex(Vector3(poly[i].x, -poly[i].y, z))
	var n := poly.size()
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		var a0 := Vector3(a.x, -a.y, hz)
		var b0 := Vector3(b.x, -b.y, hz)
		var a1 := Vector3(a.x, -a.y, -hz)
		var b1 := Vector3(b.x, -b.y, -hz)
		for v: Vector3 in [a0, b0, b1, a0, b1, a1]:
			st.add_vertex(v)
	st.generate_normals()
	return st.commit()


## Ramp: low edge at z = 0, rising to `h` at z = -l (forward).
static func _wedge_mesh(w: float, l: float, h: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	var hw := w * 0.5
	var stripes := 6
	for i in stripes:   # yellow / dark stripes up the slope
		var z0 := -l * i / stripes
		var z1 := -l * (i + 1) / stripes
		var y0 := h * i / stripes
		var y1 := h * (i + 1) / stripes
		var c := Color("#ffd93b") if i % 2 == 0 else Color("#2b2d42")
		for v: Vector3 in [Vector3(-hw, y0, z0), Vector3(hw, y0, z0), Vector3(hw, y1, z1),
				Vector3(-hw, y0, z0), Vector3(hw, y1, z1), Vector3(-hw, y1, z1)]:
			st.set_color(c)
			st.add_vertex(v)
	var side := Color("#ff7a1a")
	for v: Vector3 in [
			Vector3(-hw, 0, 0), Vector3(-hw, 0, -l), Vector3(-hw, h, -l),
			Vector3(hw, 0, 0), Vector3(hw, h, -l), Vector3(hw, 0, -l),
			Vector3(-hw, 0, -l), Vector3(hw, 0, -l), Vector3(hw, h, -l),
			Vector3(-hw, 0, -l), Vector3(hw, h, -l), Vector3(-hw, h, -l)]:
		st.set_color(side)
		st.add_vertex(v)
	st.generate_normals()
	return st.commit()
