"""Rive drawings and timing for the cat's weight-bearing poses. Units are artboard points."""
import json
import math
from pathlib import Path
import struct
from pose_motion import PoseMotion

ART = Path(__file__).parent / 'images' / 'daily'
GROUPS = ('loaf', 'knead', 'wash', 'scratch')


def frame_id(group, frame, mirrored=False):
    number = GROUPS.index(group) * 16 + frame
    return 1200 + number + (100 if mirrored else 0)


def loaf_attention(layer, direction):
    if direction == 0:
        return ''
    # Deform steady loaf and its slow-blink exposures identically so blinking while looking never flicks the head.
    targets = [
        (1500, ART / 'loaf-15.png'),
        (1600, ART / 'bridges' / 'loaf_blink.0.png'),
        (1700, ART / 'bridges' / 'loaf_blink.1.png'),
    ]
    result = []
    for base, path in targets:
        if not path.exists():
            continue
        w, _ = struct.unpack('>II', path.read_bytes()[16:24])
        vertices = ((base + row*9 + col, col/8, row/6, (col/8-.5)*w)
                    for row in range(7) for col in range(9))
        for i,u,v,x in vertices:
            if layer == 'ear':
                if v > .17: continue
                ear = .26 if direction < 0 else .67
                delta = direction * 6 * math.exp(-((u-ear)/.12)**2) * (1-v/.23)
            else:
                if v <= .17 or v >= .75: continue
                delta = direction * 3.5 * math.exp(-((u-.47)/.31)**2 - ((v-.37)/.25)**2)
            result.append(f'<KeyedObject objectId="0:{i}"><KeyedProperty property="x"><KeyFrameDouble frame="0" value="{x+delta:.3f}"/></KeyedProperty></KeyedObject>')
    return ''.join(result)


def artwork():
    motion = PoseMotion(ART / "inbetween.json")
    placement = json.loads((ART/'registration.json').read_text())
    assets, drawings, poses = [], [], {}
    for group in GROUPS:
        entries = placement[group]
        for frame, entry in enumerate(entries):
            x, y = entry[0], entry[1]
            scale = entry[2] if len(entry) > 2 else 1.6
            asset = 1100 + GROUPS.index(group)*16 + frame
            name = f'{group}-{frame:02d}'
            assets.append(f'<ImageAsset id="0:{asset}" name="{name}" file="images/daily/{name}.png"/>')
            pose = f'{group}.{frame}'
            poses[pose] = frame_id(group, frame, False)
            mesh = motion.mesh(pose, poses[pose], ART / f'{name}.png')
            drawings.append(f'<Image id="0:{frame_id(group,frame,False)}" name="{name}" '
                            f'assetId="0:{asset}" x="{x}" y="{y}" scaleX="{scale}" scaleY="{scale}">{mesh}</Image>')
    bridges=json.loads((ART/'bridges/paths.json').read_text())
    paths=list(bridges['paths'])
    for i,(name,entry) in enumerate(bridges['placement'].items()):
        x, y = entry[0], entry[1]
        scale = entry[2] if len(entry) > 2 else 1.6
        asset=4000+i
        assets.append(f'<ImageAsset id="0:{asset}" name="{name}" file="images/daily/bridges/{name}.png"/>')
        image=5000+i*2
        poses[name] = image
        mesh = motion.mesh(name, image, ART/'bridges'/f'{name}.png')
        drawings.append(f'<Image id="0:{image}" assetId="0:{asset}" x="{x}" y="{y}" scaleX="{scale}" scaleY="{scale}">{mesh}</Image>')
    group = ('<Node x="256" y="469" opacity="0" name="Everyday_Drawings" id="0:209">'
             '<Node name="Everyday_Feedback" id="0:212">'
             '<Node name="Everyday_Breath" id="0:210"><Solo name="Drawn_Pose" id="0:211" activeComponentId="0:1200">'
             + ''.join(drawings) + '</Solo></Node></Node></Node>')
    return '\n'.join(assets), group, poses, paths, motion
