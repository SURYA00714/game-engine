extends Node2D

const SCREEN_W: float = 1152.0
const SCREEN_H: float = 648.0
const GROUND_Y: float = 588.0
const GRAVITY: float = 950.0
const FLAP_FORCE: float = -340.0
const PIPE_SPEED: float = 210.0
const PIPE_GAP: float = 175.0
const SPAWN_INTERVAL: float = 1.7

var bird_pos: Vector2 = Vector2(250.0, 300.0)
var bird_velocity: float = 0.0
var game_started: bool = false
var game_over: bool = false
var score: int = 0
var best_score: int = 0
var spawn_timer: float = 0.0

var bg_rect: ColorRect = ColorRect.new()
var bird_node: Node2D = Node2D.new()
var bird_poly: Polygon2D = Polygon2D.new()
var bird_eye: Polygon2D = Polygon2D.new()
var bird_beak: Polygon2D = Polygon2D.new()
var bird_wing: Polygon2D = Polygon2D.new()
var ground_rect: ColorRect = ColorRect.new()
var ground_top: ColorRect = ColorRect.new()

var pipes: Array[Node2D] = []

var score_label: Label = Label.new()
var start_overlay: Label = Label.new()
var gameover_overlay: Label = Label.new()

func _ready() -> void:
	var viewport_size: Vector2 = Vector2(SCREEN_W, SCREEN_H)
	
	bg_rect.size = viewport_size
	bg_rect.color = Color(0.4, 0.7, 0.9, 1.0)
	add_child(bg_rect)

	bird_poly.polygon = PackedVector2Array([
		Vector2(-18, -12), Vector2(12, -16), Vector2(22, -2),
		Vector2(14, 16), Vector2(-12, 16), Vector2(-22, 2)
	])
	bird_poly.color = Color(0.98, 0.85, 0.1, 1.0)
	bird_node.add_child(bird_poly)

	bird_wing.polygon = PackedVector2Array([
		Vector2(-8, 0), Vector2(8, 4), Vector2(-4, 12)
	])
	bird_wing.color = Color(0.9, 0.75, 0.05, 1.0)
	bird_node.add_child(bird_wing)

	bird_eye.polygon = PackedVector2Array([
		Vector2(6, -8), Vector2(14, -8), Vector2(12, -2), Vector2(6, -2)
	])
	bird_eye.color = Color(1.0, 1.0, 1.0, 1.0)
	bird_node.add_child(bird_eye)

	bird_beak.polygon = PackedVector2Array([
		Vector2(18, -4), Vector2(30, -2), Vector2(18, 6)
	])
	bird_beak.color = Color(0.95, 0.5, 0.1, 1.0)
	bird_node.add_child(bird_beak)

	add_child(bird_node)

	ground_rect.size = Vector2(SCREEN_W, SCREEN_H - GROUND_Y)
	ground_rect.position = Vector2(0.0, GROUND_Y)
	ground_rect.color = Color(0.55, 0.35, 0.15, 1.0)
	add_child(ground_rect)

	ground_top.size = Vector2(SCREEN_W, 16.0)
	ground_top.position = Vector2(0.0, GROUND_Y)
	ground_top.color = Color(0.2, 0.7, 0.2, 1.0)
	add_child(ground_top)

	score_label.size = Vector2(SCREEN_W, 80.0)
	score_label.position = Vector2(0.0, 20.0)
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 1.0))
	score_label.add_theme_font_size_override("font_size", 36)
	score_label.text = "Score: 0 | Best: 0"
	add_child(score_label)

	start_overlay.size = viewport_size
	start_overlay.position = Vector2(0.0, 220.0)
	start_overlay.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	start_overlay.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 1.0))
	start_overlay.add_theme_font_size_override("font_size", 28)
	start_overlay.text = "Press SPACE, UP, or Click to Start"
	add_child(start_overlay)

	gameover_overlay.size = viewport_size
	gameover_overlay.position = Vector2(0.0, 220.0)
	gameover_overlay.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	gameover_overlay.add_theme_color_override("font_color", Color(1.0, 0.2, 0.2, 1.0))
	gameover_overlay.add_theme_font_size_override("font_size", 32)
	gameover_overlay.text = "GAME OVER\nPress R or SPACE to Restart"
	gameover_overlay.visible = false
	add_child(gameover_overlay)

func _input(event: InputEvent) -> void:
	var is_flap_action: bool = event.is_action_pressed("ui_accept") or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT)
	var is_restart_action: bool = event.is_action_pressed("ui_accept") or event.is_action_pressed("ui_select") or (event is InputEventKey and event.pressed and event.keycode == KEY_R)

	if game_over:
		if is_restart_action:
			_reset_game()
	elif not game_started:
		if is_flap_action or is_restart_action:
			game_started = true
			start_overlay.visible = false
			bird_velocity = FLAP_FORCE
	else:
		if is_flap_action:
			bird_velocity = FLAP_FORCE

func _process(delta: float) -> void:
	if not game_started:
		bird_node.position = bird_pos
		bird_node.rotation = 0.0
		return

	if not game_over:
		bird_velocity += GRAVITY * delta
		bird_pos.y += bird_velocity * delta
		
		var target_rot: float = clampf(bird_velocity * 0.0015, -0.6, 1.3)
		bird_node.rotation = lerpf(bird_node.rotation, target_rot, 10.0 * delta)
		
		spawn_timer += delta
		if spawn_timer >= SPAWN_INTERVAL:
			spawn_timer = 0.0
			_spawn_pipe()

		var i: int = pipes.size() - 1
		while i >= 0:
			var p: Node2D = pipes[i]
			p.position.x -= PIPE_SPEED * delta

			if not p.has_meta("scored") and p.position.x + 40.0 < bird_pos.x:
				p.set_meta("scored", true)
				score += 1
				if score > best_score:
					best_score = score
				score_label.text = "Score: " + str(score) + " | Best: " + str(best_score)

			if p.position.x < -100.0:
				pipes.remove_at(i)
				p.queue_free()
			i -= 1

		_check_collisions()

	bird_node.position = bird_pos

func _spawn_pipe() -> void:
	var pipe_container: Node2D = Node2D.new()
	var min_y: float = 100.0
	var max_y: float = GROUND_Y - PIPE_GAP - 100.0
	var gap_y: float = randf_range(min_y, max_y)

	var top_h: float = gap_y
	var top_rect: ColorRect = ColorRect.new()
	top_rect.size = Vector2(70.0, top_h)
	top_rect.position = Vector2(-35.0, 0.0)
	top_rect.color = Color(0.15, 0.75, 0.15, 1.0)
	pipe_container.add_child(top_rect)

	var top_cap: ColorRect = ColorRect.new()
	top_cap.size = Vector2(80.0, 24.0)
	top_cap.position = Vector2(-40.0, top_h - 24.0)
	top_cap.color = Color(0.1, 0.65, 0.1, 1.0)
	pipe_container.add_child(top_cap)

	var bot_y: float = gap_y + PIPE_GAP
	var bot_h: float = GROUND_Y - bot_y
	var bot_rect: ColorRect = ColorRect.new()
	bot_rect.size = Vector2(70.0, bot_h)
	bot_rect.position = Vector2(-35.0, bot_y)
	bot_rect.color = Color(0.15, 0.75, 0.15, 1.0)
	pipe_container.add_child(bot_rect)

	var bot_cap: ColorRect = ColorRect.new()
	bot_cap.size = Vector2(80.0, 24.0)
	bot_cap.position = Vector2(-40.0, bot_y)
	bot_cap.color = Color(0.1, 0.65, 0.1, 1.0)
	pipe_container.add_child(bot_cap)

	pipe_container.position = Vector2(SCREEN_W + 60.0, 0.0)
	add_child(pipe_container)
	pipes.append(pipe_container)

func _check_collisions() -> void:
	if bird_pos.y - 12.0 <= 0.0 or bird_pos.y + 16.0 >= GROUND_Y:
		_trigger_game_over()
		return

	var bird_rect: Rect2 = Rect2(bird_pos.x - 16.0, bird_pos.y - 12.0, 32.0, 24.0)

	for p: Node2D in pipes:
		var px: float = p.position.x
		var top_h: float = p.get_child(0).size.y
		var bot_y: float = p.get_child(2).position.y

		var top_pipe_rect: Rect2 = Rect2(px - 35.0, 0.0, 70.0, top_h)
		var bot_pipe_rect: Rect2 = Rect2(px - 35.0, bot_y, 70.0, GROUND_Y - bot_y)

		if bird_rect.intersects(top_pipe_rect) or bird_rect.intersects(bot_pipe_rect):
			_trigger_game_over()
			return

func _trigger_game_over() -> void:
	game_over = true
	gameover_overlay.visible = true

func _reset_game() -> void:
	game_over = false
	game_started = false
	score = 0
	score_label.text = "Score: 0 | Best: " + str(best_score)
	bird_pos = Vector2(250.0, 300.0)
	bird_velocity = 0.0
	spawn_timer = 0.0
	gameover_overlay.visible = false
	start_overlay.visible = true
	bird_node.rotation = 0.0

	for p: Node2D in pipes:
		p.queue_free()
	pipes.clear()
