extends Node2D

const SCREEN_W: float = 1152.0
const SCREEN_H: float = 648.0
const GROUND_Y: float = 588.0
const GRAVITY: float = 950.0
const FLAP_FORCE: float = -345.0
const PIPE_SPEED: float = 230.0
const PIPE_GAP: float = 168.0
const PIPE_W: float = 74.0
const SPAWN_INTERVAL: float = 1.55

var bird_pos: Vector2 = Vector2(260.0, 290.0)
var bird_velocity: float = 0.0
var game_started: bool = false
var game_over: bool = false
var score: int = 0
var best_score: int = 0
var spawn_timer: float = 1.0
var anim_time: float = 0.0
var ground_scroll: float = 0.0

var sky_layer: Node2D = Node2D.new()
var cloud_layer: Node2D = Node2D.new()
var hill_layer: Node2D = Node2D.new()
var pipe_layer: Node2D = Node2D.new()
var ground_layer: Node2D = Node2D.new()
var hud_layer: CanvasLayer = CanvasLayer.new()

var bird_node: Node2D = Node2D.new()
var bird_wing: Polygon2D = Polygon2D.new()
var clouds: Array[Node2D] = []
var ground_stripes: Array[ColorRect] = []
var pipes: Array[Node2D] = []

var score_label: Label = Label.new()
var best_label: Label = Label.new()
var start_overlay: Label = Label.new()
var gameover_overlay: Label = Label.new()

func _ready() -> void:
	# Explicit Z-order layers so pipes NEVER draw over ground, bird, or HUD.
	sky_layer.z_index = 0
	cloud_layer.z_index = 1
	hill_layer.z_index = 2
	pipe_layer.z_index = 3
	ground_layer.z_index = 4
	bird_node.z_index = 5

	add_child(sky_layer)
	add_child(cloud_layer)
	add_child(hill_layer)
	add_child(pipe_layer)
	add_child(ground_layer)
	add_child(bird_node)
	add_child(hud_layer)

	_build_sky()
	_build_clouds()
	_build_hills()
	_build_ground()
	_build_bird()
	_build_hud()

func _build_sky() -> void:
	var bands: int = 6
	var band_h: float = GROUND_Y / float(bands)
	for i: int in range(bands):
		var t: float = float(i) / float(bands - 1)
		var rect: ColorRect = ColorRect.new()
		rect.position = Vector2(0.0, float(i) * band_h)
		rect.size = Vector2(SCREEN_W, band_h + 2.0)
		rect.color = Color(0.28 + 0.24 * t, 0.58 + 0.22 * t, 0.90 + 0.06 * t, 1.0)
		sky_layer.add_child(rect)

	var sun: Polygon2D = _make_circle(Vector2(960.0, 110.0), 46.0, 18, Color(1.0, 0.95, 0.65, 0.95))
	var sun_glow: Polygon2D = _make_circle(Vector2(960.0, 110.0), 68.0, 18, Color(1.0, 0.95, 0.65, 0.22))
	sky_layer.add_child(sun_glow)
	sky_layer.add_child(sun)

func _make_circle(center: Vector2, radius: float, segs: int, col: Color) -> Polygon2D:
	var pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(segs):
		var ang: float = TAU * float(i) / float(segs)
		pts.append(Vector2(cos(ang) * radius, sin(ang) * radius))
	var poly: Polygon2D = Polygon2D.new()
	poly.position = center
	poly.polygon = pts
	poly.color = col
	return poly

func _build_clouds() -> void:
	var positions: Array[Vector2] = [
		Vector2(140.0, 120.0),
		Vector2(420.0, 88.0),
		Vector2(720.0, 148.0),
		Vector2(1040.0, 102.0),
	]
	for p: Vector2 in positions:
		var c: Node2D = Node2D.new()
		c.position = p
		c.add_child(_make_circle(Vector2(-24.0, 4.0), 22.0, 12, Color(1.0, 1.0, 1.0, 0.85)))
		c.add_child(_make_circle(Vector2(0.0, -8.0), 28.0, 12, Color(1.0, 1.0, 1.0, 0.9)))
		c.add_child(_make_circle(Vector2(26.0, 4.0), 20.0, 12, Color(1.0, 1.0, 1.0, 0.85)))
		cloud_layer.add_child(c)
		clouds.append(c)

func _build_hills() -> void:
	for i: int in range(6):
		var x: float = float(i) * 230.0 - 40.0
		var h: float = 70.0 + float((i * 37) % 55)
		var hill: Polygon2D = Polygon2D.new()
		hill.polygon = PackedVector2Array([
			Vector2(x, GROUND_Y),
			Vector2(x + 140.0, GROUND_Y - h),
			Vector2(x + 280.0, GROUND_Y),
		])
		hill.color = Color(0.24, 0.62, 0.36, 1.0) if (i % 2 == 0) else Color(0.19, 0.54, 0.31, 1.0)
		hill_layer.add_child(hill)

func _build_ground() -> void:
	var dirt: ColorRect = ColorRect.new()
	dirt.position = Vector2(0.0, GROUND_Y)
	dirt.size = Vector2(SCREEN_W, SCREEN_H - GROUND_Y)
	dirt.color = Color(0.55, 0.37, 0.18, 1.0)
	ground_layer.add_child(dirt)

	var grass: ColorRect = ColorRect.new()
	grass.position = Vector2(0.0, GROUND_Y)
	grass.size = Vector2(SCREEN_W, 18.0)
	grass.color = Color(0.22, 0.76, 0.24, 1.0)
	ground_layer.add_child(grass)

	var grass_edge: ColorRect = ColorRect.new()
	grass_edge.position = Vector2(0.0, GROUND_Y + 18.0)
	grass_edge.size = Vector2(SCREEN_W, 4.0)
	grass_edge.color = Color(0.14, 0.52, 0.16, 1.0)
	ground_layer.add_child(grass_edge)

	var stripe_count: int = 22
	for i: int in range(stripe_count):
		var s: ColorRect = ColorRect.new()
		s.position = Vector2(float(i) * 60.0, GROUND_Y)
		s.size = Vector2(26.0, 18.0)
		s.color = Color(0.30, 0.86, 0.32, 0.65)
		ground_layer.add_child(s)
		ground_stripes.append(s)

func _build_bird() -> void:
	var body: Polygon2D = _make_circle(Vector2.ZERO, 19.0, 16, Color(1.0, 0.84, 0.12, 1.0))
	bird_node.add_child(body)

	var belly: Polygon2D = _make_circle(Vector2(2.0, 6.0), 11.0, 12, Color(1.0, 0.96, 0.65, 1.0))
	bird_node.add_child(belly)

	bird_wing.polygon = PackedVector2Array([
		Vector2(-12.0, -2.0), Vector2(6.0, 2.0), Vector2(-6.0, 12.0)
	])
	bird_wing.color = Color(0.92, 0.65, 0.05, 1.0)
	bird_node.add_child(bird_wing)

	var eye_white: Polygon2D = _make_circle(Vector2(9.0, -6.0), 6.5, 10, Color(1.0, 1.0, 1.0, 1.0))
	var pupil: Polygon2D = _make_circle(Vector2(11.0, -6.0), 3.0, 8, Color(0.08, 0.08, 0.10, 1.0))
	bird_node.add_child(eye_white)
	bird_node.add_child(pupil)

	var beak: Polygon2D = Polygon2D.new()
	beak.polygon = PackedVector2Array([
		Vector2(16.0, -3.0), Vector2(30.0, 1.0), Vector2(16.0, 7.0)
	])
	beak.color = Color(0.98, 0.44, 0.08, 1.0)
	bird_node.add_child(beak)

	bird_node.position = bird_pos

func _style_label(lbl: Label, size_px: int, col: Color, pos: Vector2, h: float) -> void:
	lbl.position = pos
	lbl.size = Vector2(SCREEN_W, h)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", size_px)
	lbl.add_theme_color_override("font_color", col)
	lbl.add_theme_color_override("font_outline_color", Color(0.05, 0.08, 0.12, 1.0))
	lbl.add_theme_constant_override("outline_size", 6)

func _build_hud() -> void:
	_style_label(score_label, 52, Color(1.0, 1.0, 1.0, 1.0), Vector2(0.0, 18.0), 70.0)
	score_label.text = "0"
	hud_layer.add_child(score_label)

	_style_label(best_label, 20, Color(1.0, 0.96, 0.72, 1.0), Vector2(0.0, 80.0), 36.0)
	best_label.text = "BEST: 0"
	hud_layer.add_child(best_label)

	_style_label(start_overlay, 30, Color(1.0, 1.0, 1.0, 1.0), Vector2(0.0, 205.0), 110.0)
	start_overlay.text = "FLAPPY BIRD\nPress SPACE / UP / W / Click to Start"
	hud_layer.add_child(start_overlay)

	_style_label(gameover_overlay, 34, Color(1.0, 0.35, 0.28, 1.0), Vector2(0.0, 205.0), 130.0)
	gameover_overlay.text = "GAME OVER\nPress R or SPACE to Restart"
	gameover_overlay.visible = false
	hud_layer.add_child(gameover_overlay)

func _input(event: InputEvent) -> void:
	var flap: bool = false
	var restart: bool = false
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			flap = true
	elif event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		if ke.pressed and not ke.echo:
			var code: int = ke.physical_keycode
			if code == KEY_SPACE or code == KEY_UP or code == KEY_W:
				flap = true
				restart = true
			elif code == KEY_R:
				restart = true

	if game_over:
		if restart:
			_reset_game()
	elif not game_started:
		if flap:
			game_started = true
			start_overlay.visible = false
			bird_velocity = FLAP_FORCE
	elif flap:
		bird_velocity = FLAP_FORCE

func _process(delta: float) -> void:
	anim_time += delta

	# Gentle scrolling clouds & ground while alive or waiting.
	if not game_over:
		for c: Node2D in clouds:
			c.position.x -= 28.0 * delta
			if c.position.x < -80.0:
				c.position.x = SCREEN_W + 80.0
		ground_scroll = fmod(ground_scroll + PIPE_SPEED * delta, 60.0)
		for i: int in range(ground_stripes.size()):
			ground_stripes[i].position.x = float(i) * 60.0 - ground_scroll

	if not game_started:
		bird_node.position = Vector2(bird_pos.x, bird_pos.y + sin(anim_time * 4.5) * 8.0)
		bird_node.rotation = 0.0
		bird_wing.position.y = sin(anim_time * 12.0) * 3.0
		return

	if not game_over:
		bird_velocity += GRAVITY * delta
		bird_pos.y += bird_velocity * delta
		var target_rot: float = clampf(bird_velocity * 0.0018, -0.55, 1.35)
		bird_node.rotation = lerpf(bird_node.rotation, target_rot, 10.0 * delta)
		bird_wing.rotation = clampf(bird_velocity * 0.0015, -0.6, 0.5)

		spawn_timer += delta
		if spawn_timer >= SPAWN_INTERVAL:
			spawn_timer = 0.0
			_spawn_pipe()

		var i: int = pipes.size() - 1
		while i >= 0:
			var p: Node2D = pipes[i]
			p.position.x -= PIPE_SPEED * delta
			if not p.has_meta("scored") and p.position.x + PIPE_W * 0.5 < bird_pos.x:
				p.set_meta("scored", true)
				score += 1
				if score > best_score:
					best_score = score
				score_label.text = str(score)
				best_label.text = "BEST: " + str(best_score)
			if p.position.x < -120.0:
				pipes.remove_at(i)
				p.queue_free()
			i -= 1

		_check_collisions()
	else:
		# Smooth tumble to ground after hitting a pipe.
		if bird_pos.y < GROUND_Y - 16.0:
			bird_velocity += GRAVITY * delta
			bird_pos.y = minf(GROUND_Y - 16.0, bird_pos.y + bird_velocity * delta)
			bird_node.rotation = lerpf(bird_node.rotation, 1.45, 8.0 * delta)

	bird_node.position = bird_pos

func _make_pipe_column(x: float, y: float, w: float, h: float) -> Node2D:
	var col: Node2D = Node2D.new()
	var body: ColorRect = ColorRect.new()
	body.position = Vector2(x, y)
	body.size = Vector2(w, h)
	body.color = Color(0.16, 0.72, 0.20, 1.0)
	col.add_child(body)

	var shine: ColorRect = ColorRect.new()
	shine.position = Vector2(x + 8.0, y)
	shine.size = Vector2(12.0, h)
	shine.color = Color(0.38, 0.90, 0.36, 0.55)
	col.add_child(shine)

	var shade: ColorRect = ColorRect.new()
	shade.position = Vector2(x + w - 14.0, y)
	shade.size = Vector2(14.0, h)
	shade.color = Color(0.08, 0.45, 0.12, 0.55)
	col.add_child(shade)
	return col

func _spawn_pipe() -> void:
	var pipe_container: Node2D = Node2D.new()
	var gap_y: float = randf_range(95.0, GROUND_Y - PIPE_GAP - 95.0)
	var half_w: float = PIPE_W * 0.5

	pipe_container.add_child(_make_pipe_column(-half_w, 0.0, PIPE_W, gap_y))
	var top_cap: ColorRect = ColorRect.new()
	top_cap.position = Vector2(-half_w - 6.0, gap_y - 26.0)
	top_cap.size = Vector2(PIPE_W + 12.0, 26.0)
	top_cap.color = Color(0.12, 0.62, 0.16, 1.0)
	pipe_container.add_child(top_cap)

	var bot_y: float = gap_y + PIPE_GAP
	pipe_container.add_child(_make_pipe_column(-half_w, bot_y, PIPE_W, GROUND_Y - bot_y))
	var bot_cap: ColorRect = ColorRect.new()
	bot_cap.position = Vector2(-half_w - 6.0, bot_y)
	bot_cap.size = Vector2(PIPE_W + 12.0, 26.0)
	bot_cap.color = Color(0.12, 0.62, 0.16, 1.0)
	pipe_container.add_child(bot_cap)

	pipe_container.set_meta("gap_y", gap_y)
	pipe_container.position = Vector2(SCREEN_W + 60.0, 0.0)
	pipe_layer.add_child(pipe_container)
	pipes.append(pipe_container)

func _check_collisions() -> void:
	if bird_pos.y - 14.0 <= 0.0 or bird_pos.y + 16.0 >= GROUND_Y:
		_trigger_game_over()
		return

	var bird_rect: Rect2 = Rect2(bird_pos.x - 14.0, bird_pos.y - 13.0, 28.0, 26.0)
	var half_w: float = PIPE_W * 0.5
	for p: Node2D in pipes:
		var px: float = p.position.x
		var gap_y: float = float(p.get_meta("gap_y"))
		var top_rect: Rect2 = Rect2(px - half_w, 0.0, PIPE_W, gap_y)
		var bot_rect: Rect2 = Rect2(px - half_w, gap_y + PIPE_GAP, PIPE_W, GROUND_Y - (gap_y + PIPE_GAP))
		if bird_rect.intersects(top_rect) or bird_rect.intersects(bot_rect):
			_trigger_game_over()
			return

func _trigger_game_over() -> void:
	game_over = true
	gameover_overlay.visible = true

func _reset_game() -> void:
	game_over = false
	game_started = false
	score = 0
	score_label.text = "0"
	bird_pos = Vector2(260.0, 290.0)
	bird_velocity = 0.0
	spawn_timer = 1.0
	gameover_overlay.visible = false
	start_overlay.visible = true
	bird_node.rotation = 0.0
	for p: Node2D in pipes:
		p.queue_free()
	pipes.clear()
