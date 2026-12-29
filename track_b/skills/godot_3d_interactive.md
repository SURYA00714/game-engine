# Godot 4.7 — 3D Interactive Scene Quality Rules

- **Two-Phase Build Rule (Skeleton First → Enhance):** Build clean, working GDScript gameplay first (controls, physics, collisions, HUD, restart), keeping visual helpers isolated in `_setup_player()`, `_setup_world()`, and `_spawn_*()`. Once the skeleton runs error-free, enhance visuals with `const ProcKit: GDScript = preload("res://proc_kit.gd")` and `res://shaders/*.gdshader` instead of rewriting gameplay logic.
- **Use `APGEProcKit` (`preload("res://proc_kit.gd")`) for visuals:** Prefer `ProcKit.build_hover_craft()`, `build_laser_barrier()`, `build_energy_orb()`, `build_city_tower()`, `build_synthwave_sun()`, `make_emissive_mat()`, `make_shader_mat()`, and `make_part()` instead of stacking plain flat boxes.
- **Reusable MIT Shaders (`res://shaders/`, zero texture lookups, Radeon 610M friendly):**
  - `res://shaders/neon_grid.gdshader` (`base_color`, `line_color`, `cross_color`, `grid_scale`, `line_width`, `scroll_speed`, `glow_energy`)
  - `res://shaders/fresnel_rim.gdshader` (`base_color`, `rim_color`, `rim_power`, `rim_intensity`, `roughness_val`, `metallic_val`)
  - `res://shaders/energy_orb.gdshader` (`core_color`, `edge_color`, `pulse_speed`, `intensity`)
  - `res://shaders/synthwave_sun.gdshader` (`top_color`, `bottom_color`, `band_count`, `scroll_speed`)
- **Safe Scene-Tree Ordering:** NEVER read or call `global_position`, `global_transform`, or `look_at()` on a node before it has been added with `add_child()`. Use local `position` / `transform.origin` before `add_child()`.
- **Multi-Colored Faces Rule:** `BoxMesh` has ONLY 1 surface (`surface 0`), NOT 6. Never call `set_surface_override_material(1..5)` on a `BoxMesh`; build multi-colored cubes (e.g., Rubik's cube) from 6 small child sticker `MeshInstance3D` nodes.
- **Readable Framing & Lighting:** Frame the object clearly from a 3/4 view with good key + ambient contrast, scrolling road/grid lines for speed sensation, and distinct albedo/emission colors. Do NOT duplicate root `Camera3D` / `DirectionalLight3D` if the wrapper scene already provides them, unless replacing with a custom chase/orbit camera.
- **Interactive Camera:** For 3D showcase/puzzle objects, support smooth mouse-drag orbit rotation so the user can inspect all sides cleanly.
- **Low-End Defaults:** Keep triangle counts modest, avoid heavy SSAO/SSR/Volumetric Fog, and keep `shadow_enabled = false` on all helper lights.
