"""Meshes for the fighter body's blocks (glTF binary, one file per block).

Since build 27 these are the fallback look: fighters normally use the skinned meshes from
tools/make_skinned_body.py, and wear these only when those can't load (or Config.SkinnedBodies is
off).

Usage: python3 tools/make_body_meshes.py <out-dir>

Every limb reads as one stretched, rounded shape that bends at its joints:
- the body's outer ends (shoulders, fists, feet, the top of the chest) and every edge along a
  limb are rounded;
- the two blocks meeting at a joint (waist, elbow, hip, knee) are square there, so a straight
  limb or torso is one smooth shape;
- one side of each joint carries a "knuckle": a half-round end (a cylinder across the joint's
  bending axis, as deep as the limb) hidden inside the other block while the limb is straight.
  When the joint bends it fills the gap on the outside of the bend, so the outline stays
  continuous.

Upload each .glb as a Model asset owned by the game's group (Open Cloud:
POST https://apis.roblox.com/assets/v1/assets, assetType "Model", content type
model/gltf-binary). The MeshPart inside the uploaded model holds the mesh id that
src/shared/Body.luau (Body.RoundMeshes) uses; a knuckle makes a mesh lopsided, so Body also keeps
where each block sits in its mesh (`center`, the mesh's middle in the block's own space). The
importer re-centres a mesh on its bounding box, so a SpecialMesh showing it needs that offset.

Current uploads (model asset -> mesh id):
  KD_UpperTorso2 89697972436567  -> 82813082781429
  KD_LowerTorso2 76044054897731  -> 133638795781250
  KD_UpperArm    115667657423113 -> 113888434193461
  KD_LowerArm    134687828354225 -> 132402508983207
  KD_UpperLeg    134672611309416 -> 91703329047168
  KD_LowerLeg    94714730098766  -> 102753105488552
  KD_Arm (the hand-wrap band, fully rounded; build 15's shape)
                 120722176535502 -> 71407204395324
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


def outline(hx, hz, r, n_arc=6):
    """Rounded-rectangle outline in XZ, counter-clockwise: points and outward normals."""
    pts, nrm = [], []
    for cx, cz, a0 in ((hx - r, hz - r, 0), (-(hx - r), hz - r, 90), (-(hx - r), -(hz - r), 180), (hx - r, -(hz - r), 270)):
        for i in range(n_arc + 1):
            a = np.radians(a0 + 90 * i / n_arc)
            pts.append((cx + r * np.cos(a), cz + r * np.sin(a)))
            nrm.append((np.cos(a), np.sin(a)))
    return pts, nrm

def knuckle(hx, hz, r, y0, ysign, d=0.02, K=10):
    """Half-round joint end: the limb's cross-section (shrunk by d) cut by a cylinder across X
    of radius hz - d, centred on the joint at height y0, reaching away from the block (ysign)."""
    R = hz - d
    pts, nrm = outline(hx - d, hz - d, r - d)
    rings = []
    for k in range(K + 1):
        phi = (np.pi / 2) * k / K
        t, zc = R * np.sin(phi), R * np.cos(phi)
        if k == K:
            zc = 0.0
        ring = []
        for (x, z), (nx, nz) in zip(pts, nrm):
            y = y0 + ysign * t
            if abs(z) > zc + 1e-9:
                ring.append(((x, y, np.sign(z) * zc), (0.0, ysign * np.sin(phi), np.sign(z) * np.cos(phi))))
            else:
                ring.append(((x, y, z), (nx, 0.0, nz)))
        rings.append(ring)
    P, N, I = [], [], []
    M = len(pts)
    for k in range(K):
        for j in range(M):
            quad = [rings[k][j], rings[k][(j + 1) % M], rings[k + 1][(j + 1) % M], rings[k + 1][j]]
            for tri in ((0, 1, 2), (0, 2, 3)):
                vs = [quad[i] for i in tri]
                a, b, c = (np.array(v[0]) for v in vs)
                cr = np.cross(b - a, c - a)
                if np.linalg.norm(cr) < 1e-10:
                    continue
                avg = sum(np.array(v[1]) for v in vs)
                if np.dot(cr, avg) < 0:
                    vs = [vs[0], vs[2], vs[1]]
                base = len(P)
                for v in vs:
                    P.append(v[0]); N.append(v[1])
                I.append((base, base + 1, base + 2))
    return np.array(P, np.float32), np.array(N, np.float32), np.array(I, np.uint32)

def segment(size, r, top, bottom):
    """A block: ends are "round", "square" or "knuckle" (square, plus a knuckle beyond it)."""
    P, N, UV, I = rounded_box(size, r, top == "round", bottom == "round")
    hx, hy, hz = (s / 2 for s in size)
    parts = [(P, N, I)]
    if top == "knuckle":
        parts.append(knuckle(hx, hz, r, hy, 1))
    if bottom == "knuckle":
        parts.append(knuckle(hx, hz, r, -hy, -1))
    PP, NN, II, off = [], [], [], 0
    for p, n, i in parts:
        PP.append(p); NN.append(n); II.append(i + off); off += len(p)
    P = np.concatenate(PP); N = np.concatenate(NN); I = np.concatenate(II)
    lo, hi = P.min(0), P.max(0)
    UV = np.stack([(P[:, 0] - lo[0]) / (hi[0] - lo[0]), (P[:, 1] - lo[1]) / (hi[1] - lo[1])], 1).astype(np.float32)
    return P, N, UV, I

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
    # name: block size, edge radius, top end, bottom end
    "KD_UpperTorso2": ((2, 1.7, 1), 0.22, "round", "knuckle"),  # waist knuckle
    "KD_LowerTorso2": ((2, 0.7, 1), 0.22, "square", "square"),
    "KD_UpperArm": ((1, 1.3, 1), 0.2, "round", "knuckle"),  # elbow knuckle
    "KD_LowerArm": ((1, 1.3, 1), 0.2, "square", "round"),
    "KD_UpperLeg": ((0.94, 1.4, 1), 0.2, "knuckle", "knuckle"),  # hip and knee knuckles
    "KD_LowerLeg": ((0.94, 1.4, 1), 0.2, "square", "round"),
    "KD_Arm": ((1, 1.3, 1), 0.2, "round", "round"),  # the hand-wrap band
}

if __name__ == "__main__":
    out = sys.argv[1]
    for name, (size, r, top, bot) in SPECS.items():
        P, N, UV, I = segment(size, r, top, bot)
        write_glb(f"{out}/{name}.glb", name, P, N, UV, I)
        lo, hi = P.min(0), P.max(0)
        vol = sum(np.dot(P[t[0]], np.cross(P[t[1]], P[t[2]])) for t in I) / 6
        print(name, len(P), "verts", len(I), "tris", "bounds", lo.round(3), hi.round(3), "centre", ((lo + hi) / 2).round(3), "volume", round(float(vol), 3))
