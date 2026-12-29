# Godot 4.7 — 2D Arcade & Action Quality Rules

- **Strict Z-Order Layers:** Create explicit `Node2D` layer nodes (`sky`, `bg`, `gameplay`, `ground`, `player`) with ascending `z_index` (0, 1, 2, 3, 4, 5). Never let spawned obstacles draw over the ground, player, or UI.
- **HUD Isolation:** Place ALL score labels, control hints, start screens, and game-over overlays inside a dedicated `CanvasLayer`.
- **Visual Depth & Contrast:** Use multi-band sky gradients or layered backgrounds, subtle scrolling parallax (clouds/hills/stripes), highlight/shadow strips on obstacles, and clear figure-ground contrast.
- **Game Feel & Pacing:** Give the player immediate action (first obstacle arrives within ~1.5–2s), smooth rotation/tilt/squash feedback tied to velocity, forgiving hitboxes (slightly smaller than visuals), and a gentle death animation (tumble/fall/flash).
- **Clear States & Instant Restart:** Always include Start overlay → Active gameplay → Score & Best Score HUD (large, bold, dark-outlined Labels) → Game Over overlay → instant `R` or `Space` restart that cleanly resets timers, velocity, score, and frees old obstacles.
