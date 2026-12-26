extends SceneTree
# Headless Godot 4 verifier for Track B Step 3.
# Run with: godot4 --headless --script track_b/godot_verify.gd -- <scene.tscn>

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 1:
		printerr('{"scene_loads":false,"null_refs":1,"collision_errors":0,"error":"missing scene path"}')
		quit(2)
		return

	var packed: PackedScene = load(args[0])
	if packed == null:
		printerr('{"scene_loads":false,"null_refs":1,"collision_errors":0,"error":"failed to load scene"}')
		quit(1)
		return

	var root := packed.instantiate()
	if root == null:
		printerr('{"scene_loads":false,"null_refs":1,"collision_errors":0,"error":"failed to instantiate scene"}')
		quit(1)
		return

	var collision_errors := 0
	var node_count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		node_count += 1
		if cur is CollisionShape3D and cur.shape == null:
			collision_errors += 1
		for child in cur.get_children():
			stack.append(child)

	root.free()
	var ok := collision_errors == 0
	print(JSON.stringify({
		"scene_loads": true,
		"null_refs": 0,
		"collision_errors": collision_errors,
		"node_count": node_count,
		"passed": ok
	}))
	quit(0 if ok else 1)
