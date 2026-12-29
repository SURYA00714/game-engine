extends Node3D

enum GameState {
	MENU,
	PLAYING,
	PAUSED,
	VICTORY,
	GAMEOVER
}

var current_state: int = GameState.MENU
var score: int = 0
var total_coins: int = 10
var time_elapsed: float = 0.0

var player: CharacterBody3D
var camera_pivot: Node3D
var camera_node: Camera3D
var hud_layer: CanvasLayer
var score_label: Label
var timer_label: Label
var state_label: Label
var control_hint_label: Label
var pause_panel: Control
var menu_panel: Control
var victory_panel: Control
var gameover_panel: Control

var coins_group: Node3D
var world_root: Node3D
var spawn_position: Vector3 = Vector3(0.0, 5.0, 0.0)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_world()
	_setup_ui()
	_update_game_state(GameState.MENU)

func _setup_world() -> void:
	world_root = Node3D.new()
	add_child(world_root)

	var dir_light: DirectionalLight3D = DirectionalLight3D.new()
	dir_light.shadow_enabled = false
	dir_light.transform.origin = Vector3(10.0, 20.0, 10.0)
	world_root.add_child(dir_light)
	dir_light.look_at_from_position(dir_light.transform.origin, Vector3.ZERO, Vector3.UP)

	var env: WorldEnvironment = WorldEnvironment.new()
	var env_res: Environment = Environment.new()
	env_res.background_mode = Environment.BG_COLOR
	env_res.background_color = Color(0.1, 0.15, 0.25)
	env_res.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env_res.ambient_light_color = Color(0.4, 0.4, 0.5)
	env.environment = env_res
	world_root.add_child(env)

	coins_group = Node3D.new()
	world_root.add_child(coins_group)

	_build_island()

	camera_pivot = Node3D.new()
	camera_pivot.transform.origin = Vector3(0.0, 2.0, 0.0)
	world_root.add_child(camera_pivot)

	camera_node = Camera3D.new()
	camera_node.transform.origin = Vector3(0.0, 3.5, 7.0)
	camera_pivot.add_child(camera_node)
	camera_node.look_at_from_position(camera_node.transform.origin, camera_pivot.transform.origin + Vector3(0.0, 1.0, 0.0), Vector3.UP)

	player = CharacterBody3D.new()
	player.transform.origin = spawn_position
	world_root.add_child(player)

	var p_mesh: MeshInstance3D = MeshInstance3D.new()
	var capsule: CapsuleMesh = CapsuleMesh.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	p_mesh.mesh = capsule
	p_mesh.transform.origin = Vector3(0.0, 0.9, 0.0)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.2, 0.6, 0.9)
	p_mesh.set_surface_override_material(0, mat)
	player.add_child(p_mesh)

	var p_col: CollisionShape3D = CollisionShape3D.new()
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.4
	shape.height = 1.8
	p_col.shape = shape
	p_col.transform.origin = Vector3(0.0, 0.9, 0.0)
	player.add_child(p_col)

func _build_island() -> void:
	_create_platform(Vector3(0.0, 0.0, 0.0), Vector3(12.0, 1.0, 12.0), Color(0.2, 0.7, 0.3))
	_create_platform(Vector3(10.0, 2.0, 0.0), Vector3(6.0, 1.0, 6.0), Color(0.2, 0.6, 0.4))
	_create_platform(Vector3(-10.0, 3.0, 5.0), Vector3(5.0, 1.0, 5.0), Color(0.3, 0.6, 0.5))
	_create_platform(Vector3(0.0, 5.0, -12.0), Vector3(6.0, 1.0, 6.0), Color(0.4, 0.5, 0.6))
	_create_platform(Vector3(12.0, 7.0, -10.0), Vector3(4.0, 1.0, 4.0), Color(0.5, 0.4, 0.6))

	var coin_positions: Array[Vector3] = [
		Vector3(0.0, 1.5, 0.0),
		Vector3(3.0, 1.5, 3.0),
		Vector3(-4.0, 1.5, -4.0),
		Vector3(10.0, 3.5, 0.0),
		Vector3(12.0, 3.5, 2.0),
		Vector3(-10.0, 4.5, 5.0),
		Vector3(-8.0, 4.5, 3.0),
		Vector3(0.0, 6.5, -12.0),
		Vector3(2.0, 6.5, -14.0),
		Vector3(12.0, 8.5, -10.0)
	]

	for i: int in range(coin_positions.size()):
		_spawn_coin(coin_positions[i])

func _create_platform(pos: Vector3, size: Vector3, col: Color) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.transform.origin = pos
	world_root.add_child(body)

	var mesh_inst: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = col
	mesh_inst.set_surface_override_material(0, mat)
	body.add_child(mesh_inst)

	var col_shape: CollisionShape3D = CollisionShape3D.new()
	var box_shape: BoxShape3D = BoxShape3D.new()
	box_shape.size = size
	col_shape.shape = box_shape
	body.add_child(col_shape)

func _spawn_coin(pos: Vector3) -> void:
	var area: Area3D = Area3D.new()
	area.transform.origin = pos
	area.set_meta("is_coin", true)
	coins_group.add_child(area)

	var mesh_inst: MeshInstance3D = MeshInstance3D.new()
	var cylinder: CylinderMesh = CylinderMesh.new()
	cylinder.top_radius = 0.4
	cylinder.bottom_radius = 0.4
	cylinder.height = 0.1
	mesh_inst.mesh = cylinder
	mesh_inst.rotation.x = PI / 2.0
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.84, 0.0)
	mat.metallic = 0.8
	mesh_inst.set_surface_override_material(0, mat)
	area.add_child(mesh_inst)

	var col_shape: CollisionShape3D = CollisionShape3D.new()
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.4
	shape.height = 0.2
	col_shape.shape = shape
	col_shape.rotation.x = PI / 2.0
	area.add_child(col_shape)

	area.body_entered.connect(func(body: Node3D) -> void:
		if body == player and current_state == GameState.PLAYING:
			score += 1
			area.queue_free()
			score_label.text = "Coins: " + str(score) + " / " + str(total_coins)
			if score >= total_coins:
				_update_game_state(GameState.VICTORY)
	)

func _setup_ui() -> void:
	hud_layer = CanvasLayer.new()
	add_child(hud_layer)

	var root_control: Control = Control.new()
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud_layer.add_child(root_control)

	score_label = Label.new()
	score_label.text = "Coins: 0 / 10"
	score_label.position = Vector2(20.0, 20.0)
	score_label.add_theme_font_size_override("font_size", 24)
	root_control.add_child(score_label)

	timer_label = Label.new()
	timer_label.text = "Time: 0.0s"
	timer_label.position = Vector2(20.0, 60.0)
	timer_label.add_theme_font_size_override("font_size", 20)
	root_control.add_child(timer_label)

	control_hint_label = Label.new()
	control_hint_label.text = "WASD to Move | SHIFT to Run | SPACE to Jump | ESC to Pause"
	control_hint_label.position = Vector2(20.0, 700.0)
	control_hint_label.add_theme_font_size_override("font_size", 16)
	root_control.add_child(control_hint_label)

	menu_panel = _create_menu_panel("Coin Collector 3D", "Start Game", func() -> void:
		_reset_game()
		_update_game_state(GameState.PLAYING)
	)
	root_control.add_child(menu_panel)

	pause_panel = _create_menu_panel("Game Paused", "Resume", func() -> void:
		_update_game_state(GameState.PLAYING)
	)
	root_control.add_child(pause_panel)

	victory_panel = _create_menu_panel("Victory! You Collected All Coins!", "Play Again", func() -> void:
		_reset_game()
		_update_game_state(GameState.PLAYING)
	)
	root_control.add_child(victory_panel)

	gameover_panel = _create_menu_panel("Game Over - You Fell!", "Try Again", func() -> void:
		_reset_game()
		_update_game_state(GameState.PLAYING)
	)
	root_control.add_child(gameover_panel)

func _create_menu_panel(title_text: String, button_text: String, callback: Callable) -> Control:
	var panel: Control = Control.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.visible = false

	var bg: ColorRect = ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.0, 0.0, 0.0, 0.7)
	panel.add_child(bg)

	var center: VBoxContainer = VBoxContainer.new()
	center.set_anchors_preset(Control.PRESET_CENTER)
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(center)

	var title: Label = Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 32)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	center.add_child(title)

	var spacer: Control = Control.new()
	spacer.custom_minimum_size = Vector2(0.0, 20.0)
	center.add_child(spacer)

	var btn: Button = Button.new()
	btn.text = button_text
	btn.custom_minimum_size = Vector2(200.0, 50.0)
	btn.pressed.connect(callback)
	center.add_child(btn)

	return panel

func _update_game_state(new_state: int) -> void:
	current_state = new_state
	menu_panel.visible = (current_state == GameState.MENU)
	pause_panel.visible = (current_state == GameState.PAUSED)
	victory_panel.visible = (current_state == GameState.VICTORY)
	gameover_panel.visible = (current_state == GameState.GAMEOVER)

	if current_state == GameState.PLAYING:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _reset_game() -> void:
	score = 0
	time_elapsed = 0.0
	score_label.text = "Coins: 0 / " + str(total_coins)
	timer_label.text = "Time: 0.0s"

	if player:
		player.transform.origin = spawn_position
		player.velocity = Vector3.ZERO

	if coins_group:
		for child: Node in coins_group.get_children():
			child.queue_free()

	_build_island()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		if event.physical_keycode == KEY_ESCAPE:
			if current_state == GameState.PLAYING:
				_update_game_state(GameState.PAUSED)
			elif current_state == GameState.PAUSED:
				_update_game_state(GameState.PLAYING)

	if current_state == GameState.PLAYING and event is InputEventMouseMotion:
		if camera_pivot:
			camera_pivot.rotation.y -= event.relative.x * 0.005
			camera_pivot.rotation.x = clamp(camera_pivot.rotation.x - event.relative.y * 0.005, -1.2, 0.4)

func _process(delta: float) -> void:
	if current_state == GameState.PLAYING:
		time_elapsed += delta
		timer_label.text = "Time: " + str(snappedf(time_elapsed, 0.1)) + "s"

		if player.transform.origin.y < -10.0:
			_update_game_state(GameState.GAMEOVER)

func _physics_process(delta: float) -> void:
	if current_state != GameState.PLAYING:
		return

	var input_dir: Vector2 = Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		input_dir.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		input_dir.y += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		input_dir.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		input_dir.x += 1.0
	input_dir = input_dir.normalized()

	var cam_rot_y: float = camera_pivot.rotation.y
	var move_dir: Vector3 = (Vector3(input_dir.x, 0.0, input_dir.y)).rotated(Vector3.UP, cam_rot_y)

	var speed: float = 7.0 if Input.is_key_pressed(KEY_SHIFT) else 4.0

	if not player.is_on_floor():
		player.velocity += player.get_gravity() * delta

	if Input.is_key_pressed(KEY_SPACE) and player.is_on_floor():
		player.velocity.y = 5.5

	if move_dir.length() > 0.0:
		player.velocity.x = move_dir.x * speed
		player.velocity.z = move_dir.z * speed
	else:
		player.velocity.x = move_toward(player.velocity.x, 0.0, speed)
		player.velocity.z = move_toward(player.velocity.z, 0.0, speed)

	player.move_and_slide()

	if camera_pivot:
		camera_pivot.transform.origin = player.transform.origin + Vector3(0.0, 1.5, 0.0)
