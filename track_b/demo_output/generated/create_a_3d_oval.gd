extends Node3D

const SEGMENTS_U: int = 32
const SEGMENTS_V: int = 16
const RADIUS_X: float = 2.0
const RADIUS_Y: float = 1.0
const RADIUS_Z: float = 1.5

func _ready() -> void:
	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	var array_mesh: ArrayMesh = _create_oval_mesh()
	mesh_instance.mesh = array_mesh
	
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(0.1, 0.5, 0.8)
	material.roughness = 0.2
	material.metallic = 0.4
	mesh_instance.material_override = material
	
	add_child(mesh_instance)
	
	var light: DirectionalLight3D = DirectionalLight3D.new()
	light.transform.origin = Vector3(5.0, 5.0, 5.0)
	light.look_at(Vector3.ZERO, Vector3.UP)
	add_child(light)
	
	var camera: Camera3D = Camera3D.new()
	camera.transform.origin = Vector3(0.0, 2.0, 5.0)
	camera.look_at(Vector3.ZERO, Vector3.UP)
	add_child(camera)

func _create_oval_mesh() -> ArrayMesh:
	var surface_tool: SurfaceTool = SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	
	var u: int = 0
	var v: int = 0
	while v <= SEGMENTS_V:
		var theta: float = float(v) * PI / float(SEGMENTS_V)
		var sin_theta: float = sin(theta)
		var cos_theta: float = cos(theta)
		
		u = 0
		while u <= SEGMENTS_U:
			var phi: float = float(u) * TAU / float(SEGMENTS_U)
			var sin_phi: float = sin(phi)
			var cos_phi: float = cos(phi)
			
			var x: float = RADIUS_X * sin_theta * cos_phi
			var y: float = RADIUS_Y * cos_theta
			var z: float = RADIUS_Z * sin_theta * sin_phi
			
			var vertex: Vector3 = Vector3(x, y, z)
			var normal: Vector3 = Vector3(x / (RADIUS_X * RADIUS_X), y / (RADIUS_Y * RADIUS_Y), z / (RADIUS_Z * RADIUS_Z)).normalized()
			var uv: Vector2 = Vector2(float(u) / float(SEGMENTS_U), float(v) / float(SEGMENTS_V))
			
			surface_tool.set_normal(normal)
			surface_tool.set_uv(uv)
			surface_tool.add_vertex(vertex)
			
			u += 1
		v += 1
		
	v = 0
	while v < SEGMENTS_V:
		u = 0
		while u < SEGMENTS_U:
			var row1: int = SEGMENTS_U + 1
			var current: int = v * row1 + u
			var next_u: int = current + 1
			var down: int = (v + 1) * row1 + u
			var next_down: int = down + 1
			
			surface_tool.add_index(current)
			surface_tool.add_index(down)
			surface_tool.add_index(next_u)
			
			surface_tool.add_index(next_u)
			surface_tool.add_index(down)
			surface_tool.add_index(next_down)
			
			u += 1
		v += 1
		
	return surface_tool.commit()
