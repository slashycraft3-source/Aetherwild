import bpy, sys, os, math
from mathutils import Vector
src, out = sys.argv[1], sys.argv[2]
bpy.ops.wm.read_factory_settings(use_empty=True)
names = ["tree_oak","tree_pine","cottage","deer","rock_a","rock_b"]
xs = [-16,-9,0,9,15,18.5]
for n,x in zip(names,xs):
    bpy.ops.import_scene.gltf(filepath=os.path.join(src,n+".glb"))
    for o in bpy.context.selected_objects:
        if o.parent is None: o.location.x += x
bpy.ops.mesh.primitive_plane_add(size=80, location=(0,0,0))
g = bpy.context.active_object
gm = bpy.data.materials.new("g"); gm.use_nodes=True; gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value=(0.25,0.35,0.15,1)
g.data.materials.append(gm)
w = bpy.data.worlds.new("w"); w.use_nodes=True; w.node_tree.nodes["Background"].inputs[0].default_value=(0.55,0.7,0.95,1); bpy.context.scene.world=w
bpy.ops.object.light_add(type='SUN', rotation=(math.radians(50),0,math.radians(30))); bpy.context.active_object.data.energy=4
bpy.ops.object.camera_add(location=(0,-42,9), rotation=(math.radians(84),0,0)); cam=bpy.context.active_object; cam.data.lens=40
bpy.context.scene.camera=cam
s=bpy.context.scene; s.render.engine='CYCLES'; s.cycles.samples=24; s.cycles.device='CPU'
s.render.resolution_x=1500; s.render.resolution_y=520; s.render.filepath=out
s.view_settings.view_transform='AgX'
bpy.ops.render.render(write_still=True)
