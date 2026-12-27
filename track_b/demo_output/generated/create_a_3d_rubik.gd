extends Node3D

const CUBE_SIZE: float = 1.0
const SPACING: float = 0.05
const STEP: float = CUBE_SIZE + SPACING
const ROTATION_DURATION: float = 0.3

var cubelets: Array[Node3D] = []
var is_rotating: bool = false
var current_tween: Tween

func _ready() -> void:
	var total_size: float = 3.0 * STEP
	var offset: float = (total_size - STEP) * 0.5
	
	var x: int = 0
	while x < 3:
		var y: int = 0
		while y < 3:
			var z: int = 0
			while z < 3:
				var local_pos: Vector3 = Vector3(
					float(x) * STEP - offset,
					float(y) * STEP - offset,
					float(z) * STEP - offset
				)
				var cubelet: Node3D = create_cubelet(Vector3i(x, y, z), local_pos)
				add_child(cubelet)
				cubelets.append(cubelet)
				z += 1
			y += 1
		x += 1

func create_cubelet(coords: Vector3i, local_pos: Vector3) -> Node3D:
	var cubelet: Node3D = Node3D.new()
	cubelet.position = local_pos
	cubelet.set_meta("grid_pos", coords)
	
	var body_mesh: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(CUBE_SIZE, CUBE_SIZE, CUBE_SIZE)
	body_mesh.mesh = box
	
	var black_mat: StandardMaterial3D = StandardMaterial3D.new()
	black_mat.albedo_color = Color(0.1, 0.1, 0.1)
	body_mesh.material_override = black_mat
	cubelet.add_child(body_mesh)
	
	var hs: float = CUBE_SIZE * 0.5
	var st_size: float = CUBE_SIZE * 0.8
	var st_thick: float = 0.005
	
	if coords.x == 2:
		cubelet.add_child(create_sticker(Vector3(hs + st_thick * 0.5, 0.0, 0.0), Vector3(st_thick, st_size, st_size), Color(1.0, 0.0, 0.0)))
	if coords.x == 0:
		cubelet.add_child(create_sticker(Vector3(-hs - st_thick * 0.5, 0.0, 0.0), Vector3(st_thick, st_size, st_size), Color(1.0, 0.5, 0.0)))
	if coords.y == 2:
		cubelet.add_child(create_sticker(Vector3(0.0, hs + st_thick * 0.5, 0.0), Vector3(st_size, st_thick, st_size), Color(1.0, 1.0, 1.0)))
	if coords.y == 0:
		cubelet.add_child(create_sticker(Vector3(0.0, -hs - st_thick * 0.5, 0.0), Vector3(st_size, st_thick, st_size), Color(1.0, 1.0, 0.0)))
	if coords.z == 2:
		cubelet.add_child(create_sticker(Vector3(0.0, 0.0, hs + st_thick * 0.5), Vector3(st_size, st_size, st_thick), Color(0.0, 0.0, 1.0)))
	if coords.z == 0:
		cubelet.add_child(create_sticker(Vector3(0.0, 0.0, -hs - st_thick * 0.5), Vector3(st_size, st_size, st_thick), Color(0.0, 1.0, 0.0)))
		
	return cubelet

func create_sticker(pos: Vector3, size: Vector3, col: Color) -> MeshInstance3D:
	var sticker: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	sticker.mesh = box
	sticker.position = pos
	
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = col
	sticker.material_override = mat
	return sticker

func _input(event: InputEvent) -> void:
	if is_rotating:
		return
		
	if event is InputEventKey and event.pressed:
		var key_event: InputEventKey = event as InputEventKey
		var pressed_key: int = key_event.keycode
		
		if pressed_key == KEY_R:
			rotate_layer("x", 2, -1.0)
		elif pressed_key == KEY_L:
			rotate_layer("x", 0, 1.0)
		elif pressed_key == KEY_U:
			rotate_layer("y", 2, -1.0)
		elif pressed_key == KEY_D:
			rotate_layer("y", 0, 1.0)
		elif pressed_key == KEY_F:
			rotate_layer("z", 2, -1.0)
		elif pressed_key == KEY_B:
			rotate_layer("z", 0, 1.0)

func rotate_layer(axis: String, index: int, dir: float) -> void:
	is_rotating = true
	var pivot: Node3D = Node3D.new()
	pivot.position = Vector3(0.0, 0.0, 0.0)
	add_child(pivot)
	
	var layer_cubelets: Array[Node3D] = []
	var c: int = 0
	while c < cubelets.size():
		var cubelet: Node3D = cubelets[c]
		var grid_pos: Vector3i = cubelet.get_meta("grid_pos")
		var val: int = grid_pos.x
		if axis == "y":
			val = grid_pos.y
		elif axis == "z":
			val = grid_pos.z
			
		if val == index:
			layer_cubelets.append(cubelet)
		c += 1
		
	var i: int = 0
	while i < layer_cubelets.size():
		var cb: Node3D = layer_cubelets[i]
		var current_transform: Transform3D = cb.global_transform
		cb.get_parent().remove_child(cb)
		pivot.add_child(cb)
		cb.global_transform = current_transform
		i += 1
		
	var target_rot: Vector3 = Vector3(0.0, 0.0, 0.0)
	if axis == "x":
		target_rot.x = deg_to_rad(90.0 * dir)
	elif axis == "y":
		target_rot.y = deg_to_rad(90.0 * dir)
	elif axis == "z":
		target_rot.z = deg_to_rad(90.0 * dir)
		
	current_tween = create_tween()
	current_tween.set_ease(Tween.EASE_IN_OUT)
	current_tween.set_trans(Tween.TRANS_CUBIC)
	current_tween.tween_property(pivot, "rotation", target_rot, ROTATION_DURATION)
	current_tween.tween_callback(Callable(self, "_on_rotation_finished").bind(pivot, layer_cubelets, axis, dir))

func _on_rotation_finished(pivot: Node3D, layer_cubelets: Array[Node3D], axis: String, dir: float) -> void:
	var i: int = 0
	while i < layer_cubelets.size():
		var cb: Node3D = layer_cubelets[i]
		var current_transform: Transform3D = cb.global_transform
		pivot.remove_child(cb)
		add_child(cb)
		cb.global_transform = current_transform
		
		cb.position = cb.position.snapped(Vector3(0.01, 0.01, 0.01))
		cb.rotation = Vector3(
			snapped(cb.rotation.x, 0.01),
			snapped(cb.rotation.y, 0.01),
			snapped(cb.rotation.z, 0.01)
		)
		
		var grid_pos: Vector3i = cb.get_meta("grid_pos")
		var new_grid: Vector3i = grid_pos
		
		if axis == "x":
			if dir < 0.0:
				new_grid = Vector3i(grid_pos.x, 2 - grid_pos.z, grid_pos.y)
			else:
				new_grid = Vector3i(grid_pos.x, grid_pos.z, 2 - grid_pos.y)
		elif axis == "y":
			if dir < 0.0:
				new_grid = Vector3i(2 - grid_pos.z, grid_pos.y, grid_pos.x)
			else:
				new_grid = Vector3i(grid_pos.z, grid_pos.y, 2 - grid_pos.x)
		elif axis == "z":
			if dir < 0.0:
				new_grid = Vector3i(2 - grid_pos.y, grid_pos.x, grid_pos.z)
			else:
				new_grid = Vector3i(grid_pos.y, 2 - grid_pos.x, grid_pos.z)
				
		cb.set_meta("grid_pos", new_grid)
		i += 1
		
	pivot.queue_free()
	is_rotating = false
