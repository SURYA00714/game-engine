@tool
extends EditorPlugin
# Native Godot 4.7.2 EditorPlugin dock for APGE Track B.
# Keeps Gemini API key strictly inside Python/.env — never embedded in Godot.

var _dock: VBoxContainer
var _mode_opt: OptionButton
var _prompt_edit: TextEdit
var _status_lbl: Label
var _output_edit: TextEdit
var _gen_btn: Button
var _verify_btn: Button
var _thread: Thread

const MODES: Array[String] = [
	"gdscript_agent",
	"auto",
	"full_scene",
	"create_entity",
	"define_behavior",
	"place_level_layout",
	"define_dialogue",
]

func _enter_tree() -> void:
	_dock = VBoxContainer.new()
	_dock.name = "APGE AI Studio"
	_dock.custom_minimum_size = Vector2(260, 0)

	var title := Label.new()
	title.text = "APGE AI Studio (Code + Schema)"
	_dock.add_child(title)

	_mode_opt = OptionButton.new()
	for m in MODES:
		_mode_opt.add_item(m)
	_dock.add_child(_mode_opt)

	var p_lbl := Label.new()
	p_lbl.text = "Prompt:"
	_dock.add_child(p_lbl)

	_prompt_edit = TextEdit.new()
	_prompt_edit.custom_minimum_size = Vector2(0, 96)
	_prompt_edit.placeholder_text = "Describe a room, enemy, FSM, or dialogue..."
	_prompt_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_dock.add_child(_prompt_edit)

	var btn_row := HBoxContainer.new()
	_gen_btn = Button.new()
	_gen_btn.text = "Generate & Open"
	_gen_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gen_btn.pressed.connect(_on_generate_pressed)
	btn_row.add_child(_gen_btn)

	_verify_btn = Button.new()
	_verify_btn.text = "Verify Scene"
	_verify_btn.pressed.connect(_on_verify_pressed)
	btn_row.add_child(_verify_btn)
	_dock.add_child(btn_row)

	_status_lbl = Label.new()
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_lbl.text = "Ready (uses GEMINI_API_KEY from .env)"
	_dock.add_child(_status_lbl)

	var out_lbl := Label.new()
	out_lbl.text = "Metrics & Validated JSON:"
	_dock.add_child(out_lbl)

	_output_edit = TextEdit.new()
	_output_edit.custom_minimum_size = Vector2(0, 180)
	_output_edit.editable = false
	_output_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_dock.add_child(_output_edit)

	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)

func _exit_tree() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	if _dock != null:
		remove_control_from_docks(_dock)
		_dock.free()
		_dock = null

func _on_generate_pressed() -> void:
	if _thread != null and _thread.is_alive():
		_status_lbl.text = "Generation already running..."
		return
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	var prompt := _prompt_edit.text.strip_edges()
	if prompt.is_empty():
		_status_lbl.text = "Enter a prompt first."
		return
	var mode := MODES[_mode_opt.selected]
	var cli_path := ProjectSettings.globalize_path("res://../studio_cli.py")
	_status_lbl.text = "Calling Gemini (background)..."
	_gen_btn.disabled = true

	_thread = Thread.new()
	_thread.start(_run_cli_worker.bind(cli_path, mode, prompt))

func _run_cli_worker(cli_path: String, mode: String, prompt: String) -> void:
	var out: Array = []
	var code := OS.execute("python3", [cli_path, "--mode", mode, "--prompt", prompt], out, true)
	var raw_text := ""
	if not out.is_empty():
		raw_text = str(out[0]).strip_edges()
	call_deferred("_on_generation_done", code, raw_text)

func _on_generation_done(code: int, raw_text: String) -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	_gen_btn.disabled = false

	var last_line := raw_text
	if raw_text.contains("\n"):
		var lines := raw_text.split("\n", false)
		if not lines.is_empty():
			last_line = lines[lines.size() - 1].strip_edges()

	var parser := JSON.new()
	var err := parser.parse(last_line)
	if code != 0 or err != OK or typeof(parser.data) != TYPE_DICTIONARY or not bool(parser.data.get("ok", false)):
		var err_msg := raw_text
		if err == OK and typeof(parser.data) == TYPE_DICTIONARY and parser.data.has("error"):
			err_msg = str(parser.data["error"])
		_status_lbl.text = "FAIL: " + err_msg.left(140)
		_output_edit.text = raw_text
		return

	var res: Dictionary = parser.data
	_status_lbl.text = str(res.get("summary", "PASS"))
	_output_edit.text = JSON.stringify({
		"metrics": res.get("metrics", {}),
		"trace": res.get("trace", []),
		"output": res.get("output", {}),
	}, "  ")

	var scene_file := str(res.get("scene_file", ""))
	if not scene_file.is_empty():
		var target := "res://" + scene_file
		if FileAccess.file_exists(target):
			var ei := get_editor_interface()
			ei.get_resource_filesystem().scan()
			ei.open_scene_from_path(target)
			ei.play_custom_scene(target)

func _on_verify_pressed() -> void:
	var root := get_editor_interface().get_edited_scene_root()
	if root == null:
		_status_lbl.text = "No scene open to verify."
		return
	var node_count := 0
	var mesh_count := 0
	var collision_errors := 0
	var shadow_casters := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		node_count += 1
		if cur is MeshInstance3D:
			mesh_count += 1
			if (cur as MeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				shadow_casters += 1
		elif cur is CollisionShape3D and (cur as CollisionShape3D).shape == null:
			collision_errors += 1
		for child in cur.get_children():
			stack.append(child)

	var passed := collision_errors == 0
	_status_lbl.text = "Verify: %s (%d nodes, %d shadow casters)" % [
		"PASS" if passed else "FAIL", node_count, shadow_casters
	]
	_output_edit.text = JSON.stringify({
		"scene": root.name,
		"node_count": node_count,
		"mesh_count": mesh_count,
		"collision_errors": collision_errors,
		"shadow_casters": shadow_casters,
		"passed": passed,
	}, "  ")
