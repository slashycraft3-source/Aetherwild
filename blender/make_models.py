"""Generate Project Earth base models with Blender (bpy, headless) -> glTF (.glb).
Run:  python3 blender/make_models.py assets/models
All geometry and materials are authored here (CC0 / original). Materials are flat
PBR values (base colour, roughness) - no image textures yet."""
import bpy, bmesh, math, random, sys, os
from mathutils import Vector, noise

OUT = sys.argv[1] if len(sys.argv) > 1 else "assets/models"
os.makedirs(OUT, exist_ok=True)

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)

def mat(name, rgb, rough=0.9, metal=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    return m

def finish(obj, material):
    obj.data.materials.clear(); obj.data.materials.append(material)
    for p in obj.data.polygons: p.use_smooth = True

def join(objs, name):
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs: o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    o = bpy.context.active_object; o.name = name
    return o

def cyl(r1, r2, h, z, seg=10, loc=(0,0)):
    bpy.ops.mesh.primitive_cone_add(radius1=r1, radius2=r2, depth=h, vertices=seg, location=(loc[0], loc[1], z + h/2))
    return bpy.context.active_object

def blob(center, r, seed, sub=2, squash=1.0):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=sub, radius=r, location=center)
    o = bpy.context.active_object
    for v in o.data.vertices:
        n = noise.noise(v.co * 1.7 + Vector((seed, seed, seed)))
        v.co *= 1 + 0.28 * n
        v.co.z *= squash
    return o

def ground(objs):
    """Bake transforms, then shift so the model's base-centre is at the origin (feet on y=0 in Godot)."""
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs: o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    pts = [o.matrix_world @ Vector(c) for o in objs for c in o.bound_box]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    off = Vector(((mn.x+mx.x)/2, (mn.y+mx.y)/2, mn.z))
    for o in objs:
        for v in o.data.vertices: v.co -= off
    return mx - mn

def export(name, objs):
    dims = ground(objs)
    print(f"bbox {name}: {dims.x:.2f} x {dims.y:.2f} x {dims.z:.2f} m (x,y,height)")
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs: o.select_set(True)
    path = os.path.join(OUT, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_apply=True, export_yup=True)
    tris = sum(len(o.data.polygons) for o in objs)  # approximate (quads counted as 1)
    print(f"exported {path} polys={tris}")




def cottage():
    reset()
    wall = mat("Plaster", (0.78, 0.72, 0.6), 0.9); roof = mat("Thatch", (0.45, 0.33, 0.14), 1.0)
    wood = mat("Wood", (0.25, 0.16, 0.09), 0.85); stone = mat("Stone", (0.45, 0.44, 0.42), 0.95)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0,0,1.25)); w = bpy.context.active_object; w.scale = (5, 4, 2.5)
    bpy.ops.object.transform_apply(scale=True); finish(w, wall)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0,0,0.1)); f = bpy.context.active_object; f.scale = (5.4, 4.4, 0.3)
    bpy.ops.object.transform_apply(scale=True); finish(f, stone)
    # gable roof from a prism mesh
    bm = bmesh.new()
    pts = [(-3,-2.5,2.5),(3,-2.5,2.5),(3,2.5,2.5),(-3,2.5,2.5),(-3,0,4.2),(3,0,4.2)]
    vs = [bm.verts.new(p) for p in pts]
    for face in [(0,1,5,4),(2,3,4,5),(0,4,3),(1,2,5),(0,3,2,1)]:
        bm.faces.new([vs[i] for i in face])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new("RoofMesh"); bm.to_mesh(me); bm.free()
    r = bpy.data.objects.new("Roof", me); bpy.context.collection.objects.link(r); finish(r, roof)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0,-2.02,0.95)); d = bpy.context.active_object; d.scale = (0.9, 0.1, 1.7)
    bpy.ops.object.transform_apply(scale=True); finish(d, wood)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(1.4,2.0,3.9)); ch = bpy.context.active_object; ch.scale = (0.5,0.5,1.4)
    bpy.ops.object.transform_apply(scale=True); finish(ch, stone)
    export("cottage", [w, f, r, d, ch])

def limb(p1, p2, r1, r2, m, seg=10):
    """Cone whose base is at p1 and tip at p2 (world coords)."""
    p1, p2 = Vector(p1), Vector(p2); d = p2 - p1
    bpy.ops.mesh.primitive_cone_add(radius1=r1, radius2=r2, depth=d.length, vertices=seg, location=(p1+p2)/2)
    o = bpy.context.active_object
    o.rotation_euler = d.to_track_quat('Z', 'Y').to_euler()
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)
    finish(o, m); return o

def deer():
    reset()
    fur = mat("Fur", (0.45, 0.30, 0.17), 0.95); belly = mat("Belly", (0.82, 0.74, 0.62), 0.95)
    dark = mat("Hoof", (0.08, 0.06, 0.05), 0.8)
    parts = []
    def ell(loc, sc, m, rot=(0,0,0)):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=10, location=loc); o = bpy.context.active_object
        o.scale = sc; o.rotation_euler = rot; bpy.ops.object.transform_apply(scale=True, rotation=True); finish(o, m); parts.append(o); return o
    ell((0,0,1.05), (0.95,0.36,0.40), fur)                 # torso
    ell((0.05,0,0.93), (0.85,0.3,0.28), belly)             # lighter underside
    parts.append(limb((0.75,0,1.12), (1.45,0,1.80), 0.20, 0.11, fur))   # neck: shoulder -> skull
    ell((1.58,0,1.86), (0.27,0.14,0.14), fur, (0,-0.35,0)) # head
    ell((1.80,0,1.78), (0.08,0.07,0.07), dark)             # nose
    for sy in (1,-1):
        parts.append(limb((1.46,sy*0.07,1.97), (1.40,sy*0.14,2.20), 0.04, 0.02, fur, 6))      # ears
        for lx in (0.60, -0.62):
            hip = (lx, sy*0.17, 0.95)
            knee = (lx + (0.05 if lx > 0 else -0.05), sy*0.17, 0.50)
            parts.append(limb(hip, knee, 0.10, 0.06, fur))                                     # upper leg
            parts.append(limb(knee, (lx, sy*0.17, 0.06), 0.055, 0.035, fur))                   # lower leg
            parts.append(limb((lx, sy*0.17, 0.07), (lx, sy*0.17, 0.0), 0.04, 0.045, dark, 8))  # hoof
    ell((-0.97,0,1.18), (0.10,0.07,0.14), belly, (0,0.5,0))  # tail
    d = join(parts, "Deer")
    export("deer", [d])


# ======================================================================================
# v2 vegetation: branching trees with leaf/needle CARDS (textured + alpha-cut in Godot), displaced rocks.
# Textures are assigned in Godot by material NAME (Bark / Leaf / Needles / Rock); Blender only supplies
# geometry + UVs. A tiny dummy image texture is attached so the glTF exporter writes UVs.
# ======================================================================================
import mathutils
from mathutils import Matrix

_dummy_img = None
def uv_mat(name, rgb, rough=0.9):
    global _dummy_img
    m = bpy.data.materials.new(name); m.use_nodes = True
    nt = m.node_tree; b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1); b.inputs["Roughness"].default_value = rough
    img = bpy.data.images.get("dummy") or bpy.data.images.new("dummy", 4, 4)
    t = nt.nodes.new("ShaderNodeTexImage"); t.image = img
    nt.links.new(t.outputs["Color"], b.inputs["Base Color"])
    return m

def new_obj(name, bm, material):
    bm.normal_update()
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new(name, me); bpy.context.collection.objects.link(o)
    o.data.materials.append(material)
    for p in o.data.polygons: p.use_smooth = True
    return o

def tube(bm, uvl, pts, radii, sides=7, uv_len=3.0, uv_turns=2.0):
    """Swept tube along pts (list of Vector) with per-point radii. UV: u around (x uv_turns), v along length."""
    rings = []; vs = []; acc = 0.0
    for i, p in enumerate(pts):
        t = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        ref = Vector((0, 0, 1)) if abs(t.z) < 0.95 else Vector((1, 0, 0))
        u = t.cross(ref).normalized(); w = t.cross(u).normalized()
        ring = [bm.verts.new(p + (u * math.cos(2 * math.pi * k / sides) + w * math.sin(2 * math.pi * k / sides)) * radii[i]) for k in range(sides)]
        rings.append(ring)
        if i > 0: acc += (pts[i] - pts[i - 1]).length
        vs.append(acc / uv_len)
    for i in range(len(pts) - 1):
        for k in range(sides):
            k2 = (k + 1) % sides
            f = bm.faces.new([rings[i][k], rings[i][k2], rings[i + 1][k2], rings[i + 1][k]])
            u0, u1 = k / sides * uv_turns, (k + 1) / sides * uv_turns
            for loop, uv in zip(f.loops, [(u0, vs[i]), (u1, vs[i]), (u1, vs[i + 1]), (u0, vs[i + 1])]):
                loop[uvl].uv = uv
    return rings

def card(bm, uvl, base, up, right, w, h):
    """Quad whose bottom-centre is `base`; texture twig base at UV (0.5, 0)."""
    a = base - right * (w / 2); b = base + right * (w / 2)
    vs = [bm.verts.new(v) for v in (a, b, b + up * h, a + up * h)]
    f = bm.faces.new(vs)
    for loop, uv in zip(f.loops, [(0, 0), (1, 0), (1, 1), (0, 1)]):
        loop[uvl].uv = uv

def rot_about(v, axis, ang):
    return Matrix.Rotation(ang, 3, axis) @ v

def tree_oak(lod=False):
    reset(); rnd = random.Random(7)
    bark = uv_mat("Bark", (0.5, 0.31, 0.16), 0.95); leaf = uv_mat("Leaf", (0.12, 0.35, 0.08), 0.7)
    bm = bmesh.new(); uvl = bm.loops.layers.uv.new("UVMap")
    anchors = []   # (position, direction)
    # trunk with root flare, slight lean/wobble
    n = 6 if lod else 11; H = 3.4; ph = rnd.uniform(0, 6)
    pts = [Vector((math.sin(i * 0.7 + ph) * 0.12 * (i / n), math.cos(i * 0.5 + ph) * 0.1 * (i / n), H * i / n)) for i in range(n + 1)]
    rad = [0.30 * (1 + 0.9 * math.exp(-pts[i].z * 2.4)) * (1 - 0.30 * pts[i].z / H) for i in range(n + 1)]
    tube(bm, uvl, pts, rad, sides=6 if lod else 9, uv_len=3.0)
    top = pts[-1]
    def grow(p0, d, length, r0, depth, taper=0.38):
        d = d.normalized(); seg = 5 if depth < 2 else 4
        path = [p0]; cur = p0; dd = d
        for i in range(seg):
            dd = (dd + Vector((rnd.uniform(-.2, .2), rnd.uniform(-.2, .2), 0.10 + 0.05 * depth))).normalized()
            cur = cur + dd * (length / seg); path.append(cur)
        radii = [r0 * (1 - (1 - taper) * i / seg) for i in range(seg + 1)]
        tube(bm, uvl, path, radii, sides=(4 if lod else (6 if depth < 2 else 5)), uv_len=2.5)
        if depth < 2:
            for _ in range(rnd.choice([1, 2] if lod else [2, 3])):
                t = rnd.uniform(0.45, 0.9); idx = max(1, int(t * seg)); q = path[idx]
                az = rnd.uniform(0, 2 * math.pi)
                nd = (dd * 0.8 + Vector((math.cos(az), math.sin(az), 0.25))).normalized()
                grow(q, nd, length * rnd.uniform(0.5, 0.7), r0 * 0.5, depth + 1)
        if depth >= 1:
            anchors.append((cur, dd))
            if depth == 2 or rnd.random() < 0.6:
                anchors.append((path[len(path) // 2], (dd + Vector((rnd.uniform(-.5, .5), rnd.uniform(-.5, .5), .3))).normalized()))
    # main limbs
    nl = 4 if lod else 6
    for i in range(nl):
        az = i * 2 * math.pi / nl + rnd.uniform(-0.3, 0.3)
        el = rnd.uniform(0.45, 0.95)
        start = pts[int(n * rnd.uniform(0.72, 0.98))]
        grow(start, Vector((math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el))), rnd.uniform(2.6, 3.4), 0.13, 1)
    grow(top, Vector((0.05, 0.0, 1.0)), 3.0, 0.14, 1)   # leader
    # extra fill anchors inside crown ellipsoid so the silhouette is full
    for _ in range(10 if lod else 34):
        while True:
            q = Vector((rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-1, 1)))
            if q.length < 1: break
        pos = Vector((q.x * 3.2, q.y * 3.2, 5.3 + q.z * 2.3)); anchors.append((pos, (q + Vector((0, 0, .3))).normalized()))
    trunk = new_obj("OakTrunk", bm, bark)
    # leaf cards: two crossed quads per anchor
    bm2 = bmesh.new(); uvl2 = bm2.loops.layers.uv.new("UVMap")
    for pos, d in anchors:
        d = d.normalized(); up = (d * 0.7 + Vector((0, 0, 0.5))).normalized()
        perp = up.cross(Vector((rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-.3, .3)))).normalized()
        size = rnd.uniform(1.9, 2.6) * (1.5 if lod else 1.0)
        base = pos - up * 0.25
        card(bm2, uvl2, base, up, perp, size, size)
        card(bm2, uvl2, base, up, rot_about(perp, up, math.pi / 2 + rnd.uniform(-.3, .3)), size, size)
    foliage = new_obj("OakLeaves", bm2, leaf)
    for o in (trunk, foliage):               # overall size ~8 m wide / ~7.7 m tall
        o.scale = (0.78, 0.78, 0.78)
    export("tree_oak_lod" if lod else "tree_oak", [trunk, foliage])

def tree_pine(lod=False):
    reset(); rnd = random.Random(3)
    bark = uv_mat("Bark", (0.48, 0.30, 0.15), 0.95); needle = uv_mat("Needles", (0.08, 0.25, 0.1), 0.8)
    bm = bmesh.new(); uvl = bm.loops.layers.uv.new("UVMap")
    H = 10.6; n = 8 if lod else 16
    pts = [Vector((math.sin(i * 0.4) * 0.05, math.cos(i * 0.3) * 0.05, H * i / n)) for i in range(n + 1)]
    rad = [0.30 * (1 + 0.7 * math.exp(-pts[i].z * 2.0)) * (1 - 0.92 * pts[i].z / H) + 0.015 for i in range(n + 1)]
    tube(bm, uvl, pts, rad, sides=5 if lod else 8, uv_len=3.0)
    trunk = new_obj("PineTrunk", bm, bark)
    bm2 = bmesh.new(); uvl2 = bm2.loops.layers.uv.new("UVMap")
    z = 1.6; k = 0
    while z < H - 0.6:
        t = (z - 1.6) / (H - 2.2)
        reach = 2.6 * (1 - t) ** 0.85 + 0.45
        count = (4 if t < 0.6 else 3) if lod else (6 if t < 0.6 else 5)
        a0 = rnd.uniform(0, 2 * math.pi)
        for i in range(count):
            az = a0 + i * 2 * math.pi / count + rnd.uniform(-0.25, 0.25)
            droop = rnd.uniform(0.28, 0.5) * (1 - 0.4 * t)
            stem = Vector((math.cos(az) * math.cos(droop), math.sin(az) * math.cos(droop), -math.sin(droop))).normalized()
            horiz = Vector((-math.sin(az), math.cos(az), 0))
            w = reach * (1.25 if lod else 0.95)
            for ang in (math.pi / 4, -math.pi / 4):          # X cross-section so cards read from any angle
                right = rot_about(horiz, stem, ang)
                card(bm2, uvl2, Vector((0, 0, z)) + stem * 0.15, stem, right, w, reach)
        z += (0.52 - 0.12 * t) * (1.9 if lod else 1.0); k += 1
    for ang in (0, math.pi / 2):                            # crown tip
        card(bm2, uvl2, Vector((0, 0, H - 1.5)), Vector((0, 0, 1)), Vector((math.cos(ang), math.sin(ang), 0)), 0.9, 1.7)
    foliage = new_obj("PineNeedles", bm2, needle)
    export("tree_pine_lod" if lod else "tree_pine", [trunk, foliage])

def rock(name, seed, size, flat=0.62, decimate=0.28):
    reset()
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=4, radius=size)
    o = bpy.context.active_object
    off = Vector((seed, seed * 1.7, seed * 0.6))
    for v in o.data.vertices:
        p = v.co / size
        big = noise.fractal(p * 0.9 + off, 0.5, 2.0, 4, noise_basis='PERLIN_ORIGINAL')
        rid = noise.ridged_multi_fractal(p * 1.8 + off, 0.5, 2.1, 4, 0.8, 1.2, noise_basis='PERLIN_ORIGINAL')
        fine = noise.fractal(p * 6.0 + off, 0.6, 2.0, 3, noise_basis='PERLIN_ORIGINAL')
        v.co = v.co * (1 + 0.55 * big + 0.16 * rid + 0.035 * fine)
        v.co.z *= flat
        v.co.z = max(v.co.z, -0.28 * size)          # flat-ish underside so it sits on the ground
    mod = o.modifiers.new("dec", 'DECIMATE'); mod.ratio = decimate
    bpy.ops.object.modifier_apply(modifier="dec")
    o.location.z = 0.0
    finish(o, mat("Rock", (0.5, 0.48, 0.45), 0.92))
    for p in o.data.polygons: p.use_smooth = True
    export(name, [o])

for fn in (tree_oak, tree_pine, cottage, deer):
    fn()
tree_oak(True); tree_pine(True)
rock("rock_a", 1.3, 1.0); rock("rock_b", 7.1, 1.6)
