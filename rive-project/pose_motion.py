"""Interpolate one opaque cat drawing at a time using registered optical-flow samples."""
import base64
import json
import struct


class PoseMotion:
    def __init__(self, path):
        packed = json.loads(path.read_text())
        self.flow = {
            pose: {neighbor: struct.unpack('126b', base64.b64decode(samples))
                   for neighbor, samples in neighbors.items()}
            for pose, neighbors in packed.items()
        }
        self.vertices = {}

    LOAF_ATTENTION_BASES = {
        'loaf.15': 1500,
        'loaf_blink.0': 1600,
        'loaf_blink.1': 1700,
    }

    def mesh(self, pose, image_id, path):
        loaf_base = self.LOAF_ATTENTION_BASES.get(pose)
        if pose not in self.flow and loaf_base is None:
            return ''
        w, h = struct.unpack('>II', path.read_bytes()[16:24])
        # Keep the loaf's ear and gaze controls aligned across steady loaf and slow-blink exposures.
        columns = list(range(9)) if loaf_base is not None else [0, 2, 4, 6, 8]
        base = loaf_base if loaf_base is not None else 100000 + image_id * 64
        points, triangles, vertices = [], [], []
        fields = self.flow.get(pose, {}).values()
        for row in range(7):
            for col, sample_x in enumerate(columns):
                u, v = sample_x / 8, row / 6
                idx = len(points)
                vertex = base + idx
                x, y = (u - .5) * w, (v - .5) * h
                sample = 2 * (row * 9 + sample_x)
                axes = [(prop, rest, offset) for prop, rest, offset in
                        [('x', x, sample), ('y', y, sample + 1)]
                        if (loaf_base is not None and prop == 'x') or any(field[offset] for field in fields)]
                if axes:
                    vertices.append((vertex, axes))
                points.append(f'<MeshVertex id="0:{vertex}" x="{x}" y="{y}" u="{u}" v="{v}"/>')
                if row < 6 and col + 1 < len(columns):
                    below = idx + len(columns)
                    triangles.extend((idx, idx+1, below+1, idx, below+1, below))
        self.vertices[pose] = vertices
        indices = base64.b64encode(bytes(triangles)).decode()
        return f'<Mesh triangleIndexBytes="{indices}">' + ''.join(points) + '</Mesh>'

    def vertex_keys(self, image, start, end=None, end_frame=60):
        """Expose an opaque painting moving from one registered shape to the next."""
        blocks = []
        for vertex, axes in self.vertices.get(image, ()):
            props = []
            for prop, rest, offset in axes:
                first = rest if start is None else rest + start[offset] / 4
                keys = f'<KeyFrameDouble frame="0" value="{first}" interpolationType="linear"/>'
                if end is not None:
                    last = rest + end[offset] / 4
                else:
                    last = rest
                if last != first:
                    keys += f'<KeyFrameDouble frame="{end_frame}" value="{last}"/>'
                props.append(f'<KeyedProperty property="{prop}">{keys}</KeyedProperty>')
            blocks.append(f'<KeyedObject objectId="0:{vertex}">' + ''.join(props) + '</KeyedObject>')
        return ''.join(blocks)

    def transition(self, source, dest, drawings):
        # 6-frame (100ms @ 60fps) bridge timeline so bridge AnimationState speed stays ~1.1x..1.8x
        # instead of 11x..18x (preventing Rive's speed-multiplied frame-remainder overflow from skipping holds!).
        selection = (f'<KeyedObject objectId="0:211"><KeyedProperty property="activeComponentId">'
                     f'<KeyFrameId frame="0" value="0:{drawings[source]}"/>'
                     f'<KeyFrameId frame="3" value="0:{drawings[dest]}"/></KeyedProperty></KeyedObject>')
        return (selection + self.vertex_keys(source, None, self.flow[source][dest], end_frame=6)
                + self.vertex_keys(dest, self.flow[dest][source], end_frame=6))
