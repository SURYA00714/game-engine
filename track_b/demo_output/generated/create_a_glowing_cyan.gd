extends Node3D

const ROTATION_SPEED: float = 1.0
const FLOAT_SPEED: float = 2.0
const FLOAT_AMPLITUDE: float = 0.5

var mesh_instance: MeshInstance3D = null
var time_passed: float = 0.0
var initial_position_y: float = 0.0

func _ready() -> void:
	mesh_instance = MeshInstance3D.new()
	var crystal_mesh: ArrayMesh = _create_crystal_mesh()
	mesh_instance.mesh = crystal_mesh
	
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(0.0, 0.8, 1.0, 1.0)
	material.emission_enabled = true
	material.emission = Color(0.0, 1.0, 1.0, 1.0)
	material.emission_energy_multiplier = 2.0
	material.roughness = 0.1
	material.metallic = 0.2
	
	mesh_instance.material_override = material
	add_child(mesh_instance)
	
	initial_position_y = global_transform.origin.y

func _process(delta: float) -> void:
	time_passed += delta
	
	var current_rotation: Vector3 = rotation
	current_rotation.y += ROTATION_SPEED * delta
	current_rotation.x = sin(time_passed * 0.5) * 0.2
	rotation = current_rotation
	
	var current_position: Vector3 = global_transform.origin
	current_position.y = initial_position_y + sin(time_passed * FLOAT_SPEED) * FLOAT_AMPLITUDE
	global_transform.origin = current_position

func _create_crystal_mesh() -> ArrayMesh:
	var surface_tool: SurfaceTool = SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	
	var top_tip: Vector3 = Vector3(0.0, 1.5, 0.0)
	var bottom_tip: Vector3 = Vector3(0.0, -1.5, 0.0)
	
	var ring_points: Array[Vector3] = [
		Vector3(1.0, 0.5, 0.0),
		Vector3(0.0, 0.5, 1.0),
		Vector3(-1.0, 0.5, 0.0),
		Vector3(0.0, 0.5, -1.0)
	]
	
	var lower_ring_points: Array[Vector3] = [
		Vector3(1.0, -0.5, 0.0),
		Vector3(0.0, -0.5, 1.0),
		Vector3(-1.0, -0.5, 0.0),
		Vector3(0.0, -0.5, -1.0)
	]
	
	var point_count: int = ring_points.size()
	
	for i: int in range(point_count):
		var next_index: int = (i + 1) % point_count
		
		surface_tool.add_vertex(top_tip)
		surface_tool.add_vertex(ring_points[next_index])
		surface_tool.add_vertex(ring_points[i])
		
		surface_tool.add_vertex(ring_points[i])
		surface_tool.add_vertex(ring_points[next_index])
		surface_tool.add_vertex(lower_ring_points[next_index])
		
		surface_tool.add_vertex(ring_points[i])
		surface_tool.add_vertex(lower_ring_points[next_index])
		surface_tool.add_vertex(lower_ring_points[i])
		
		surface_tool.add_vertex(bottom_tip)
		surface_tool.add_vertex(lower_ring_points[i])
		surface_tool.add_vertex(lower_ring_points[next_index])
		
	surface_tool.generate_normals()
	var generated_mesh: ArrayMesh = surface_tool.commit()
	return generated_mesh
