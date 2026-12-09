class_name Track
extends Node3D
## A closed loop road built from a few control points.
##
## The car never "drives" freely: it stores how far along the loop it is (s, in
## metres) and how far left/right of the centre line (x). This node turns
## (s, x) into world positions and tells the car how sharp the road is ahead.

const ROAD_HALF := 5.0      ## Half the tarmac width, metres
const KERB := 0.9           ## Kerb width beyond the tarmac
const VERGE := 16.0         ## Grass strip either side
const STEP := 2.0           ## Mesh segment length

## Control points (x, height, z) in metres. Hills come from the middle value.
@export var points: PackedVector3Array = PackedVector3Array([
	Vector3(0, 0, 0), Vector3(110, 0, 0), Vector3(180, 2, -25), Vector3(230, 5, 30),
	Vector3(215, 8, 115), Vector3(150, 5, 160), Vector3(90, 1, 125), Vector3(25, 0, 170),
	Vector3(-60, 3, 200), Vector3(-135, 4, 155), Vector3(-155, 2, 75), Vector3(-105, 0, 15),
])

var curve := Curve3D.new()
var length := 0.0


func build() -> void:
	curve.clear_points()
	curve.bake_interval = 0.5
	var n := points.size()
	for i in n + 1:
		var p := points[i % n]
		var prev := points[(i - 1 + n) % n]
		var nxt := points[(i + 1) % n]
		var t := (nxt - prev) / 6.0   # Catmull-Rom style handles = smooth corners
		curve.add_point(p, -t, t)
	length = curve.get_baked_length()
	_build_road()
	_build_scenery()


# --- Sampling API used by the car and camera ---------------------------------

func pos(s: float) -> Vector3:
	return curve.sample_baked(fposmod(s, length), true)


func forward(s: float) -> Vector3:
	return (pos(s + 1.0) - pos(s - 1.0)).normalized()


## Road frame at distance s: basis.x = right, basis.y = up, basis.z = backward
## (Godot's -Z is "forward"), origin = centre line.
func frame(s: float) -> Transform3D:
	var f := forward(s)
	var r := f.cross(Vector3.UP).normalized()
	var u := r.cross(f).normalized()
	return Transform3D(Basis(r, u, -f), pos(s))


## How fast the road turns at s, in radians per metre. Positive = turning left.
func turn_rate(s: float) -> float:
	var a := forward(s - 3.0)
	var b := forward(s + 3.0)
	return a.signed_angle_to(b, Vector3.UP) / 6.0


# --- Mesh ----------------------------------------------------------------------

func _build_road() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var road := Color("#5b5f68")
	var grass_a := Color("#5cc26a")
	var grass_b := Color("#52b35f")
	_strip(st, -VERGE, VERGE, -0.06, func(i: int) -> Color: return grass_a if (i / 4) % 2 == 0 else grass_b)
	_strip(st, -ROAD_HALF - KERB, -ROAD_HALF, 0.0, _kerb_color)
	_strip(st, ROAD_HALF, ROAD_HALF + KERB, 0.0, _kerb_color)
	_strip(st, -ROAD_HALF, ROAD_HALF, 0.01, func(i: int) -> Color:
		if i < 2:
			return Color.WHITE if i == 0 else Color("#222222")   # start/finish line
		return road)
	_strip(st, -0.15, 0.15, 0.02, func(i: int) -> Color: return Color(1, 1, 1) if i % 3 == 0 else Color(0, 0, 0, 0), true)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.9
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	add_child(mi)

	# Ground far below so the hills never float over nothing.
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000, 4000)
	ground.mesh = plane
	ground.position.y = -1.5
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color("#4aa85a")
	ground.material_override = gm
	add_child(ground)


func _kerb_color(i: int) -> Color:
	return Color("#e63946") if (i / 2) % 2 == 0 else Color.WHITE


## One ribbon along the whole loop between lateral offsets a..b.
## `skip_clear`: segments whose colour has alpha 0 are left out (centre dashes).
func _strip(st: SurfaceTool, a: float, b: float, dy: float, color_of: Callable, skip_clear := false) -> void:
	var segs := int(length / STEP)
	for i in segs:
		var c: Color = color_of.call(i)
		if skip_clear and c.a == 0.0:
			continue
		var f0 := frame(i * STEP)
		var f1 := frame((i + 1) * STEP if i < segs - 1 else 0.0)
		var up0 := f0.basis.y * dy
		var up1 := f1.basis.y * dy
		var a0 := f0.origin + f0.basis.x * a + up0
		var b0 := f0.origin + f0.basis.x * b + up0
		var a1 := f1.origin + f1.basis.x * a + up1
		var b1 := f1.origin + f1.basis.x * b + up1
		for v in [a0, b0, b1, a0, b1, a1]:
			st.set_color(c)
			st.add_vertex(v)


func _build_scenery() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var leaves := CylinderMesh.new()
	leaves.top_radius = 0.0
	leaves.bottom_radius = 2.4
	leaves.height = 6.0
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.35
	trunk.bottom_radius = 0.45
	trunk.height = 2.0
	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.albedo_color = Color("#2e8b47")
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color("#7c4a21")
	var s := 10.0
	while s < length:
		var f := frame(s)
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var off := side * rng.randf_range(ROAD_HALF + 9.0, VERGE + 20.0)
		var base := f.origin + f.basis.x * off
		var sc := rng.randf_range(0.8, 1.5)
		var t := MeshInstance3D.new()
		t.mesh = trunk
		t.material_override = trunk_mat
		t.position = base + Vector3(0, 1.0 * sc, 0)
		t.scale = Vector3.ONE * sc
		add_child(t)
		var l := MeshInstance3D.new()
		l.mesh = leaves
		l.material_override = leaf_mat
		l.position = base + Vector3(0, 4.5 * sc, 0)
		l.scale = Vector3.ONE * sc
		add_child(l)
		s += rng.randf_range(6.0, 16.0)
