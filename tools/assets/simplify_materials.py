"""Rebuild Blender materials as plain Principled BSDFs that the glTF exporter
(and Cycles' diffuse-colour bake) understands.

Original BlendKit .blend files use node setups glTF cannot carry: node groups,
Mix/Gamma/Hue nodes between the image and the shader, Glass and Glossy BSDFs,
opacity in a separate image. `simplify(mat)` follows every image texture down
the node tree (into groups too) to the Principled input it ends up driving and
wires a fresh Principled BSDF straight to those images:

  base colour, alpha (merged into the base colour's alpha when it is a
  separate image; alpha clip), roughness, metallic, normal map.

Inputs without an image keep the source's value (a procedural colour becomes
the mean of its colour ramp). Glass becomes a pale, reflective dielectric
(opaque: the game draws no interiors), Glossy a metal.
"""
import re

import bpy

ROLE_OF_INPUT = {"Base Color": "color", "Alpha": "alpha", "Roughness": "rough", "Metallic": "metal"}
# Image names that are not the base colour even when they feed it (AO
# multiplied in, masks).
NOT_COLOR = re.compile(r"(^|[^a-z])(ao|oc|occlusion|rough|rh|nor|nm|normal|disp|height|metal|op|opacity|mask|ss)([^a-z]|$)", re.I)


def _downstream_roles(sock, depth=0):
    """Principled inputs (as roles) an output socket ends up driving."""
    roles = set()
    if depth > 30:
        return roles
    for link in sock.links:
        node, to = link.to_node, link.to_socket
        if node.type == "BSDF_PRINCIPLED":
            if to.name in ROLE_OF_INPUT:
                roles.add(ROLE_OF_INPUT[to.name])
        elif node.type == "NORMAL_MAP":
            if to.name == "Color":
                roles.add("normal")
        elif node.type in ("BUMP", "DISPLACEMENT", "OUTPUT_MATERIAL"):
            continue
        elif node.type == "GROUP" and node.node_tree:
            for inner in node.node_tree.nodes:
                if inner.type == "GROUP_INPUT":
                    out = inner.outputs.get(to.name)
                    if out is not None:
                        roles |= _downstream_roles(out, depth + 1)
        else:
            for out in node.outputs:
                roles |= _downstream_roles(out, depth + 1)
    return roles


def _all_nodes(tree, depth=0):
    for node in tree.nodes:
        yield node
        if node.type == "GROUP" and node.node_tree and depth < 8:
            yield from _all_nodes(node.node_tree, depth + 1)


def _surface_node(mat):
    out = next((n for n in mat.node_tree.nodes if n.type == "OUTPUT_MATERIAL" and n.is_active_output), None)
    out = out or next((n for n in mat.node_tree.nodes if n.type == "OUTPUT_MATERIAL"), None)
    if out is None or not out.inputs["Surface"].links:
        return None
    return out.inputs["Surface"].links[0].from_node


def is_glass(mat):
    for node in _all_nodes(mat.node_tree):
        if node.type == "BSDF_GLASS":
            return True
        if node.type == "BSDF_PRINCIPLED":
            t = node.inputs["Transmission Weight"]
            if t.links or t.default_value > 0.5:
                return True
    nodes = {n.type for n in mat.node_tree.nodes}
    # "Fake glass": a glossy layer over a transparent one.
    return "BSDF_TRANSPARENT" in nodes and "BSDF_GLOSSY" in nodes


def needs_rebuild(mat):
    """For models baked into an atlas: Cycles bakes any Principled tree (and
    groups holding one) as it is; other shaders bake black."""
    if mat is None or not mat.use_nodes:
        return False
    surface = _surface_node(mat)
    if surface is None:
        return True
    if is_glass(mat):
        return True
    if surface.type == "GROUP":
        return not any(n.type == "BSDF_PRINCIPLED" for n in _all_nodes(surface.node_tree))
    return surface.type != "BSDF_PRINCIPLED"


def _ramp_mean(tree):
    for node in _all_nodes(tree):
        if node.type == "VALTORGB":
            els = node.color_ramp.elements
            return tuple(sum(e.color[k] for e in els) / len(els) for k in range(3))
        if node.type == "RGB":
            return tuple(node.outputs[0].default_value[:3])
    return None


def _merge_alpha(color_img, alpha_img, name):
    """New RGBA image: colour from one image, alpha from another's red."""
    import numpy as np
    w, h = color_img.size
    if tuple(alpha_img.size) != (w, h):
        alpha_img = alpha_img.copy()
        alpha_img.scale(w, h)
    c = np.empty(w * h * 4, dtype=np.float32)
    a = np.empty(w * h * 4, dtype=np.float32)
    color_img.pixels.foreach_get(c)
    alpha_img.pixels.foreach_get(a)
    c[3::4] = a[0::4]
    out = bpy.data.images.new(name, w, h, alpha=True)
    out.pixels.foreach_set(c)
    out.pack()
    return out


def simplify(mat):
    tree = mat.node_tree
    images = {}  # role -> [(image, output socket name)]
    for node in _all_nodes(tree):
        if node.type != "TEX_IMAGE" or node.image is None:
            continue
        for out in node.outputs:
            for role in _downstream_roles(out):
                images.setdefault(role, []).append((node.image, out.name))
    # Source values for what has no image: the first Principled, else the
    # shader the surface is made of.
    bsdf = next((n for n in _all_nodes(tree) if n.type == "BSDF_PRINCIPLED"), None)
    glossy = next((n for n in _all_nodes(tree) if n.type in ("BSDF_GLOSSY", "BSDF_ANISOTROPIC")), None)
    diffuse = next((n for n in _all_nodes(tree) if n.type == "BSDF_DIFFUSE"), None)
    emission = next((n for n in _all_nodes(tree) if n.type == "EMISSION"), None)
    glass = is_glass(mat)

    color, rough, metal = (0.8, 0.8, 0.8), 0.5, 0.0
    if bsdf is not None:
        color = tuple(bsdf.inputs["Base Color"].default_value[:3])
        rough = bsdf.inputs["Roughness"].default_value
        metal = bsdf.inputs["Metallic"].default_value
        if bsdf.inputs["Base Color"].links and "color" not in images:
            color = _ramp_mean(tree) or color
    elif glossy is not None:
        color, rough, metal = tuple(glossy.inputs["Color"].default_value[:3]), glossy.inputs["Roughness"].default_value, 1.0
    elif diffuse is not None:
        color = tuple(diffuse.inputs["Color"].default_value[:3])
    elif emission is not None:
        color = tuple(emission.inputs["Color"].default_value[:3])
    if glass:
        tint = next((tuple(n.inputs["Color"].default_value[:3]) for n in _all_nodes(tree) if n.type == "BSDF_GLASS"), color)
        # Light seen through a pane picks up its tint twice (in and back out),
        # which is what makes blue glass read blue: squared and darkened, as
        # the reflection's colour. Metallic enough to mirror the sky without
        # turning every pane white.
        color = tuple(tint[k] * tint[k] * 0.55 for k in range(3))
        rough, metal = 0.05, 0.55
        images = {}

    tree.nodes.clear()
    out = tree.nodes.new("ShaderNodeOutputMaterial")
    p = tree.nodes.new("ShaderNodeBsdfPrincipled")
    tree.links.new(p.outputs["BSDF"], out.inputs["Surface"])
    p.inputs["Base Color"].default_value = color + (1.0,)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal

    def tex(img, non_color=False):
        n = tree.nodes.new("ShaderNodeTexImage")
        n.image = img
        if non_color:
            img.colorspace_settings.name = "Non-Color"
        return n

    colors = images.get("color", [])
    color_img = next((i for i, s in colors if s == "Color" and not NOT_COLOR.search(i.name)), None)
    color_img = color_img or next((i for i, s in colors if s == "Color"), None)
    alpha = images.get("alpha", [])
    alpha_img = None
    if alpha:
        img, sock = alpha[0]
        if color_img is not None and img != color_img and sock == "Color":
            color_img = _merge_alpha(color_img, img, f"{mat.name}_rgba")
            alpha_img = color_img
        elif sock == "Alpha":
            alpha_img = img
            color_img = color_img or img
    if color_img is not None:
        c = tex(color_img)
        tree.links.new(c.outputs["Color"], p.inputs["Base Color"])
        if alpha_img is not None:
            # 1 - (alpha < 0.5): the glTF exporter writes this as an alpha clip.
            lt = tree.nodes.new("ShaderNodeMath")
            lt.operation = "LESS_THAN"
            lt.inputs[1].default_value = 0.5
            inv = tree.nodes.new("ShaderNodeMath")
            inv.operation = "SUBTRACT"
            inv.inputs[0].default_value = 1.0
            tree.links.new(c.outputs["Alpha"], lt.inputs[0])
            tree.links.new(lt.outputs[0], inv.inputs[1])
            tree.links.new(inv.outputs[0], p.inputs["Alpha"])
    for role, key in (("rough", "Roughness"), ("metal", "Metallic")):
        if images.get(role):
            t = tex(images[role][0][0], non_color=True)
            tree.links.new(t.outputs["Color"], p.inputs[key])
    if images.get("normal"):
        t = tex(images["normal"][0][0], non_color=True)
        nm = tree.nodes.new("ShaderNodeNormalMap")
        tree.links.new(t.outputs["Color"], nm.inputs["Color"])
        tree.links.new(nm.outputs["Normal"], p.inputs["Normal"])
    return {"glass": glass, "color": color_img.name if color_img else None, "alpha": alpha_img is not None,
            "roles": sorted(images)}
