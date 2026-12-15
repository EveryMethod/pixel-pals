#!/usr/bin/env python3
"""
Compiles a verified Rive RML project (`rive inspect <dir> --json`) into a standalone
Rive v7 runtime binary (`assets/pet.riv`), resolving schemas directly from `~/.rive/bin/rive`.
"""

import base64
import json
import os
import re
import struct
import subprocess
import sys

RIVE_BIN = os.path.expanduser("~/.rive/bin/rive")
PROJ_DIR = os.path.dirname(os.path.abspath(__file__))
OUT_RIV = os.path.abspath(os.path.join(PROJ_DIR, "..", "assets", "pet.riv"))


def encode_varuint(val: int) -> bytes:
    if val < 0:
        raise ValueError(f"Negative varuint: {val}")
    out = bytearray()
    while True:
        b = val & 0x7F
        val >>= 7
        if val:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def encode_string(s: str) -> bytes:
    raw = s.encode("utf-8")
    return encode_varuint(len(raw)) + raw


def encode_bytes(raw: bytes) -> bytes:
    return encode_varuint(len(raw)) + raw


def encode_float(val: float) -> bytes:
    return struct.pack("<f", float(val))


def encode_color(val: int) -> bytes:
    return struct.pack("<I", int(val) & 0xFFFFFFFF)


def load_schema(type_name: str) -> dict:
    res = subprocess.run(
        [RIVE_BIN, "schema", type_name],
        capture_output=True,
        text=True,
        check=True,
    )
    lines = res.stdout.splitlines()
    m = re.match(r"^(\S+)\s+\(typeKey\s+(\d+)\)", lines[0])
    if not m:
        raise RuntimeError(f"Cannot parse header for {type_name}: {lines[0]}")
    type_key = int(m.group(2))
    extends = []
    props = {}
    for ln in lines[1:]:
        if ln.startswith("extends "):
            extends = [x.strip() for x in ln[len("extends "):].split(">")]
        pm = re.match(r"^\s{2}([A-Za-z0-9_]+)\s+([ABD]*)\s+(\S+)\s+key\s+(\d+)", ln)
        if pm:
            pname, flags, ptype, pkey = pm.group(1), pm.group(2), pm.group(3), int(pm.group(4))
            if "D" in flags:
                continue
            props[pname] = {"key": pkey, "type": ptype}
    return {"name": type_name, "typeKey": type_key, "extends": extends, "props": props}


def backing_field_id(ptype: str) -> int:
    # Rive RuntimeHeader 2-bit field types:
    # 0 = CoreUintType (uint, uint8, uint16, bool, Id)
    # 1 = CoreStringType / CoreBytesType (String, bytes)
    # 2 = CoreDoubleType (double -> float32)
    # 3 = CoreColorType (Color -> uint32)
    if ptype in ("uint", "uint8", "uint16", "bool", "Id"):
        return 0
    if ptype in ("String", "bytes", "Bytes"):
        return 1
    if ptype == "double":
        return 2
    if ptype == "Color":
        return 3
    raise ValueError(f"Unsupported property type: {ptype}")


def encode_prop_value(ptype: str, val) -> bytes:
    if ptype in ("uint", "uint8", "uint16", "Id"):
        return encode_varuint(int(val))
    if ptype == "bool":
        return encode_varuint(1 if val else 0)
    if ptype == "double":
        return encode_float(float(val))
    if ptype == "String":
        return encode_string(str(val))
    if ptype in ("bytes", "Bytes"):
        if isinstance(val, (bytes, bytearray)):
            return encode_bytes(bytes(val))
        return encode_bytes(base64.b64decode(val))
    if ptype == "Color":
        if isinstance(val, str):
            return encode_color(int(val, 16))
        return encode_color(int(val))
    raise ValueError(f"Cannot encode {ptype}: {val}")


def main():
    # 1. Inspect resolved project JSON from official Rive CLI
    insp = subprocess.run(
        [RIVE_BIN, "inspect", PROJ_DIR, "--json"],
        capture_output=True,
        text=True,
        check=True,
    )
    doc = json.loads(insp.stdout)
    problems = doc.get("problems", [])
    errors = [p for p in problems if p.get("severity") == "error"]
    if errors:
        raise RuntimeError(f"RML errors present: {errors}")

    # 2. Gather all Rive types we will emit + FileAssetContents
    needed_types = {"Backboard", "ImageAsset", "FileAssetContents"}

    def collect_types(node):
        if isinstance(node, dict):
            t = node.get("type")
            if t:
                needed_types.add(t)
            for v in node.values():
                collect_types(v)
        elif isinstance(node, list):
            for x in node:
                collect_types(x)

    collect_types(doc)
    schemas = {t: load_schema(t) for t in sorted(needed_types)}
    # Ensure FileAssetContents.bytes (key 212), Mesh.triangleIndexBytes (key 223), and ImageAsset keys are present
    schemas["FileAssetContents"]["props"]["bytes"] = {"key": 212, "type": "Bytes"}
    if "Mesh" in schemas:
        schemas["Mesh"]["props"]["triangleIndexBytes"] = {"key": 223, "type": "Bytes"}
    schemas["ImageAsset"]["props"].setdefault("assetId", {"key": 204, "type": "uint"})
    schemas["ImageAsset"]["props"].setdefault("width", {"key": 207, "type": "double"})
    schemas["ImageAsset"]["props"].setdefault("height", {"key": 208, "type": "double"})

    # Track all emitted property keys -> 2-bit backing type for RuntimeHeader ToC
    used_prop_types = {}
    objects_stream = []  # list of (type_key, [(prop_key, prop_type, val), ...])

    def emit_obj(type_name: str, prop_dict: dict):
        sch = schemas[type_name]
        tk = sch["typeKey"]
        encoded_props = []
        for pname, val in prop_dict.items():
            if val is None:
                continue
            pinfo = sch["props"].get(pname)
            if not pinfo:
                continue
            pk = pinfo["key"]
            pt = pinfo["type"]
            used_prop_types[pk] = backing_field_id(pt)
            encoded_props.append((pk, pt, val))
        objects_stream.append((tk, encoded_props))

    # 3. Emit Backboard (typeKey 23)
    emit_obj("Backboard", {})

    # 4. Emit ImageAssets + embedded FileAssetContents
    # In `rive inspect --json`, roots holds ImageAssets (or doc["roots"] / top-level assets)
    # Let's also parse scene.rml ImageAsset file= mappings directly so we have exact file paths & ids!
    import xml.etree.ElementTree as ET
    rml_path = os.path.join(PROJ_DIR, "scene.rml")
    xml_root = ET.parse(rml_path).getroot()
    asset_id_to_index = {}
    for idx, el in enumerate(xml_root.findall("ImageAsset")):
        rml_id = el.attrib["id"]
        rel_file = el.attrib["file"]
        name = el.attrib.get("name", os.path.splitext(os.path.basename(rel_file))[0])
        full_png = os.path.join(PROJ_DIR, rel_file)
        png_bytes = open(full_png, "rb").read()
        assert png_bytes[:8] == b"\x89PNG\r\n\x1a\n"
        w, h = struct.unpack(">II", png_bytes[16:24])
        asset_id_to_index[rml_id] = idx
        emit_obj("ImageAsset", {
            "assetId": idx + 1,
            "name": name,
            "width": float(w),
            "height": float(h),
        })
        emit_obj("FileAssetContents", {
            "bytes": png_bytes,
        })

    # 5. Process Artboard
    ab = doc["artboards"][0]
    ab_children = ab.get("children", [])

    # Separate Artboard children into scene Components, Animations, and StateMachines
    scene_components = []
    animations = []
    state_machines = []

    for ch in ab_children:
        ctype = ch["type"]
        if ctype == "LinearAnimation":
            animations.append(ch)
        elif ctype == "StateMachine":
            state_machines.append(ch)
        else:
            scene_components.append(ch)

    # Deduplicate/collect CubicEaseInterpolators from animations & transitions into Artboard m_Objects!
    # Wait: Artboard m_Objects[0] = Artboard itself!
    # Every Component in scene_components gets an index 1..C, followed by CubicEaseInterpolators!
    rml_id_to_obj_idx = {}
    if "id" in ab:
        rml_id_to_obj_idx[ab["id"]] = 0

    flat_components = []  # list of (node_dict, parent_obj_idx)

    def walk_component(node: dict, parent_idx: int):
        my_idx = len(flat_components) + 1  # +1 because 0 is Artboard
        if "id" in node and node["id"]:
            rml_id_to_obj_idx[node["id"]] = my_idx
        flat_components.append((node, parent_idx))
        for child in node.get("children", []):
            ct = child.get("type")
            if ct and "Component" in schemas[ct]["extends"] or ct == "Component":
                walk_component(child, my_idx)

    for sc in scene_components:
        walk_component(sc, 0)

    # Collect CubicEaseInterpolator instances across all keyframes & transitions
    interpolators = []  # list of (x1, y1, x2, y2, obj_idx)
    interp_cache = {}

    def get_interpolator_idx(interp_node: dict) -> int:
        key = (
            round(float(interp_node.get("x1", 0.42)), 5),
            round(float(interp_node.get("y1", 0.0)), 5),
            round(float(interp_node.get("x2", 0.58)), 5),
            round(float(interp_node.get("y2", 1.0)), 5),
        )
        if key not in interp_cache:
            obj_idx = 1 + len(flat_components) + len(interpolators)
            interp_cache[key] = obj_idx
            interpolators.append((key, obj_idx))
        return interp_cache[key]

    # Pre-scan animations and state machines for CubicEaseInterpolator children
    def scan_interpolators(node):
        if isinstance(node, dict):
            if node.get("type") == "CubicEaseInterpolator":
                get_interpolator_idx(node)
            for v in node.values():
                scan_interpolators(v)
        elif isinstance(node, list):
            for x in node:
                scan_interpolators(x)

    scan_interpolators(animations)
    scan_interpolators(state_machines)

    # Map animation RML ids -> 0-based animation index
    anim_id_to_idx = {}
    for idx, anim in enumerate(animations):
        if "id" in anim:
            anim_id_to_idx[anim["id"]] = idx

    # Map state machine RML ids -> 0-based state machine index
    sm_id_to_idx = {}
    for idx, sm in enumerate(state_machines):
        if "id" in sm:
            sm_id_to_idx[sm["id"]] = idx

    # Emit Artboard (m_Objects[0])
    ab_props = {
        "name": ab.get("name", "PetArtboard"),
        "width": ab.get("width", 512),
        "height": ab.get("height", 512),
        "clip": ab.get("clip", False),
    }
    if "defaultStateMachineId" in ab and ab["defaultStateMachineId"] in sm_id_to_idx:
        ab_props["defaultStateMachineId"] = sm_id_to_idx[ab["defaultStateMachineId"]]
    if "styleId" in ab and ab["styleId"] in rml_id_to_obj_idx:
        ab_props["styleId"] = rml_id_to_obj_idx[ab["styleId"]]
    emit_obj("Artboard", ab_props)

    # Emit all Artboard scene Components (m_Objects[1 .. len(flat_components)])
    SKIP_KEYS = {"type", "id", "line", "children", "enums", "rig", "propertyName"}
    for comp, parent_idx in flat_components:
        ctype = comp["type"]
        sch = schemas[ctype]
        cprops = {"parentId": parent_idx}
        if ctype == "Mesh" and "rig" in comp and "triangles" in comp["rig"]:
            idx_bytes = bytearray()
            for tri in comp["rig"]["triangles"]:
                for v_idx in tri:
                    idx_bytes.extend(encode_varuint(int(v_idx)))
            cprops["triangleIndexBytes"] = bytes(idx_bytes)
        for k, v in comp.items():
            if k in SKIP_KEYS or k not in sch["props"]:
                continue
            ptype = sch["props"][k]["type"]
            if ptype == "Id":
                if k == "assetId":
                    cprops[k] = asset_id_to_index[v]
                else:
                    cprops[k] = rml_id_to_obj_idx[v]
            else:
                cprops[k] = v
        emit_obj(ctype, cprops)

    # Emit CubicEaseInterpolators into Artboard m_Objects right after scene components
    for (x1, y1, x2, y2), _ in interpolators:
        emit_obj("CubicEaseInterpolator", {"x1": x1, "y1": y1, "x2": x2, "y2": y2})

    # Emit LinearAnimations BEFORE StateMachines so m_Artboard->animationCount() is ready!
    for anim in animations:
        aprops = {}
        asch = schemas["LinearAnimation"]
        for k, v in anim.items():
            if k in SKIP_KEYS or k not in asch["props"]:
                continue
            # Avoid writing workStart/workEnd 4294967295 sentinel when enableWorkArea is false
            if k in ("workStart", "workEnd") and not anim.get("enableWorkArea", False):
                continue
            aprops[k] = v
        emit_obj("LinearAnimation", aprops)

        for ko in anim.get("children", []):
            if ko.get("type") != "KeyedObject":
                continue
            target_obj_idx = rml_id_to_obj_idx[ko["objectId"]]
            emit_obj("KeyedObject", {"objectId": target_obj_idx})

            for kp in ko.get("children", []):
                if kp.get("type") != "KeyedProperty":
                    continue
                emit_obj("KeyedProperty", {"propertyKey": kp["propertyKey"]})

                for kf in kp.get("children", []):
                    kftype = kf["type"]
                    kfsch = schemas[kftype]
                    kfprops = {}
                    for k, v in kf.items():
                        if k in SKIP_KEYS or k not in kfsch["props"]:
                            continue
                        if kfsch["props"][k]["type"] == "Id":
                            kfprops[k] = rml_id_to_obj_idx[v]
                        else:
                            kfprops[k] = v
                    # Attach nested CubicEaseInterpolator id if present
                    for sub in kf.get("children", []):
                        if sub.get("type") == "CubicEaseInterpolator":
                            kfprops["interpolatorId"] = get_interpolator_idx(sub)
                    emit_obj(kftype, kfprops)

    # Emit StateMachines
    for sm in state_machines:
        emit_obj("StateMachine", {"name": sm.get("name", "PetStateMachine")})
        sm_children = sm.get("children", [])
        inputs = [c for c in sm_children if c["type"] in ("StateMachineNumber", "StateMachineBool", "StateMachineTrigger")]
        layers = [c for c in sm_children if c["type"] == "StateMachineLayer"]

        input_id_to_idx = {}
        for idx, inp in enumerate(inputs):
            input_id_to_idx[inp["id"]] = idx
            isch = schemas[inp["type"]]
            iprops = {}
            for k, v in inp.items():
                if k in SKIP_KEYS or k not in isch["props"]:
                    continue
                iprops[k] = v
            emit_obj(inp["type"], iprops)

        for layer in layers:
            emit_obj("StateMachineLayer", {"name": layer.get("name", "Layer")})
            states = layer.get("children", [])
            state_id_to_idx = {}
            for sidx, st in enumerate(states):
                if "id" in st and st["id"]:
                    state_id_to_idx[st["id"]] = sidx

            for st in states:
                stype = st["type"]
                ssch = schemas[stype]
                sprops = {}
                for k, v in st.items():
                    if k in SKIP_KEYS or k not in ssch["props"]:
                        continue
                    if k == "animationId":
                        sprops[k] = anim_id_to_idx[v]
                    elif k == "inputId":
                        sprops[k] = input_id_to_idx[v]
                    else:
                        sprops[k] = v
                emit_obj(stype, sprops)

                # Children of a state: BlendAnimation1D (if BlendState1DInput) + StateTransitions
                for sub in st.get("children", []):
                    subtype = sub["type"]
                    if subtype == "BlendAnimation1D":
                        emit_obj("BlendAnimation1D", {
                            "animationId": anim_id_to_idx[sub["animationId"]],
                            "value": sub.get("value", 0.0),
                        })
                    elif subtype == "StateTransition":
                        tsch = schemas["StateTransition"]
                        tprops = {}
                        for k, v in sub.items():
                            if k in SKIP_KEYS or k not in tsch["props"]:
                                continue
                            if k == "stateToId":
                                tprops[k] = state_id_to_idx[v]
                            else:
                                tprops[k] = v
                        for tchild in sub.get("children", []):
                            if tchild.get("type") == "CubicEaseInterpolator":
                                tprops["interpolatorId"] = get_interpolator_idx(tchild)
                        emit_obj("StateTransition", tprops)

                        for cond in sub.get("children", []):
                            ctype = cond["type"]
                            if not ctype.endswith("Condition"):
                                continue
                            csch = schemas[ctype]
                            cprops = {}
                            for k, v in cond.items():
                                if k in SKIP_KEYS or k not in csch["props"]:
                                    continue
                                if k == "inputId":
                                    cprops[k] = input_id_to_idx[v]
                                else:
                                    cprops[k] = v
                            emit_obj(ctype, cprops)

    # 6. Serialize binary .riv (RIVE v7.0)
    buf = bytearray()
    buf.extend(b"RIVE")
    buf.extend(encode_varuint(7))  # majorVersion
    buf.extend(encode_varuint(0))  # minorVersion
    buf.extend(encode_varuint(0))  # fileId

    # ToC property keys + 4-per-uint32 2-bit backing types (matching RuntimeHeader::read)
    sorted_pkeys = sorted(used_prop_types.keys())
    for pk in sorted_pkeys:
        buf.extend(encode_varuint(pk))
    buf.extend(encode_varuint(0))  # ToC terminator

    for i in range(0, len(sorted_pkeys), 4):
        chunk = sorted_pkeys[i:i + 4]
        word = 0
        for j, pk in enumerate(chunk):
            word |= (used_prop_types[pk] & 0x3) << (j * 2)
        buf.extend(struct.pack("<I", word))

    # Object stream
    for tk, props in objects_stream:
        buf.extend(encode_varuint(tk))
        for pk, pt, val in props:
            buf.extend(encode_varuint(pk))
            buf.extend(encode_prop_value(pt, val))
        buf.extend(encode_varuint(0))  # Object property terminator

    os.makedirs(os.path.dirname(OUT_RIV), exist_ok=True)
    with open(OUT_RIV, "wb") as f:
        f.write(buf)

    print(f"Successfully compiled {OUT_RIV} ({len(buf):,} bytes, {len(objects_stream)} objects, {len(sorted_pkeys)} ToC keys)")


if __name__ == "__main__":
    main()
