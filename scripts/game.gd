extends Node3D
## The game: one loop, one car, stars / boosts / ramps, chase camera, sounds.
##
## Keys for grown-ups: F1 wheel setup · 1 / 2 Little or Big driver ·
## F3 tuning overlay · R reset car · Esc quit.

var track: Track
var car: Car
var cam: Camera3D
var pickups: Pickups

var _lap_label: Label
var _debug_label: Label
var _star_label: Label
var _banner: Label
var _streak_bar: Control
var _sparkle_mesh: QuadMesh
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
	car.landed.connect(_on_land)
	car.streak_lost.connect(_on_streak_lost)

	pickups = Pickups.new()
	add_child(pickups)
	pickups.build(track)
	car.pickups = pickups
	pickups.star_collected.connect(_on_star)
	pickups.boost_hit.connect(_on_boost)
	pickups.ramp_launched.connect(_on_ramp)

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
	_star_label.text = str(pickups.stars_total)
	_streak_bar.queue_redraw()
	cam.fov = lerpf(cam.fov, 84.0 if car.boost_time > 0.0 else 70.0, 1.0 - exp(-dt * 4.0))
	if _debug_label.visible:
		_debug_label.text = "mode %s\nspeed %.1f m/s  target %.1f  %s\nsteer %+.2f  x %+.2f m  heading %+.0f°\nffb %+.2f (%s)%s\nturn ahead %.4f rad/m\ns %.0f / %.0f m" % [
			WheelInput.mode, car.speed, car.target_speed, "BRAKE" if car.braking else "",
			WheelInput.steer, car.x, rad_to_deg(car.heading), WheelInput.ffb.force, WheelInput.ffb.state, "  RECENTER" if WheelInput.recentering else "", track.turn_rate(car.s + 20.0), car.s, track.length]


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
			car.start_recover()
		KEY_ESCAPE:
			get_tree().quit()


# --- Camera ----------------------------------------------------------------

func _camera_target() -> Transform3D:
	# Sit behind the car's own nose (not the road), so the view turns as you steer.
	var fwd := -car.global_basis.z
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

	# Star counter, top left: a drawn star (no font glyph needed) + big number.
	var icon := Control.new()
	icon.position = Vector2(28, 22)
	icon.custom_minimum_size = Vector2(72, 72)
	icon.draw.connect(func() -> void:
		var pts := PackedVector2Array()
		for i in 10:
			var a := -PI / 2.0 + i * PI / 5.0
			var r := 34.0 if i % 2 == 0 else 15.0
			pts.append(Vector2(36, 38) + Vector2(cos(a), sin(a)) * r)
		icon.draw_colored_polygon(pts, Color("#ffd93b"))
		pts.append(pts[0])
		icon.draw_polyline(pts, Color("#c2410c"), 4.0, true))
	layer.add_child(icon)
	_star_label = Label.new()
	_star_label.position = Vector2(108, 18)
	_star_label.add_theme_font_size_override("font_size", 64)
	_star_label.add_theme_color_override("font_color", Color.WHITE)
	_star_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_star_label.add_theme_constant_override("outline_size", 14)
	layer.add_child(_star_label)

	# Big celebration text in the middle of the screen.
	_banner = Label.new()
	_banner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_banner.add_theme_font_size_override("font_size", 120)
	_banner.add_theme_color_override("font_color", Color("#ffd93b"))
	_banner.add_theme_color_override("font_outline_color", Color("#c2410c"))
	_banner.add_theme_constant_override("outline_size", 28)
	_banner.modulate.a = 0.0
	layer.add_child(_banner)

	# Speed bar, bottom centre: +1% per star since the last reset.
	_streak_bar = Control.new()
	_streak_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_streak_bar.offset_left = -260
	_streak_bar.offset_right = 260
	_streak_bar.offset_top = -70
	_streak_bar.offset_bottom = -40
	_streak_bar.draw.connect(func() -> void:
		var w := _streak_bar.size.x
		var h := _streak_bar.size.y
		var cap: float = float(car.params().streak_max)
		var k := clampf((car.streak - 1.0) / maxf(cap - 1.0, 0.01), 0.0, 1.0)
		_streak_bar.draw_rect(Rect2(0, 0, w, h), Color(0, 0, 0, 0.35))
		var col := Color("#ffd93b").lerp(Color("#ff3a1a"), k)
		_streak_bar.draw_rect(Rect2(3, 3, (w - 6) * k, h - 6), col)
		var f := ThemeDB.fallback_font
		_streak_bar.draw_string(f, Vector2(10, h - 8), "SPEED +%d%%" % roundi((car.streak - 1.0) * 100.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color.WHITE))
	layer.add_child(_streak_bar)

	var hint := Label.new()
	hint.text = "F1 wheel setup · 1/2 Little/Big driver · F3 tuning · R reset · Esc quit"
	hint.add_theme_font_size_override("font_size", 16)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	hint.offset_left = 24
	hint.offset_top = -40
	layer.add_child(hint)


func _on_lap(_lap: int) -> void:
	pickups.reset_lap()
	_show_banner("Lap %d!" % car.lap)
	_beep_seq([523.0, 659.0, 784.0, 1046.0])
	var t := create_tween()
	_lap_label.pivot_offset = _lap_label.size / 2.0
	t.tween_property(_lap_label, "scale", Vector2(1.5, 1.5), 0.15)
	t.tween_property(_lap_label, "scale", Vector2.ONE, 0.3)


func _show_banner(text: String) -> void:
	_banner.text = text
	_banner.pivot_offset = _banner.size / 2.0
	_banner.scale = Vector2(0.6, 0.6)
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(_banner, "modulate:a", 1.0, 0.15)
	t.tween_property(_banner, "scale", Vector2.ONE, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.chain().tween_interval(0.8)
	t.chain().tween_property(_banner, "modulate:a", 0.0, 0.3)


func _on_star(world_pos: Vector3, total: int) -> void:
	car.stars_since_reset += 1
	_push_tone(1320.0, 0.08, 0.12, false)
	_push_tone(1760.0, 0.14, 0.12, false)
	_sparkle(world_pos)
	var t := create_tween()
	_star_label.pivot_offset = _star_label.size / 2.0
	t.tween_property(_star_label, "scale", Vector2(1.3, 1.3), 0.06)
	t.tween_property(_star_label, "scale", Vector2.ONE, 0.15)
	if total % 25 == 0:
		_show_banner("%d stars!" % total)
		_beep_seq([784.0, 988.0, 1175.0, 1568.0])


func _on_boost() -> void:
	_push_tone(220.0, 0.6, 0.08, true, 0.0, 900.0)
	_show_banner("Zoom!")


func _on_ramp() -> void:
	_push_tone(300.0, 0.35, 0.15, false, 0.0, 500.0)


func _on_streak_lost(level: float) -> void:
	_push_tone(500.0, 0.45, 0.12, false, 0.0, -320.0)
	if level > 1.2:
		_show_banner("Oops!")


func _on_land() -> void:
	_push_tone(70.0, 0.18, 0.3, false)


func _sparkle(at: Vector3) -> void:
	if _sparkle_mesh == null:
		_sparkle_mesh = QuadMesh.new()
		_sparkle_mesh.size = Vector2(0.35, 0.35)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.albedo_color = Color("#ffe066")
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.vertex_color_use_as_albedo = true
		_sparkle_mesh.material = m
	var p := CPUParticles3D.new()
	p.mesh = _sparkle_mesh
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = 18
	p.lifetime = 0.7
	p.direction = Vector3.UP
	p.spread = 180.0
	p.initial_velocity_min = 3.0
	p.initial_velocity_max = 6.0
	p.gravity = Vector3(0, -6, 0)
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 0.7, 1))
	fade.set_color(1, Color(1, 0.8, 0.2, 0))
	p.color_ramp = fade
	add_child(p)
	p.global_position = at
	p.emitting = true
	get_tree().create_timer(1.2).timeout.connect(p.queue_free)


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


## Queue a short synthesised sound. `slide` bends the pitch up/down over its length.
func _push_tone(freq: float, dur: float, vol: float, square: bool, freq2 := 0.0, slide := 0.0) -> void:
	if _sfx_pb == null:
		return
	var frames := mini(int(RATE * dur), _sfx_pb.get_frames_available())
	var ph := 0.0
	var ph2 := 0.0
	for i in frames:
		var t := i / RATE
		var env := 1.0 - t / dur
		ph = fmod(ph + (freq + slide * t / dur) / RATE, 1.0)
		var v := sin(TAU * ph)
		if square:
			v = signf(v)
		if freq2 > 0.0:
			ph2 = fmod(ph2 + freq2 / RATE, 1.0)
			v += signf(sin(TAU * ph2))
		v *= vol * env
		_sfx_pb.push_frame(Vector2(v, v))


func _beep_seq(freqs: Array) -> void:
	for f in freqs:
		_push_tone(float(f), 0.12, 0.15, false)


func _exit_tree() -> void:
	WheelInput.recentering = false
