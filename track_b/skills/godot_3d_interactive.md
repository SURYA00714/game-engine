# Godot 4.7 — 3D Interactive Scene Quality Rules

- **Use `APGEProcKit` (`res://proc_kit.gd`) for polished procedural visuals:** Prefer `APGEProcKit.build_hover_craft()`, `build_laser_barrier()`, `build_energy_orb()`, `build_city_tower()`, `build_synthwave_sun()`, `make_emissive_mat()`, and `make_part()` instead of stacking plain flat boxes.
- **Safe Scene-Tree Ordering:** NEVER read or call `global_position`, `global_transform`, or `look_at()` on a node before it has been added with `add_child()`. Use local `position` / `transform.origin` before `add_child()`.
- **Multi-Colored Faces Rule:** `BoxMesh` has ONLY 1 surface (`surface 0`), NOT 6. Never call `set_surface_override_material(1..5)` on a `BoxMesh`; build multi-colored cubes (e.g., Rubik's cube) from 6 small child sticker `MeshInstance3D` nodes.
- **Readable Framing & Lighting:** Frame the object clearly from a 3/4 view with good key + ambient contrast, scrolling road/grid lines for speed sensation, and distinct albedo/emission colors. Do NOT duplicate root `Camera3D` / `DirectionalLight3D` if the wrapper scene already provides them, unless replacing with a custom chase/orbit camera.
- **Interactive Camera:** For 3D showcase/puzzle objects, support smooth mouse-drag orbit rotation so the user can inspect all sides cleanly.
- **Low-End Defaults:** Keep triangle counts modest, avoid heavy SSAO/SSR/Volumetric Fog, and keep `shadow_enabled = false` on all helper lights.
