"""Rounded-box meshes for the fighter body's blocks (glTF binary, one file per block).

Usage: python3 tools/make_body_meshes.py <out-dir>

Each block is a box with rounded edges; the chest's bottom edge and the hips' top edge stay square
so the torso reads as one block. Upload each .glb as a Model asset owned by the game's group
(Open Cloud: POST https://apis.roblox.com/assets/v1/assets, assetType "Model",
content type model/gltf-binary). The MeshPart inside the uploaded model holds the mesh id that
src/shared/Body.luau (Body.RoundMeshes) uses; its InitialSize is the mesh's native size.

Current uploads (model asset -> mesh id):
  KD_UpperTorso 112259261745013 -> 82730470536049
  KD_LowerTorso 116926072027424 -> 131781787257422
  KD_Arm        120722176535502 -> 71407204395324
  KD_Leg        108528292452187 -> 106943396377010
"""
import json, struct, sys
import numpy as np

def samples(h, r, lo_round, hi_round, k):
    lo = list(np.linspace(-h, -h + r, k + 1)) if lo_round else [-h]
    hi = list(np.linspace(h - r, h, k + 1)) if hi_round else [h]
    out = lo + [x for x in hi if x > lo[-1] + 1e-9]
    return out

def rounded_box(size, r, round_top=True, round_bottom=True, k=5):
    h = np.array(size, dtype=float) / 2
    mn = np.array([-h[0] + r, -h[1] + (r if round_bottom else 0), -h[2] + r])
    mx = np.array([h[0] - r, h[1] - (r if round_top else 0), h[2] - r])
    rounds = [(True, True), (round_bottom, round_top), (True, True)]
    P, N, UV, I = [], [], [], []
    for a in range(3):
        b, c = [x for x in range(3) if x != a]
        sb = samples(h[b], r, *rounds[b], k)
        sc = samples(h[c], r, *rounds[c], k)
        for s in (-1, 1):
            fn = np.zeros(3); fn[a] = s
            base = len(P)
            for u in sb:
                for v in sc:
                    p = np.zeros(3); p[a] = s * h[a]; p[b] = u; p[c] = v
                    q = np.clip(p, mn, mx)
                    d = p - q
                    L = np.linalg.norm(d)
                    if L < 1e-9:
                        vert, nrm = p, fn
                    else:
                        n = d / L
                        vert = q + r * n
                        nrm = n if abs(d[a]) > 1e-9 else fn
                    P.append(vert); N.append(nrm)
                    UV.append(((u + h[b]) / (2 * h[b]), (v + h[c]) / (2 * h[c])))
            nb, nc = len(sb), len(sc)
            tris = []
            for i in range(nb - 1):
                for j in range(nc - 1):
                    i0 = base + i * nc + j
                    i1 = base + (i + 1) * nc + j
                    i2 = base + (i + 1) * nc + j + 1
                    i3 = base + i * nc + j + 1
                    tris += [(i0, i1, i2), (i0, i2, i3)]
            # outward winding: test against the face normal on a non-degenerate triangle
            flip = None
            for t in tris:
                e1 = P[t[1]] - P[t[0]]; e2 = P[t[2]] - P[t[0]]
                cr = np.cross(e1, e2)
                if np.linalg.norm(cr) > 1e-9:
                    flip = np.dot(cr, fn) < 0
                    break
            for t in tris:
                e1 = P[t[1]] - P[t[0]]; e2 = P[t[2]] - P[t[0]]
                if np.linalg.norm(np.cross(e1, e2)) < 1e-12:
                    continue  # degenerate
                I.append((t[0], t[2], t[1]) if flip else t)
    return (np.array(P, np.float32), np.array(N, np.float32), np.array(UV, np.float32), np.array(I, np.uint32))

def write_glb(path, name, P, N, UV, I):
    Nn = N / np.linalg.norm(N, axis=1, keepdims=True)
    blobs = [P.tobytes(), Nn.astype(np.float32).tobytes(), UV.tobytes(), I.astype(np.uint32).flatten().tobytes()]
    offs, buf = [], b""
    for bl in blobs:
        while len(buf) % 4:
            buf += b"\0"
        offs.append(len(buf)); buf += bl
    while len(buf) % 4:
        buf += b"\0"
    gl = {
        "asset": {"version": "2.0", "generator": "knuckledust-bevel"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": name, "mesh": 0}],
        "meshes": [{"name": name, "primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3, "mode": 4}]}],
        "buffers": [{"byteLength": len(buf)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": offs[0], "byteLength": len(blobs[0]), "target": 34962},
            {"buffer": 0, "byteOffset": offs[1], "byteLength": len(blobs[1]), "target": 34962},
            {"buffer": 0, "byteOffset": offs[2], "byteLength": len(blobs[2]), "target": 34962},
            {"buffer": 0, "byteOffset": offs[3], "byteLength": len(blobs[3]), "target": 34963},
        ],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": len(P), "type": "VEC3", "min": P.min(0).tolist(), "max": P.max(0).tolist()},
            {"bufferView": 1, "componentType": 5126, "count": len(P), "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": len(P), "type": "VEC2"},
            {"bufferView": 3, "componentType": 5125, "count": I.size, "type": "SCALAR"},
        ],
    }
    js = json.dumps(gl, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    total = 12 + 8 + len(js) + 8 + len(buf)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(js), 0x4E4F534A)); f.write(js)
        f.write(struct.pack("<II", len(buf), 0x004E4942)); f.write(buf)

SPECS = {
    # name: size, radius, round_top, round_bottom
    "KD_UpperTorso": ((2, 1.7, 1), 0.22, True, False),
    "KD_LowerTorso": ((2, 0.7, 1), 0.22, False, True),
    "KD_Arm": ((1, 1.3, 1), 0.2, True, True),
    "KD_Leg": ((0.94, 1.4, 1), 0.2, True, True),
}
out = sys.argv[1]
for name, (size, r, top, bot) in SPECS.items():
    P, N, UV, I = rounded_box(size, r, top, bot)
    write_glb(f"{out}/{name}.glb", name, P, N, UV, I)
    # sanity: bounds, outward normals, closed-ish surface (signed volume ~ box volume minus corners)
    vol = 0.0
    for t in I:
        vol += np.dot(P[t[0]], np.cross(P[t[1]], P[t[2]])) / 6
    print(name, len(P), "verts", len(I), "tris", "bounds", P.min(0).round(3), P.max(0).round(3), "volume", round(float(vol), 4), "box", round(size[0]*size[1]*size[2], 4))
