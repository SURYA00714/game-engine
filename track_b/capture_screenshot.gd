extends SceneTree
# Real GPU screenshot capture for Track B generated scenes (Godot 4.7.2).
# Run with:
#   godot4 --path track_b/demo_output --script ../capture_screenshot.gd -- res://scene.tscn /abs/out.png

var _frames: int = 0
var _out_path: String = ""
var _scene_inst: Node = null

func _init() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr('{"screenshot_saved":false,"error":"usage: -- <res://scene.tscn> <output.png>"}')
		quit(2)
		return
	var scene_path: String = args[0]
	_out_path = args[1]

	var packed: PackedScene = load(scene_path) as PackedScene
	if packed == null:
		printerr('{"screenshot_saved":false,"error":"failed to load scene"}')
		quit(1)
		return
	_scene_inst = packed.instantiate()
	if _scene_inst == null:
		printerr('{"screenshot_saved":false,"error":"failed to instantiate scene"}')
		quit(1)
		return
	root.add_child(_scene_inst)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 6:
		return false
	var tex: ViewportTexture = root.get_texture()
	if tex == null:
		printerr('{"screenshot_saved":false,"error":"viewport texture unavailable"}')
		quit(1)
		return true
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
		printerr('{"screenshot_saved":false,"error":"captured image empty"}')
		quit(1)
		return true
	var err: Error = img.save_png(_out_path)
	if err != OK:
		printerr('{"screenshot_saved":false,"error":"save_png failed","code":%d}' % err)
		quit(1)
		return true
	print(JSON.stringify({
		"screenshot_saved": true,
		"path": _out_path,
		"width": img.get_width(),
		"height": img.get_height(),
	}))
	quit(0)
	return true
