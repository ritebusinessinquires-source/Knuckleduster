"""The fighter body as skinned meshes: one glTF binary holding a mesh for each body block, all
skinned to one skeleton whose joints are named after the body parts.

Usage: python3 tools/make_skinned_body.py <out.glb>

Every block is a rounded box at its exact size (studs; the importer takes one glTF unit as one
stud), placed where it stands in the rest pose. Near a joint (waist, elbows, hips, knees) its
vertices are weighted partly to the neighbouring part's joint, half and half right at the joint,
fading to nothing a short way in. Both blocks meeting at a joint end on the same ring of
vertices with the same weights, so when the joint bends the two meshes stretch round the bend
together as one surface: no seam, no ridge, no knuckle. The shoulders and the neck stay apart
(the R6 look: arms hang beside the chest, the head sits on top).

Roblox skins a MeshPart's mesh joints to Bones of the same name or, with no Bones, to the
connected parts of the same model that carry the joint's name. The game builds every body
block as a MeshPart from these meshes (AssetService:CreateMeshPartAsync), named after its
joint, so the engine bends the meshes with the physics parts by itself: nothing runs per frame.

Upload the .glb as a Model asset owned by the game's group (Open Cloud:
POST https://apis.roblox.com/assets/v1/assets, assetType "Model", content type
model/gltf-binary). Each MeshPart in the uploaded model holds a mesh id; src/shared/Body.luau
(Body.SkinMeshes) lists them.

Every vertex's texture coordinate is the middle of the image (0.5, 0.5). A Humanoid paints its
body parts' colours (and classic clothing) through a texture it composites from each part's UVs;
a part samples its own colour only well inside its area of that texture. With no UVs (all 0, 0)
every block sampled its area's corner and showed a blend of the neighbouring parts' colours (the
build 27 upload: the left arm came out half shirt-coloured, trousers came out skin-coloured).

The model must be built with the right side at glTF's -X (RIGHT_X): checked on the build 27 upload
(model asset 83884173752893), whose MeshParts came in at Body.luau's positions with the right side
at +X, every one with HasSkinnedMesh set and its joints' bind positions in its mesh data.
"""
import json, struct, sys
import numpy as np

# name: centre in the rest pose (pelvis at the origin, glTF axes), size, edge radius,
#       top end, bottom end ("round" = an outer end, or the part a joint there joins)
SHOULDER_X, HIP_X = 1.5, 0.5
# glTF characters face +Z with their right hand at -X; the importer turns the model round to face
# Roblox's -Z, which puts the right side at Roblox's +X, where Body.luau builds it.
RIGHT_X = -1
PARTS = {
    "LowerTorso": ((0, 0, 0), (2, 0.7, 1), 0.22, "UpperTorso", "Legs"),
    "UpperTorso": ((0, 1.2, 0), (2, 1.7, 1), 0.22, "round", "LowerTorso"),
}
for side, sx in (("Right", RIGHT_X), ("Left", -RIGHT_X)):
    PARTS[f"{side}UpperArm"] = ((SHOULDER_X * sx, 1.25, 0), (1, 1.6, 1), 0.2, "round", f"{side}LowerArm")
    PARTS[f"{side}LowerArm"] = ((SHOULDER_X * sx, -0.25, 0), (1, 1.4, 1), 0.2, f"{side}UpperArm", "round")
    PARTS[f"{side}UpperLeg"] = ((HIP_X * sx, -1.05, 0), (0.94, 1.4, 1), 0.2, "LowerTorso", f"{side}LowerLeg")
    PARTS[f"{side}LowerLeg"] = ((HIP_X * sx, -2.45, 0), (0.94, 1.4, 1), 0.2, f"{side}UpperLeg", "round")

# the skeleton: joint -> parent joint (each joint sits at its part's centre, unrotated)
PARENT = {"LowerTorso": None, "UpperTorso": "LowerTorso"}
for side in ("Right", "Left"):
    PARENT[f"{side}UpperArm"] = "UpperTorso"
    PARENT[f"{side}LowerArm"] = f"{side}UpperArm"
    PARENT[f"{side}UpperLeg"] = "LowerTorso"
    PARENT[f"{side}LowerLeg"] = f"{side}UpperLeg"
JOINTS = list(PARENT)

BLEND = {  # how far into a block (studs) a joint's bend reaches, by the joint's kind
    "waist": 0.3, "hipTorso": 0.3, "hipLeg": 0.35, "elbow": 0.35, "knee": 0.35,
}
ARC = 6  # segments per rounded corner (and per rounded end)
SIDE_STEP = 0.2  # flat sides are split this finely, so a bend can curve across them
BLEND_STEP = 0.04  # ring spacing inside a bend
PLAIN_STEP = 0.3  # ring spacing elsewhere


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def ring(hx, hz, rho):
    """A rounded rectangle round the block's axis: an inner rectangle (hx, hz half sizes) grown by
    rho. Returns points (x, z) and their outward directions (unit, in the x-z plane)."""
    pts, dirs = [], []
    corners = [((hx, hz), 0.0), ((-hx, hz), 90.0), ((-hx, -hz), 180.0), ((hx, -hz), 270.0)]
    for i, ((cx, cz), a0) in enumerate(corners):
        for k in range(ARC + 1):
            a = np.radians(a0 + 90.0 * k / ARC)
            d = (np.cos(a), np.sin(a))
            pts.append((cx + rho * d[0], cz + rho * d[1]))
            dirs.append(d)
        # the flat side to the next corner
        (nx, nz), _ = corners[(i + 1) % 4]
        last = pts[-1]
        nxt = (nx + rho * np.cos(np.radians(a0 + 90)), nz + rho * np.sin(np.radians(a0 + 90)))
        length = np.hypot(nxt[0] - last[0], nxt[1] - last[1])
        n = max(1, int(np.ceil(length / SIDE_STEP)))
        d = dirs[-1]
        for j in range(1, n):
            t = j / n
            pts.append((last[0] + (nxt[0] - last[0]) * t, last[1] + (nxt[1] - last[1]) * t))
            dirs.append(d)
    return np.array(pts), np.array(dirs)


def y_samples(h, top_round, bottom_round, r, top_blend, bottom_blend):
    """Heights of the rings (block space, -h..h): rounded ends follow a quarter circle, bends are
    sampled finely, the rest coarsely. Returns (y, theta) with theta the rounding angle (0 on the
    sides, +-90 degrees on a rounded end's flat top)."""
    lo = -h + (r if bottom_round else 0)
    hi = h - (r if top_round else 0)
    ys = set()
    ys.add(lo); ys.add(hi)
    if bottom_blend:
        for y in np.arange(lo, lo + bottom_blend + 1e-9, BLEND_STEP):
            ys.add(round(float(y), 5))
    if top_blend:
        for y in np.arange(hi, hi - top_blend - 1e-9, -BLEND_STEP):
            ys.add(round(float(y), 5))
    a = lo + (bottom_blend or 0)
    b = hi - (top_blend or 0)
    if b > a:
        n = max(1, int(np.ceil((b - a) / PLAIN_STEP)))
        for k in range(n + 1):
            ys.add(round(a + (b - a) * k / n, 5))
    out = [(y, 0.0) for y in sorted(ys)]
    if bottom_round:
        out = [(lo - r * np.sin(np.radians(90 - 90 * k / ARC)), -(90 - 90 * k / ARC)) for k in range(ARC)] + out
    if top_round:
        out = out + [(hi + r * np.sin(np.radians(90 * k / ARC)), 90 * k / ARC) for k in range(1, ARC + 1)]
    return out


def block(name):
    centre, size, r, top, bottom = PARTS[name]
    hx, hy, hz = (s / 2 for s in size)
    ix, iz = hx - r, hz - r
    top_round, bottom_round = top == "round", bottom == "round"

    def blend_of(end):
        if end == "round":
            return None
        if name == "LowerTorso":
            return BLEND["waist"] if end == "UpperTorso" else BLEND["hipTorso"]
        if name == "UpperTorso":
            return BLEND["waist"]
        if "Arm" in name:
            return BLEND["elbow"]
        if end == "LowerTorso":
            return BLEND["hipLeg"]
        return BLEND["knee"]

    tb, bb = blend_of(top), blend_of(bottom)
    P, N, W = [], [], []

    def weights(x, y):
        """Joint weights of a point at block-space height y (x for the hips' left/right split)."""
        w = {name: 1.0}
        for end, blend, plane in ((top, tb, hy), (bottom, bb, -hy)):
            if not blend:
                continue
            d = abs(plane - y)
            share = 0.5 * (1 - smoothstep(0.0, blend, d))
            if share <= 1e-4:
                continue
            w[name] -= share
            if end == "Legs":
                right = float(smoothstep(-0.1, 0.1, (x + centre[0]) * RIGHT_X))
                if right > 1e-4:
                    w["RightUpperLeg"] = w.get("RightUpperLeg", 0) + share * right
                if right < 1 - 1e-4:
                    w["LeftUpperLeg"] = w.get("LeftUpperLeg", 0) + share * (1 - right)
            else:
                w[end] = w.get(end, 0) + share
        return w

    def add(p, n, wt):
        P.append((p[0] + centre[0], p[1] + centre[1], p[2] + centre[2]))
        N.append(n)
        W.append(wt)
        return len(P) - 1

    I = []
    rings = []
    for y, theta in y_samples(hy, top_round, bottom_round, r, tb, bb):
        c, s = np.cos(np.radians(theta)), np.sin(np.radians(theta))
        pts, dirs = ring(ix, iz, r * c)
        idx = []
        for (x, z), (dx, dz) in zip(pts, dirs):
            idx.append(add((x, y, z), (c * dx, s, c * dz), weights(x, y)))
        rings.append(idx)
    m = len(rings[0])
    for a, b in zip(rings, rings[1:]):
        for k in range(m):
            k2 = (k + 1) % m
            # outward-facing (counter-clockwise seen from outside, y up)
            I += [(a[k], b[k2], a[k2]), (a[k], b[k], b[k2])]

    # flat caps: concentric rings down to the axis, so a cap can bend smoothly too
    for end_ring, up in ((rings[-1], 1), (rings[0], -1)):
        base = [P[i] for i in end_ring]
        y = base[0][1] - centre[1]
        layers = []
        for f in (1.0, 0.75, 0.5, 0.25):
            idx = []
            for p in base:
                x = (p[0] - centre[0]) * f
                z = (p[2] - centre[2]) * f
                idx.append(add((x, y, z), (0, up, 0), weights(x, y)))
            layers.append(idx)
        mid = add((0, y, 0), (0, up, 0), weights(0, y))
        for a, b in zip(layers, layers[1:]):
            for k in range(m):
                k2 = (k + 1) % m
                if up > 0:
                    I += [(a[k], b[k2], a[k2]), (a[k], b[k], b[k2])]
                else:
                    I += [(a[k], a[k2], b[k2]), (a[k], b[k2], b[k])]
        last = layers[-1]
        for k in range(m):
            k2 = (k + 1) % m
            I += [(last[k], mid, last[k2])] if up > 0 else [(last[k], last[k2], mid)]

    P = np.array(P, np.float32)
    N = np.array(N, np.float32)
    N /= np.linalg.norm(N, axis=1, keepdims=True)
    J = np.zeros((len(W), 4), np.uint8)
    WW = np.zeros((len(W), 4), np.float32)
    for i, w in enumerate(W):
        items = sorted(((v, k) for k, v in w.items() if v > 1e-4), reverse=True)[:4]
        total = sum(v for v, _ in items)
        for j, (v, k) in enumerate(items):
            J[i, j] = JOINTS.index(k)
            WW[i, j] = v / total
    return P, N, J, WW, np.array(I, np.uint32)


def check_winding(P, I, centre):
    """Most triangles should face away from the block's centre."""
    a, b, c = P[I[:, 0]], P[I[:, 1]], P[I[:, 2]]
    n = np.cross(b - a, c - a)
    out = (a + b + c) / 3 - np.array(centre, np.float32)
    area = np.linalg.norm(n, axis=1)
    good = (np.einsum("ij,ij->i", n, out) > 0) | (area < 1e-7)
    return good.mean()


def write_glb(path):
    blobs, views, accessors, meshes, nodes = [], [], [], [], []
    buf = b""

    def blob(data, target=None):
        nonlocal buf
        while len(buf) % 4:
            buf += b"\0"
        views.append({"buffer": 0, "byteOffset": len(buf), "byteLength": len(data), **({"target": target} if target else {})})
        buf += data
        return len(views) - 1

    def accessor(arr, ctype, typ, target=None, minmax=False):
        v = blob(arr.tobytes(), target)
        a = {"bufferView": v, "componentType": ctype, "count": len(arr) if arr.ndim > 1 else arr.size, "type": typ}
        if minmax:
            a["min"] = arr.min(0).tolist()
            a["max"] = arr.max(0).tolist()
        accessors.append(a)
        return len(accessors) - 1

    # joints first (nodes 0..n-1), translations relative to their parents
    for j in JOINTS:
        c = np.array(PARTS[j][0], float)
        p = PARENT[j]
        rel = c - (np.array(PARTS[p][0], float) if p else 0)
        node = {"name": j, "translation": [float(x) for x in rel]}
        kids = [JOINTS.index(k) for k in JOINTS if PARENT[k] == j]
        if kids:
            node["children"] = kids
        nodes.append(node)
    # inverse bind matrices: each joint at its part's centre, unrotated (column-major)
    ibm = []
    for j in JOINTS:
        c = PARTS[j][0]
        m = np.identity(4, np.float32)
        m[0:3, 3] = [-c[0], -c[1], -c[2]]
        ibm.append(m.T.flatten())
    ibm_acc = accessor(np.array(ibm, np.float32).reshape(len(JOINTS), 16), 5126, "MAT4")
    skin = {"joints": list(range(len(JOINTS))), "inverseBindMatrices": ibm_acc, "skeleton": 0, "name": "KD_Skeleton"}

    mesh_nodes = []
    report = []
    for name in PARTS:
        P, N, J, W, I = block(name)
        report.append((name, len(P), len(I), check_winding(P, I, PARTS[name][0]), P.min(0).round(3), P.max(0).round(3)))
        prim = {
            "attributes": {
                "POSITION": accessor(P, 5126, "VEC3", 34962, True),
                "NORMAL": accessor(N, 5126, "VEC3", 34962),
                "TEXCOORD_0": accessor(np.full((len(P), 2), 0.5, np.float32), 5126, "VEC2", 34962),
                "JOINTS_0": accessor(J, 5121, "VEC4", 34962),
                "WEIGHTS_0": accessor(W, 5126, "VEC4", 34962),
            },
            "indices": accessor(I.flatten(), 5125, "SCALAR", 34963),
            "mode": 4,
        }
        meshes.append({"name": f"KD_{name}", "primitives": [prim]})
        nodes.append({"name": f"KD_{name}", "mesh": len(meshes) - 1, "skin": 0})
        mesh_nodes.append(len(nodes) - 1)

    nodes.append({"name": "KD_Body", "children": [0] + mesh_nodes})
    gl = {
        "asset": {"version": "2.0", "generator": "knuckledust-skin"},
        "scene": 0,
        "scenes": [{"nodes": [len(nodes) - 1]}],
        "nodes": nodes,
        "meshes": meshes,
        "skins": [skin],
        "buffers": [{"byteLength": 0}],
        "bufferViews": views,
        "accessors": accessors,
    }
    while len(buf) % 4:
        buf += b"\0"
    gl["buffers"][0]["byteLength"] = len(buf)
    js = json.dumps(gl, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    total = 12 + 8 + len(js) + 8 + len(buf)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack("<II", len(buf), 0x004E4942))
        f.write(buf)
    return report


if __name__ == "__main__":
    for name, nv, nt, good, lo, hi in write_glb(sys.argv[1]):
        print(f"{name:14s} {nv:5d} verts {nt:5d} tris  outward {good:.3f}  bounds {lo} {hi}")
