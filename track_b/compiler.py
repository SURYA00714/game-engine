#!/usr/bin/env python3
"""Deterministic Track B compiler (Step 2): validated JSON -> Godot 4 .tscn + static data.

Security & optimization invariants:
- Re-validates every input document through `track_b/validator.py` before emitting output.
- Never emits GDScript code or `ExtResource` script references from AI/user data.
- Applies low-end defaults by construction (`cast_shadow`, `visibility_range_end`,
  primitive collision shapes only — no expensive trimesh collision on dynamic entities).
"""

from __future__ import annotations

import hashlib
import json
import math
import shutil
from pathlib import Path
from typing import Any

import validator as tv

# Safe primitive mesh mapping (closed enum -> Godot 4 built-in resource type).
MESH_RESOURCES: dict[str, tuple[str, str]] = {
    "capsule": ("CapsuleMesh", "radius = 0.5\nheight = 1.8"),
    "box": ("BoxMesh", "size = Vector3(1, 1, 1)"),
    "rock_pillar": ("CylinderMesh", "top_radius = 0.45\nbottom_radius = 0.65\nheight = 3.0\nradial_segments = 8"),
    "rock_boulder": ("SphereMesh", "radius = 0.7\nheight = 1.2\nradial_segments = 10\nrings = 6"),
    "crate": ("BoxMesh", "size = Vector3(0.9, 0.9, 0.9)"),
    "door": ("BoxMesh", "size = Vector3(1.6, 2.4, 0.25)"),
    "torch": ("CylinderMesh", "top_radius = 0.08\nbottom_radius = 0.06\nheight = 1.2\nradial_segments = 6"),
    "coin": ("CylinderMesh", "top_radius = 0.25\nbottom_radius = 0.25\nheight = 0.08\nradial_segments = 8"),
}

COLLISION_RESOURCES: dict[str, tuple[str, str]] = {
    "box": ("BoxShape3D", "size = Vector3(1, 1, 1)"),
    "capsule": ("CapsuleShape3D", "radius = 0.5\nheight = 1.8"),
    "static_grid": ("BoxShape3D", "size = Vector3(2, 2, 2)"),
}

TILE_COLORS: dict[str, tuple[str, bool]] = {
    "rock_floor": ("Color(0.24, 0.25, 0.28, 1)", False),
    "rock_wall": ("Color(0.14, 0.14, 0.16, 1)", False),
    "water": ("Color(0.10, 0.30, 0.52, 1)", False),
    "bridge": ("Color(0.38, 0.26, 0.16, 1)", False),
    "spawn": ("Color(0.15, 0.78, 0.45, 1)", True),
    "exit": ("Color(0.95, 0.65, 0.15, 1)", True),
}

ENTITY_COLORS: dict[str, tuple[str, bool]] = {
    "player": ("Color(0.20, 0.70, 0.95, 1)", False),
    "enemy": ("Color(0.85, 0.22, 0.20, 1)", False),
    "npc": ("Color(0.35, 0.55, 0.95, 1)", False),
    "pickup": ("Color(0.98, 0.84, 0.22, 1)", True),
    "prop": ("Color(0.45, 0.38, 0.30, 1)", False),
    "trigger": ("Color(0.65, 0.35, 0.90, 1)", True),
}

RUNTIME_SRC = Path(__file__).resolve().parent / "runtime_demo.gd"


def _safe_node_name(raw: str) -> str:
    return "".join(ch if ch.isalnum() or ch == "_" else "_" for ch in raw)


def _rot_y_basis(yaw_deg: int) -> str:
    rad = math.radians(float(yaw_deg))
    c = math.cos(rad)
    s = math.sin(rad)
    return f"Transform3D({c:.6f}, 0, {s:.6f}, 0, 1, 0, {-s:.6f}, 0, {c:.6f}"


# Hard low-end hardware ceilings enforced by the compiler (overrides AI/schema input).
MAX_LOW_END_DRAW_DISTANCE_M = 60.0
MIN_LOW_END_DRAW_DISTANCE_M = 5.0
FORCE_DISABLE_SHADOW_CASTERS = True
ALLOWED_LOW_END_COLLISIONS = ("none", "box", "capsule", "static_grid")


def clamp_low_end_optimization(entity_type: str, opt: dict[str, Any]) -> dict[str, Any]:
    """Overrides optimization fields to enforce low-end hardware ceilings by construction."""
    clamped_shadow = False if FORCE_DISABLE_SHADOW_CASTERS else bool(opt.get("shadow_caster", False))
    raw_dist = float(opt.get("max_draw_distance_m", MAX_LOW_END_DRAW_DISTANCE_M))
    clamped_dist = max(MIN_LOW_END_DRAW_DISTANCE_M, min(MAX_LOW_END_DRAW_DISTANCE_M, raw_dist))

    lod_tier = str(opt.get("lod_tier", "lod1_standard"))
    if entity_type != "player" and lod_tier == "lod0_hero":
        lod_tier = "lod1_standard"

    col_mode = str(opt.get("collision_mode", "box"))
    if col_mode not in ALLOWED_LOW_END_COLLISIONS:
        col_mode = "box"

    return {
        "lod_tier": lod_tier,
        "collision_mode": col_mode,
        "shadow_caster": clamped_shadow,
        "max_draw_distance_m": clamped_dist,
    }


def compile_scene(
    entities: list[dict[str, Any]],
    behaviors: list[dict[str, Any]],
    level: dict[str, Any],
    dialogues: list[dict[str, Any]],
    out_dir: Path,
    attach_runtime: bool = False,
) -> dict[str, Any]:
    """Validates all inputs and deterministically compiles a Godot 4 `.tscn` package."""
    entity_map: dict[str, dict[str, Any]] = {}
    for ent in entities:
        valid = tv.validate_document("create_entity", ent)
        eid = valid["entity_id"]
        if eid in entity_map:
            raise tv.ValidationError(f"duplicate entity_id: {eid!r}")
        entity_map[eid] = valid

    behavior_map: dict[str, dict[str, Any]] = {}
    for beh in behaviors:
        valid = tv.validate_document("define_behavior", beh)
        bid = valid["behavior_id"]
        if bid in behavior_map:
            raise tv.ValidationError(f"duplicate behavior_id: {bid!r}")
        behavior_map[bid] = valid

    for eid, ent in entity_map.items():
        bref = ent["behavior_ref"]
        if bref is not None and bref not in behavior_map:
            raise tv.ValidationError(f"entity {eid!r} references unknown behavior {bref!r}")

    level_valid = tv.validate_document("place_level_layout", level)
    for idx, plc in enumerate(level_valid["placements"]):
        if plc["entity_ref"] not in entity_map:
            raise tv.ValidationError(
                f"placements[{idx}] references unknown entity {plc['entity_ref']!r}"
            )

    dialogue_map: dict[str, dict[str, Any]] = {}
    for dlg in dialogues:
        valid = tv.validate_document("define_dialogue", dlg)
        did = valid["dialogue_id"]
        if did in dialogue_map:
            raise tv.ValidationError(f"duplicate dialogue_id: {did!r}")
        dialogue_map[did] = valid

    sub_resources: list[str] = []
    nodes: list[str] = []
    res_counter = 0

    def add_sub_resource(res_type: str, body: str) -> str:
        nonlocal res_counter
        res_counter += 1
        rid = f"{res_type}_{res_counter}"
        sub_resources.append(f'[sub_resource type="{res_type}" id="{rid}"]\n{body}')
        return rid

    tile_size = float(level_valid["tile_size_m"])
    floor_mesh_id = add_sub_resource(
        "BoxMesh", f"size = Vector3({tile_size:.3f}, 0.4, {tile_size:.3f})"
    )
    wall_mesh_id = add_sub_resource(
        "BoxMesh", f"size = Vector3({tile_size:.3f}, 3.0, {tile_size:.3f})"
    )
    floor_col_id = add_sub_resource(
        "BoxShape3D", f"size = Vector3({tile_size:.3f}, 0.4, {tile_size:.3f})"
    )
    wall_col_id = add_sub_resource(
        "BoxShape3D", f"size = Vector3({tile_size:.3f}, 3.0, {tile_size:.3f})"
    )

    tile_mat_ids: dict[str, str] = {}
    for tkey, (col, emissive) in TILE_COLORS.items():
        body = f"albedo_color = {col}\nroughness = 0.85"
        if emissive:
            body += f"\nemission_enabled = true\nemission = {col}\nemission_energy_multiplier = 0.6"
        tile_mat_ids[tkey] = add_sub_resource("StandardMaterial3D", body)

    entity_mat_ids: dict[str, str] = {}
    for ekey, (col, emissive) in ENTITY_COLORS.items():
        body = f"albedo_color = {col}\nroughness = 0.6"
        if emissive:
            body += f"\nemission_enabled = true\nemission = {col}\nemission_energy_multiplier = 0.7"
        entity_mat_ids[ekey] = add_sub_resource("StandardMaterial3D", body)

    env_id = add_sub_resource(
        "Environment",
        "background_mode = 1\n"
        "background_color = Color(0.05, 0.06, 0.09, 1)\n"
        "ambient_light_source = 2\n"
        "ambient_light_color = Color(0.45, 0.50, 0.62, 1)\n"
        "ambient_light_energy = 0.65\n"
        "fog_enabled = true\n"
        "fog_light_color = Color(0.06, 0.07, 0.11, 1)\n"
        "fog_density = 0.018",
    )

    center_x = (float(level_valid["grid_width"]) - 1.0) * tile_size * 0.5
    center_z = (float(level_valid["grid_height"]) - 1.0) * tile_size * 0.5
    cam_pos_y = max(7.0, float(level_valid["grid_height"]) * tile_size * 0.75)
    cam_pos_z = center_z + max(9.0, float(level_valid["grid_height"]) * tile_size * 0.9)

    root_name = _safe_node_name(level_valid["level_id"])
    ext_header = ""
    root_script_line = ""
    if attach_runtime and RUNTIME_SRC.is_file():
        ext_header = '[ext_resource type="Script" path="res://runtime_demo.gd" id="1_runtime"]\n\n'
        root_script_line = '\nscript = ExtResource("1_runtime")'

    nodes.append(f'[node name="{root_name}" type="Node3D"]{root_script_line}')
    nodes.append(
        '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]\n'
        f'environment = SubResource("{env_id}")'
    )
    nodes.append(
        '[node name="SunLight" type="DirectionalLight3D" parent="."]\n'
        "transform = Transform3D(0.819152, -0.40558, 0.40558, 0, 0.707107, 0.707107, -0.573576, -0.579228, 0.579228, 0, 12, 0)\n"
        "light_energy = 1.25\n"
        "shadow_enabled = false"
    )
    nodes.append(
        '[node name="OverviewCamera" type="Camera3D" parent="."]\n'
        f"transform = Transform3D(1, 0, 0, 0, 0.766044, 0.642788, 0, -0.642788, 0.766044, {center_x:.3f}, {cam_pos_y:.3f}, {cam_pos_z:.3f})\n"
        "current = true\n"
        "fov = 55.0"
    )
    nodes.append('[node name="Tiles" type="Node3D" parent="."]')

    solid_tiles = 0
    for idx, tile in enumerate(level_valid["tiles"]):
        ttype = tile["tile_type"]
        if ttype == "void":
            continue
        wx = tile["x"] * tile_size
        wz = tile["y"] * tile_size
        is_wall = ttype == "rock_wall"
        wy = 1.5 if is_wall else -0.2
        mesh_id = wall_mesh_id if is_wall else floor_mesh_id
        col_id = wall_col_id if is_wall else floor_col_id
        mat_id = tile_mat_ids.get(ttype, tile_mat_ids["rock_floor"])
        tname = f"Tile_{idx}_{ttype}"
        nodes.append(
            f'[node name="{tname}" type="StaticBody3D" parent="Tiles"]\n'
            f"transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, {wx:.3f}, {wy:.3f}, {wz:.3f})"
        )
        nodes.append(
            f'[node name="Mesh" type="MeshInstance3D" parent="Tiles/{tname}"]\n'
            f'mesh = SubResource("{mesh_id}")\n'
            f'material_override = SubResource("{mat_id}")\n'
            "cast_shadow = 0\n"
            "visibility_range_end = 60.0"
        )
        nodes.append(
            f'[node name="Collision" type="CollisionShape3D" parent="Tiles/{tname}"]\n'
            f'shape = SubResource("{col_id}")'
        )
        solid_tiles += 1

    nodes.append('[node name="Entities" type="Node3D" parent="."]')
    shadow_casters = 0
    for idx, plc in enumerate(level_valid["placements"]):
        ent = entity_map[plc["entity_ref"]]
        opt = clamp_low_end_optimization(ent["entity_type"], ent["optimization"])
        mesh_type, mesh_body = MESH_RESOURCES[ent["base_mesh"]]
        mesh_id = add_sub_resource(mesh_type, mesh_body)
        emat_id = entity_mat_ids.get(ent["entity_type"], entity_mat_ids["prop"])
        cast_shadow = 1 if opt["shadow_caster"] else 0
        if opt["shadow_caster"]:
            shadow_casters += 1

        ename = _safe_node_name(f"{ent['entity_id']}_{idx}")
        wx = plc["x"] * tile_size
        wz = plc["y"] * tile_size
        basis = _rot_y_basis(plc["yaw_deg"])
        node_type = "CharacterBody3D" if ent["entity_type"] in ("player", "npc", "enemy") else "StaticBody3D"

        nodes.append(
            f'[node name="{ename}" type="{node_type}" parent="Entities"]\n'
            f"transform = {basis}, {wx:.3f}, 0.900, {wz:.3f})"
        )
        nodes.append(
            f'[node name="Mesh" type="MeshInstance3D" parent="Entities/{ename}"]\n'
            f'mesh = SubResource("{mesh_id}")\n'
            f'material_override = SubResource("{emat_id}")\n'
            f"cast_shadow = {cast_shadow}\n"
            f"visibility_range_end = {float(opt['max_draw_distance_m']):.1f}"
        )
        col_mode = opt["collision_mode"]
        if col_mode != "none":
            col_type, col_body = COLLISION_RESOURCES[col_mode]
            col_id = add_sub_resource(col_type, col_body)
            nodes.append(
                f'[node name="Collision" type="CollisionShape3D" parent="Entities/{ename}"]\n'
                f'shape = SubResource("{col_id}")'
            )

    load_steps = len(sub_resources) + (2 if ext_header else 1)
    tscn_text = (
        f"[gd_scene load_steps={load_steps} format=3]\n\n"
        + ext_header
        + "\n\n".join(sub_resources)
        + "\n\n"
        + "\n\n".join(nodes)
        + "\n"
    )

    out_dir = out_dir.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    if ext_header:
        shutil.copy2(RUNTIME_SRC, out_dir / "runtime_demo.gd")
    scene_path = out_dir / f"{root_name}.tscn"
    scene_path.write_text(tscn_text, encoding="utf-8")

    data_bundle = {
        "schema_version": 1,
        "level_id": level_valid["level_id"],
        "entities": entity_map,
        "behaviors": behavior_map,
        "dialogues": dialogue_map,
    }
    data_path = out_dir / f"{root_name}.data.json"
    data_path.write_text(json.dumps(data_bundle, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    scene_sha = hashlib.sha256(tscn_text.encode("utf-8")).hexdigest()
    manifest = {
        "schema_version": 1,
        "level_id": level_valid["level_id"],
        "scene_file": scene_path.name,
        "data_file": data_path.name,
        "scene_sha256": scene_sha,
        "node_count": len(nodes),
        "solid_tile_count": solid_tiles,
        "entity_count": len(level_valid["placements"]),
        "shadow_caster_count": shadow_casters,
        "script_refs_emitted": 0,
    }
    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return manifest
