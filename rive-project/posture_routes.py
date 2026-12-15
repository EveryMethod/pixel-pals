"""Build reversible Rive posture transitions from the registered full-body drawings."""
from collections import defaultdict, deque
from itertools import groupby
from dataclasses import dataclass


@dataclass(frozen=True)
class Request:
    action: int
    side: str = ''
    posture: int = -1
    meal_phase: int = -1
    wand_phase: int = -1
    invite_phase: int = -1

    def condition(self):
        cond = f'<TransitionNumberCondition inputId="0:501" opValue="equal" value="{self.action}"/>'
        if self.posture in (2, 3, 4, 6):
            cond += f'<TransitionNumberCondition inputId="0:512" opValue="equal" value="{self.posture}"/>'
        elif self.posture == 0:
            if self.action == 1:
                for p in (2, 3, 4, 6):
                    cond += f'<TransitionNumberCondition inputId="0:512" opValue="notEqual" value="{p}"/>'
            elif self.action == 10:
                for p in (3, 6):
                    cond += f'<TransitionNumberCondition inputId="0:512" opValue="notEqual" value="{p}"/>'
            else:
                cond += '<TransitionNumberCondition inputId="0:512" opValue="notEqual" value="2"/>'
        if self.meal_phase >= 0:
            cond += f'<TransitionNumberCondition inputId="0:513" opValue="equal" value="{self.meal_phase}"/>'
        if self.wand_phase >= 0:
            cond += f'<TransitionNumberCondition inputId="0:514" opValue="equal" value="{self.wand_phase}"/>'
        if self.invite_phase >= 0:
            cond += f'<TransitionNumberCondition inputId="0:515" opValue="equal" value="{self.invite_phase}"/>'
        if self.side:
            op = 'greaterThanOrEqual' if self.side == 'R' else 'lessThan'
            cond += f'<TransitionNumberCondition inputId="0:502" opValue="{op}" value="0"/>'
        return cond


def build_routes(drawings, paths, motion):
    # Physical poses form a directed posture graph. Descent and ascent follow distinct one-way chains.
    incoming = defaultdict(list)

    def add_directed_edge(a, b):
        if a not in incoming[b]:
            incoming[b].append(a)

    def connect_directed(path):
        for a, b in zip(path, path[1:]):
            add_directed_edge(a, b)

    def connect(path):
        for a, b in zip(path, path[1:]):
            add_directed_edge(a, b)
            add_directed_edge(b, a)

    subdivided = {(path[0], path[-1]) for path in paths if len(path) > 2}
    # Strictly one-way loaf descent (sit -> loaf.0 .. loaf.15) and independent forepaw-plant rise (loaf.15 -> rise.0 .. rise.12 -> sit)
    connect_directed(['sit'] + [f'loaf.{i}' for i in range(16)])
    connect_directed(['loaf.15'] + [f'rise.{i}' for i in range(13)] + ['sit'])
    connect(['loaf.15', 'loaf_pet.0', 'loaf_pet.1', 'loaf_pet.2'])

    # Ticket 03: Strictly one-way lateral & curled sleep lowering, in-place sleep petting,
    # foreleg-propped waking stretches, and direct seated forward stretch (100% disconnected from sleep nodes!).
    connect_directed(['sit'] + [f'side_L.{i}' for i in range(19)])
    connect(['side_L.18', 'side_pet_L.0', 'side_pet_L.1'])
    connect_directed(['side_L.18'] + [f'wake_L.{i}' for i in range(41)] + ['sit'])

    connect_directed(['sit'] + [f'side_R.{i}' for i in range(24)])
    connect(['side_R.23', 'side_pet_R.0', 'side_pet_R.1'])
    connect_directed(['side_R.23'] + [f'wake_R.{i}' for i in range(38)] + ['sit'])

    connect_directed(['sit'] + [f'curled.{i}' for i in range(19)])
    connect(['curled.18', 'curled_pet.0', 'curled_pet.1'])
    connect_directed(['curled.18', *[f'curled_wake.{i}' for i in range(5)]] + [f'wake_L.{i}' for i in range(5, 41)] + ['sit'])

    connect_directed(['sit'] + [f'sit_stretch.{i}' for i in range(45)] + ['sit'])

    # Ticket 04: Single non-looping asymmetric yawn, 5-toed alternating knead -> direct loaf.15 settle, and anatomical ear scratch!
    connect_directed(['sit'] + [f'yawn.{i}' for i in range(13)] + ['sit'])
    knead_entry_nodes = ['sit', 'knead.0', 'knead_in.0', 'knead.1', 'knead_in.1', 'knead.2', 'knead_in.2', 'knead.3', 'knead_in.3', 'knead.4']
    connect(knead_entry_nodes)
    connect_directed([*[f'knead.{i}' for i in range(4, 16)], 'loaf.15'])
    connect(['scratch.8', 'scratch.10'])
    connect(['knead.10', 'knead.5'])

    # Ticket 05: Unified zero-skip wand hunting chains (sit <-> probe <-> crouch -> forward pounce -> catch -> release, plus grounded miss)!
    for s in ('L', 'R'):
        connect(['sit', *[f'wand_probe_{s}.{i}' for i in range(9)]])
        connect([f'wand_probe_{s}.8', *[f'wand_crouch_{s}.{i}' for i in range(5)]])
        connect_directed([f'wand_crouch_{s}.4', *[f'wand_pounce_{s}.{i}' for i in range(8)]])
        connect_directed([f'wand_pounce_{s}.7', *[f'wand_release_{s}.{i}' for i in range(4)], f'wand_probe_{s}.8'])
        connect_directed([f'wand_crouch_{s}.4', *[f'wand_miss_{s}.{i}' for i in range(18)], f'wand_probe_{s}.8'])

    # Ticket 06: Constant-scale 144pt 4-stage trusted invitation (prep <-> welcoming wave -> purr response -> calm return)!
    connect(['sit', *[f'invite_prep.{i}' for i in range(8)]])
    connect_directed(['invite_prep.7', *[f'invite_resp.{i}' for i in range(5)]])
    connect_directed(['invite_resp.4', *[f'invite_ret.{i}' for i in range(6)], 'invite_prep.0'])

    for group in ('wash', 'scratch'):
        for i in range(15):
            edge = (f'{group}.{i}', f'{group}.{i+1}')
            if edge not in subdivided:
                connect(edge)
    for path in paths:
        if path[0].startswith('loaf.') or path[-1].startswith('loaf.'):
            connect_directed(path)
        else:
            connect(path)

    # The rigged actions share a seated body. `sit_align` enforces full return-to-neutral before crossing layers.
    animation = {'sit': 700, 'sit_align': 799}
    pose = {'sit': 'sit', 'sit_align': 'sit'}
    entry = {Request(0): 'sit'}
    rigged = {'sit', 'sit_align'}
    for action in (1, 2, 5, 7, 13, 14, 15):
        name = f'rig{action}'
        animation[name] = 700 + action
        pose[name] = 'sit'
        if action == 1:
            entry[Request(1, posture=0)] = name
        else:
            entry[Request(action)] = name
        rigged.add(name)
    animation['rig6'] = 706
    pose['rig6'] = 'sit'
    entry[Request(6, wand_phase=0)] = 'rig6'
    rigged.add('rig6')

    SUB_EXPOSURES = {
        'loaf_blink.0', 'loaf_blink.1',
        'meal_sniff', 'meal_dip_nibble',
        'meal_chew_mid', 'meal_chew_open', 'meal_chew_closed',
        'groom.7',
        'side_L_breath', 'side_R_breath', 'curled_breath',
        'wand_probe_tap_L', 'wand_probe_tap_R',
        'wand_crouch_coil_L', 'wand_crouch_coil_R',
        'wand_catch_bat_L', 'wand_catch_bat_R',
        'invite_wave', 'invite_purr_nuzzle',
    }

    def bowl_alpha_for_pose(pname: str) -> float:
        if (pname in ('meal_stand', 'meal_sniff', 'meal_dip_nibble',
                      'meal_chew', 'meal_chew_mid', 'meal_chew_open', 'meal_chew_closed', 'meal_finish')
                or pname.startswith(('meal_dip.', 'meal_lift.'))):
            return 1.0
        if pname.startswith('meal_turn.'):
            idx = int(pname.split('.')[1])
            return round(max(0.0, min(1.0, (idx - 5) / 9.0)), 3)
        return 0.0

    def visibility_xml(a0, a1=None, end_frame=6):
        rig_hide = ''.join(
            f'<KeyedObject objectId="0:{obj}"><KeyedProperty property="opacity">'
            f'<KeyFrameDouble frame="0" value="{alpha}"/></KeyedProperty></KeyedObject>'
            for obj, alpha in ((98, 0), (99, 0), (209, 1))
        )
        bowl_keys = f'<KeyFrameDouble frame="0" value="{a0}" interpolationType="linear"/>'
        if a1 is not None and abs(a1 - a0) > 1e-5:
            bowl_keys += f'<KeyFrameDouble frame="{end_frame}" value="{a1}"/>'
        bowl_xml = ''.join(
            f'<KeyedObject objectId="0:{obj}"><KeyedProperty property="opacity">{bowl_keys}</KeyedProperty></KeyedObject>'
            for obj in (80, 85)
        )
        return rig_hide + bowl_xml

    LOOP_POSES = {
        'loaf.15': (330, [(0, 'loaf.15'), (108, 'loaf_blink.0'), (113, 'loaf_blink.1'), (124, 'loaf_blink.0'), (130, 'loaf.15')]),
        'meal_stand': (84, [(0, 'meal_stand'), (32, 'meal_sniff'), (66, 'meal_stand')]),
        'meal_dip.5': (36, [(0, 'meal_dip.5'), (16, 'meal_dip_nibble'), (32, 'meal_dip.5')]),
        'meal_chew': (30, [(0, 'meal_chew'), (7, 'meal_chew_mid'), (14, 'meal_chew_open'), (22, 'meal_chew_mid'), (29, 'meal_chew')]),
        'meal_finish': (72, [(0, 'meal_finish'), (10, 'meal_chew_mid'), (18, 'meal_chew_open'), (28, 'meal_chew_mid'), (38, 'meal_chew_closed'), (54, 'meal_chew_mid'), (66, 'meal_finish')]),
        'wash.5': (44, [(0, 'wash.5'), (20, 'wash.4'), (40, 'wash.5')]),
        'groom.6': (54, [(0, 'groom.6'), (24, 'groom.7'), (48, 'groom.6')]),
        'side_L.18': (216, [(0, 'side_L.18'), (96, 'side_L_breath'), (210, 'side_L.18')]),
        'side_R.23': (216, [(0, 'side_R.23'), (96, 'side_R_breath'), (210, 'side_R.23')]),
        'curled.18': (216, [(0, 'curled.18'), (96, 'curled_breath'), (210, 'curled.18')]),
        'wand_probe_L.8': (54, [(0, 'wand_probe_L.8'), (24, 'wand_probe_tap_L'), (48, 'wand_probe_L.8')]),
        'wand_probe_R.8': (54, [(0, 'wand_probe_R.8'), (24, 'wand_probe_tap_R'), (48, 'wand_probe_R.8')]),
        'wand_crouch_L.4': (66, [(0, 'wand_crouch_L.4'), (30, 'wand_crouch_coil_L'), (60, 'wand_crouch_L.4')]),
        'wand_crouch_R.4': (66, [(0, 'wand_crouch_R.4'), (30, 'wand_crouch_coil_R'), (60, 'wand_crouch_R.4')]),
        'wand_pounce_L.7': (44, [(0, 'wand_pounce_L.7'), (18, 'wand_catch_bat_L'), (38, 'wand_pounce_L.7')]),
        'wand_pounce_R.7': (44, [(0, 'wand_pounce_R.7'), (18, 'wand_catch_bat_R'), (38, 'wand_pounce_R.7')]),
        'invite_prep.7': (96, [(0, 'invite_prep.7'), (44, 'invite_wave'), (88, 'invite_prep.7')]),
        'invite_resp.4': (96, [(0, 'invite_resp.4'), (44, 'invite_purr_nuzzle'), (88, 'invite_resp.4')]),
    }

    animations = []
    for i, (name, drawing) in enumerate(drawings.items()):
        if name in SUB_EXPOSURES:
            continue
        aid = 20000 + i
        animation[name] = aid
        pose[name] = name
        vis = visibility_xml(bowl_alpha_for_pose(name))
        if name in LOOP_POSES and all(sub in drawings for _, sub in LOOP_POSES[name][1]):
            dur, kf_list = LOOP_POSES[name]
            kf_xml = ''.join(f'<KeyFrameId frame="{fr}" value="0:{drawings[sub]}"/>' for fr, sub in kf_list)
            select = f'<KeyedObject objectId="0:211"><KeyedProperty property="activeComponentId">{kf_xml}</KeyedProperty></KeyedObject>'
            uniq_subs = list(dict.fromkeys(sub for _, sub in kf_list))
            rest_meshes = ''.join(motion.vertex_keys(sub, None) for sub in uniq_subs)
            animations.append(
                f'    <LinearAnimation id="0:{aid}" name="Pose_{name}" loopValue="loop" fps="60" duration="{dur}">'
                f'{vis}{select}{rest_meshes}\n    </LinearAnimation>'
            )
        else:
            select = f'<KeyedObject objectId="0:211"><KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:{drawing}"/></KeyedProperty></KeyedObject>'
            animations.append(f'    <LinearAnimation id="0:{aid}" name="Pose_{name}" fps="60" duration="60">{vis}{select}{motion.vertex_keys(name, None)}\n    </LinearAnimation>')

    entry.update({
        Request(3): 'wash.5',
        Request(4, meal_phase=0): 'meal_chew',
        Request(4, meal_phase=1): 'meal_stand',
        Request(4, meal_phase=2): 'meal_dip.5',
        Request(4, meal_phase=3): 'meal_chew',
        Request(4, meal_phase=4): 'meal_finish',
        Request(4, meal_phase=5): 'sit',
        Request(11): 'groom.6',
        Request(16): 'loaf.15',
        Request(1, posture=2): 'loaf_pet.2',
        Request(1, posture=3): 'side_pet_L.1',
        Request(1, posture=4): 'side_pet_R.1',
        Request(1, posture=6): 'curled_pet.1',
        Request(8): 'curled.18',
        Request(22): 'side_L.18',
        Request(23): 'side_R.23',
        Request(20, 'L'): 'wand_crouch_L.4',
        Request(20, 'R'): 'wand_crouch_R.4',
        Request(6, 'L', wand_phase=1): 'wand_probe_L.8',
        Request(6, 'R', wand_phase=1): 'wand_probe_R.8',
        Request(6, 'L', wand_phase=2): 'wand_crouch_L.4',
        Request(6, 'R', wand_phase=2): 'wand_crouch_R.4',
        Request(6, 'L', wand_phase=3): 'wand_pounce_L.7',
        Request(6, 'R', wand_phase=3): 'wand_pounce_R.7',
        Request(6, 'L', wand_phase=4): 'wand_pounce_L.7',
        Request(6, 'R', wand_phase=4): 'wand_pounce_R.7',
        Request(6, 'L', wand_phase=5): 'wand_probe_L.8',
        Request(6, 'R', wand_phase=5): 'wand_probe_R.8',
        Request(12, invite_phase=0): 'sit',
        Request(12, invite_phase=1): 'invite_prep.7',
        Request(12, invite_phase=2): 'invite_prep.7',
        Request(12, invite_phase=3): 'invite_resp.4',
        Request(12, invite_phase=4): 'invite_prep.0',
    })

    # A playing sequence remembers its current exposure. On interruption it routes from that drawing.
    playback = {}
    def sequence(request, frames):
        states = []
        ptag = f'p{request.posture}' if request.posture >= 0 else ''
        for i, (image, _) in enumerate(frames):
            state = f'play{request.action}{ptag}{request.side}_{i}'
            animation[state] = animation[image]
            pose[state] = pose[image]
            if pose[state] == 'sit':
                rigged.add(state)
            states.append(state)
        entry[request]=states[0]
        for i,(state,(_,hold_ms)) in enumerate(zip(states,frames)):
            playback[state]=(request,states[i+1] if i+1<len(states) else None,hold_ms)

    def beats(group, keys, side=''):
        frames=[]
        for (t,a),(end,b) in zip(keys,keys[1:]):
            if a==b:
                frames.append((f'{group}.{a}{side}',round((end-t)*1000/60)))
                continue
            for i in range(abs(b-a)):
                frames.append((f'{group}.{a+i*(1 if b>a else -1)}{side}',round((end-t)*1000/(60*abs(b-a)))))
        frames.append((f'{group}.{keys[-1][1]}{side}',40))
        return frames

    knead_cycle = [
        ('knead.5', 135), ('knead.6', 200), ('knead.7', 135),
        ('knead.8', 135), ('knead.9', 200), ('knead.10', 135),
    ]
    knead_play_frames = (
        [
            ('knead.0', 48), ('knead_in.0', 50), ('knead.1', 50), ('knead_in.1', 50),
            ('knead.2', 50), ('knead_in.2', 50), ('knead.3', 50), ('knead_in.3', 50), ('knead.4', 70),
        ]
        + knead_cycle * 3
        + [('knead.11', 72), ('knead.12', 72), ('knead.13', 72), ('knead.14', 72), ('knead.15', 120)]
    )
    sequence(Request(19), knead_play_frames)
    wash_play_frames = [
        ('wash.0', 75), ('wash.1', 75), ('wash.2', 90), ('wash.3', 85),
        ('wash.4', 150), ('wash.5', 180), ('wash.4', 150), ('wash.5', 180),
        ('wash.6', 85), ('wash.7', 130), ('wash.8', 180), ('wash.9', 180), ('wash.8', 170), ('wash.9', 170),
        ('wash.10', 90), ('wash.4', 160), ('wash.5', 185), ('wash.10', 90),
        ('wash.11', 130), ('wash.8', 185), ('wash.9', 185), ('wash.8', 185), ('wash.11', 90),
        ('wash.12', 85), ('wash.13', 90), ('wash.14', 80), ('wash.15', 80), ('sit', 60),
    ]
    sequence(Request(17), wash_play_frames)
    scratch_play_frames = [
        ('scratch.0', 55), ('scratch.1', 65), ('scratch.2', 65), ('scratch.3', 65),
        ('scratch.4', 85), ('scratch.5', 65), ('scratch.6', 65),
        ('scratch.7', 120),
        ('scratch.8', 145), ('scratch.9', 145),
        ('scratch.8', 145), ('scratch.9', 145),
        ('scratch.8', 145), ('scratch.9', 145),
        ('scratch.8', 135), ('scratch.10', 120),
        ('scratch.11', 70), ('scratch.12', 80), ('scratch.13', 70), ('scratch.14', 70), ('scratch.15', 65),
        ('shake', 600), ('sit', 60),
    ]
    pose['shake']='sit'
    animation['shake']=19990
    rigged.add('shake')
    shake_resets = (
        '<KeyedObject objectId="0:98"><KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:8"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:99"><KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:9"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:41"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:31"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:98"><KeyedProperty property="opacity"><KeyFrameDouble frame="0" value="1"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:99"><KeyedProperty property="opacity"><KeyFrameDouble frame="0" value="1"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:209"><KeyedProperty property="opacity"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:80"><KeyedProperty property="opacity"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>'
        '<KeyedObject objectId="0:85"><KeyedProperty property="opacity"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>'
    )
    head='<KeyedObject objectId="0:20"><KeyedProperty property="rotation">'+''.join(
        f'<KeyFrameDouble frame="{t}" value="{v}" interpolationType="linear"/>' for t,v in [(0,0),(7,-.11),(16,.09),(26,-.04),(38,0)])+'</KeyedProperty></KeyedObject>'
    animations.append(f'    <LinearAnimation id="0:19990" name="After_Scratch" duration="40" fps="60">{shake_resets}{head}\n    </LinearAnimation>')
    sequence(Request(18), scratch_play_frames)
    yawn_play_frames = [
        ('yawn.0', 65), ('yawn.1', 125), ('yawn.2', 130), ('yawn.3', 135),
        ('yawn.4', 140), ('yawn.5', 145), ('yawn.6', 150), ('yawn.7', 145),
        ('yawn.8', 190), ('yawn.9', 220),
        ('yawn.10', 75), ('yawn.11', 70), ('yawn.12', 70), ('sit', 60),
    ]
    sequence(Request(9), yawn_play_frames)
    for s in ('L', 'R'):
        miss_frames = [(f'wand_miss_{s}.{i}', 72 if i in (3, 9, 10) else 58) for i in range(18)] + [(f'wand_probe_{s}.8', 54)]
        sequence(Request(21, s), miss_frames)

    def wake_stretch_frames(prefix, total=27, prop_i=3, bow_i=11, arch_i=17):
        frames = []
        for i in range(total):
            if i == prop_i:
                hold = 320
            elif i == bow_i:
                hold = 520
            elif i == arch_i:
                hold = 400
            elif i < prop_i:
                hold = 80
            elif i == total - 1:
                hold = 70
            else:
                hold = 70
            frames.append((f'{prefix}.{i}', hold))
        frames.append(('sit', 60))
        return frames

    sit_stretch_frames = []
    for i in range(45):
        if i == 9:
            hold = 145
        elif i == 20:
            hold = 460
        elif i == 31:
            hold = 370
        else:
            hold = 56
        sit_stretch_frames.append((f'sit_stretch.{i}', hold))
    sit_stretch_frames.append(('sit', 60))

    sequence(Request(10, posture=0), sit_stretch_frames)
    sequence(Request(10, posture=3), wake_stretch_frames('wake_L', 41, 5, 16, 27))
    sequence(Request(10, posture=6), [(f'curled_wake.{i}', 66) for i in range(5)] + wake_stretch_frames('wake_L', 41, 5, 16, 27)[5:])
    sequence(Request(24), wake_stretch_frames('wake_R', 38, 4, 13, 24))

    # Reverse BFS over incoming directed edges produces valid forward shortest paths to every destination.
    routes={}
    all_poses = set(pose.values()) - SUB_EXPOSURES
    for endpoint in {pose[e] for e in entry.values()}:
        next_pose={endpoint:endpoint}
        queue=deque([endpoint])
        while queue:
            step=queue.popleft()
            for prev in incoming[step]:
                if prev not in next_pose:
                    next_pose[prev]=step
                    queue.append(prev)
        missing = all_poses - set(next_pose)
        assert not missing, f"Unreachable poses toward {endpoint}: {sorted(missing)}"
        routes[endpoint]=next_pose

    ids={s:30000+i for i,s in enumerate(animation)}
    def choice(state,request,target):
        if state in playback:
            current,following,delay=playback[state]
            # Once airborne in a missed pounce, land cleanly on all four paws before switching play targets.
            landing = (
                current.action == 21
                and pose[state].startswith('wand_miss_')
                and int(pose[state].split('.')[1]) < 17
                and request.action in (6, 20, 21)
            )
            if current==request or landing:
                return following,delay,0
        if state==target: return None,0,0
        here,there=pose[state],pose[target]
        # Once a paw reaches the cheek/ear, finish lowering it cleanly on the same side.
        group, _, exposure = here.partition('.')
        if group in ('wash', 'scratch', 'yawn') and exposure.isdigit():
            index = int(exposure)
            if group == 'wash':
                if request.action not in (3, 17) and 7 <= index < 15:
                    return f'wash.{index + 1}', 48, 0
            elif group == 'scratch':
                if request.action != 18 and 5 <= index < 15:
                    return f'scratch.{index + 1}', 48, 0
            elif group == 'yawn':
                if request.action != 9 and 1 <= index < 12:
                    return f'yawn.{index + 1}', 48, 0
        if here==there:
            mix=150 if state in rigged and target in rigged else 0
            return target,0,mix
        step=routes[there][here]
        if state in rigged and state != 'sit_align':
            mix = 60 if state == 'sit' else 120
            return 'sit_align',0,mix
        if state == 'sit_align':
            return step, 120, 0
        if here == 'rise.12' and step == 'sit':
            return 'sit', 34, 0
        if here.startswith('loaf.') and step.startswith('loaf.'):
            return step, 64, 0
        if (here == 'loaf.15' and step == 'rise.0') or (here.startswith('rise.') and step.startswith('rise.')):
            return step, 76, 0
        if here.startswith(('loaf_pet.')) or step.startswith(('loaf_pet.')):
            return step, 74, 0
        if 'loaf' in here or 'loaf' in step or here.startswith('rise.') or step.startswith('rise.'):
            return step, 42, 0
        if here.startswith('meal_turn.') or step.startswith('meal_turn.'):
            return step, 38, 0
        if here.startswith('meal_') or step.startswith('meal_'):
            return step, 42, 0
        if here.startswith('wash.') or step.startswith('wash.'):
            return step, 56, 0
        if here.startswith('groom.') or step.startswith('groom.'):
            return step, 46, 0
        if here.startswith(('side_pet_', 'curled_pet.')) or step.startswith(('side_pet_', 'curled_pet.')):
            return step, 64, 0
        if here.startswith(('side_L.', 'side_R.', 'curled.')) or step.startswith(('side_L.', 'side_R.', 'curled.')):
            return step, 52, 0
        if here.startswith(('wake_L.', 'wake_R.', 'curled_wake.', 'sit_stretch.')) or step.startswith(('wake_L.', 'wake_R.', 'curled_wake.', 'sit_stretch.')):
            return step, 56, 0
        if here.startswith(('scratch.', 'knead.', 'knead_in.', 'yawn.')) or step.startswith(('scratch.', 'knead.', 'knead_in.', 'yawn.')):
            return step, 48, 0
        if here.startswith('wand_pounce_') or step.startswith('wand_pounce_'):
            return step, 58, 0
        if here.startswith('wand_') or step.startswith('wand_'):
            return step, 54, 0
        if here.startswith('invite_') or step.startswith('invite_'):
            return step, 58, 0
        delay=44 if request.action in (8,16,22,23) else 26
        return step,delay,0

    def edge(key,condition):
        dest,delay,mix=key
        clock=f' enableExitTime="true" exitTime="{delay}"' if delay else ''
        return f'<StateTransition stateToId="0:{ids[dest]}" duration="{mix}"{clock}>{condition}</StateTransition>'

    by_action = defaultdict(set)
    for request in entry:
        by_action[request.action].add(request)

    def conditions(requests):
        # An edge may serve several consecutive action numbers. Keep timing and direction
        # predicates mutually exclusive, even while a slower edge is waiting to fire.
        whole = [a for a, variants in sorted(by_action.items()) if variants <= requests]
        for _, run in groupby(enumerate(whole), key=lambda item: item[1] - item[0]):
            values = [value for _, value in run]
            first, last = values[0], values[-1]
            if first == last:
                yield f'<TransitionNumberCondition inputId="0:501" opValue="equal" value="{first}"/>'
            else:
                yield (f'<TransitionNumberCondition inputId="0:501" opValue="greaterThanOrEqual" value="{first}"/>'
                       f'<TransitionNumberCondition inputId="0:501" opValue="lessThanOrEqual" value="{last}"/>')
        for request in entry:
            if request in requests and request.action not in whole:
                yield request.condition()

    states = []
    # A bridge is at most a few display frames long. Finish that physical movement
    # before routing again, so an interruption starts from the pose actually on screen.
    bridge_states = {}
    bridge_anims = {}
    for s, aid in animation.items():
        destinations = defaultdict(set)
        for request, target in entry.items():
            dest, delay, mix = choice(s, request, target)
            if dest is None:
                continue
            source_pose, dest_pose = pose[s], pose[dest]
            if (delay >= 20 and dest_pose in motion.flow.get(source_pose, {})
                    and s not in rigged and dest not in rigged):
                duration = min(delay, 90)
                pair = (source_pose, dest_pose)
                if pair not in bridge_anims:
                    bridge_id = 80000 + len(bridge_anims)
                    bridge_anims[pair] = bridge_id
                    tracks = motion.transition(*pair, drawings)
                    move_vis = visibility_xml(bowl_alpha_for_pose(source_pose), bowl_alpha_for_pose(dest_pose), end_frame=6)
                    animations.append(f'    <LinearAnimation id="0:{bridge_id}" name="Move_{source_pose}_{dest_pose}" fps="60" duration="6">{move_vis}{tracks}\n    </LinearAnimation>')
                route = (pair, dest, duration)
                if route not in bridge_states:
                    number = 85000 + len(bridge_states)
                    bridge = f'bridge{number}'
                    bridge_states[route] = bridge
                    ids[bridge] = number
                    states.append(f'<AnimationState reset="true" id="0:{number}" animationId="0:{bridge_anims[pair]}" speed="{100/duration:.5f}">'
                                  f'<StateTransition stateToId="0:{ids[dest]}" enableExitTime="true" exitTimeIsPercetange="true" exitTime="100"/></AnimationState>')
                dest, delay, mix = bridge_states[route], delay-duration, 0
            destinations[dest, delay, mix].add(request)
        transitions = [edge(transition, condition)
                       for transition, requests in destinations.items()
                       for condition in conditions(requests)]
        states.append(f'<AnimationState reset="true" id="0:{ids[s]}" animationId="0:{aid}">\n'+
                      '\n'.join(transitions)+'\n</AnimationState>')
    return '\n'.join(animations),'\n'.join(states),ids['sit']
