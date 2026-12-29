extends Node3D

const LANE_WIDTH: float = 2.2
const LANES: Array[float] = [-2.2, 0.0, 2.2]
const ROAD_LENGTH: float = 120.0
const ROAD_SEGMENTS: int = 24
const SEGMENT_LENGTH: float = 5.0

var current_lane_index: int = 1
var target_x: float = 0.0
var player_x: float = 0.0
var player_y: float = 0.0
var player_z: float = 0.0
var player_vy: float = 0.0
var is_jumping: bool = false

var game_speed: float = 22.0
var base_speed: float = 22.0
var max_speed: float = 55.0
var acceleration: float = 0.4

var score: float = 0.0
var best_score: int = 0
var orb_count: int = 0
var is_game_started: bool = false
var is_game_over: bool = false

var spawn_timer: float = 0.0
var spawn_interval: float = 1.4

var road_nodes: Array[MeshInstance3D] = []
var obstacles: Array[Node3D] = []
var orbs: Array[Node3D] = []
var side_buildings: Array[MeshInstance3D] = []

var camera_node: Camera3D = null
var light_node: DirectionalLight3D = null
var env_node: WorldEnvironment = null
var player_node: Node3D = null
var hud_layer: CanvasLayer = null

var lbl_score: Label = null
var lbl_best: Label = null
var lbl_orbs: Label = null
var lbl_speed: Label = null
var lbl_center_msg: Label = null
var lbl_controls: Label = null

func _ready() -> void:
	randomize()
	_setup_environment()
	_setup_world()
	_setup_player()
	_setup_hud()
	_reset_game_state()

func _setup_environment() -> void:
	camera_node = Camera3D.new()
	camera_node.name = "GameCamera"
	camera_node.position = Vector3(0.0, 3.5, 6.0)
	camera_node.rotation_degrees = Vector3(-18.0, 0.0, 0.0)
	add_child(camera_node)

	light_node = DirectionalLight3D.new()
	light_node.name = "SunLight"
	light_node.rotation_degrees = Vector3(-55.0, 35.0, 0.0)
	light_node.light_color = Color(0.9, 0.2, 0.8)
	light_node.light_energy = 1.5
	light_node.shadow_enabled = false
	add_child(light_node)

	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.01, 0.06)
	env.fog_enabled = true
	env.fog_light_color = Color(0.05, 0.02, 0.1)
	env.fog_density = 0.012
	env.fog_aerial_perspective = 0.5

	env_node = WorldEnvironment.new()
	env_node.name = "WorldEnv"
	env_node.environment = env
	add_child(env_node)

func _setup_world() -> void:
	var road_mat: StandardMaterial3D = StandardMaterial3D.new()
	road_mat.albedo_color = Color(0.04, 0.04, 0.08)
	road_mat.roughness = 0.2
	road_mat.emission_enabled = true
	road_mat.emission = Color(0.0, 0.1, 0.2)
	road_mat.emission_energy_multiplier = 0.2

	var rail_mat_cyan: StandardMaterial3D = StandardMaterial3D.new()
	rail_mat_cyan.albedo_color = Color(0.0, 0.9, 1.0)
	rail_mat_cyan.emission_enabled = true
	rail_mat_cyan.emission = Color(0.0, 0.9, 1.0)
	rail_mat_cyan.emission_energy_multiplier = 2.0

	var rail_mat_magenta: StandardMaterial3D = StandardMaterial3D.new()
	rail_mat_magenta.albedo_color = Color(1.0, 0.0, 0.5)
	rail_mat_magenta.emission_enabled = true
	rail_mat_magenta.emission = Color(1.0, 0.0, 0.5)
	rail_mat_magenta.emission_energy_multiplier = 2.0

	for i: int in range(ROAD_SEGMENTS):
		var seg_z: float = float(-i) * SEGMENT_LENGTH
		
		var road_mesh: BoxMesh = BoxMesh.new()
		road_mesh.size = Vector3(7.0, 0.2, SEGMENT_LENGTH)
		var road_inst: MeshInstance3D = MeshInstance3D.new()
		road_inst.mesh = road_mesh
		road_inst.material_override = road_mat
		road_inst.position = Vector3(0.0, -0.1, seg_z)
		add_child(road_inst)
		road_nodes.append(road_inst)

		var left_rail: BoxMesh = BoxMesh.new()
		left_rail.size = Vector3(0.15, 0.4, SEGMENT_LENGTH)
		var left_inst: MeshInstance3D = MeshInstance3D.new()
		left_inst.mesh = left_rail
		left_inst.material_override = rail_mat_cyan
		left_inst.position = Vector3(-3.5, 0.1, seg_z)
		add_child(left_inst)
		road_nodes.append(left_inst)

		var right_rail: BoxMesh = BoxMesh.new()
		right_rail.size = Vector3(0.15, 0.4, SEGMENT_LENGTH)
		var right_inst: MeshInstance3D = MeshInstance3D.new()
		right_inst.mesh = right_rail
		right_inst.material_override = rail_mat_magenta
		right_inst.position = Vector3(3.5, 0.1, seg_z)
		add_child(right_inst)
		road_nodes.append(right_inst)

	for b_idx: int in range(16):
		var b_z: float = float(-b_idx) * 15.0
		_spawn_city_tower(Vector3(-12.0, 0.0, b_z))
		_spawn_city_tower(Vector3(12.0, 0.0, b_z))

func _spawn_city_tower(pos: Vector3) -> void:
	var tower_mesh: BoxMesh = BoxMesh.new()
	tower_mesh.size = Vector3(6.0, float(randi() % 30 + 20), 10.0)
	var tower_inst: MeshInstance3D = MeshInstance3D.new()
	tower_inst.mesh = tower_mesh
	
	var t_mat: StandardMaterial3D = StandardMaterial3D.new()
	t_mat.albedo_color = Color(0.02, 0.02, 0.05)
	t_mat.emission_enabled = true
	t_mat.emission = Color(randf(), randf(), randf()) * 0.15
	tower_inst.material_override = t_mat
	
	tower_inst.position = Vector3(pos.x, tower_mesh.size.y * 0.5 - 2.0, pos.z)
	add_child(tower_inst)
	side_buildings.append(tower_inst)

func _setup_player() -> void:
	player_node = Node3D.new()
	player_node.name = "PlayerCraft"

	var body_mesh: BoxMesh = BoxMesh.new()
	body_mesh.size = Vector3(1.2, 0.35, 1.8)
	var body_inst: MeshInstance3D = MeshInstance3D.new()
	body_inst.mesh = body_mesh
	
	var body_mat: StandardMaterial3D = StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.1, 0.1, 0.15)
	body_mat.roughness = 0.1
	body_inst.material_override = body_mat
	player_node.add_child(body_inst)

	var wing_mesh: BoxMesh = BoxMesh.new()
	wing_mesh.size = Vector3(2.2, 0.1, 1.0)
	var wing_inst: MeshInstance3D = MeshInstance3D.new()
	wing_inst.mesh = wing_mesh
	
	var wing_mat: StandardMaterial3D = StandardMaterial3D.new()
	wing_mat.albedo_color = Color(0.0, 0.9, 1.0)
	wing_mat.emission_enabled = true
	wing_mat.emission = Color(0.0, 0.9, 1.0)
	wing_mat.emission_energy_multiplier = 1.5
	wing_inst.material_override = wing_mat
	wing_inst.position = Vector3(0.0, 0.0, 0.2)
	player_node.add_child(wing_inst)

	var canopy_mesh: BoxMesh = BoxMesh.new()
	canopy_mesh.size = Vector3(0.6, 0.25, 0.9)
	var canopy_inst: MeshInstance3D = MeshInstance3D.new()
	canopy_mesh.size = Vector3(0.6, 0.25, 0.9)
	canopy_inst.mesh = canopy_mesh
	
	var canopy_mat: StandardMaterial3D = StandardMaterial3D.new()
	canopy_mat.albedo_color = Color(1.0, 0.0, 0.8)
	canopy_mat.emission_enabled = true
	canopy_mat.emission = Color(1.0, 0.0, 0.8)
	canopy_mat.emission_energy_multiplier = 2.0
	canopy_inst.material_override = canopy_mat
	canopy_inst.position = Vector3(0.0, 0.2, -0.1)
	player_node.add_child(canopy_inst)

	var thrust_mesh: BoxMesh = BoxMesh.new()
	thrust_mesh.size = Vector3(0.8, 0.2, 0.3)
	var thrust_inst: MeshInstance3D = MeshInstance3D.new()
	thrust_inst.mesh = thrust_mesh
	
	var thrust_mat: StandardMaterial3D = StandardMaterial3D.new()
	thrust_mat.albedo_color = Color(0.0, 1.0, 0.4)
	thrust_mat.emission_enabled = true
	thrust_mat.emission = Color(0.0, 1.0, 0.4)
	thrust_mat.emission_energy_multiplier = 4.0
	thrust_inst.material_override = thrust_mat
	thrust_inst.position = Vector3(0.0, -0.05, 0.95)
	player_node.add_child(thrust_inst)

	add_child(player_node)

func _setup_hud() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.name = "HUDLayer"
	add_child(hud_layer)

	lbl_score = Label.new()
	lbl_score.text = "SCORE: 0"
	lbl_score.position = Vector2(30, 20)
	lbl_score.add_theme_font_size_override("font_size", 28)
	lbl_score.add_theme_color_override("font_color", Color(0.0, 0.9, 1.0))
	hud_layer.add_child(lbl_score)

	lbl_best = Label.new()
	lbl_best.text = "BEST: 0"
	lbl_best.position = Vector2(30, 60)
	lbl_best.add_theme_font_size_override("font_size", 20)
	lbl_best.add_theme_color_override("font_color", Color(0.7, 0.7, 0.9))
	hud_layer.add_child(lbl_best)

	lbl_orbs = Label.new()
	lbl_orbs.text = "ORBS: 0"
	lbl_orbs.position = Vector2(30, 95)
	lbl_orbs.add_theme_font_size_override("font_size", 20)
	lbl_orbs.add_theme_color_override("font_color", Color(1.0, 0.8, 0.0))
	hud_layer.add_child(lbl_orbs)

	lbl_speed = Label.new()
	lbl_speed.text = "SPD: 22"
	lbl_speed.position = Vector2(30, 130)
	lbl_speed.add_theme_font_size_override("font_size", 20)
	lbl_speed.add_theme_color_override("font_color", Color(0.0, 1.0, 0.4))
	hud_layer.add_child(lbl_speed)

	lbl_center_msg = Label.new()
	lbl_center_msg.text = "CYBER RUNNER 3D\n\nPRESS [SPACE] OR [W] TO START"
	lbl_center_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_center_msg.position = Vector2(200, 240)
	lbl_center_msg.size = Vector2(750, 150)
	lbl_center_msg.add_theme_font_size_override("font_size", 32)
	lbl_center_msg.add_theme_color_override("font_color", Color(1.0, 0.0, 0.5))
	hud_layer.add_child(lbl_center_msg)

	lbl_controls = Label.new()
	lbl_controls.text = "CONTROLS: [A] / [D] or [LEFT] / [RIGHT] Lane Switch  |  [SPACE] / [UP] Jump  |  [R] Restart"
	lbl_controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_controls.position = Vector2(50, 660)
	lbl_controls.size = Vector2(1050, 40)
	lbl_controls.add_theme_font_size_override("font_size", 16)
	lbl_controls.add_theme_color_override("font_color", Color(0.0, 0.9, 1.0, 0.8))
	hud_layer.add_child(lbl_controls)

func _reset_game_state() -> void:
	current_lane_index = 1
	target_x = LANES[current_lane_index]
	player_x = target_x
	player_y = 0.4
	player_z = 0.0
	player_vy = 0.0
	is_jumping = false

	game_speed = base_speed
	score = 0.0
	orb_count = 0
	spawn_timer = 0.0
	is_game_started = false
	is_game_over = false

	for obs: Node3D in obstacles:
		obs.queue_free()
	obstacles.clear()

	for orb: Node3D in orbs:
		orb.queue_free()
	orbs.clear()

	lbl_center_msg.text = "CYBER RUNNER 3D\n\nPRESS [SPACE] OR [W] TO START"
	lbl_center_msg.visible = true

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		var keycode: int = event.physical_keycode
		if keycode == KEY_R:
			_reset_game_state()
			is_game_started = true
			lbl_center_msg.visible = false
			return

		if not is_game_started:
			if keycode == KEY_SPACE or keycode == KEY_W or keycode == KEY_UP or keycode == KEY_ENTER:
				is_game_started = true
				lbl_center_msg.visible = false
			return

		if is_game_over:
			return

		if keycode == KEY_A or keycode == KEY_LEFT:
			if current_lane_index > 0:
				current_lane_index -= 1
				target_x = LANES[current_lane_index]
		elif keycode == KEY_D or keycode == KEY_RIGHT:
			if current_lane_index < 2:
				current_lane_index += 1
				target_x = LANES[current_lane_index]
		elif keycode == KEY_SPACE or keycode == KEY_W or keycode == KEY_UP:
			if not is_jumping:
				is_jumping = true
				player_vy = 9.0

func _process(delta: float) -> void:
	if not is_game_started or is_game_over:
		return

	game_speed = min(max_speed, game_speed + acceleration * delta)
	score += game_speed * delta * 0.5

	player_x = lerp(player_x, target_x, delta * 14.0)

	if is_jumping:
		player_y += player_vy * delta
		player_vy -= 26.0 * delta
		if player_y <= 0.4:
			player_y = 0.4
			is_jumping = false
			player_vy = 0.0

	if player_node != null:
		var tilt: float = (target_x - player_x) * -0.25
		player_node.position = Vector3(player_x, player_y, player_z)
		player_node.rotation = Vector3(0.0, 0.0, tilt)

	var road_offset: float = game_speed * delta
	for road_inst: MeshInstance3D in road_nodes:
		road_inst.position.z += road_offset
		if road_inst.position.z > 10.0:
			road_inst.position.z -= float(ROAD_SEGMENTS) * SEGMENT_LENGTH

	for tower: MeshInstance3D in side_buildings:
		tower.position.z += road_offset
		if tower.position.z > 20.0:
			tower.position.z -= 240.0

	spawn_timer += delta
	if spawn_timer >= spawn_interval:
		spawn_timer = 0.0
		_spawn_hazards_and_orbs()

	var i: int = obstacles.size() - 1
	while i >= 0:
		var obs: Node3D = obstacles[i]
		obs.position.z += road_offset
		
		var dz: float = abs(obs.position.z - player_z)
		var dx: float = abs(obs.position.x - player_x)
		var dy: float = abs(obs.position.y - player_y)
		
		if dz < 1.0 and dx < 1.0 and dy < 1.2:
			_trigger_game_over()
			break

		if obs.position.z > 10.0:
			obs.queue_free()
			obstacles.remove_at(i)
		i -= 1

	var j: int = orbs.size() - 1
	while j >= 0:
		var orb: Node3D = orbs[j]
		orb.position.z += road_offset
		orb.rotate_y(delta * 4.0)
		
		var dz_o: float = abs(orb.position.z - player_z)
		var dx_o: float = abs(orb.position.x - player_x)
		var dy_o: float = abs(orb.position.y - player_y)
		
		if dz_o < 1.2 and dx_o < 1.2 and dy_o < 1.5:
			score += 250.0
			orb_count += 1
			orb.queue_free()
			orbs.remove_at(j)
		elif orb.position.z > 10.0:
			orb.queue_free()
			orbs.remove_at(j)
		j -= 1

	if camera_node != null:
		var target_cam_x: float = player_x * 0.3
		camera_node.position.x = lerp(camera_node.position.x, target_cam_x, delta * 5.0)

	_update_hud()

func _spawn_hazards_and_orbs() -> void:
	var lane_idx: int = randi() % 3
	var spawn_z: float = -110.0

	if randf() < 0.65:
		var obs_mesh: BoxMesh = BoxMesh.new()
		obs_mesh.size = Vector3(1.8, 1.2, 0.8)
		var obs_inst: MeshInstance3D = MeshInstance3D.new()
		obs_inst.mesh = obs_mesh
		
		var obs_mat: StandardMaterial3D = StandardMaterial3D.new()
		obs_mat.albedo_color = Color(1.0, 0.0, 0.2)
		obs_mat.emission_enabled = true
		obs_mat.emission = Color(1.0, 0.0, 0.2)
		obs_mat.emission_energy_multiplier = 3.0
		obs_inst.material_override = obs_mat
		
		obs_inst.position = Vector3(LANES[lane_idx], 0.6, spawn_z)
		add_child(obs_inst)
		obstacles.append(obs_inst)

		if randf() < 0.4:
			var second_lane: int = (lane_idx + 1) % 3
			var obs_inst2: MeshInstance3D = MeshInstance3D.new()
			obs_inst2.mesh = obs_mesh
			obs_inst2.material_override = obs_mat
			obs_inst2.position = Vector3(LANES[second_lane], 0.6, spawn_z)
			add_child(obs_inst2)
			obstacles.append(obs_inst2)
	else:
		var orb_mesh: BoxMesh = BoxMesh.new()
		orb_mesh.size = Vector3(0.7, 0.7, 0.7)
		var orb_inst: MeshInstance3D = MeshInstance3D.new()
		orb_inst.mesh = orb_mesh
		
		var orb_mat: StandardMaterial3D = StandardMaterial3D.new()
		orb_mat.albedo_color = Color(1.0, 0.8, 0.0)
		orb_mat.emission_enabled = true
		orb_mat.emission = Color(1.0, 0.8, 0.0)
		orb_mat.emission_energy_multiplier = 4.0
		orb_inst.material_override = orb_mat
		
		orb_inst.position = Vector3(LANES[lane_idx], 0.8, spawn_z)
		add_child(orb_inst)
		orbs.append(orb_inst)

func _trigger_game_over() -> void:
	is_game_over = true
	var current_int_score: int = int(score)
	if current_int_score > best_score:
		best_score = current_int_score

	lbl_center_msg.text = "CRASH DETECTED!\n\nSCORE: " + str(current_int_score) + "\n\nPRESS [R] OR [SPACE] TO RESTART"
	lbl_center_msg.visible = true

func _update_hud() -> void:
	lbl_score.text = "SCORE: " + str(int(score))
	lbl_best.text = "BEST: " + str(best_score)
	lbl_orbs.text = "ORBS: " + str(orb_count)
	lbl_speed.text = "SPD: " + str(int(game_speed))
