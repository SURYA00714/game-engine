extends Node3D

const CUBE_SIZE: float = 1.0
const GAP: float = 0.05
const TOTAL_SIZE: float = CUBE_SIZE + GAP

var cubelets: Array[MeshInstance3D] = Array()
var selected_axis: int = 0
var selected_layer: int = 0
var is_turning: bool = false
var turn_progress: float = 0.0
var turn_target: float = 0.0
var turning_axis: int = 0
var turning_layer: int = 0
var turning_direction: int = 0
var active_cubes: Array[MeshInstance3D] = Array()

func _ready() -> void:
	var camera: Camera3D = Camera3D.new()
	camera.transform.origin = Vector3(0.0, 5.0, 8.0)
	camera.look_at(Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0))
	add_child(camera)
	
	var light: DirectionalLight3D = DirectionalLight3D.new()
	light.transform.origin = Vector3(5.0, 10.0, 5.0)
	light.look_at(Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0))
	add_child(light)
	
	var materials: Dictionary = create_materials()
	
	for x: int in range(-1, 2):
		for y: int in range(-1, 2):
			for z: int in range(-1, 2):
				var cubelet: MeshInstance3D = create_cubelet(x, y, z, materials)
				cubelet.transform.origin = Vector3(float(x) * TOTAL_SIZE, float(y) * TOTAL_SIZE, float(z) * TOTAL_SIZE)
				add_child(cubelet)
				cubelets.append(cubelet)

func create_materials() -> Dictionary:
	var mats: Dictionary = Dictionary()
	
	var white: StandardMaterial3D = StandardMaterial3D.new()
	white.albedo_color = Color(1.0, 1.0, 1.0)
	mats[Vector3(0, 1, 0)] = white
	
	var yellow: StandardMaterial3D = StandardMaterial3D.new()
	yellow.albedo_color = Color(1.0, 1.0, 0.0)
	mats[Vector3(0, -1, 0)] = yellow
	
	var red: StandardMaterial3D = StandardMaterial3D.new()
	red.albedo_color = Color(1.0, 0.0, 0.0)
	mats[Vector3(0, 0, 1)] = red
	
	var orange: StandardMaterial3D = StandardMaterial3D.new()
	orange.albedo_color = Color(1.0, 0.5, 0.0)
	mats[Vector3(0, 0, -1)] = orange
	
	var blue: StandardMaterial3D = StandardMaterial3D.new()
	blue.albedo_color = Color(0.0, 0.0, 1.0)
	mats[Vector3(1, 0, 0)] = blue
	
	var green: StandardMaterial3D = StandardMaterial3D.new()
	green.albedo_color = Color(0.0, 1.0, 0.0)
	mats[Vector3(-1, 0, 0)] = green
	
	var black: StandardMaterial3D = StandardMaterial3D.new()
	black.albedo_color = Color(0.1, 0.1, 0.1)
	mats[Vector3(0, 0, 0)] = black
	
	return mats

func create_cubelet(x: int, y: int, z: int, mats: Dictionary) -> MeshInstance3D:
	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(CUBE_SIZE, CUBE_SIZE, CUBE_SIZE)
	
	var mat_array: Array[Material] = Array()
	mat_array.resize(6)
	
	var right_mat: Material = mats[Vector3(1, 0, 0)] if x == 1 else mats[Vector3(0, 0, 0)]
	var left_mat: Material = mats[Vector3(-1, 0, 0)] if x == -1 else mats[Vector3(0, 0, 0)]
	var top_mat: Material = mats[Vector3(0, 1, 0)] if y == 1 else mats[Vector3(0, 0, 0)]
	var bottom_mat: Material = mats[Vector3(0, -1, 0)] if y == -1 else mats[Vector3(0, 0, 0)]
	var front_mat: Material = mats[Vector3(0, 0, 1)] if z == 1 else mats[Vector3(0, 0, 0)]
	var back_mat: Material = mats[Vector3(0, 0, -1)] if z == -1 else mats[Vector3(0, 0, 0)]
	
	mat_array[0] = right_mat
	mat_array[1] = left_mat
	mat_array[2] = top_mat
	mat_array[3] = bottom_mat
	mat_array[4] = front_mat
	mat_array[5] = back_mat
	
	box.material = mats[Vector3(0, 0, 0)]
	mesh_instance.mesh = box
	
	for i: int in range(6):
		mesh_instance.set_surface_override_material(i, mat_array[i])
		
	return mesh_instance

func _unhandled_input(event: InputEvent) -> void:
	if is_turning:
		return
		
	if event is InputEventKey and event.pressed:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.keycode == KEY_X:
			selected_axis = 0
		elif key_event.keycode == KEY_Y:
			selected_axis = 1
		elif key_event.keycode == KEY_Z:
			selected_axis = 2
		elif key_event.keycode == KEY_1:
			selected_layer = -1
		elif key_event.keycode == KEY_2:
			selected_layer = 0
		elif key_event.keycode == KEY_3:
			selected_layer = 1
		elif key_event.keycode == KEY_LEFT:
			start_turn(selected_axis, selected_layer, 1)
		elif key_event.keycode == KEY_RIGHT:
			start_turn(selected_axis, selected_layer, -1)

func start_turn(axis: int, layer: int, direction: int) -> void:
	is_turning = true
	turning_axis = axis
	turning_layer = layer
	turning_direction = direction
	turn_progress = 0.0
	turn_target = PI * 0.5
	
	active_cubes.clear()
	for cubelet: MeshInstance3D in cubelets:
		var pos: Vector3 = cubelet.transform.origin / TOTAL_SIZE
		var coord: float = 0.0
		if axis == 0:
			coord = pos.x
		elif axis == 1:
			coord = pos.y
		elif axis == 2:
			coord = pos.z
			
		if round(coord) == float(layer):
			active_cubes.append(cubelet)

func _process(delta: float) -> void:
	if not is_turning:
		return
		
	var step: float = delta * 4.0
	turn_progress += step
	
	var angle: float = step * float(turning_direction)
	var rot_axis: Vector3 = Vector3.ZERO
	if turning_axis == 0:
		rot_axis = Vector3(1.0, 0.0, 0.0)
	elif turning_axis == 1:
		rot_axis = Vector3(0.0, 1.0, 0.0)
	elif turning_axis == 2:
		rot_axis = Vector3(0.0, 0.0, 1.0)
		
	for cubelet: MeshInstance3D in active_cubes:
		var current_transform: Transform3D = cubelet.transform
		var pivot: Vector3 = Vector3.ZERO
		var offset: Vector3 = current_transform.origin - pivot
		offset = offset.rotated(rot_axis, angle)
		current_transform.origin = pivot + offset
		current_transform = current_transform.rotated_local(rot_axis, angle)
		cubelet.transform = current_transform
		
	if turn_progress >= turn_target:
		is_turning = false
		snap_cubelets()

func snap_cubelets() -> void:
	for cubelet: MeshInstance3D in cubelets:
		var pos: Vector3 = cubelet.transform.origin / TOTAL_SIZE
		pos.x = round(pos.x)
		pos.y = round(pos.y)
		pos.z = round(pos.z)
		cubelet.transform.origin = pos * TOTAL_SIZE
		
		var basis: Basis = cubelet.transform.basis
		for i: int in range(3):
			basis[i] = basis[i].normalized()
		cubelet.transform.basis = basis.orthonormalized()
