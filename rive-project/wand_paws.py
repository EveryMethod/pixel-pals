"""Deform the active foreleg from its shoulder; keep the pad rigid at contact."""
import base64


def paw_mesh(width, height, first_vertex):
    rows = (0, .35, .55, .72, .86, 1)
    vertices = []
    triangles = []
    for row, v in enumerate(rows):
        for u in (0, 1):
            vertices.append((first_vertex + len(vertices), u, v, (u - .5)*width, (v - .5)*height))
        if row:
            i = row*2
            triangles.extend((i-2, i-1, i+1, i-2, i+1, i))
    points = ''.join(f'<MeshVertex id="0:{i}" u="{u}" v="{v}" x="{x}" y="{y}"/>' for i,u,v,x,y in vertices)
    indices = base64.b64encode(bytes(triangles)).decode()
    return f'<Mesh triangleIndexBytes="{indices}">{points}</Mesh>', vertices


def paw_controls():
    meshes, inputs, layers, animations = [], [], [], []
    for side, width in enumerate((209,197)):
        mesh, vertices = paw_mesh(width,401,60000 + side*16)
        meshes.append(mesh)
        for axis, prop in enumerate(('x','y')):
            n = side*2 + axis
            input_id = 60100+n
            name = ('leftPaw','rightPaw')[side] + prop.upper()
            inputs.append(f'<StateMachineNumber name="{name}" id="0:{input_id}" value="0"/>')
            blends = []
            # Local blend intervals keep the pad on a feather only 14pt wide, including
            # after a moving input settles between two Rive mix samples.
            for index, offset in enumerate(range(-192, 193, 16)):
                aid = 60300 + 32*n + index
                keys = []
                for vertex, _, v, x, y in vertices:
                    w = min(1,v/.86)
                    # Texture coordinates are twice artboard scale. The upper arm leads
                    # less than the wrist horizontally, giving it a bend during a reach.
                    value = x + 2*offset*w*w if axis==0 else y + 2*offset*w
                    keys.append(f'<KeyedObject objectId="0:{vertex}"><KeyedProperty property="{prop}"><KeyFrameDouble frame="0" value="{value}"/></KeyedProperty></KeyedObject>')
                animations.append(f'    <LinearAnimation name="{name}_{index}" id="0:{aid}" fps="60" duration="1">\n' + ''.join(keys) + '\n    </LinearAnimation>')
                blends.append(f'<BlendAnimation1D animationId="0:{aid}" value="{offset}"/>')
            state_id=60200+n
            layers.append(f'<StateMachineLayer name="{name}"><AnyState/><ExitState/><EntryState><StateTransition stateToId="0:{state_id}"/></EntryState><BlendState1DInput inputId="0:{input_id}" id="0:{state_id}">'+''.join(blends)+'</BlendState1DInput></StateMachineLayer>')
    return (*meshes, '\n'.join(inputs), '\n'.join(layers), '\n'.join(animations))
