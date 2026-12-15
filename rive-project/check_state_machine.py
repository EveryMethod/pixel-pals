#!/usr/bin/env python3
"""
Static Graph & Kinematics Invariant Checker for Pixel Pals compiled Rive state machine.

Checks:
1. No unexpected 0ms cross-action / cross-layer hard cuts or premature neutral-mix truncations.
2. No on-twos frame skipping or reverse playback of asymmetric descent/ascent sequences.
3. No cross-layer default-state MeshVertex coordinate overwrite locking BaseAction bridges.
4. Explicit head/body/facial/prop component resets on all BaseAction animation timelines.
5. Ground-contact anchor stability and coordinator nominal duration alignment across inspected paths.
"""

from __future__ import annotations

import argparse
from collections import defaultdict
import json
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from PIL import Image


REPO = Path(__file__).resolve().parent.parent
RIVE_DIR = REPO / "rive-project"
RIVE_BIN = Path.home() / ".rive/bin/rive"


def load_rml(rml_path: Path) -> ET.Element:
    return ET.fromstring(rml_path.read_text(encoding="utf-8"))


def check_invariants(rml_path: Path, riv_path: Path | None, scope: str = "ticket01") -> list[str]:
    errors: list[str] = []
    root = load_rml(rml_path)
    artboard = root.find("Artboard")
    if artboard is None:
        return ["Missing <Artboard> in RML"]

    # Map all IDs -> XML Element
    by_id: dict[str, ET.Element] = {}
    for elem in root.iter():
        eid = elem.get("id")
        if eid:
            by_id[eid] = elem

    sm = artboard.find("StateMachine[@name='PetStateMachine']")
    if sm is None:
        return ["Missing PetStateMachine"]

    layers = {layer.get("name"): layer for layer in sm.findall("StateMachineLayer")}
    base_layer = layers.get("BaseAction")
    if base_layer is None:
        return ["Missing BaseAction layer"]

    # Index BaseAction states & animations
    state_anim: dict[str, ET.Element] = {}
    state_name: dict[str, str] = {}
    state_elem: dict[str, ET.Element] = {}
    for st in base_layer.findall("AnimationState"):
        sid = st.attrib["id"]
        aid = st.attrib["animationId"]
        anim = by_id.get(aid)
        if anim is None:
            errors.append(f"State {sid} references missing animation {aid}")
            continue
        state_elem[sid] = st
        state_anim[sid] = anim
        state_name[sid] = anim.attrib.get("name", aid)

    # Identify full-body drawing mesh vertex IDs inside Everyday_Drawings
    everyday_node = artboard.find(".//Node[@name='Everyday_Drawings']")
    mesh_scope = everyday_node if everyday_node is not None else artboard
    mesh_vertices = {
        elem.attrib["id"]
        for elem in mesh_scope.iter()
        if elem.tag in ("MeshVertex", "ContourMeshVertex") and "id" in elem.attrib
    }

    # --- INVARIANT 3: No cross-layer default/unconditional MeshVertex overwrite lock ---
    for lname, layer in layers.items():
        if lname == "BaseAction":
            continue
        # Collect all animations referenced in states reachable without strict steady-pose gating
        for anim_ref_elem in layer.iter():
            aid = anim_ref_elem.get("animationId")
            if not aid or aid not in by_id:
                continue
            anim = by_id[aid]
            aname = anim.get("name", aid)
            keyed_verts = [
                ko.attrib["objectId"]
                for ko in anim.findall("KeyedObject")
                if ko.attrib.get("objectId") in mesh_vertices
            ]
            if not keyed_verts:
                continue
            # Check if this animation is a center/default pose or inside an ungated state
            is_default_center = any(tag in aname for tag in ("Listen_1", "Center", "Idle"))
            if is_default_center:
                errors.append(
                    f"[Invariant 3: MeshVertex Lock] Secondary layer '{lname}' default animation "
                    f"'{aname}' overwrites {len(keyed_verts)} MeshVertex nodes during transitions"
                )
            else:
                # Even non-center animations in secondary layers must be gated so they exit during Move_* bridges
                parent_blend_or_state = None
                for candidate in list(layer.findall("AnimationState")) + list(layer.findall("BlendState1DInput")):
                    refs = [ candidate.get("animationId") ] + [b.get("animationId") for b in candidate.findall("BlendAnimation1D")]
                    if aid in refs:
                        parent_blend_or_state = candidate
                        break
                if parent_blend_or_state is not None and not parent_blend_or_state.findall("StateTransition"):
                    errors.append(
                        f"[Invariant 3: Ungated MeshVertex Layer] Secondary layer '{lname}' state '{parent_blend_or_state.get('id')}' "
                        f"animates MeshVertex nodes via '{aname}' with zero gating transitions to release bridges"
                    )

    # --- INVARIANT 4: Explicit component resets on BaseAction animations ---
    required_global_resets = {
        ("0:98", "activeComponentId"),
        ("0:99", "activeComponentId"),
        ("0:80", "opacity"),
        ("0:85", "opacity"),
        ("0:209", "opacity"),
    }
    required_seated_resets = {
        ("0:40", "activeComponentId"),
        ("0:30", "activeComponentId"),
        ("0:50", "opacity"),
        ("0:58", "opacity"),
    }
    checked_anims: set[str] = set()
    for sid, anim in state_anim.items():
        aid = anim.attrib["id"]
        if aid in checked_anims:
            continue
        checked_anims.add(aid)
        aname = anim.get("name", aid)
        if aname == "After_Scratch" and scope in ("ticket01", "ticket02"):
            # Ticket 04 owns After_Scratch; check all seated/loaf/meal/wash/groom animations here and everything in scope=all
            continue
        keyed_pairs = {
            (ko.attrib["objectId"], kp.attrib["property"])
            for ko in anim.findall("KeyedObject")
            for kp in ko.findall("KeyedProperty")
        }
        if aname.startswith(("Pose_", "Move_")):
            # Full-body drawing animations hide 0:98, 0:99, 0:80, 0:85 via opacity and show 0:209 + select 0:211
            needed_fullbody = {
                ("0:98", "opacity"),
                ("0:99", "opacity"),
                ("0:80", "opacity"),
                ("0:85", "opacity"),
                ("0:209", "opacity"),
                ("0:211", "activeComponentId"),
            }
            missing = needed_fullbody - keyed_pairs
            if missing:
                errors.append(f"[Invariant 4: FullBody Reset] Animation '{aname}' missing resets: {sorted(missing)}")
        elif aname not in ("04_Feeding", "Stand_At_Bowl"):
            missing = (required_global_resets | required_seated_resets) - keyed_pairs
            if missing:
                errors.append(f"[Invariant 4: Upright Reset] Animation '{aname}' missing resets: {sorted(missing)}")

    # --- INVARIANT 1 & 2: Transitions on inspected paths (no 0ms hard cuts, no reverse descent, no frame skips) ---
    def is_inspected_anim(aname: str) -> bool:
        if scope == "all":
            return True
        base = (
            aname in ("00_Idle", "00b_Sit_Neutral_Align", "01_Petted", "02_Nuzzle", "05_Expecting", "07_Drowsy")
            or "loaf" in aname.lower()
            or "tuck" in aname.lower()
            or "rise" in aname.lower()
        )
        if scope == "ticket02":
            return base or any(tag in aname.lower() for tag in ("meal", "wash", "groom"))
        if scope == "ticket03":
            return base or any(tag in aname.lower() for tag in (
                "meal", "wash", "groom", "side_l", "side_r", "side_pet", "curled", "wake_l", "wake_r", "sit_stretch"
            ))
        if scope == "ticket04":
            return base or any(tag in aname.lower() for tag in (
                "meal", "wash", "groom", "side_l", "side_r", "side_pet", "curled", "wake_l", "wake_r", "sit_stretch",
                "scratch", "knead", "yawn"
            ))
        if scope == "ticket05":
            return base or any(tag in aname.lower() for tag in (
                "meal", "wash", "groom", "side_l", "side_r", "side_pet", "curled", "wake_l", "wake_r", "sit_stretch",
                "scratch", "knead", "yawn", "06_play", "wand_"
            ))
        if scope == "ticket06":
            return base or any(tag in aname.lower() for tag in (
                "meal", "wash", "groom", "side_l", "side_r", "side_pet", "curled", "wake_l", "wake_r", "sit_stretch",
                "scratch", "knead", "yawn", "06_play", "wand_", "invite_"
            ))
        return base

    if scope in ("ticket02", "ticket03", "ticket04", "ticket05", "ticket06", "all"):
        if sm.find("StateMachineNumber[@name='mealPhase']") is None:
            errors.append("[Ticket 02 Contract] Missing StateMachineNumber 'mealPhase' in PetStateMachine")
        for legacy_feed in ("04_Feeding", "Stand_At_Bowl"):
            if legacy_feed in state_name.values():
                errors.append(f"[Ticket 02 Contract] Legacy shrunken feeding rig '{legacy_feed}' still wired in BaseAction")

    if scope in ("ticket03", "ticket04", "ticket05", "all"):
        # 3a. Zero horizontal mirroring (scaleX < 0) on any Ticket 03 sleep/wake/stretch drawings
        for img_el in artboard.findall(".//Solo[@name='Drawn_Pose']/Image"):
            aid = img_el.attrib.get("assetId", "")
            asset_el = by_id.get(aid)
            asset_name = asset_el.attrib.get("name", "") if asset_el is not None else ""
            if asset_name.startswith(("side_L", "side_R", "side_pet", "curled", "wake_L", "wake_R", "sit_stretch")):
                sx = float(img_el.attrib.get("scaleX", "1"))
                if sx < 0:
                    errors.append(f"[Ticket 03 Contract: Horizontal Mirror Forbidden] '{asset_name}' uses scaleX={sx} < 0")

        # 3b. Seated/loaf stretch (action=10, posture=0) must NEVER traverse any lateral/curled sleep node!
        def tr_matches_inputs(tr_el: ET.Element, inputs: dict[str, float]) -> bool:
            for c in tr_el:
                if c.tag != "TransitionNumberCondition":
                    return False
                inp = c.attrib.get("inputId", "")
                op = c.attrib.get("opValue", "")
                val = float(c.attrib.get("value", "0"))
                cur = inputs.get(inp, 0.0)
                if op == "equal" and cur != val:
                    return False
                if op == "notEqual" and cur == val:
                    return False
                if op == "greaterThanOrEqual" and not (cur >= val):
                    return False
                if op == "lessThanOrEqual" and not (cur <= val):
                    return False
                if op == "lessThan" and not (cur < val):
                    return False
                if op == "greaterThan" and not (cur > val):
                    return False
            return True

        idle_sids = [sid for sid, nm in state_name.items() if nm == "00_Idle"]
        test_inputs = {"0:501": 10.0, "0:512": 0.0, "0:513": 0.0, "0:502": 0.0}
        visited_sids = set(idle_sids)
        q = list(idle_sids)
        while q:
            cur_sid = q.pop(0)
            st = state_elem[cur_sid]
            for tr in st.findall("StateTransition"):
                if tr_matches_inputs(tr, test_inputs):
                    nxt = tr.attrib["stateToId"]
                    if nxt in state_elem and nxt not in visited_sids:
                        visited_sids.add(nxt)
                        q.append(nxt)
        visited_anims = {state_name[s] for s in visited_sids}
        sleep_detours = sorted(a for a in visited_anims if any(k in a.lower() for k in ("side_l", "side_r", "curled", "turn.")))
        if sleep_detours:
            errors.append(f"[Ticket 03 Contract: Seated Stretch Sleep Detour] Seated stretch reached sleep nodes: {sleep_detours}")
        if not any("sit_stretch" in a for a in visited_anims):
            errors.append("[Ticket 03 Contract: Seated Stretch Missing] Seated stretch (action=10, posture=0) did not enter sit_stretch.*")

        # 3c. Gaze, Listening, and Blink layers must mute/lock across sleep & stretch actions (8, 10, 22, 23, 24)
        for lname in ("LookX_Layer", "LookY_Layer", "Listening", "Blink"):
            l_el = layers.get(lname)
            if l_el is None:
                errors.append(f"[Ticket 03 Contract] Missing layer '{lname}'")
                continue
            cond_vals = {
                int(float(c.attrib.get("value", "-1")))
                for c in l_el.findall(".//TransitionNumberCondition[@inputId='0:501']")
            }
            missing_acts = {8, 10, 22, 23, 24} - cond_vals
            if missing_acts:
                errors.append(f"[Ticket 03 Contract: Unmuted Auxiliary Layer] Layer '{lname}' missing mute conditions for actions {sorted(missing_acts)}")

    if scope in ("ticket04", "ticket05", "all"):
        # 4a. Legacy looping sticker 09_Yawn must be completely removed
        if "09_Yawn" in state_name.values() or root.find(".//LinearAnimation[@name='09_Yawn']") is not None:
            errors.append("[Ticket 04 Contract: Legacy Sticker Yawn] '09_Yawn' still present in scene.rml")
        # 4b. After_Scratch (0:19990) must exist and reset all upright rig & full-body opacities
        after_scratch_el = root.find(".//LinearAnimation[@name='After_Scratch']")
        if after_scratch_el is None:
            errors.append("[Ticket 04 Contract] Missing 'After_Scratch' head-shake animation")
        # 4c. Auxiliary layers must mute across yawn (9), scratchEar (18), and knead (19)
        for lname in ("LookX_Layer", "LookY_Layer", "Listening", "Blink"):
            l_el = layers.get(lname)
            if l_el is not None:
                cond_vals = {
                    int(float(c.attrib.get("value", "-1")))
                    for c in l_el.findall(".//TransitionNumberCondition[@inputId='0:501']")
                }
                missing_t04 = {9, 18, 19} - cond_vals
                if missing_t04:
                    errors.append(f"[Ticket 04 Contract: Unmuted Auxiliary Layer] Layer '{lname}' missing mute conditions for actions {sorted(missing_t04)}")

    if scope in ("ticket05", "ticket06", "all"):
        if sm.find("StateMachineNumber[@name='wandPhase']") is None:
            errors.append("[Ticket 05 Contract] Missing StateMachineNumber 'wandPhase' in PetStateMachine")
        if "06b_Play_Grab" in state_name.values() or root.find(".//LinearAnimation[@name='06b_Play_Grab']") is not None:
            errors.append("[Ticket 05 Contract: Seated Rubber-Band Grab] Legacy '06b_Play_Grab' still present in scene.rml")
        for img_el in artboard.findall(".//Solo[@name='Drawn_Pose']/Image"):
            sx = float(img_el.attrib.get("scaleX", "1"))
            if sx < 0:
                errors.append(f"[Ticket 05 Contract: Horizontal Mirror Forbidden] Image '{img_el.attrib.get('id')}' uses scaleX={sx} < 0")

    if scope in ("ticket06", "all"):
        if sm.find("StateMachineNumber[@name='invitePhase']") is None:
            errors.append("[Ticket 06 Contract] Missing StateMachineNumber 'invitePhase' in PetStateMachine")
        if "12_Invite" in state_name.values() or root.find(".//LinearAnimation[@name='12_Invite']") is not None:
            errors.append("[Ticket 06 Contract: Legacy 3-Toe Invite] '12_Invite' still present in scene.rml")
        for lname in ("LookX_Layer", "LookY_Layer", "Listening", "Blink"):
            l_el = layers.get(lname)
            if l_el is not None:
                cond_vals = {
                    int(float(c.attrib.get("value", "-1")))
                    for c in l_el.findall(".//TransitionNumberCondition[@inputId='0:501']")
                }
                if 12 not in cond_vals:
                    errors.append(f"[Ticket 06 Contract: Unmuted Auxiliary Layer] Layer '{lname}' missing mute condition for action 12")

    if scope == "all":
        import math as _math
        breath_el = root.find(".//LinearAnimation[@name='Life_Breath']")
        tail_el = root.find(".//LinearAnimation[@name='Life_Tail_Sway']")
        blink_el = root.find(".//LinearAnimation[@name='Life_Blink']")
        if breath_el is None or tail_el is None or "TailLoop" not in layers:
            errors.append("[Ticket 07 Contract: Decoupled Life Loops] Expected separate 'Life_Breath' and 'TailLoop'/'Life_Tail_Sway'")
        else:
            bd = int(breath_el.attrib.get("duration", "0"))
            td = int(tail_el.attrib.get("duration", "0"))
            if _math.gcd(bd, td) != 1 or td <= bd * 2:
                errors.append(f"[Ticket 07 Contract: Harmonic Metronome] Life_Breath ({bd}f) and Life_Tail_Sway ({td}f) must be non-harmonic")
        if blink_el is None:
            errors.append("[Ticket 07 Contract] Missing 'Life_Blink' animation")
        else:
            troughs = [
                int(kf.attrib["frame"])
                for kf in blink_el.findall(".//KeyFrameDouble")
                if float(kf.attrib.get("value", "1")) <= 0.15
            ]
            if len(troughs) < 3:
                errors.append(f"[Ticket 07 Contract: Metronome Blink] Expected >=3 organic blink troughs (incl. slow & double blink), got {len(troughs)}")
        blink_layer = layers.get("Blink")
        if blink_layer is not None:
            bvals = {
                int(float(c.attrib.get("value", "-1")))
                for c in blink_layer.findall(".//TransitionNumberCondition[@inputId='0:501']")
            }
            req_mute = {1, 2, 3, 4, 7, 8, 9, 10, 11, 12, 16, 17, 18, 19, 20, 21, 22, 23, 24}
            miss_mute = req_mute - bvals
            if miss_mute:
                errors.append(f"[Ticket 07 Contract: Blink Mute Coverage] Blink layer missing mute for closed-eye/fullbody actions {sorted(miss_mute)}")

    for sid, st in state_elem.items():
        src_name = state_name[sid]
        if not is_inspected_anim(src_name):
            continue
        src_speed = float(st.attrib.get("speed", "1"))
        for tr in st.findall("StateTransition"):
            dst_id = tr.attrib["stateToId"]
            dst_name = state_name.get(dst_id, dst_id)
            if not (is_inspected_anim(src_name) and is_inspected_anim(dst_name)):
                continue
            dur = int(tr.attrib.get("duration", "0"))
            exit_enabled = tr.attrib.get("enableExitTime") == "true"
            exit_pct = tr.attrib.get("exitTimeIsPercetange") == "true"
            exit_time = float(tr.attrib.get("exitTime", "0"))

            # 1a. Check non-neutral rigged -> full-body cut without waiting for neutral alignment
            if src_name not in ("00_Idle", "00b_Sit_Neutral_Align") and not src_name.startswith(("Pose_", "Move_")):
                if dst_name.startswith(("Pose_", "Move_")):
                    errors.append(
                        f"[Invariant 1: Non-neutral Cross-Layer Cut] '{src_name}' transitions directly "
                        f"to full-body '{dst_name}' without neutral alignment"
                    )

            # 1b. Check 00_Idle or 00b_Sit_Neutral_Align -> full-body Pose_ without neutral-settle wait
            if src_name == "00_Idle" and dst_name.startswith("Pose_") and dur == 0:
                errors.append(
                    f"[Invariant 1: 0ms Cross-Layer Hard Cut] '{src_name}' -> '{dst_name}' has 0ms duration without alignment gate"
                )
            if src_name == "00b_Sit_Neutral_Align" and dst_name.startswith("Pose_") and not (exit_enabled and exit_time >= 100):
                errors.append(
                    f"[Invariant 1: Premature Alignment Truncation] '{src_name}' -> '{dst_name}' exits before 100ms neutral mix completes"
                )

            # 1c. Check Pose_A -> Pose_B direct 0ms hard cut without Move_ bridge (when A != B)
            if src_name.startswith("Pose_") and dst_name.startswith("Pose_") and src_name != dst_name and dur == 0:
                errors.append(
                    f"[Invariant 1: 0ms Pose Hard Cut] '{src_name}' -> '{dst_name}' cuts in 0ms without Move_ bridge or mix"
                )

            # 2a. Forbid reversing descent frames to stand up or reversing rise frames to lower
            for check_name in (src_name, dst_name):
                if check_name.startswith("Move_"):
                    body = check_name[len("Move_"):]
                    m_loaf = re.match(r"^loaf\.(\d+)_loaf\.(\d+)$", body)
                    if m_loaf and int(m_loaf.group(2)) != int(m_loaf.group(1)) + 1:
                        errors.append(
                            f"[Invariant 2: Reversed or Skipped Loaf Descent] Illegal transition '{check_name}'"
                        )
                    m_rise = re.match(r"^rise\.(\d+)_rise\.(\d+)$", body)
                    if m_rise and int(m_rise.group(2)) != int(m_rise.group(1)) + 1:
                        errors.append(
                            f"[Invariant 2: Reversed or Skipped Loaf Ascent] Illegal transition '{check_name}'"
                        )
                    if body.startswith("rise.") and "_loaf." in body:
                        errors.append(
                            f"[Invariant 2: Illegal Rise-to-Loaf Reversal] '{check_name}'"
                        )

            # 2b. Check on-twos sub-frame skip (exitTime <= 15ms without percentage)
            if exit_enabled and not exit_pct and 0 < exit_time < 16:
                errors.append(
                    f"[Invariant 2: Sub-frame Skip] '{src_name}' -> '{dst_name}' uses sub-frame exitTime={exit_time}ms"
                )

    # --- INVARIANT 5: Rive CLI validation, native 1:1 registration, ground contact & duration alignment ---
    daily_dir = RIVE_DIR / "images/daily"
    reg_file = daily_dir / "registration.json"
    bridges_file = daily_dir / "bridges/paths.json"
    if reg_file.exists() and bridges_file.exists():
        reg = json.loads(reg_file.read_text())
        bridges = json.loads(bridges_file.read_text())

        def pose_canvas_512(pname: str) -> tuple[Image.Image, float]:
            if pname.startswith(("loaf.", "wash.", "scratch.", "knead.")):
                grp, idx_s = pname.split(".")
                idx = int(idx_s)
                entry = reg[grp][idx]
                p = daily_dir / f"{grp}-{idx:02d}.png"
            else:
                entry = bridges["placement"][pname]
                p = daily_dir / "bridges" / f"{pname}.png"
            x, y = entry[0], entry[1]
            sc = entry[2] if len(entry) > 2 else 1.6
            im = Image.open(p).convert("RGBA")
            if sc != 1.0:
                sw, sh = round(im.width * sc), round(im.height * sc)
                im = im.resize((sw, sh), Image.Resampling.LANCZOS)
            canvas = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
            px = round(256.0 + x - im.width / 2.0)
            py = round(469.0 + y - im.height / 2.0)
            canvas.alpha_composite(im, (px, py))
            return canvas, sc

        # Check native 1:1 scale=1.0 and ground floor / planted right-paw excursion across loaf & ticket02 poses
        checked_poses = [f"loaf.{i}" for i in range(16)] + [f"rise.{i}" for i in range(13)] + [f"loaf_pet.{i}" for i in range(3)]
        if scope in ("ticket02", "ticket03", "ticket04", "ticket05", "all"):
            checked_poses += (
                [f"wash.{i}" for i in range(16)]
                + [f"meal_turn.{i}" for i in range(15)]
                + ["meal_stand", "meal_sniff", *[f"meal_dip.{i}" for i in range(6)], "meal_dip_nibble",
                   *[f"meal_lift.{i}" for i in range(3)], "meal_chew", "meal_chew_mid", "meal_chew_open", "meal_chew_closed", "meal_finish"]
                + [f"groom.{i}" for i in range(8)]
            )
        if scope in ("ticket03", "ticket04", "ticket05", "all"):
            checked_poses += (
                [f"side_L.{i}" for i in range(19)] + ["side_L_breath", "side_pet_L.0", "side_pet_L.1"]
                + [f"side_R.{i}" for i in range(24)] + ["side_R_breath", "side_pet_R.0", "side_pet_R.1"]
                + [f"curled.{i}" for i in range(19)] + ["curled_breath", "curled_pet.0", "curled_pet.1", *[f"curled_wake.{i}" for i in range(5)]]
                + [f"wake_L.{i}" for i in range(41)]
                + [f"wake_R.{i}" for i in range(38)]
                + [f"sit_stretch.{i}" for i in range(45)]
            )
        if scope in ("ticket04", "ticket05", "all"):
            checked_poses += (
                [f"scratch.{i}" for i in range(16)]
                + [f"knead.{i}" for i in range(16)]
                + [f"knead_in.{i}" for i in range(4)]
                + [f"yawn.{i}" for i in range(13)]
            )
        if scope in ("ticket05", "ticket06", "all"):
            for s in ("L", "R"):
                checked_poses += (
                    [f"wand_probe_{s}.{i}" for i in range(9)] + [f"wand_probe_tap_{s}"]
                    + [f"wand_crouch_{s}.{i}" for i in range(5)] + [f"wand_crouch_coil_{s}"]
                    + [f"wand_pounce_{s}.{i}" for i in range(8)] + [f"wand_catch_bat_{s}"]
                    + [f"wand_release_{s}.{i}" for i in range(4)]
                    + [f"wand_miss_{s}.{i}" for i in range(18)]
                )
        if scope in ("ticket06", "all"):
            checked_poses += (
                [f"invite_prep.{i}" for i in range(8)] + ["invite_wave"]
                + [f"invite_resp.{i}" for i in range(5)] + ["invite_purr_nuzzle"]
                + [f"invite_ret.{i}" for i in range(6)]
            )
        canvases: dict[str, Image.Image] = {}
        for pname in checked_poses:
            c, sc = pose_canvas_512(pname)
            canvases[pname] = c
            if abs(sc - 1.0) > 1e-6:
                errors.append(f"[Invariant 5: Native 1:1 Scale] Pose '{pname}' uses scale={sc} instead of 1.0")
            ob = c.getchannel("A").point(lambda v: 255 if v >= 128 else 0).getbbox()
            if ob is None or abs(ob[3] - 469) > 2:
                errors.append(f"[Invariant 5: Floor Anchor] Pose '{pname}' opaque floor y={ob[3] if ob else None} != 469")

        from itertools import groupby
        def right_paw_x_461(c: Image.Image) -> float:
            a = c.getchannel("A")
            cols = [x for x in range(135, 360) if a.getpixel((x, 461)) >= 128]
            runs = []
            for _, g in groupby(enumerate(cols), lambda ix: ix[0] - ix[1]):
                xs = [v for _, v in g]
                if len(xs) >= 5:
                    runs.append((xs[0] + xs[-1]) / 2.0)
            return min(runs, key=lambda rx: abs(rx - 284.5))

        down_xs = [right_paw_x_461(canvases[f"loaf.{i}"]) for i in range(10)]
        up_xs = [right_paw_x_461(canvases[f"rise.{i}"]) for i in range(1, 13)]
        down_pt144 = (max(down_xs) - min(down_xs)) * 144.0 / 512.0
        up_pt144 = (max(up_xs) - min(up_xs)) * 144.0 / 512.0
        if down_pt144 > 1.7:
            errors.append(f"[Invariant 5: Planted Paw Slip] Descent weight-bearing right paw drift {down_pt144:.2f}pt > 1.7pt")
        if up_pt144 > 1.7:
            errors.append(f"[Invariant 5: Planted Paw Slip] Ascent weight-bearing right paw drift {up_pt144:.2f}pt > 1.7pt")

        if scope in ("ticket02", "ticket03", "ticket04", "all"):
            wash_xs = [right_paw_x_461(canvases[f"wash.{i}"]) for i in range(16)]
            wash_pt144 = (max(wash_xs) - min(wash_xs)) * 144.0 / 512.0
            if wash_pt144 > 1.7:
                errors.append(f"[Invariant 5: Planted Paw Slip] WashFace weight-bearing right paw drift {wash_pt144:.2f}pt > 1.7pt")

        if scope in ("ticket04", "all"):
            scratch_xs = [right_paw_x_461(canvases[f"scratch.{i}"]) for i in range(16)]
            scratch_pt144 = (max(scratch_xs) - min(scratch_xs)) * 144.0 / 512.0
            if scratch_pt144 > 1.7:
                errors.append(f"[Invariant 5: Planted Paw Slip] ScratchEar weight-bearing right paw drift {scratch_pt144:.2f}pt > 1.7pt")
            yawn_xs = [right_paw_x_461(canvases[f"yawn.{i}"]) for i in range(13)]
            yawn_pt144 = (max(yawn_xs) - min(yawn_xs)) * 144.0 / 512.0
            if yawn_pt144 > 1.7:
                errors.append(f"[Invariant 5: Planted Paw Slip] SingleYawn weight-bearing right paw drift {yawn_pt144:.2f}pt > 1.7pt")

        if scope in ("ticket06", "all"):
            def left_paw_x_461(c: Image.Image) -> float:
                a = c.getchannel("A")
                cols = [x for x in range(135, 360) if a.getpixel((x, 461)) >= 128]
                runs = []
                for _, g in groupby(enumerate(cols), lambda ix: ix[0] - ix[1]):
                    xs = [v for _, v in g]
                    if len(xs) >= 5:
                        runs.append((xs[0] + xs[-1]) / 2.0)
                return min(runs, key=lambda rx: abs(rx - 223.0))
            inv_xs = [left_paw_x_461(canvases[p]) for p in ([f"invite_prep.{i}" for i in range(8)] + [f"invite_resp.{i}" for i in range(5)] + [f"invite_ret.{i}" for i in range(6)])]
            inv_pt144 = (max(inv_xs) - min(inv_xs)) * 144.0 / 512.0
            if inv_pt144 > 1.7:
                errors.append(f"[Invariant 5: Planted Paw Slip] TrustedInvitation weight-bearing left paw drift {inv_pt144:.2f}pt > 1.7pt")

        # Check adjacent area-weighted center-of-mass smoothness (no 25-51pt frame teleports!)
        def centroid_512(c: Image.Image) -> tuple[float, float]:
            ab = memoryview(c.getchannel("A").tobytes())
            sx = sy = cnt = 0
            for idx, aval in enumerate(ab):
                if aval >= 128:
                    sx += idx & 511
                    sy += idx >> 9
                    cnt += 1
            return (sx / cnt, sy / cnt) if cnt else (256.0, 400.0)

        chains_to_check = [
            [f"loaf.{i}" for i in range(16)],
            ["loaf.15"] + [f"rise.{i}" for i in range(13)],
            ["loaf.15", "loaf_pet.0", "loaf_pet.1", "loaf_pet.2"],
        ]
        if scope in ("ticket02", "ticket03", "ticket04", "all"):
            chains_to_check.extend([
                [f"meal_turn.{i}" for i in range(15)] + ["meal_stand"],
                ["meal_stand", *[f"meal_dip.{i}" for i in range(6)]],
                ["meal_stand", *[f"meal_lift.{i}" for i in range(3)], "meal_chew", "meal_chew_mid", "meal_chew_open"],
                [f"wash.{i}" for i in range(16)],
                [f"groom.{i}" for i in range(8)],
            ])
        if scope in ("ticket03", "ticket04", "all"):
            chains_to_check.extend([
                [f"side_L.{i}" for i in range(19)],
                ["side_L.18", "side_pet_L.0", "side_pet_L.1"],
                ["side_L.18", *[f"wake_L.{i}" for i in range(41)]],
                [f"side_R.{i}" for i in range(24)],
                ["side_R.23", "side_pet_R.0", "side_pet_R.1"],
                ["side_R.23", *[f"wake_R.{i}" for i in range(38)]],
                [f"curled.{i}" for i in range(19)],
                ["curled.18", "curled_pet.0", "curled_pet.1"],
                ["curled.18", *[f"curled_wake.{i}" for i in range(5)], *[f"wake_L.{i}" for i in range(5, 41)]],
                [f"sit_stretch.{i}" for i in range(45)],
            ])
        if scope in ("ticket04", "ticket05", "all"):
            chains_to_check.extend([
                [f"scratch.{i}" for i in range(16)],
                ["knead.0", "knead_in.0", "knead.1", "knead_in.1", "knead.2", "knead_in.2", "knead.3", "knead_in.3", *[f"knead.{i}" for i in range(4, 16)], "loaf.15"],
                [f"yawn.{i}" for i in range(13)],
            ])
        if scope in ("ticket05", "ticket06", "all"):
            for s in ("L", "R"):
                chains_to_check.extend([
                    [f"wand_probe_{s}.{i}" for i in range(9)],
                    [f"wand_probe_{s}.8", *[f"wand_crouch_{s}.{i}" for i in range(5)]],
                    [f"wand_crouch_{s}.4", *[f"wand_pounce_{s}.{i}" for i in range(8)]],
                    [f"wand_pounce_{s}.7", *[f"wand_release_{s}.{i}" for i in range(4)], f"wand_probe_{s}.8"],
                    [f"wand_crouch_{s}.4", *[f"wand_miss_{s}.{i}" for i in range(18)], f"wand_probe_{s}.8"],
                ])
        if scope in ("ticket06", "all"):
            chains_to_check.extend([
                [f"invite_prep.{i}" for i in range(8)],
                ["invite_prep.7", *[f"invite_resp.{i}" for i in range(5)]],
                ["invite_resp.4", *[f"invite_ret.{i}" for i in range(6)], "invite_prep.0"],
            ])

        for chain in chains_to_check:
            step_l1s = []
            for pa, pb in zip(chain, chain[1:]):
                ca, cb = centroid_512(canvases[pa]), centroid_512(canvases[pb])
                jump = ((ca[0] - cb[0]) ** 2 + (ca[1] - cb[1]) ** 2) ** 0.5
                if jump > 18.0:
                    errors.append(f"[Invariant 5: Registration Jump] '{pa}' -> '{pb}' bbox center jumps {jump:.1f}pt (>18pt)")
                ba, bb = canvases[pa].tobytes(), canvases[pb].tobytes()
                l1_512 = sum(abs(ba[k] - bb[k]) for k in range(0, len(ba), 4)) / (512 * 512)
                step_l1s.append((pa, pb, l1_512))
                if l1_512 > 15.0:
                    errors.append(f"[Invariant 5: Texture Swap Flash] '{pa}' -> '{pb}' 512px L1 jump {l1_512:.2f} > 15.0")
            if len(step_l1s) >= 5:
                sorted_l1 = sorted(v for _, _, v in step_l1s)
                med_l1 = max(3.5, sorted_l1[len(sorted_l1) // 2])
                for pa, pb, v in step_l1s:
                    if v > med_l1 * 2.15:
                        errors.append(f"[Invariant 5: Non-Uniform Flash Spike] '{pa}' -> '{pb}' L1={v:.2f} > 2.15x chain median ({med_l1:.2f})")

        # Check monotonic waist volume conservation across rise (loaf.15 -> rise.0..12): never suddenly expand waist!
        def waist_halfwidth_512(c: Image.Image, s_frac: float) -> float:
            a = c.getchannel("A")
            ob = a.point(lambda v: 255 if v >= 128 else 0).getbbox()
            sy = round(ob[1] + (448 - ob[1]) * s_frac)
            lx = min(x for x in range(512) if a.getpixel((x, sy)) >= 128)
            return 255.05 - lx

        rise_chain = ["loaf.15"] + [f"rise.{i}" for i in range(13)]
        for s_frac, label in ((0.62, "mid-waist"), (0.80, "low-waist")):
            ws = [waist_halfwidth_512(canvases[p], s_frac) for p in rise_chain]
            for pa, pb, wa, wb in zip(rise_chain, rise_chain[1:], ws, ws[1:]):
                if wb - wa > 1.8:
                    errors.append(f"[Invariant 5: Waist Expansion] Rise '{pa}'->'{pb}' {label} expanded +{wb-wa:.1f}px ({wa:.1f}->{wb:.1f})")
                if abs(wb - wa) > 9.5:
                    errors.append(f"[Invariant 5: Waist Step Jump] Rise '{pa}'->'{pb}' {label} jumped {wb-wa:.1f}px (>9.5px)")

    # Check coordinator nominal duration contract vs Rive path durations
    coord_swift = (REPO / "Sources/PixelPalsCore/Coordinator/PetBehaviorCoordinator.swift").read_text()
    m_low = re.search(r"loafLoweringDuration:\s*TimeInterval\s*=\s*([0-9.]+)", coord_swift)
    m_rise = re.search(r"loafRiseDuration:\s*TimeInterval\s*=\s*([0-9.]+)", coord_swift)
    if m_low and m_rise:
        coord_low_ms = float(m_low.group(1)) * 1000.0
        coord_rise_ms = float(m_rise.group(1)) * 1000.0
        rive_low_ms = 120.0 + 15 * 64.0
        rive_rise_ms = 13 * 76.0 + 34.0
        if not (rive_low_ms <= coord_low_ms <= rive_low_ms + 250.0):
            errors.append(f"[Invariant 5: Duration Mismatch] Descent Rive={rive_low_ms}ms vs Coordinator={coord_low_ms}ms")
        if not (rive_rise_ms <= coord_rise_ms <= rive_rise_ms + 250.0):
            errors.append(f"[Invariant 5: Duration Mismatch] Ascent Rive={rive_rise_ms}ms vs Coordinator={coord_rise_ms}ms")

    if RIVE_BIN.exists():
        insp = subprocess.run(
            [str(RIVE_BIN), "inspect", str(rml_path.parent), "--json"],
            capture_output=True, text=True
        )
        if insp.returncode != 0:
            errors.append(f"[Invariant 5: Rive CLI Inspect] rive inspect failed: {insp.stderr.strip()}")
        else:
            doc = json.loads(insp.stdout)
            probs = [p for p in doc.get("problems", []) if p.get("severity") == "error"]
            if probs:
                errors.append(f"[Invariant 5: RML Schema Error] {probs}")

    if riv_path is not None and (not riv_path.exists() or riv_path.stat().st_size < 1024):
        errors.append(f"[Invariant 5: Compiled Binary] Missing or empty .riv at {riv_path}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rml", type=Path, default=RIVE_DIR / "scene.rml")
    parser.add_argument("--riv", type=Path, default=REPO / "assets/pet.riv")
    parser.add_argument("--scope", choices=("ticket01", "ticket02", "ticket03", "ticket04", "ticket05", "ticket06", "all"), default="ticket01")
    args = parser.parse_args()

    errs = check_invariants(args.rml, args.riv, scope=args.scope)
    if errs:
        print(f"FAIL ({len(errs)} invariant violations in scope='{args.scope}'):")
        for e in errs:
            print(" -", e)
        return 1
    print(f"PASS: 0 static state-machine invariant violations in scope='{args.scope}'.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
