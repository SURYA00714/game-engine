# Game Design Director — Default Quality Standard (Antigravity Game Dev)

Even if the user gives a short prompt (e.g., "make a 3d coin collector"), ALWAYS deliver a complete, responsive, visually readable game:

1. **Camera Rig (Critical):**
   - If the script creates a `Camera3D`, ALWAYS set `camera.current = true`.
   - For 3rd-person 3D games: attach `Camera3D` behind and above the player (`Vector3(0.0, 4.2, 7.5)`, tilted down `-22°` toward `player.position + Vector3(0.0, 1.2, 0.0)`) on a follow `camera_pivot` that smoothly `lerp`s to `player.position` every frame (`delta * 8.0`).
   - Support optional mouse-drag or Q/E yaw orbit if helpful, NEVER lock the camera at world `(0,0,0)` while the player runs away.

2. **Reachability & Item Placement Math:**
   - Every collectible (e.g., all 10 coins) MUST be placed above valid ground/platform surfaces (`surface_top_y + 0.85`), strictly inside playable island/platform bounds, and within jump reach (`JUMP_VELOCITY^2 / (2 * GRAVITY) > max_step_height`).
   - Never hide coins inside solid meshes or below `y = 0` ground. Make coins spin (`rotate_y`) and bob gently so they stand out.

3. **3D Art & Environment (`preload("res://proc_kit.gd")`):**
   - Use `ProcKit.build_stylized_character()`, `build_lowpoly_tree()`, `build_spinning_coin()`, `build_goal_portal()`, `build_floating_island()`, `build_hover_craft()`, `build_laser_barrier()`, `build_energy_orb()`, `build_city_tower()`, `build_synthwave_sun()`.
   - Add `ProceduralSkyMaterial` in `Sky` on `WorldEnvironment` (bright sky zenith/horizon, not pitch-black void unless space/cyberpunk) + `DirectionalLight3D` (`shadow_enabled = false`).

4. **Complete Game Loop & Crisp HUD (`CanvasLayer`):**
   - Top-left HUD: clear objective counter (`Coins: 0 / 10`), timer, and compact control hint.
   - Start overlay, Pause (`P` or `Esc`), Victory & Game Over screens, and instant `R` / button Restart that resets player position, velocity, all coins, timer, and score cleanly.
