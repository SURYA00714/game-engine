extends RefCounted
class_name APGEProcKit
# Reusable, low-end-optimized procedural 3D art kit for Godot 4.7 (60 FPS on Radeon 610M).
# Strict explicit typing (godot-gdscript-patterns): no `:=`, tabs only, BoxMesh = 1 surface.

static func make_emissive_mat(albedo: Color, emission: Color, energy: float, rough: float = 0.35, metal: float = 0.25) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = rough
	mat.metallic = metal
	if energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emission
		mat.emission_energy_multiplier = energy
	return mat

static func make_part(mesh: Mesh, mat: Material, pos: Vector3, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

static func make_shader_mat(shader_path: String, params: Dictionary, fallback: Material) -> Material:
	if not ResourceLoader.exists(shader_path):
		return fallback
	var sh: Shader = load(shader_path) as Shader
	if sh == null:
		return fallback
	var smat: ShaderMaterial = ShaderMaterial.new()
	smat.shader = sh
	for key: String in params.keys():
		smat.set_shader_parameter(key, params[key])
	return smat

static func build_hover_craft() -> Node3D:
	var root: Node3D = Node3D.new()
	var hull_fallback: StandardMaterial3D = make_emissive_mat(Color(0.11, 0.13, 0.19), Color.BLACK, 0.0, 0.28, 0.72)
	var hull_mat: Material = make_shader_mat(
		"res://shaders/fresnel_rim.gdshader",
		{
			"base_color": Color(0.09, 0.11, 0.18),
			"rim_color": Color(0.0, 0.9, 1.0),
			"rim_power": 2.4,
			"rim_intensity": 2.0,
		},
		hull_fallback
	)
	var trim_mat: StandardMaterial3D = make_emissive_mat(Color(0.0, 0.85, 1.0), Color(0.0, 0.88, 1.0), 2.4, 0.2, 0.1)
	var accent_mat: StandardMaterial3D = make_emissive_mat(Color(1.0, 0.12, 0.58), Color(1.0, 0.12, 0.58), 2.2, 0.2, 0.1)
	var canopy_mat: StandardMaterial3D = make_emissive_mat(Color(0.06, 0.18, 0.28), Color(0.0, 0.55, 0.9), 0.75, 0.08, 0.9)
	var flame_mat: StandardMaterial3D = make_emissive_mat(Color(0.45, 0.98, 1.0), Color(0.25, 0.95, 1.0), 4.0, 0.1, 0.0)

	# Sleek central fuselage
	var fuselage: BoxMesh = BoxMesh.new()
	fuselage.size = Vector3(0.86, 0.30, 1.85)
	root.add_child(make_part(fuselage, hull_mat, Vector3(0.0, 0.0, 0.0)))

	# Tapered wedge nose
	var nose: PrismMesh = PrismMesh.new()
	nose.size = Vector3(0.84, 0.95, 0.28)
	root.add_child(make_part(nose, hull_mat, Vector3(0.0, -0.02, -1.35), Vector3(-90.0, 0.0, 0.0)))

	# Cockpit canopy
	var canopy: BoxMesh = BoxMesh.new()
	canopy.size = Vector3(0.56, 0.22, 0.92)
	root.add_child(make_part(canopy, canopy_mat, Vector3(0.0, 0.22, -0.18), Vector3(12.0, 0.0, 0.0)))

	# Spine neon stripe
	var spine: BoxMesh = BoxMesh.new()
	spine.size = Vector3(0.10, 0.05, 1.35)
	root.add_child(make_part(spine, accent_mat, Vector3(0.0, 0.18, 0.42)))

	# Swept-back side wings with cyan leading trim
	var wing: BoxMesh = BoxMesh.new()
	wing.size = Vector3(0.95, 0.07, 0.68)
	root.add_child(make_part(wing, hull_mat, Vector3(-0.82, -0.05, 0.28), Vector3(0.0, -22.0, -6.0)))
	root.add_child(make_part(wing, hull_mat, Vector3(0.82, -0.05, 0.28), Vector3(0.0, 22.0, 6.0)))

	var wing_edge: BoxMesh = BoxMesh.new()
	wing_edge.size = Vector3(0.98, 0.05, 0.08)
	root.add_child(make_part(wing_edge, trim_mat, Vector3(-0.84, -0.03, -0.02), Vector3(0.0, -22.0, -6.0)))
	root.add_child(make_part(wing_edge, trim_mat, Vector3(0.84, -0.03, -0.02), Vector3(0.0, 22.0, 6.0)))

	# Tail stabilizer fins
	var fin: BoxMesh = BoxMesh.new()
	fin.size = Vector3(0.06, 0.36, 0.46)
	root.add_child(make_part(fin, accent_mat, Vector3(-0.46, 0.22, 0.78), Vector3(-16.0, 0.0, 14.0)))
	root.add_child(make_part(fin, accent_mat, Vector3(0.46, 0.22, 0.78), Vector3(-16.0, 0.0, -14.0)))

	# Twin cylindrical thrusters + glowing flame cones
	var eng: CylinderMesh = CylinderMesh.new()
	eng.top_radius = 0.14
	eng.bottom_radius = 0.18
	eng.height = 0.50
	eng.radial_segments = 10
	root.add_child(make_part(eng, hull_mat, Vector3(-0.28, -0.02, 1.02), Vector3(90.0, 0.0, 0.0)))
	root.add_child(make_part(eng, hull_mat, Vector3(0.28, -0.02, 1.02), Vector3(90.0, 0.0, 0.0)))

	var flame: CylinderMesh = CylinderMesh.new()
	flame.top_radius = 0.02
	flame.bottom_radius = 0.13
	flame.height = 0.55
	flame.radial_segments = 8
	var fl: MeshInstance3D = make_part(flame, flame_mat, Vector3(-0.28, -0.02, 1.48), Vector3(90.0, 0.0, 0.0))
	fl.name = "FlameL"
	var fr: MeshInstance3D = make_part(flame, flame_mat, Vector3(0.28, -0.02, 1.48), Vector3(90.0, 0.0, 0.0))
	fr.name = "FlameR"
	root.add_child(fl)
	root.add_child(fr)

	# Soft cyan hover underglow
	var glow: OmniLight3D = OmniLight3D.new()
	glow.position = Vector3(0.0, -0.25, 0.2)
	glow.light_color = Color(0.0, 0.9, 1.0)
	glow.light_energy = 2.0
	glow.omni_range = 4.5
	glow.shadow_enabled = false
	root.add_child(glow)
	return root

static func build_laser_barrier() -> Node3D:
	var root: Node3D = Node3D.new()
	var frame_mat: StandardMaterial3D = make_emissive_mat(Color(0.14, 0.14, 0.18), Color.BLACK, 0.0, 0.5, 0.65)
	var laser_mat: StandardMaterial3D = make_emissive_mat(Color(1.0, 0.12, 0.18), Color(1.0, 0.08, 0.20), 3.8, 0.15, 0.0)

	var post: BoxMesh = BoxMesh.new()
	post.size = Vector3(0.22, 1.45, 0.26)
	root.add_child(make_part(post, frame_mat, Vector3(-0.84, 0.72, 0.0)))
	root.add_child(make_part(post, frame_mat, Vector3(0.84, 0.72, 0.0)))

	var bar: BoxMesh = BoxMesh.new()
	bar.size = Vector3(1.56, 0.13, 0.10)
	root.add_child(make_part(bar, laser_mat, Vector3(0.0, 0.45, 0.0)))
	root.add_child(make_part(bar, laser_mat, Vector3(0.0, 0.85, 0.0)))
	root.add_child(make_part(bar, laser_mat, Vector3(0.0, 1.25, 0.0)))
	return root

static func build_energy_orb() -> Node3D:
	var root: Node3D = Node3D.new()
	var core_fallback: StandardMaterial3D = make_emissive_mat(Color(1.0, 0.86, 0.18), Color(1.0, 0.78, 0.08), 3.5, 0.1, 0.3)
	var core_mat: Material = make_shader_mat(
		"res://shaders/energy_orb.gdshader",
		{
			"core_color": Color(1.0, 0.86, 0.15),
			"edge_color": Color(0.15, 0.95, 1.0),
			"pulse_speed": 5.0,
			"intensity": 2.2,
		},
		core_fallback
	)
	var ring_mat: StandardMaterial3D = make_emissive_mat(Color(0.2, 0.95, 1.0), Color(0.1, 0.9, 1.0), 2.5, 0.15, 0.2)

	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = 0.34
	sphere.height = 0.68
	sphere.radial_segments = 12
	sphere.rings = 8
	root.add_child(make_part(sphere, core_mat, Vector3.ZERO))

	var ring: TorusMesh = TorusMesh.new()
	ring.inner_radius = 0.44
	ring.outer_radius = 0.54
	ring.rings = 16
	ring.ring_segments = 8
	root.add_child(make_part(ring, ring_mat, Vector3.ZERO, Vector3(58.0, 0.0, 22.0)))
	return root

static func build_city_tower(width: float, height: float, depth: float, win_color: Color) -> Node3D:
	var root: Node3D = Node3D.new()
	var body_mat: StandardMaterial3D = make_emissive_mat(Color(0.05, 0.04, 0.10), Color.BLACK, 0.0, 0.7, 0.3)
	var win_mat: StandardMaterial3D = make_emissive_mat(win_color, win_color, 1.6, 0.2, 0.0)

	var body: BoxMesh = BoxMesh.new()
	body.size = Vector3(width, height, depth)
	root.add_child(make_part(body, body_mat, Vector3(0.0, height * 0.5, 0.0)))

	var strip: BoxMesh = BoxMesh.new()
	strip.size = Vector3(width * 1.02, 0.28, depth * 1.02)
	var bands: int = mini(5, maxi(2, int(height / 5.5)))
	for i: int in range(bands):
		var wy: float = 2.8 + float(i) * (height - 3.6) / float(bands)
		root.add_child(make_part(strip, win_mat, Vector3(0.0, wy, 0.0)))
	return root

static func build_synthwave_sun() -> Node3D:
	var root: Node3D = Node3D.new()
	var sun_fallback: StandardMaterial3D = make_emissive_mat(Color(1.0, 0.35, 0.55), Color(1.0, 0.28, 0.48), 2.0, 0.5, 0.0)
	var sun_mat: Material = make_shader_mat(
		"res://shaders/synthwave_sun.gdshader",
		{
			"top_color": Color(1.0, 0.84, 0.20),
			"bottom_color": Color(1.0, 0.12, 0.48),
			"band_count": 7.0,
		},
		sun_fallback
	)
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(46.0, 46.0)
	root.add_child(make_part(quad, sun_mat, Vector3(0.0, 15.0, -108.0)))
	return root

static func build_stylized_character(primary: Color = Color(0.18, 0.55, 0.95), accent: Color = Color(0.0, 0.92, 1.0)) -> Node3D:
	var root: Node3D = Node3D.new()
	var body_fallback: StandardMaterial3D = make_emissive_mat(primary, Color.BLACK, 0.0, 0.35, 0.2)
	var body_mat: Material = make_shader_mat(
		"res://shaders/fresnel_rim.gdshader",
		{"base_color": primary, "rim_color": accent, "rim_power": 2.6, "rim_intensity": 1.6, "metallic_val": 0.25},
		body_fallback
	)
	var skin_mat: StandardMaterial3D = make_emissive_mat(Color(0.95, 0.78, 0.65), Color.BLACK, 0.0, 0.55, 0.0)
	var visor_mat: StandardMaterial3D = make_emissive_mat(accent, accent, 2.2, 0.15, 0.2)
	var dark_mat: StandardMaterial3D = make_emissive_mat(Color(0.12, 0.14, 0.18), Color.BLACK, 0.0, 0.6, 0.2)

	var torso: CapsuleMesh = CapsuleMesh.new()
	torso.radius = 0.28
	torso.height = 0.78
	torso.radial_segments = 10
	root.add_child(make_part(torso, body_mat, Vector3(0.0, 0.78, 0.0)))

	var head: SphereMesh = SphereMesh.new()
	head.radius = 0.24
	head.height = 0.48
	head.radial_segments = 12
	head.rings = 8
	root.add_child(make_part(head, skin_mat, Vector3(0.0, 1.38, 0.0)))

	var visor: BoxMesh = BoxMesh.new()
	visor.size = Vector3(0.34, 0.11, 0.14)
	root.add_child(make_part(visor, visor_mat, Vector3(0.0, 1.40, -0.19)))

	var arm: CapsuleMesh = CapsuleMesh.new()
	arm.radius = 0.09
	arm.height = 0.52
	arm.radial_segments = 8
	root.add_child(make_part(arm, body_mat, Vector3(-0.38, 0.80, 0.0), Vector3(0.0, 0.0, 12.0)))
	root.add_child(make_part(arm, body_mat, Vector3(0.38, 0.80, 0.0), Vector3(0.0, 0.0, -12.0)))

	var leg: CapsuleMesh = CapsuleMesh.new()
	leg.radius = 0.11
	leg.height = 0.46
	leg.radial_segments = 8
	root.add_child(make_part(leg, dark_mat, Vector3(-0.14, 0.26, 0.0)))
	root.add_child(make_part(leg, dark_mat, Vector3(0.14, 0.26, 0.0)))
	return root

static func build_lowpoly_tree(scale_val: float = 1.0) -> Node3D:
	var root: Node3D = Node3D.new()
	var trunk_mat: StandardMaterial3D = make_emissive_mat(Color(0.38, 0.24, 0.12), Color.BLACK, 0.0, 0.85, 0.0)
	var leaf_mat1: StandardMaterial3D = make_emissive_mat(Color(0.14, 0.52, 0.22), Color.BLACK, 0.0, 0.75, 0.0)
	var leaf_mat2: StandardMaterial3D = make_emissive_mat(Color(0.20, 0.65, 0.28), Color.BLACK, 0.0, 0.75, 0.0)

	var trunk: CylinderMesh = CylinderMesh.new()
	trunk.top_radius = 0.18
	trunk.bottom_radius = 0.28
	trunk.height = 1.6
	trunk.radial_segments = 7
	root.add_child(make_part(trunk, trunk_mat, Vector3(0.0, 0.8, 0.0)))

	var cone1: CylinderMesh = CylinderMesh.new()
	cone1.top_radius = 0.05
	cone1.bottom_radius = 1.25
	cone1.height = 1.8
	cone1.radial_segments = 7
	root.add_child(make_part(cone1, leaf_mat1, Vector3(0.0, 2.2, 0.0)))

	var cone2: CylinderMesh = CylinderMesh.new()
	cone2.top_radius = 0.02
	cone2.bottom_radius = 0.90
	cone2.height = 1.4
	cone2.radial_segments = 7
	root.add_child(make_part(cone2, leaf_mat2, Vector3(0.0, 3.1, 0.0)))

	root.scale = Vector3(scale_val, scale_val, scale_val)
	return root

static func build_spinning_coin() -> Node3D:
	var root: Node3D = Node3D.new()
	var fallback: StandardMaterial3D = make_emissive_mat(Color(1.0, 0.84, 0.12), Color(1.0, 0.72, 0.05), 2.2, 0.18, 0.75)
	var coin_mat: Material = make_shader_mat(
		"res://shaders/energy_orb.gdshader",
		{"core_color": Color(1.0, 0.86, 0.15), "edge_color": Color(1.0, 0.98, 0.65), "pulse_speed": 4.5, "intensity": 1.6},
		fallback
	)
	var rim_mat: StandardMaterial3D = make_emissive_mat(Color(0.95, 0.68, 0.08), Color(0.9, 0.6, 0.0), 1.0, 0.25, 0.85)

	var disc: CylinderMesh = CylinderMesh.new()
	disc.top_radius = 0.42
	disc.bottom_radius = 0.42
	disc.height = 0.10
	disc.radial_segments = 16
	root.add_child(make_part(disc, coin_mat, Vector3.ZERO, Vector3(90.0, 0.0, 0.0)))

	var ring: TorusMesh = TorusMesh.new()
	ring.inner_radius = 0.36
	ring.outer_radius = 0.45
	ring.rings = 16
	ring.ring_segments = 8
	root.add_child(make_part(ring, rim_mat, Vector3.ZERO, Vector3(90.0, 0.0, 0.0)))
	return root

static func build_goal_portal(color: Color = Color(0.15, 0.75, 1.0)) -> Node3D:
	var root: Node3D = Node3D.new()
	var ring_mat: StandardMaterial3D = make_emissive_mat(color, color, 2.8, 0.2, 0.4)
	var base_mat: StandardMaterial3D = make_emissive_mat(Color(0.14, 0.16, 0.22), Color.BLACK, 0.0, 0.5, 0.6)

	var pad: CylinderMesh = CylinderMesh.new()
	pad.top_radius = 1.6
	pad.bottom_radius = 1.8
	pad.height = 0.25
	pad.radial_segments = 16
	root.add_child(make_part(pad, base_mat, Vector3(0.0, 0.12, 0.0)))

	var arch: TorusMesh = TorusMesh.new()
	arch.inner_radius = 1.35
	arch.outer_radius = 1.60
	arch.rings = 20
	arch.ring_segments = 10
	root.add_child(make_part(arch, ring_mat, Vector3(0.0, 1.65, 0.0), Vector3(90.0, 0.0, 0.0)))

	var beacon: CylinderMesh = CylinderMesh.new()
	beacon.top_radius = 0.08
	beacon.bottom_radius = 0.22
	beacon.height = 6.0
	beacon.radial_segments = 10
	root.add_child(make_part(beacon, ring_mat, Vector3(0.0, 3.0, 0.0)))
	return root

static func build_floating_island(size: Vector3, top_color: Color = Color(0.22, 0.62, 0.28), rock_color: Color = Color(0.36, 0.28, 0.22)) -> Node3D:
	var root: Node3D = Node3D.new()
	var grass_mat: StandardMaterial3D = make_emissive_mat(top_color, Color.BLACK, 0.0, 0.8, 0.0)
	var rock_mat: StandardMaterial3D = make_emissive_mat(rock_color, Color.BLACK, 0.0, 0.9, 0.0)

	var top_box: BoxMesh = BoxMesh.new()
	top_box.size = Vector3(size.x, 0.45, size.z)
	root.add_child(make_part(top_box, grass_mat, Vector3(0.0, -0.225, 0.0)))

	var rock_base: BoxMesh = BoxMesh.new()
	rock_base.size = Vector3(size.x * 0.92, size.y, size.z * 0.92)
	root.add_child(make_part(rock_base, rock_mat, Vector3(0.0, -0.45 - size.y * 0.5, 0.0)))

	var spire: CylinderMesh = CylinderMesh.new()
	spire.top_radius = minf(size.x, size.z) * 0.42
	spire.bottom_radius = 0.4
	spire.height = size.y * 1.4
	spire.radial_segments = 8
	root.add_child(make_part(spire, rock_mat, Vector3(0.0, -0.45 - size.y - size.y * 0.7, 0.0)))
	return root
