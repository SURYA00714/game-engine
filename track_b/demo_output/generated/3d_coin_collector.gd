extends Node3D

const ProcKit: GDScript = preload("res://proc_kit.gd")

const SPEED: float = 7.0
const JUMP_VELOCITY: float = 5.5
const MOUSE_SENSITIVITY: float = 0.003

var gravity: float = 9.8
var velocity: Vector3 = Vector3.ZERO
var camera_yaw: float = 0.0
var camera_pitch: float = 0.3
var coins_collected: int = 0
var total_coins: int = 10
var game_time: float = 0.0
var is_game_over: bool = false
var is_victory: bool = false

var player: CharacterBody3D = null
var camera_pivot: Node3D = null
var cam_node: Camera3D = null
var hud_label: Label = null
var timer_label: Label = null
var game_over_panel: Control = null
var victory_panel: Control = null
var items_container: Node3D = null
var coins_list: Array[Node3D] = []

func _ready() -> void:
	gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity"))
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	
	_setup_environment()
	_setup_world_geometry()
	_setup_player()
	_setup_camera()
	_setup_items()
	_setup_hud()

func _setup_environment() -> void:
	var env_node: WorldEnvironment = WorldEnvironment.new()
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky: Sky = Sky.new()
	var sky_mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.2, 0.5, 0.8)
	sky_mat.sky_horizon_color = Color(0.6, 0.7, 0.9)
	sky_mat.ground_bottom_color = Color(0.1, 0.1, 0.2)
	sky_mat.ground_horizon_color = Color(0.3, 0.3, 0.4)
	sky.sky_material = sky_mat
	env.sky = sky
	env_node.environment = env
	add_child(env_node)

	var dir_light: DirectionalLight3D = DirectionalLight3D.new()
	dir_light.rotation_degrees = Vector3(-45.0, 30.0, 0.0)
	dir_light.shadow_enabled = false
	add_child(dir_light)

func _setup_world_geometry() -> void:
	var island_mesh_node: Node3D = ProcKit.build_floating_island(Vector3(25.0, 3.0, 25.0), Color(0.3, 0.7, 0.3), Color(0.4, 0.3, 0.2))
	island_mesh_node.position = Vector3(0.0, -1.5, 0.0)
	add_child(island_mesh_node)

	var static_body: StaticBody3D = StaticBody3D.new()
	var col_shape: CollisionShape3D = CollisionShape3D.new()
	var box_shape: BoxShape3D = BoxShape3D.new()
	box_shape.size = Vector3(25.0, 3.0, 25.0)
	col_shape.shape = box_shape
	static_body.add_child(col_shape)
	static_body.position = Vector3(0.0, -1.5, 0.0)
	add_child(static_body)

	var tree1: Node3D = ProcKit.build_lowpoly_tree(1.5)
	tree1.position = Vector3(-8.0, 0.0, -8.0)
	add_child(tree1)

	var tree2: Node3D = ProcKit.build_lowpoly_tree(1.2)
	tree2.position = Vector3(8.0, 0.0, 8.0)
	add_child(tree2)

	var tower: Node3D = ProcKit.build_city_tower(3.0, 8.0, 3.0, Color(0.1, 0.8, 0.9))
	tower.position = Vector3(0.0, 0.0, -10.0)
	add_child(tower)

func _setup_player() -> void:
	player = CharacterBody3D.new()
	player.position = Vector3(0.0, 1.0, 0.0)
	
	var col_shape: CollisionShape3D = CollisionShape3D.new()
	var capsule: CapsuleShape3D = CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	col_shape.shape = capsule
	col_shape.position = Vector3(0.0, 0.9, 0.0)
	player.add_child(col_shape)

	var char_mesh: Node3D = ProcKit.build_stylized_character(Color(0.9, 0.3, 0.2), Color(0.2, 0.3, 0.8))
	player.add_child(char_mesh)
	add_child(player)

func _setup_camera() -> void:
	camera_pivot = Node3D.new()
	camera_pivot.position = Vector3(0.0, 1.5, 0.0)
	add_child(camera_pivot)

	cam_node = Camera3D.new()
	cam_node.position = Vector3(0.0, 3.5, 6.0)
	cam_node.current = true
	camera_pivot.add_child(cam_node)

func _setup_items() -> void:
	items_container = Node3D.new()
	add_child(items_container)

	var spawn_positions: Array[Vector3] = [
		Vector3(0.0, 1.0, -5.0),
		Vector3(5.0, 1.5, -5.0),
		Vector3(-5.0, 1.5, -5.0),
		Vector3(6.0, 2.0, 2.0),
		Vector3(-6.0, 2.0, 2.0),
		Vector3(0.0, 2.5, -12.0),
		Vector3(4.0, 1.0, 8.0),
		Vector3(-4.0, 1.0, 8.0),
		Vector3(8.0, 1.0, 0.0),
		Vector3(-8.0, 1.0, 0.0)
	]

	for pos: Vector3 in spawn_positions:
		var coin: Node3D = ProcKit.build_spinning_coin()
		coin.position = pos
		items_container.add_child(coin)
		coins_list.append(coin)

func _setup_hud() -> void:
	var canvas: CanvasLayer = CanvasLayer.new()
	add_child(canvas)

	hud_label = Label.new()
	hud_label.position = Vector2(20.0, 20.0)
	hud_label.text = "Coins: 0 / 10"
	hud_label.add_theme_font_size_override("font_size", 24)
	canvas.add_child(hud_label)

	timer_label = Label.new()
	timer_label.position = Vector2(20.0, 55.0)
	timer_label.text = "Time: 0.0s"
	timer_label.add_theme_font_size_override("font_size", 18)
	canvas.add_child(timer_label)

	var hint_label: Label = Label.new()
	hint_label.position = Vector2(20.0, 90.0)
	hint_label.text = "WASD: Move | SPACE: Jump | Mouse: Look | R: Restart | ESC: Menu"
	hint_label.add_theme_font_size_override("font_size", 14)
	canvas.add_child(hint_label)

	game_over_panel = Control.new()
	game_over_panel.visible = false
	game_over_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.add_child(game_over_panel)

	var go_bg: ColorRect = ColorRect.new()
	go_bg.color = Color(0, 0, 0, 0.6)
	go_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	game_over_panel.add_child(go_bg)

	var go_lbl: Label = Label.new()
	go_lbl.text = "GAME OVER\nPress R to Restart"
	go_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	go_lbl.set_anchors_preset(Control.PRESET_CENTER)
	go_lbl.add_theme_font_size_override("font_size", 32)
	game_over_panel.add_child(go_lbl)

	victory_panel = Control.new()
	victory_panel.visible = false
	victory_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.add_child(victory_panel)

	var vic_bg: ColorRect = ColorRect.new()
	vic_bg.color = Color(0, 0, 0, 0.6)
	vic_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	victory_panel.add_child(vic_bg)

	var vic_lbl: Label = Label.new()
	vic_lbl.text = "VICTORY!\nAll Coins Collected!\nPress R to Restart"
	vic_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vic_lbl.set_anchors_preset(Control.PRESET_CENTER)
	vic_lbl.add_theme_font_size_override("font_size", 32)
	victory_panel.add_child(vic_lbl)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		camera_yaw -= event.relative.x * MOUSE_SENSITIVITY
		camera_pitch -= event.relative.y * MOUSE_SENSITIVITY
		camera_pitch = clamp(camera_pitch, -1.2, 0.5)

	if event is InputEventKey and event.pressed:
		if event.physical_keycode == KEY_R:
			_restart_game()
		elif event.physical_keycode == KEY_ESCAPE:
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			else:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(delta: float) -> void:
	if is_game_over or is_victory:
		return

	game_time += delta
	if timer_label:
		timer_label.text = "Time: " + str(snappedf(game_time, 0.1)) + "s"

	if player:
		var input_dir: Vector2 = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
		var cam_transform: Transform3D = cam_node.global_transform
		var forward: Vector3 = -cam_transform.basis.z
		var right: Vector3 = cam_transform.basis.x
		forward.y = 0.0
		right.y = 0.0
		forward = forward.normalized()
		right = right.normalized()

		var direction: Vector3 = (forward * input_dir.y + right * input_dir.x).normalized()

		if not player.is_on_floor():
			velocity.y -= gravity * delta

		if Input.is_action_just_pressed("ui_accept") and player.is_on_floor():
			velocity.y = JUMP_VELOCITY

		if direction != Vector3.ZERO:
			velocity.x = direction.x * SPEED
			velocity.z = direction.z * SPEED
			player.rotation.y = atan2(direction.x, direction.z)
		else:
			velocity.x = move_toward(velocity.x, 0.0, SPEED)
			velocity.z = move_toward(velocity.z, 0.0, SPEED)

		player.velocity = velocity
		player.move_and_slide()

		if camera_pivot:
			camera_pivot.global_position = camera_pivot.global_position.lerp(player.global_position + Vector3(0.0, 1.2, 0.0), delta * 10.0)
			camera_pivot.rotation.y = camera_yaw
			cam_node.rotation.x = camera_pitch

		if player.global_position.y < -10.0:
			_trigger_game_over()

		_check_coin_collisions()

func _check_coin_collisions() -> void:
	for coin: Node3D in coins_list:
		if is_instance_valid(coin) and player:
			if player.global_position.distance_to(coin.global_position) < 1.5:
				coin.queue_free()
				coins_collected += 1
				if hud_label:
					hud_label.text = "Coins: " + str(coins_collected) + " / " + str(total_coins)
				if coins_collected >= total_coins:
					_trigger_victory()

func _trigger_game_over() -> void:
	is_game_over = true
	if game_over_panel:
		game_over_panel.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _trigger_victory() -> void:
	is_victory = true
	if victory_panel:
		victory_panel.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _restart_game() -> void:
	coins_collected = 0
	game_time = 0.0
	is_game_over = false
	is_victory = false
	if game_over_panel:
		game_over_panel.visible = false
	if victory_panel:
		victory_panel.visible = false
	if hud_label:
		hud_label.text = "Coins: 0 / 10"
	
	if player:
		player.position = Vector3(0.0, 1.0, 0.0)
		velocity = Vector3.ZERO

	if items_container:
		items_container.queue_free()
	
	coins_list.clear()
	_setup_items()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
