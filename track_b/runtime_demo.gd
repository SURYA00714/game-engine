extends Node3D
# Static, hand-written Track B runtime controller (NOT AI-generated).
# Reads `<level_id>.data.json` emitted by the deterministic compiler and runs:
#   - WASD / Arrow player movement from the `spawn` tile
#   - Real classical FSM execution (`idle`, `patrol`, `chase`, `attack`, `flee`, `dead`)
#   - Simple dialogue HUD (press `E` to advance/open the AI-authored dialogue)

var _player: CharacterBody3D
var _enemy_nodes: Array[Dictionary] = []
var _hud_label: Label
var _dialogue_data: Dictionary = {}
var _active_line_id: String = ""
var _dialogue_open: bool = false
var _player_hp: int = 100
var _attack_cooldown: float = 0.0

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

	var spawn_pos := Vector3(2.0, 1.0, 2.0)
	var tiles := get_node_or_null("Tiles")
	if tiles != null:
		for t in tiles.get_children():
			if t.name.ends_with("_spawn") and t is Node3D:
				spawn_pos = (t as Node3D).global_position + Vector3(0.0, 1.1, 0.0)
				break

	_build_player(spawn_pos)
	_wire_enemies(entities, behaviors)
	_build_hud()

func _build_player(pos: Vector3) -> void:
	_player = CharacterBody3D.new()
	_player.name = "Player"
	_player.position = pos
	var mesh_inst := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.38
	cap.height = 1.5
	mesh_inst.mesh = cap
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.72, 0.95)
	mat.roughness = 0.55
	mesh_inst.material_override = mat
	_player.add_child(mesh_inst)
	var col := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.38
	shape.height = 1.5
	col.shape = shape
	_player.add_child(col)
	add_child(_player)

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
	_hud_label.text = "WASD/Arrows: Move  |  E: Dialogue"
	panel.add_child(_hud_label)
	canvas.add_child(panel)
	add_child(canvas)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_E:
		if not _dialogue_open:
			_dialogue_open = true
			_active_line_id = str(_dialogue_data.get("entry_line_id", ""))
		else:
			_advance_dialogue()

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

	var inp := Vector3.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		inp.z -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		inp.z += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		inp.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		inp.x += 1.0
	if inp.length_squared() > 0.0:
		inp = inp.normalized()
	_player.velocity = Vector3(inp.x * 5.0, 0.0, inp.z * 5.0)
	_player.move_and_slide()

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
			elif trig == "player_in_range" and dist <= thr:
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

		var spd := float(entry["speed"])
		if cur_state.contains("chase"):
			var dir := (_player.position - node.position)
			dir.y = 0.0
			if dir.length() > 0.2:
				node.velocity = dir.normalized() * spd
				node.move_and_slide()
		elif cur_state.contains("patrol"):
			var pdir := float(entry["patrol_dir"])
			var home: Vector3 = entry["home"]
			if absf(node.position.x - home.x) > 2.2:
				pdir = -pdir
				entry["patrol_dir"] = pdir
			node.velocity = Vector3(pdir * spd * 0.45, 0.0, 0.0)
			node.move_and_slide()
		elif cur_state.contains("attack") and _attack_cooldown <= 0.0 and dist <= 2.3:
			_player_hp = maxi(0, _player_hp - 10)
			_attack_cooldown = 1.0

	if _hud_label != null:
		var dlg_line := "Press E for dialogue"
		if _dialogue_open:
			for ln in _dialogue_data.get("lines", []):
				if str(ln.get("line_id", "")) == _active_line_id:
					dlg_line = "%s: %s  [E]" % [str(ln.get("speaker", "")), str(ln.get("text", ""))]
					break
		_hud_label.text = "WASD/Arrows: Move  |  HP: %d  |  Enemy FSM: %s  |  %s" % [
			_player_hp, state_text, dlg_line
		]
