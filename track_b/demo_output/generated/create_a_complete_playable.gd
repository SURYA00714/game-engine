extends Node3D

const MOVE_SPEED: float = 12.0
const MAX_SPEED: float = 25.0
const GRAVITY: float = 40.0
const JUMP_FORCE: float = 18.0

var player: MeshInstance3D = MeshInstance3D.new()
var score: float = 0.0
var best_score: int = 0
var is_game_over: bool = false
var is_paused: bool = false
var current_speed: float = MOVE_SPEED
var velocity_y: float = 0.0
var obstacles: Array[MeshInstance3D] = []
var ui_canvas: CanvasLayer = CanvasLayer.new()
var score_label: Label = Label.new()
var status_label: Label = Label.new()

func _ready() -> void:
	setup_ui()
	setup_player()
	setup_environment()
	set_process(true)

func setup_ui() -> void:
	add_child(ui_canvas)
	score_label.position = Vector2(20.0, 20.0)
	score_label.add_theme_font_size_override("font_size", 32)
	ui_canvas.add_child(score_label)
	status_label.position = Vector2(576.0, 324.0)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui_canvas.add_child(status_label)

func setup_player() -> void:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color.CYAN
	mat.emission_enabled = true
	mat.emission = Color.CYAN
	var box: BoxMesh = BoxMesh.new()
	box.material = mat
	player.mesh = box
	player.position = Vector3(0.0, 0.5, 0.0)
	add_child(player)

func setup_environment() -> void:
	var floor_mesh: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(20.0, 200.0)
	floor_mesh.mesh = plane
	floor_mesh.position = Vector3(0.0, 0.0, 0.0)
	add_child(floor_mesh)

func _process(delta: float) -> void:
	if is_paused:
		return
	
	if is_game_over:
		status_label.text = "GAME OVER\nPress R to Restart"
		if Input.is_action_just_pressed("ui_accept") or Input.is_key_pressed(KEY_R):
			restart_game()
		return

	update_game_logic(delta)
	update_ui()

func update_game_logic(delta: float) -> void:
	current_speed = min(current_speed + (delta * 0.2), MAX_SPEED)
	score += delta * current_speed
	
	# Physics
	if Input.is_action_just_pressed("ui_accept") and player.position.y <= 0.5:
		velocity_y = JUMP_FORCE
	
	velocity_y -= GRAVITY * delta
	player.position.y += velocity_y * delta
	
	if player.position.y < 0.5:
		player.position.y = 0.5
		velocity_y = 0.0
	
	# Obstacle Spawning
	if randf() < 0.02:
		spawn_obstacle()
		
	for i: int in range(obstacles.size() - 1, -1, -1):
		var obs: MeshInstance3D = obstacles[i]
		obs.position.z -= current_speed * delta
		if obs.position.z < -20.0:
			obs.queue_free()
			obstacles.remove_at(i)
		elif player.position.distance_to(obs.position) < 1.2:
			game_over()

func spawn_obstacle() -> void:
	var obs: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(1.0, 1.0, 1.0)
	obs.mesh = box
	obs.position = Vector3(0.0, 0.5, 50.0)
	add_child(obs)
	obstacles.append(obs)

func update_ui() -> void:
	score_label.text = "Score: " + str(int(score)) + " | Best: " + str(best_score)

func game_over() -> void:
	is_game_over = true
	if int(score) > best_score:
		best_score = int(score)

func restart_game() -> void:
	is_game_over = false
	score = 0.0
	current_speed = MOVE_SPEED
	player.position = Vector3(0.0, 0.5, 0.0)
	for obs: MeshInstance3D in obstacles:
		obs.queue_free()
	obstacles.clear()
	status_label.text = ""

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		is_paused = !is_paused
