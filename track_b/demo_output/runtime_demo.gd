extends Node3D
# Static, hand-written Track B runtime controller (NOT AI-generated).
# Reads `<level_id>.data.json` emitted by the deterministic compiler and runs:
#   - WASD / Arrow player movement from the `spawn` tile (plus R to restart)
#   - Live classical FSM execution (`idle`, `patrol`, `chase`, `attack`, `flee`, `dead`)
#   - Clear on-screen HUD, 3D floating labels, win (reach EXIT) / lose (HP=0) states
#   - Low-end-friendly procedural silhouettes & torchlight so the scene reads instantly

var _player: CharacterBody3D
var _enemy_nodes: Array[Dictionary] = []
var _hud_label: Label
var _dialogue_data: Dictionary = {}
var _active_line_id: String = ""
var _dialogue_open: bool = false
var _player_hp: int = 100
var _attack_cooldown: float = 0.0
var _grace_timer: float = 2.0
var _spawn_pos: Vector3 = Vector3(2.0, 0.9, 2.0)
var _exit_pos: Vector3 = Vector3(8.0, 0.0, 8.0)
var _has_exit: bool = false
var _won: bool = false
var _min_x: float = -0.4
var _max_x: float = 10.4
var _min_z: float = 1.4
var _max_z: float = 10.4

func _ready() -> void:
	var data_path := "res://%s.data.json" % name
	if not FileAccess.file_exists(data_path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(data_path))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var bundle: Dictionary = parsed
	var behaviors: Dictionary = bundle.get("behaviors", {})
	var entities: Dictionary = bundle.get("entities", {})
	var dialogues: Dictionary = bundle.get("dialogues", {})

	if not dialogues.is_empty():
		var first_dlg_id: String = dialogues.keys()[0]
		_dialogue_data = dialogues[first_dlg_id]
		_active_line_id = str(_dialogue_data.get("entry_line_id", ""))

	_decorate_tiles()
	_build_player(_spawn_pos)
	_wire_enemies(entities, behaviors)
	_build_hud()

func _add_label3d(parent: Node3D, text: String, offset: Vector3, color: Color) -> void:
	var lbl := Label3D.new()
	lbl.text = text
	lbl.position = offset
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.font_size = 36
	lbl.pixel_size = 0.008
	lbl.modulate = color
	lbl.outline_size = 6
	lbl.outline_modulate = Color(0.02, 0.02, 0.04, 0.95)
	parent.add_child(lbl)

func _add_omni_light(parent: Node3D, pos: Vector3, color: Color, energy: float, rng: float) -> void:
	var light := OmniLight3D.new()
	light.position = pos
	light.light_color = color
	light.light_energy = energy
	light.omni_range = rng
	light.shadow_enabled = false
	parent.add_child(light)

func _decorate_tiles() -> void:
	var tiles := get_node_or_null("Tiles")
	if tiles == null:
		return
	var first_floor := true
	var idx := 0
	for t in tiles.get_children():
		if not (t is Node3D):
			continue
		var t3 := t as Node3D
		if not t.name.ends_with("_rock_wall"):
			if first_floor:
				_min_x = t3.position.x
				_max_x = t3.position.x
				_min_z = t3.position.z
				_max_z = t3.position.z
				first_floor = false
			else:
				_min_x = minf(_min_x, t3.position.x)
				_max_x = maxf(_max_x, t3.position.x)
				_min_z = minf(_min_z, t3.position.z)
				_max_z = maxf(_max_z, t3.position.z)
		if t.name.ends_with("_spawn"):
			_spawn_pos = t3.global_position + Vector3(0.0, 1.1, 0.0)
			_add_label3d(t3, "SPAWN", Vector3(0, 0.65, 0), Color(0.35, 1.0, 0.65))
			_add_omni_light(t3, Vector3(0, 1.2, 0), Color(0.25, 1.0, 0.6), 1.8, 5.5)
		elif t.name.ends_with("_exit"):
			_exit_pos = t3.global_position
			_has_exit = true
			_add_label3d(t3, "EXIT", Vector3(0, 0.85, 0), Color(1.0, 0.82, 0.25))
			_add_omni_light(t3, Vector3(0, 1.4, 0), Color(1.0, 0.72, 0.2), 2.4, 6.0)
		elif t.name.ends_with("_rock_floor"):
			# Subtle checkerboard tone variation so individual stone tiles read clearly.
			var mesh_inst := t.get_node_or_null("Mesh") as MeshInstance3D
			if mesh_inst != null:
				var mat := StandardMaterial3D.new()
				var gx := int(round(t3.position.x / 2.0))
				var gz := int(round(t3.position.z / 2.0))
				var shade := 0.22 if ((gx + gz) % 2 == 0) else 0.17
				mat.albedo_color = Color(shade, shade + 0.01, shade + 0.04)
				mat.roughness = 0.92
				mesh_inst.material_override = mat
		elif t.name.ends_with("_rock_wall") and idx % 2 == 0:
			# Warm cave torch sconces along alternating wall blocks.
			var torch := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.07
			cyl.bottom_radius = 0.05
			cyl.height = 0.55
			torch.mesh = cyl
			torch.position = Vector3(0, 0.6, 1.08)
			var flame_mat := StandardMaterial3D.new()
			flame_mat.albedo_color = Color(1.0, 0.62, 0.18)
			flame_mat.emission_enabled = true
			flame_mat.emission = Color(1.0, 0.55, 0.12)
			flame_mat.emission_energy_multiplier = 2.0
			torch.material_override = flame_mat
			t3.add_child(torch)
			_add_omni_light(t3, Vector3(0, 0.95, 1.35), Color(1.0, 0.60, 0.22), 2.0, 6.5)
		idx += 1

func _build_part(parent: Node3D, mesh: Mesh, pos: Vector3, color: Color, emissive: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.55
	if emissive:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = 1.6
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _build_player(pos: Vector3) -> void:
	_player = CharacterBody3D.new()
	_player.name = "Player"
	_player.position = pos
	# Recognizable hero silhouette (low-poly primitives).
	var body := CapsuleMesh.new()
	body.radius = 0.34
	body.height = 1.15
	_build_part(_player, body, Vector3(0, 0, 0), Color(0.18, 0.58, 0.92))
	var head := SphereMesh.new()
	head.radius = 0.26
	head.height = 0.52
	_build_part(_player, head, Vector3(0, 0.72, 0), Color(0.92, 0.78, 0.65))
	var visor := BoxMesh.new()
	visor.size = Vector3(0.32, 0.10, 0.12)
	_build_part(_player, visor, Vector3(0, 0.74, 0.22), Color(0.30, 0.95, 1.0), true)

	var col := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.36
	shape.height = 1.45
	col.shape = shape
	_player.add_child(col)
	_add_label3d(_player, "YOU (WASD)", Vector3(0, 1.32, 0), Color(0.45, 0.90, 1.0))
	add_child(_player)

func _dress_goblin(node: CharacterBody3D) -> void:
	# Hide default bare capsule mesh and replace with a readable goblin silhouette.
	var old_mesh := node.get_node_or_null("Mesh") as MeshInstance3D
	if old_mesh != null:
		old_mesh.visible = false
	var torso := CapsuleMesh.new()
	torso.radius = 0.36
	torso.height = 1.05
	_build_part(node, torso, Vector3(0, -0.1, 0), Color(0.28, 0.58, 0.22))
	var head := SphereMesh.new()
	head.radius = 0.28
	head.height = 0.56
	_build_part(node, head, Vector3(0, 0.58, 0), Color(0.35, 0.68, 0.26))
	var ear := BoxMesh.new()
	ear.size = Vector3(0.28, 0.08, 0.10)
	_build_part(node, ear, Vector3(-0.30, 0.62, 0), Color(0.32, 0.62, 0.24))
	_build_part(node, ear, Vector3(0.30, 0.62, 0), Color(0.32, 0.62, 0.24))
	var eye := SphereMesh.new()
	eye.radius = 0.055
	eye.height = 0.11
	_build_part(node, eye, Vector3(-0.10, 0.62, 0.24), Color(1.0, 0.20, 0.15), true)
	_build_part(node, eye, Vector3(0.10, 0.62, 0.24), Color(1.0, 0.20, 0.15), true)
	var club := CylinderMesh.new()
	club.top_radius = 0.11
	club.bottom_radius = 0.05
	club.height = 0.85
	_build_part(node, club, Vector3(0.45, 0.15, 0.15), Color(0.42, 0.26, 0.14))
	_add_label3d(node, "GOBLIN GUARD", Vector3(0, 1.25, 0), Color(1.0, 0.38, 0.32))

func _wire_enemies(entities: Dictionary, behaviors: Dictionary) -> void:
	var ent_root := get_node_or_null("Entities")
	if ent_root == null:
		return
	for node in ent_root.get_children():
		if not (node is CharacterBody3D):
			continue
		for eid in entities.keys():
			if node.name.begins_with(str(eid)):
				var ent: Dictionary = entities[eid]
				var bref: Variant = ent.get("behavior_ref", null)
				if bref != null and behaviors.has(str(bref)):
					var beh: Dictionary = behaviors[str(bref)]
					_dress_goblin(node as CharacterBody3D)
					_enemy_nodes.append({
						"node": node,
						"home": (node as Node3D).position,
						"state": str(beh.get("initial_state", "idle")),
						"timer": 0.0,
						"speed": float(ent.get("stats", {}).get("move_speed", 3.0)),
						"behavior": beh,
						"patrol_dir": 1.0,
					})
				break

func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	_hud_label = Label.new()
	_hud_label.text = "WASD / Arrows: Move  |  E: Dialogue  |  R: Restart"
	panel.add_child(_hud_label)
	canvas.add_child(panel)
	add_child(canvas)

func _restart() -> void:
	_player_hp = 100
	_won = false
	_grace_timer = 2.0
	_player.position = _spawn_pos
	for entry in _enemy_nodes:
		var node: CharacterBody3D = entry["node"]
		node.position = entry["home"]
		entry["state"] = str(entry["behavior"].get("initial_state", "idle"))
		entry["timer"] = 0.0

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_E or event.keycode == KEY_E:
			if not _dialogue_open:
				_dialogue_open = true
				_active_line_id = str(_dialogue_data.get("entry_line_id", ""))
			else:
				_advance_dialogue()
		elif event.physical_keycode == KEY_R or event.keycode == KEY_R:
			_restart()

func _advance_dialogue() -> void:
	var lines: Array = _dialogue_data.get("lines", [])
	for ln in lines:
		if str(ln.get("line_id", "")) == _active_line_id:
			var choices: Array = ln.get("choices", [])
			if choices.is_empty():
				_dialogue_open = false
				return
			var nxt: Variant = choices[0].get("next_line_id", null)
			if nxt == null:
				_dialogue_open = false
			else:
				_active_line_id = str(nxt)
			return
	_dialogue_open = false

func _physics_process(delta: float) -> void:
	if _player == null:
		return
	_attack_cooldown = maxf(0.0, _attack_cooldown - delta)
	_grace_timer = maxf(0.0, _grace_timer - delta)

	if _player_hp > 0 and not _won:
		var inp := Vector3.ZERO
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
			inp.z -= 1.0
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
			inp.z += 1.0
		if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
			inp.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
			inp.x += 1.0
		if inp.length_squared() > 0.0:
			inp = inp.normalized()
		_player.velocity = Vector3(inp.x * 6.5, 0.0, inp.z * 6.5)
		_player.move_and_slide()
		# Keep player within room bounds so they cannot walk off into the void.
		_player.position.y = _spawn_pos.y
		_player.position.x = clampf(_player.position.x, _min_x - 0.5, _max_x + 0.5)
		_player.position.z = clampf(_player.position.z, _min_z - 0.5, _max_z + 0.5)

		if _has_exit:
			var dx := _player.position.x - _exit_pos.x
			var dz := _player.position.z - _exit_pos.z
			if dx * dx + dz * dz < 1.5:
				_won = true

	var state_text := "none"
	for entry in _enemy_nodes:
		var node: CharacterBody3D = entry["node"]
		var beh: Dictionary = entry["behavior"]
		var cur_state: String = entry["state"]
		var timer: float = float(entry["timer"]) + delta
		var dist := node.position.distance_to(_player.position)

		for tr in beh.get("transitions", []):
			if str(tr.get("from_state", "")) != cur_state:
				continue
			var trig := str(tr.get("trigger", ""))
			var thr := float(tr.get("threshold", 0.0))
			if trig == "timer_elapsed" and timer >= thr:
				cur_state = str(tr["to_state"])
				timer = 0.0
				break
			elif trig == "player_in_range" and dist <= thr and _grace_timer <= 0.0:
				cur_state = str(tr["to_state"])
				timer = 0.0
				break
			elif trig == "player_out_of_range" and dist >= thr:
				cur_state = str(tr["to_state"])
				timer = 0.0
				break

		entry["state"] = cur_state
		entry["timer"] = timer
		state_text = cur_state

		var spd := float(entry["speed"]) * 0.65
		if _player_hp > 0 and not _won and _grace_timer <= 0.0:
			if cur_state.contains("chase"):
				var dir := _player.position - node.position
				dir.y = 0.0
				if dir.length() > 0.2:
					node.velocity = dir.normalized() * spd
					node.move_and_slide()
					node.look_at(_player.position, Vector3.UP)
					node.rotate_y(PI)
			elif cur_state.contains("patrol"):
				var pdir := float(entry["patrol_dir"])
				var home: Vector3 = entry["home"]
				if absf(node.position.x - home.x) > 2.2:
					pdir = -pdir
					entry["patrol_dir"] = pdir
				node.velocity = Vector3(pdir * spd * 0.55, 0.0, 0.0)
				node.move_and_slide()
			elif cur_state.contains("attack") and _attack_cooldown <= 0.0 and dist <= 2.3:
				_player_hp = maxi(0, _player_hp - 10)
				_attack_cooldown = 1.0
				# Gentle knockback so player is never pinned inside the enemy capsule.
				var push := (_player.position - node.position)
				push.y = 0.0
				if push.length_squared() > 0.01:
					_player.position += push.normalized() * 0.9

	if _hud_label != null:
		if _won:
			_hud_label.text = "YOU REACHED EXIT!  |  Press R to play again"
			return
		if _player_hp <= 0:
			_hud_label.text = "DEFEATED (HP: 0)  |  Press R to restart"
			return
		var dlg_line := "E: Dialogue"
		if _dialogue_open:
			for ln in _dialogue_data.get("lines", []):
				if str(ln.get("line_id", "")) == _active_line_id:
					dlg_line = "%s: %s  [E]" % [str(ln.get("speaker", "")), str(ln.get("text", ""))]
					break
		_hud_label.text = "WASD/Arrows: Move  |  R: Restart  |  HP: %d  |  Goblin FSM: %s  |  %s" % [
			_player_hp, state_text, dlg_line
		]
