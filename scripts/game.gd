extends Node3D
## M1 drive-feel test: one loop, one car, chase camera, engine and honk sounds.
##
## Keys for grown-ups: F1 wheel setup · 1 / 2 Little or Big driver ·
## F3 tuning overlay · R reset car · Esc quit.

var track: Track
var car: Car
var cam: Camera3D

var _lap_label: Label
var _debug_label: Label
var _engine: AudioStreamPlayer
var _engine_pb: AudioStreamGeneratorPlayback
var _sfx: AudioStreamPlayer
var _sfx_pb: AudioStreamGeneratorPlayback
var _phase := 0.0
var _lp := 0.0
var _bump_cooldown := 0.0
const RATE := 44100.0


func _ready() -> void:
	_build_environment()
	track = Track.new()
	add_child(track)
	track.build()

	car = Car.new()
	car.track = track
	add_child(car)
	car.lap_completed.connect(_on_lap)
	car.bumped.connect(_on_bump)

	cam = Camera3D.new()
	cam.fov = 70.0
	cam.far = 2000.0
	add_child(cam)
	cam.current = true
	_snap_camera()

	_build_hud()
	_build_audio()
	WheelInput.honk.connect(_honk)


func _process(dt: float) -> void:
	_follow_camera(dt)
	_feed_engine()
	_bump_cooldown -= dt
	_lap_label.text = "Lap %d" % car.lap
	if _debug_label.visible:
		_debug_label.text = "mode %s\nspeed %.1f m/s  target %.1f  %s\nsteer %+.2f  x %+.2f m  heading %+.0f°\nturn ahead %.4f rad/m\ns %.0f / %.0f m" % [
			WheelInput.mode, car.speed, car.target_speed, "BRAKE" if car.braking else "",
			WheelInput.steer, car.x, rad_to_deg(car.heading), track.turn_rate(car.s + 20.0), car.s, track.length]


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match (event as InputEventKey).physical_keycode:
		KEY_F1:
			get_tree().change_scene_to_file("res://scenes/wheel_test.tscn")
		KEY_1:
			WheelInput.set_setting("mode", "little")
		KEY_2:
			WheelInput.set_setting("mode", "big")
		KEY_F3:
			_debug_label.visible = not _debug_label.visible
		KEY_R:
			car.x = 0.0
			car.heading = 0.0
		KEY_ESCAPE:
			get_tree().quit()


# --- Camera ----------------------------------------------------------------

func _camera_target() -> Transform3D:
	var f := track.frame(car.s)
	var fwd := -f.basis.z
	var car_pos := car.global_position
	var eye := car_pos - fwd * 8.5 + Vector3.UP * 3.6
	var look := car_pos + fwd * 8.0 + Vector3.UP * 1.0
	return Transform3D(Basis.IDENTITY, eye).looking_at(look, Vector3.UP)


func _snap_camera() -> void:
	car._physics_process(0.0)
	cam.global_transform = _camera_target()


func _follow_camera(dt: float) -> void:
	var t := _camera_target()
	var k := 1.0 - exp(-dt * 6.0)
	cam.global_position = cam.global_position.lerp(t.origin, k)
	cam.global_basis = cam.global_basis.slerp(t.basis, k)


# --- World -----------------------------------------------------------------

func _build_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#2f8cff")
	sky_mat.sky_horizon_color = Color("#bfe6ff")
	sky_mat.ground_horizon_color = Color("#bfe6ff")
	sky_mat.ground_bottom_color = Color("#4aa85a")
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)


# --- HUD -------------------------------------------------------------------

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_lap_label = Label.new()
	_lap_label.add_theme_font_size_override("font_size", 64)
	_lap_label.add_theme_color_override("font_color", Color.WHITE)
	_lap_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_lap_label.add_theme_constant_override("outline_size", 14)
	_lap_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_lap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lap_label.offset_top = 24
	_lap_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	layer.add_child(_lap_label)

	_debug_label = Label.new()
	_debug_label.position = Vector2(24, 24)
	_debug_label.add_theme_font_size_override("font_size", 20)
	_debug_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_debug_label.add_theme_constant_override("outline_size", 6)
	_debug_label.visible = false
	layer.add_child(_debug_label)

	var hint := Label.new()
	hint.text = "F1 wheel setup · 1/2 Little/Big driver · F3 tuning · R reset · Esc quit"
	hint.add_theme_font_size_override("font_size", 16)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	hint.offset_left = 24
	hint.offset_top = -40
	layer.add_child(hint)


func _on_lap(lap: int) -> void:
	_beep_seq([523.0, 659.0, 784.0, 1046.0])
	var t := create_tween()
	_lap_label.pivot_offset = _lap_label.size / 2.0
	t.tween_property(_lap_label, "scale", Vector2(1.5, 1.5), 0.15)
	t.tween_property(_lap_label, "scale", Vector2.ONE, 0.3)


func _on_bump() -> void:
	if _bump_cooldown > 0.0:
		return
	_bump_cooldown = 0.4
	_push_tone(90.0, 0.15, 0.25, false)


# --- Audio: everything is synthesised, no sound files needed yet --------------

func _build_audio() -> void:
	_engine = _make_player(0.1)
	_engine_pb = _engine.get_stream_playback() as AudioStreamGeneratorPlayback
	_sfx = _make_player(1.0)
	_sfx_pb = _sfx.get_stream_playback() as AudioStreamGeneratorPlayback


func _make_player(buffer: float) -> AudioStreamPlayer:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = RATE
	gen.buffer_length = buffer
	var p := AudioStreamPlayer.new()
	p.stream = gen
	add_child(p)
	p.play()
	return p


## Cartoon engine: a filtered sawtooth whose pitch follows speed.
func _feed_engine() -> void:
	if _engine_pb == null:
		return
	var freq := 45.0 + car.speed * 5.5
	for i in _engine_pb.get_frames_available():
		_phase = fmod(_phase + freq / RATE, 1.0)
		var saw := _phase * 2.0 - 1.0
		_lp += (saw - _lp) * 0.08
		var v := _lp * 0.09
		_engine_pb.push_frame(Vector2(v, v))


func _honk() -> void:
	_push_tone(370.0, 0.3, 0.06, true, 466.0)


func _push_tone(freq: float, dur: float, vol: float, square: bool, freq2 := 0.0) -> void:
	if _sfx_pb == null:
		return
	var frames := mini(int(RATE * dur), _sfx_pb.get_frames_available())
	for i in frames:
		var t := i / RATE
		var env := 1.0 - t / dur
		var v := sin(TAU * freq * t)
		if square:
			v = signf(v)
		if freq2 > 0.0:
			v += signf(sin(TAU * freq2 * t))
		v *= vol * env
		_sfx_pb.push_frame(Vector2(v, v))


func _beep_seq(freqs: Array) -> void:
	for f in freqs:
		_push_tone(float(f), 0.12, 0.15, false)
