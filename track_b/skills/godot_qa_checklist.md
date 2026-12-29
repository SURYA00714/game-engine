# Godot 4.7 — Mandatory QA & Typing Checklist

- **Explicit Static Typing (godot-gdscript-patterns):** NO `:=` inferred assignment anywhere. Declare explicit types on every `var`, `const`, parameter, and function return (`-> void`, `-> float`, etc.).
- **Indentation:** Use TAB indentation only. Never mix spaces and tabs.
- **Constructors & Arrays:** Always call `.new()` when instantiating nodes/resources (`ColorRect.new()`, `Label.new()`). Always use typed array literals (`var items: Array[Node2D] = []`), never `= Array()`.
- **Controls & Input:** Check `event.physical_keycode` (`KEY_SPACE`, `KEY_UP`, `KEY_DOWN`, `KEY_LEFT`, `KEY_RIGHT`, `KEY_W`, `KEY_A`, `KEY_S`, `KEY_D`, `KEY_R`) and display a concise control hint right in the HUD.
- **Zero Dead States:** No invisible/off-screen spawns, no unrecoverable game-over freeze (always allow restart), no unused/uncalled logic, and zero forbidden APIs (`OS.execute`, `HTTPRequest`, `DirAccess`, `FileAccess`, `Expression`, `ClassDB`).
- **Output Format:** Output ONLY raw GDScript starting with `extends Node2D` or `extends Node3D` (no markdown prose, no JSON).
