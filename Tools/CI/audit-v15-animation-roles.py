#!/usr/bin/env python3
"""Inspect pinned real motion sources against the original walker rig.

This builds a review packet, not an automatic retarget map. Exact source
animation names, channel targets, original timing and rest transforms are
retained. No candidate clip is treated as a live animation binding.
"""
import argparse
import hashlib
import importlib.util
import json
import math
import re
import struct
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location(
    "v14audit", HERE / "audit-v14-character-intake.py")
AUDIT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(AUDIT)

ROLES = ("idle", "walk", "run", "turn", "sit", "reach", "door", "shop",
         "entry", "exit", "steer", "seat", "ride", "trainDoor", "airCabin",
         "domainTransition", "look", "wave")
# Explicit labels only. A candidate still requires visual/semantic review.
# In particular a generic sit clip is not automatically a vehicle seat clip.
ALIASES = {
    "idle": {"idle", "idle stand", "standing idle"},
    "walk": {"walk", "walking", "walk forward"},
    "run": {"run", "running", "run forward", "sprint"},
    "turn": {"turn", "turn left", "turn right", "turn in place"},
    "sit": {"sit", "sitting", "sit down"},
    "reach": {"reach", "reaching", "reach forward", "interact left", "interact right", "pick up"},
    "door": {"open door", "close door", "door open", "door close"},
    "shop": {"shop", "shopping", "checkout"},
    "entry": {"vehicle enter", "enter vehicle", "car enter"},
    "exit": {"vehicle exit", "exit vehicle", "car exit"},
    "steer": {"steer", "steering"},
    "seat": {"vehicle seated", "passenger seated", "car seated"},
    "ride": {"ride", "riding", "bicycle ride"},
    "trainDoor": {"train door open", "train door close"},
    "airCabin": {"aircraft cabin", "aircraft seated"},
    "domainTransition": {"domain transition"},
    "look": {"look around", "look"},
    "wave": {"wave", "waving"},
}
# These exact source labels describe a held posture, not a complete
# transition or a steering animation. Do not promote them to motion roles.
POSE_ALIASES = {"sit": ("sit",), "drive": ("seat", "steer")}
SOURCE_JOINTS = {
    "root": "hips",
    "torso": "spine",
    "head": "head",
    "arm-left": "upperarm_L",
    "arm-right": "upperarm_R",
    "leg-left": "thigh_L",
    "leg-right": "thigh_R",
}
ROLE_REQUIRED = {
    "run": ("hips", "spine", "thigh_L", "thigh_R", "calf_L", "calf_R",
            "foot_L", "foot_R", "upperarm_L", "upperarm_R", "forearm_L", "forearm_R"),
    "turn": ("hips", "spine", "thigh_L", "thigh_R", "calf_L", "calf_R",
             "foot_L", "foot_R"),
    "sit": ("hips", "spine", "thigh_L", "thigh_R", "calf_L", "calf_R", "foot_L", "foot_R"),
    "reach": ("spine", "upperarm_L", "upperarm_R", "forearm_L", "forearm_R",
              "hand_L", "hand_R"),
    "seat": ("hips", "spine", "thigh_L", "thigh_R", "calf_L", "calf_R"),
    "steer": ("spine", "upperarm_L", "upperarm_R", "forearm_L", "forearm_R",
              "hand_L", "hand_R"),
}
WALKER_ROLES = {"idle": "idle", "walk": "walk",
                "look": "look_around", "wave": "wave"}
MOTION_ROLES = {
    "walk-normal-07_01.bvh": "walk",
    "walk-slow-07_04.bvh": "walk",
    "walk-brisk-07_12.bvh": "walk",
    "turn-in-place-69_16.bvh": "turn",
    "turn-in-place-opposite-69_18.bvh": "turn",
    "walk-turn-right-90-69_20.bvh": "turn",
    "walk-turn-left-90-69_24.bvh": "turn",
}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def label(value):
    require(isinstance(value, str) and len(value.encode("utf-8")) <= 256,
            "unbounded animation or joint label")
    value = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", value)
    return " ".join(re.sub(r"[^a-z0-9]+", " ", value.lower()).split())


def finite_vector(value, size, cap):
    require(isinstance(value, list) and len(value) == size and
            all(type(x) in (float, int) and math.isfinite(x) and abs(x) <= cap
                for x in value), "invalid rest transform")
    return value


def quaternion(value):
    result = finite_vector(value, 4, 1.001)
    require(abs(sum(x * x for x in result) - 1.0) <= 0.005,
            "nonunit rest or key rotation")
    return result


def hierarchy(nodes):
    require(0 < len(nodes) <= 1024, "node count")
    parents = [None] * len(nodes)
    for index, node in enumerate(nodes):
        children = node.get("children", [])
        require(len(children) == len(set(children)), "duplicate child")
        for child in children:
            require(type(child) is int and 0 <= child < len(nodes) and
                    child != index and parents[child] is None,
                    "invalid parent relationship")
            parents[child] = index
    paths = []
    for index in range(len(nodes)):
        chain, visited = [], set()
        cursor = index
        while cursor is not None:
            require(cursor not in visited, "cyclic rig hierarchy")
            visited.add(cursor)
            name = nodes[cursor].get("name", "")
            label(name)
            chain.append({"index": cursor, "name": name})
            cursor = parents[cursor]
        paths.append(list(reversed(chain)))
    return parents, paths


def glb_document(data):
    require(len(data) >= 20 and struct.unpack_from("<4sII", data) ==
            (b"glTF", 2, len(data)), "GLB header")
    json_size, kind = struct.unpack_from("<II", data, 12)
    require(kind == 0x4e4f534a and 0 < json_size <= len(data) - 20,
            "GLB JSON chunk")
    document = json.loads(data[20:20 + json_size])
    offset = 20 + json_size
    require(offset + 8 <= len(data), "missing GLB binary")
    size, kind = struct.unpack_from("<II", data, offset)
    require(kind == 0x004e4942 and offset + 8 + size == len(data),
            "GLB binary extent")
    return document, memoryview(data)[offset + 8:]


def float_accessor(doc, binary, index, expected_type):
    access = doc["accessors"]
    require(type(index) is int and 0 <= index < len(access), "accessor index")
    row = access[index]
    require(row["componentType"] == 5126 and row["type"] == expected_type and
            "sparse" not in row and not row.get("normalized", False),
            "unsupported animation accessor")
    widths = {"SCALAR": 1, "VEC3": 3, "VEC4": 4}
    width = widths[expected_type]
    count = row["count"]
    require(type(count) is int and 0 < count <= 100000, "animation key extent")
    view = doc["bufferViews"][row["bufferView"]]
    require(view["buffer"] == 0, "external animation data")
    stride = view.get("byteStride", width * 4)
    base = view.get("byteOffset", 0)
    offset = row.get("byteOffset", 0)
    length = view["byteLength"]
    require(all(type(v) is int and v >= 0 for v in (base, offset, length)) and
            width * 4 <= stride <= 252 and stride % 4 == 0 and
            base + length <= len(binary) and
            offset + (count - 1) * stride + width * 4 <= length,
            "animation accessor buffer range")
    values = []
    fmt = "<" + "f" * width
    for i in range(count):
        value = struct.unpack_from(fmt, binary, base + offset + i * stride)
        require(all(math.isfinite(v) and abs(v) <= 1e7 for v in value),
                "nonfinite animation key")
        values.append(value)
    return values


def rest_transform(node):
    if "matrix" in node:
        return {"matrix": finite_vector(node["matrix"], 16, 100000)}
    return {
        "translation": finite_vector(node.get("translation", [0, 0, 0]), 3, 100000),
        "rotation": quaternion(node.get("rotation", [0, 0, 0, 1])),
        "scale": finite_vector(node.get("scale", [1, 1, 1]), 3, 100000),
    }


def candidate_roles(name):
    normalized = label(name)
    return [role for role in ROLES if normalized in ALIASES[role]]


def inspect_model(data, row, dependencies):
    verified = AUDIT.glb(data, row, dependencies)
    doc, binary = glb_document(data)
    nodes = doc["nodes"]
    parents, paths = hierarchy(nodes)
    joints = sorted(set(i for skin in doc["skins"] for i in skin["joints"]))
    joint_set = set(joints)
    rig = []
    for i in joints:
        rig.append({"index": i, "name": nodes[i].get("name", ""),
                    "parent": parents[i], "path": paths[i],
                    "rest": rest_transform(nodes[i])})
    clips = []
    for clip_index, animation in enumerate(doc["animations"]):
        name = animation.get("name", "")
        candidates = candidate_roles(name)
        targets = set()
        summary = []
        unsupported = []
        for channel in animation["channels"]:
            target = channel["target"]
            node = target["node"]
            path = target["path"]
            key = (node, path)
            require(key not in targets, "duplicate channel target")
            targets.add(key)
            sampler = animation["samplers"][channel["sampler"]]
            interpolation = sampler.get("interpolation", "LINEAR")
            if path == "weights" or path not in ("rotation", "translation", "scale"):
                unsupported.append(path)
                continue
            times = [v[0] for v in float_accessor(doc, binary, sampler["input"], "SCALAR")]
            require(times[0] >= 0 and all(b > a for a, b in zip(times, times[1:])),
                    "nonmonotonic key times")
            values = float_accessor(doc, binary, sampler["output"],
                                    "VEC4" if path == "rotation" else "VEC3")
            factor = 3 if interpolation == "CUBICSPLINE" else 1
            require(len(values) == len(times) * factor, "key/value count mismatch")
            keys = values[1::3] if factor == 3 else values
            nonrest_rotation = False
            if path == "rotation":
                for value in keys:
                    quaternion(list(value))
                node_rest = rest_transform(nodes[node])
                if "rotation" in node_rest:
                    rest = node_rest["rotation"]
                    # q and -q denote the same orientation. A two-key
                    # held posture can differ from the authored bind pose.
                    nonrest_rotation = any(
                        1 - abs(sum(x * y for x, y in zip(rest, value))) > 1e-5
                        for value in keys)
            if path == "scale":
                require(all(all(x > 0 for x in value) for value in keys),
                        "nonpositive scale")
            moving = any(any(abs(a - b) > 1e-6 for a, b in zip(keys[0], v))
                         for v in keys[1:])
            summary.append({"node": node, "nodeName": nodes[node].get("name", ""),
                            "path": path, "interpolation": interpolation,
                            "keyCount": len(times), "start": times[0], "end": times[-1],
                            "changes": moving, "skinJoint": node in joint_set,
                            "nonRestRotation": nonrest_rotation})
        rotating = sorted({x["node"] for x in summary
                           if x["path"] == "rotation" and x["skinJoint"] and x["changes"]})
        root_channels = [x["node"] for x in summary
                         if x["path"] == "translation" and x["changes"]]
        held_joints = sorted({x["node"] for x in summary
                              if x["path"] == "rotation" and x["skinJoint"] and
                              x["nonRestRotation"]})
        poses = list(POSE_ALIASES.get(label(name), ())) if not rotating and held_joints else []
        clips.append({"index": clip_index, "name": name, "roleCandidates": candidates,
                      "poseCandidates": poses,
                      "channels": summary, "changingJointRotations": rotating,
                      "nonRestJointRotations": held_joints,
                      "translationChannels": root_channels,
                      "unsupportedChannels": sorted(set(unsupported)),
                      "runtimeAdmitted": False})
    require(len(clips) == len(verified["clips"]), "authored clip count")
    return {"path": row["path"], "sha256": row["sha256"], "license": row["license"],
            "rig": rig, "skinCount": len(doc["skins"]), "clips": clips,
            "runtimeAdmitted": False}


def walker_target(root):
    manifest = json.loads((root / "RIG.json").read_bytes())
    require(manifest["schema"] == 1 and
            {x["lod"] for x in manifest["records"]} == {0, 1, 2}, "walker rig identity")
    target = next(x for x in manifest["records"] if x["lod"] == 2)
    nodes = target["nodes"]
    joints = target["joints"]
    require(len(joints) == 55 and len(nodes) == 57, "original target extent")
    result = []
    for i in joints:
        chain = []
        cursor = i
        visited = set()
        while cursor is not None:
            require(type(cursor) is int and 0 <= cursor < len(nodes) and
                    cursor not in visited, "target hierarchy")
            visited.add(cursor)
            chain.append({"index": cursor, "name": nodes[cursor]["name"]})
            cursor = nodes[cursor].get("parent")
        result.append({"index": i, "name": nodes[i]["name"],
                       "path": list(reversed(chain)),
                       "rest": nodes[i]["rest"]})
    return {"sourceSHA256": target["sourceSHA256"], "joints": result,
            "clips": [x["name"] for x in target["clips"]]}


def name_review(source, target):
    # Exact normalized name matches are only a queue for human inspection.
    # They cannot establish corresponding local basis axes or limb lengths.
    target_by_name = {}
    for joint in target["joints"]:
        target_by_name.setdefault(label(joint["name"]), []).append(joint["index"])
    return [{"sourceIndex": j["index"], "sourceName": j["name"],
             "targetIndices": target_by_name.get(label(j["name"]), []),
             "basisReviewed": False}
            for j in source["rig"]]


def articulation_review(source, target):
    # This packet is deliberately restricted to the exact seven-joint
    # source family. The table is an anatomical review proposal, never a
    # calibrated rotation-basis mapping or a production binding.
    target_by_name = {joint["name"]: joint for joint in target["joints"]}
    source_by_name = {joint["name"]: joint for joint in source["rig"]}
    if set(source_by_name) != set(SOURCE_JOINTS):
        return {"family": "unrecognized", "proposedPairs": [],
                "roles": [], "runtimeAdmitted": False}
    pairs = []
    for source_name, target_name in SOURCE_JOINTS.items():
        require(target_name in target_by_name, "review target joint missing")
        left, right = source_by_name[source_name], target_by_name[target_name]
        pairs.append({"sourceIndex": left["index"], "sourceName": source_name,
                      "targetIndex": right["index"], "targetName": target_name,
                      "sourceRest": left["rest"], "targetRest": right["rest"],
                      "sourcePath": left["path"], "targetPath": right["path"],
                      "basisReviewed": False})
    covered = {row["targetName"] for row in pairs}
    roles = []
    for role, required in ROLE_REQUIRED.items():
        missing = [name for name in required if name not in covered]
        roles.append({"role": role, "requiredTargetJoints": list(required),
                      "coveredTargetJoints": [name for name in required if name in covered],
                      "missingTargetJoints": missing,
                      "completeArticulation": not missing,
                      "runtimeAdmitted": False})
    return {"family": "seven-joint-stylized", "proposedPairs": pairs,
            "roles": roles, "runtimeAdmitted": False}


def inspect_motion(data, row):
    source = AUDIT.bvh(data, row)
    role = MOTION_ROLES[Path(row["path"]).name]
    return {"path": row["path"], "sha256": row["sha256"], "license": row["license"],
            "roleCandidates": [role], "joints": source["joints"],
            "frames": source["frames"], "frameTime": source["frameTime"],
            "durationSeconds": source["durationSeconds"], "runtimeAdmitted": False}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("staging", type=Path)
    parser.add_argument("walker", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    lock = json.loads(AUDIT.LOCK.read_bytes())
    require(lock["schema"] == 1, "source lock")
    target = walker_target(args.walker)
    require(set(target["clips"]) == set(WALKER_ROLES.values()), "original target clips")
    models, motions = [], []
    dependencies = {x["path"] for x in lock["files"] if x["kind"] == "dependency"}
    for row in lock["files"]:
        if row["kind"] not in ("model", "animation"):
            continue
        with zipfile.ZipFile(args.staging / row["archive"]) as archive:
            raw = AUDIT.exact(archive, row)
        if row["kind"] == "model":
            model = inspect_model(raw, row, dependencies)
            model["nameReview"] = name_review(model, target)
            model["articulationReview"] = articulation_review(model, target)
            models.append(model)
        else:
            motions.append(inspect_motion(raw, row))
    require(len(models) == 13 and len(motions) == 7 and
            sum(len(m["clips"]) for m in models) == 416, "locked source count")
    candidates = {role: [] for role in ROLES}
    pose_sources = {role: [] for role in ROLES}
    for model in models:
        reviews = {row["role"]: row for row in model["articulationReview"]["roles"]}
        for clip in model["clips"]:
            if clip["unsupportedChannels"]:
                continue
            for role in clip["roleCandidates"]:
                if clip["changingJointRotations"]:
                    review = reviews.get(role)
                    candidates[role].append({"path": model["path"],
                                             "sha256": model["sha256"],
                                             "clipIndex": clip["index"], "name": clip["name"],
                                             "missingTargetJoints": review["missingTargetJoints"] if review else [],
                                             "requiresBasisReview": True})
            for role in clip["poseCandidates"]:
                review = reviews.get(role)
                pose_sources[role].append({"path": model["path"],
                                           "sha256": model["sha256"],
                                           "clipIndex": clip["index"], "name": clip["name"],
                                           "missingTargetJoints": review["missingTargetJoints"] if review else [],
                                           "motionProvided": False,
                                           "requiresBasisReview": True})
    for motion in motions:
        for role in motion["roleCandidates"]:
            candidates[role].append({"path": motion["path"], "sha256": motion["sha256"]})
    roles = [{"role": role, "walkerClip": WALKER_ROLES.get(role),
              "candidateSources": candidates[role],
              "poseSources": pose_sources[role],
              "review": "original-bound" if role in WALKER_ROLES else
                        "mapping-review-required" if candidates[role] else
                        "pose-only-review-required" if pose_sources[role] else "source-missing"}
             for role in ROLES]
    result = {"schema": 1, "sourceCommit": lock["sourceCommit"],
              "target": target, "models": models, "motions": motions,
              "roles": roles, "newRuntimeBindings": 0}
    args.report.parent.mkdir(parents=True, exist_ok=True)
    encoded = (json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode()
    args.report.write_bytes(encoded)
    print("V15_ANIMATION_ROLE_SOURCE_REVIEW PASS",
          json.dumps({"models": len(models), "motions": len(motions),
                      "clips": sum(len(m["clips"]) for m in models),
                      "roles": {r["role"]: r["review"] for r in roles},
                      "motionCandidates": {r["role"]: len(r["candidateSources"]) for r in roles},
                      "poseCandidates": {r["role"]: len(r["poseSources"]) for r in roles},
                      "newRuntimeBindings": 0, "sha256": digest(encoded)}, sort_keys=True))


if __name__ == "__main__":
    main()
