#!/usr/bin/env python3
"""
Generates `/Users/alh/code/pixel-pals/rive-project/scene.rml` for Pixel Pals (512x512).

Key rigging & animation architecture:
1. The feet, tail root and bowl sit at floor level. The reference muzzle and eyes move with
   the head; the forehead covers each articulated ear root. The curled tail
   sits in front of the haunches and behind the forelegs.
2. Feeding uses a three-quarter drawing of the same cat. The neck rotates
   around the shoulder while the feet and bowl remain planted.
"""

import base64
import os
import xml.etree.ElementTree as ET
from everyday_motion import artwork, loaf_attention
from posture_routes import build_routes
from wand_paws import paw_controls

OUT_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "scene.rml")

EASE_STD = '<CubicEaseInterpolator x1="0.42" y1="0" x2="0.58" y2="1"/>'
EASE_OUT = '<CubicEaseInterpolator x1="0.22" y1="0" x2="0.38" y2="1"/>'
EASE_IN_OUT = '<CubicEaseInterpolator x1="0.36" y1="0" x2="0.64" y2="1"/>'


def kf_double(frame: int, val: float, interp: str = "cubic", ease: str = EASE_STD) -> str:
    v_str = f"{val:.4f}".rstrip("0").rstrip(".") if isinstance(val, float) else str(val)
    if v_str == "-0":
        v_str = "0"
    if interp == "hold":
        return f'<KeyFrameDouble value="{v_str}" frame="{frame}"/>'
    if interp == "linear":
        return f'<KeyFrameDouble value="{v_str}" frame="{frame}" interpolationType="linear"/>'
    return f'<KeyFrameDouble value="{v_str}" frame="{frame}" interpolationType="cubic">{ease}</KeyFrameDouble>'


def neck_skin(width, height, center_x, center_y, body_bone, body_y):
    """Join the coat cutouts at the neck, keeping the lower chest and legs on their body joints."""
    top = center_y - height / 4  # Seated image layers are drawn at half texture size.
    bottom = center_y + height / 4
    rows = [(top, 255), (270, 255), (300, 150), (337, 0), (bottom, 0)]
    vertices, triangles = [], []
    for row, (board_y, jaw_weight) in enumerate(rows):
        y = (board_y - center_y) * 2
        weights = jaw_weight | ((255 - jaw_weight) << 8)
        for u in (0, 1):
            vertices.append(f'<MeshVertex x="{(u-.5)*width}" y="{y}" u="{u}" v="{(board_y-top)/(bottom-top)}">'
                            f'<Weight values="{weights}" indices="513"/></MeshVertex>')
        if row:
            i = 2 * row
            triangles.extend((i-2, i-1, i+1, i-2, i+1, i))
    indices = base64.b64encode(bytes(triangles)).decode()
    return (f'<Mesh triangleIndexBytes="{indices}">' + ''.join(vertices)
            + f'<Skin xx=".5" yy=".5" tx="{center_x}" ty="{center_y}">'
              '<Tendon boneId="0:230" tx="256" ty="248"/>'
            + f'<Tendon boneId="0:{body_bone}" tx="256" ty="{body_y}"/></Skin></Mesh>')


def build_feeding_animation(standing=False) -> str:
    def track(prop, points):
        keys = "".join(kf_double(frame, value) for frame, value in points)
        return f'<KeyedProperty property="{prop}">{keys}</KeyedProperty>'

    # Positive rotation raises the muzzle: it is in front of (left of) the shoulder.
    # The two longer pauses let the jaw chew above the rim before the next dip.
    pitch = [(0, .40), (17, .30), (36, -.04), (47, -.065), (63, -.043),
             (74, -.069), (96, -.038), (109, -.060), (126, -.04),
             (151, .30), (171, .31), (190, .30), (203, .28),
             (230, -.046), (245, -.068), (263, -.04), (278, -.064),
             (302, -.035), (318, -.059), (341, -.041),
             (367, .36), (392, .38), (418, .36), (451, .39), (480, .40)]
    # Tiny lateral movement of the lower jaw; the nose stays over the food.
    jaw = [(0, 94), (150, 94), (158, 99), (165, 94), (174, 98),
           (183, 94), (367, 94), (377, 99), (385, 94), (398, 98),
           (407, 94), (480, 94)]
    if standing:
        pitch, jaw = [(0,0)], [(0,94)]
    name, aid = ('Stand_At_Bowl', 19991) if standing else ('04_Feeding', 704)
    bowl = 0 if standing else 1
    return f"""    <LinearAnimation loopValue="loop" fps="60" duration="480" name="{name}" id="0:{aid}">
      <KeyedObject objectId="0:80">{track("opacity", [(0, bowl)])}</KeyedObject>
      <KeyedObject objectId="0:85">{track("opacity", [(0, bowl)])}</KeyedObject>
      <!-- Keep the seated shoulder under the head as it reappears during a return mix. -->
      <KeyedObject objectId="0:20">{track("x", [(0, 18)])}{track("y", [(0, -250)])}</KeyedObject>
      <KeyedObject objectId="0:54">{track("x", [(0, -38)])}</KeyedObject>
      <KeyedObject objectId="0:55">{track("x", [(0, -33)])}</KeyedObject>
      <KeyedObject objectId="0:98">
        <KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:94"/></KeyedProperty>
        {track("scaleX", [(0, .8 if standing else 1)])}{track("scaleY", [(0, .8 if standing else 1)])}{track("x", [(0, -17.2 if standing else -76)])}{track("y", [(0, 146 if standing else 132)])}
      </KeyedObject>
      <!-- The feeding stance uses the planted profile feet for the approach, bites and recovery. -->
      <KeyedObject objectId="0:99">
        <KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:96"/></KeyedProperty>
        {track("x", [(0, -7.62)])}{track("scaleX", [(0, .94)])}{track("y", [(0, 166.1)])}{track("scaleY", [(0, .658)])}
      </KeyedObject>
      <KeyedObject objectId="0:95">{track("rotation", pitch)}</KeyedObject>
      <KeyedObject objectId="0:97">{track("opacity", [(0, 0 if standing else 1)])}{track("y", jaw)}
        {track("x", [(frame, -101 - .37 * (y - 94)) for frame, y in jaw])}
      </KeyedObject>
      <KeyedObject objectId="0:90">{track("x", [(0, 313)])}{track("scaleX", [(0, 1.20)])}</KeyedObject>
    </LinearAnimation>"""


def reset_upright_blocks(bowl_vis: int = 0, raised_paw: bool = False) -> str:
    op_raised = 1 if raised_paw else 0
    op_rest = 0 if raised_paw else 1
    return f"""      <KeyedObject objectId="0:209"><KeyedProperty property="opacity"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:98"><KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:8"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:99"><KeyedProperty property="activeComponentId"><KeyFrameId frame="0" value="0:9"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:80"><KeyedProperty property="opacity"><KeyFrameDouble value="{bowl_vis}" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:85"><KeyedProperty property="opacity"><KeyFrameDouble value="{bowl_vis}" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:50"><KeyedProperty property="opacity"><KeyFrameDouble value="{op_raised}" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:58"><KeyedProperty property="opacity"><KeyFrameDouble value="{op_rest}" frame="0"/></KeyedProperty></KeyedObject>"""


def generate_rml() -> str:
    left_mesh, right_mesh, paw_inputs, paw_layers, paw_animations = paw_controls()
    daily_assets, daily_drawings, poses, paths, motion = artwork()
    everyday_xml, action_states, entry_id = build_routes(poses, paths, motion)

    scene = f"""<Rive version="1" kind="fragment">
  <ImageAsset file="images/01_Tail_Curled.png" name="01_Tail_Curled" id="0:101"/>
  <ImageAsset file="images/02_Hind_Leg_L.png" name="02_Hind_Leg_L" id="0:102"/>
  <ImageAsset file="images/03_Hind_Leg_R.png" name="03_Hind_Leg_R" id="0:103"/>
  <ImageAsset file="images/04_Body_Torso.png" name="04_Body_Torso" id="0:104"/>
  <ImageAsset file="images/05_Chest_Ruff.png" name="05_Chest_Ruff" id="0:105"/>
  <ImageAsset file="images/06_Front_Paw_L.png" name="06_Front_Paw_L" id="0:106"/>
  <ImageAsset file="images/07_Front_Paw_R.png" name="07_Front_Paw_R" id="0:107"/>
  <ImageAsset file="images/08_Front_Paw_Raised.png" name="08_Front_Paw_Raised" id="0:108"/>
  <ImageAsset file="images/09_Ear_L.png" name="09_Ear_L" id="0:109"/>
  <ImageAsset file="images/10_Ear_R.png" name="10_Ear_R" id="0:110"/>
  <ImageAsset file="images/11_Head_Base.png" name="11_Head_Base" id="0:111"/>
  <ImageAsset file="images/12_Eye_Iris_Base.png" name="12_Eye_Iris_Base" id="0:112"/>
  <ImageAsset file="images/13_Eye_Pupil.png" name="13_Eye_Pupil" id="0:113"/>
  <ImageAsset file="images/14_Eye_Highlights_Dual.png" name="14_Eye_Highlights_Dual" id="0:114"/>
  <ImageAsset file="images/15_Eye_Complete_L.png" name="15_Eye_Complete_L" id="0:115"/>
  <ImageAsset file="images/16_Eye_Complete_R.png" name="16_Eye_Complete_R" id="0:116"/>
  <ImageAsset file="images/17_Eyes_Happy_Pair.png" name="17_Eyes_Happy_Pair" id="0:117"/>
  <ImageAsset file="images/18_Eyes_Drowsy_Pair.png" name="18_Eyes_Drowsy_Pair" id="0:118"/>
  <ImageAsset file="images/19_Eyes_Sleep_Pair.png" name="19_Eyes_Sleep_Pair" id="0:119"/>
  <ImageAsset file="images/20_Muzzle_Neutral.png" name="20_Muzzle_Neutral" id="0:120"/>
  <ImageAsset file="images/21_Muzzle_Expecting.png" name="21_Muzzle_Expecting" id="0:121"/>
  <ImageAsset file="images/22_Muzzle_Chewing.png" name="22_Muzzle_Chewing" id="0:122"/>
  <ImageAsset file="images/23_Muzzle_Yawn.png" name="23_Muzzle_Yawn" id="0:123"/>
  <ImageAsset file="images/26_Bowl_Back.png" name="26_Bowl_Back" id="0:126"/>
  <ImageAsset file="images/27_Kibble_Pile.png" name="27_Kibble_Pile" id="0:127"/>
  <ImageAsset file="images/28_Bowl_Front.png" name="28_Bowl_Front" id="0:128"/>
  <ImageAsset file="images/29_Eyes_Feed_Down.png" name="29_Eyes_Feed_Down" id="0:129"/>
  <ImageAsset file="images/30_Jaw_Lower_Chin.png" name="30_Jaw_Lower_Chin" id="0:130"/>
  <ImageAsset file="images/31_Muzzle_Upper_Omega.png" name="31_Muzzle_Upper_Omega" id="0:131"/>

  <ImageAsset file="images/32_Feeding_Head.png" name="32_Feeding_Head" id="0:132"/>
  <ImageAsset file="images/33_Feeding_Body.png" name="33_Feeding_Body" id="0:133"/>

{daily_assets}



  <Artboard defaultStateMachineId="0:500" styleId="0:2" clip="false" width="512" height="512" name="PetArtboard" id="0:1">
    <LayoutComponentStyle name="Artboard Style" id="0:2"/>

    <!-- 1. Frontmost: Ceramic Bowl Front Lip (stationary on floor, frames dipping chin in 04_Feeding) -->
    <Node x="126" y="448.4" scaleX="0.8" scaleY="0.8" opacity="0" name="Prop_Bowl_Front" id="0:80">
      <Image x="0" y="0" assetId="0:128" name="Bowl_Front" id="0:81"/>
    </Node>

{daily_drawings}
    <Solo activeComponentId="0:8" name="Head_Pose" id="0:98">
      <!-- The bowl lip hides the mouth at contact. The neck pivot is at the shoulder. -->
      <Node name="Feeding_Head" id="0:94">
        <Node x="326" y="194" name="Feeding_Neck" id="0:95">
          <Image x="-82" y="6" scaleX="0.5" scaleY="0.5" assetId="0:132" name="Lowered_Head"/>
          <Node x="-101" y="94" name="Feeding_Chin" id="0:97">
            <Shape y="1"><Ellipse width="27" height="14"/><Fill><SolidColor colorValue="FF787482"/></Fill></Shape>
            <Shape><Ellipse width="29" height="17"/><Fill><SolidColor colorValue="FF484752"/></Fill></Shape>
          </Node>
        </Node>
      </Node>

      <!-- 2. Upper Head Hierarchy (in front of Bowl_Basin/Kibble, behind Bowl_Front lip) -->
      <Node x="256" y="468" name="Upper_Bounce" id="0:8">
        <Node x="0" y="0" name="Upper_Squash" id="0:7">
          <Node x="0" y="0" name="Upper_Breath" id="0:6">
            <Node x="0" y="-220" name="Head_Rig" id="0:20">
              <Node x="0" y="0" name="Look_Head_Offset" id="0:19">
                <RootBone name="Jaw_Attachment" id="0:230"/>

                <!-- 2a. Frontmost on Head: 2.5D Parallax Face -->
                <Node x="0" y="-52" name="Face_Parallax" id="0:21">
                  <Node x="0" y="0" name="Feed_Face_Pitch" id="0:28">
                    <Solo x="0.45" y="-9.4" activeComponentId="0:31" name="Muzzle_Solo" id="0:30">
                      <Node name="Muzzle_Idle" id="0:31">
                        <Image x="0.150" y="0.450" scaleX="0.5000" scaleY="0.5000" assetId="0:120" name="Muzzle_Neutral_Img"/>
                      </Node>
                      <Node name="Muzzle_Expect" id="0:32">
                        <Image x="0.150" y="0.450" scaleX="0.5000" scaleY="0.5000" assetId="0:121" name="Muzzle_Expecting_Img"/>
                      </Node>
                      <Node name="Muzzle_Chew" id="0:33">
                        <Image x="0.150" y="0.450" scaleX="0.5000" scaleY="0.5000" assetId="0:122" name="Muzzle_Chewing_Img"/>
                      </Node>
                      <Node name="Muzzle_Yawn_Pose" id="0:34">
                        <Image x="0.000" y="2.000" scaleX="1.3200" scaleY="1.1200" assetId="0:123" name="Muzzle_Yawn_Img"/>
                      </Node>
                      <Node name="Muzzle_Hinged_Rig" id="0:35">
                        <Image x="0.150" y="0.450" scaleX="0.5000" scaleY="0.5000" assetId="0:131" name="Muzzle_Upper_Omega_Img"/>
                        <Node x="0" y="7" name="Jaw_Lower_Pivot" id="0:36">
                          <Image x="0.000" y="4.000" scaleX="0.5000" scaleY="0.5000" assetId="0:130" name="Jaw_Lower_Chin_Img"/>
                        </Node>
                      </Node>
                    </Solo>

                    <Solo x="0" y="-40.75" activeComponentId="0:41" name="Eyes_Solo" id="0:40">
                      <Node x="0" name="Eyes_Open" id="0:41">
                        <Node x="0" y="0" name="Eyes_Blink_Scale" id="0:39">
                          <Node x="-47.7" name="Eye_L" id="0:45">
                            <Image x="0.000" y="0.150" scaleX="0.5000" scaleY="0.5000" assetId="0:115" name="Eye_L_Img"/>
                          </Node>
                          <Node x="49.5" name="Eye_R" id="0:46">
                            <Image x="0.000" y="-0.150" scaleX="0.5000" scaleY="0.5000" assetId="0:116" name="Eye_R_Img"/>
                          </Node>
                        </Node>
                      </Node>
                      <Node name="Eyes_Happy" id="0:42">
                        <Image assetId="0:117" name="Eyes_Happy_Img"/>
                      </Node>
                      <Node name="Eyes_Drowsy" id="0:43">
                        <Image assetId="0:118" name="Eyes_Drowsy_Img"/>
                      </Node>
                      <Node name="Eyes_Sleep" id="0:44">
                        <Image y="2" assetId="0:119" name="Eyes_Sleep_Img"/>
                      </Node>
                      <Node name="Eyes_Feed" id="0:47">
                        <Node x="0" y="0" name="Feed_Blink_Scale" id="0:48">
                          <Image assetId="0:129" name="Eyes_Feed_Down_Img"/>
                        </Node>
                      </Node>
                    </Solo>
                  </Node>
                </Node>

                <!-- Forehead covers the ear roots -->
                <Node x="0" y="-64" name="Head_Base_Node" id="0:24">
                  <Image x="-0.750" y="-14.350" scaleX="0.5000" scaleY="0.5000" assetId="0:111" name="Head_Base_Img" id="0:25"/>
                </Node>

                <!-- Ears turn from their base -->
                <Node x="-62" y="-112" name="Ear_Look_L" id="0:15">
                  <Node name="Ear_Flick_L" id="0:17">
                    <Node name="Listening_Ear_L" id="0:201"><Node x="0" y="0" name="Ear_L" id="0:26">
                      <Image x="-5.500" y="-33.700" scaleX="0.5000" scaleY="0.5000" assetId="0:109" name="Ear_L_Img"/>
                    </Node></Node>
                  </Node>
                </Node>

                <Node x="62" y="-112" name="Ear_Look_R" id="0:16">
                  <Node name="Ear_Flick_R" id="0:18">
                    <Node name="Listening_Ear_R" id="0:202"><Node x="0" y="0" name="Ear_R" id="0:27">
                      <Image x="1.900" y="-35.350" scaleX="0.5000" scaleY="0.5000" assetId="0:110" name="Ear_R_Img"/>
                    </Node></Node>
                  </Node>
                </Node>



              </Node>
            </Node>
          </Node>
        </Node>
      </Node>
    </Solo>

    <!-- 3. Ceramic Bowl Basin + Kibble Pile (stationary on floor, behind Everyday_Drawings, framed by Prop_Bowl_Front) -->
    <Node x="126" y="436" scaleX="0.8" scaleY="0.8" opacity="0" name="Prop_Bowl_Basin" id="0:85">
      <Node x="0" y="-6" name="Kibble_Level_Rig" id="0:82">
        <Image x="0" y="0" assetId="0:127" name="Kibble_Pile" id="0:83"/>
      </Node>
      <Image x="0" y="0" assetId="0:126" name="Bowl_Back" id="0:84"/>
    </Node>

    <Solo activeComponentId="0:9" name="Body_Pose" id="0:99">
      <Node x="323" y="462.286" name="Feeding_Body" id="0:96">
        <Image x="0" y="-144.286" scaleX="0.5" scaleY="0.714286" assetId="0:133" name="Planted_Feeding_Body"/>
      </Node>

      <!-- 4. Main Body Hierarchy anchored at (256, 468) baseline -->
      <Node x="256" y="468" name="Bounce_Wrap" id="0:9">
        <Node x="0" y="0" name="Root_Squash" id="0:10">
          <Node x="0" y="0" name="Breath_Wrap" id="0:11">
            <RootBone name="Haunch_Attachment" id="0:233"/>

            <!-- 4a. Raised Right Paw (waves IN FRONT OF Chest_Ruff during Lick / Play / Invite) -->
            <Node x="42" y="-154" name="Front_Paw_R_Pivot" id="0:49">
              <Node opacity="0" name="Paw_R_Raised_Wrap" id="0:50">
                <Image x="10" y="28" assetId="0:108" name="Front_Paw_Raised_Img" id="0:52"/>
              </Node>
            </Node>

            <!-- 4b. Fluffy Chest Ruff BEFORE Resting Front Legs (zero ∩ joint-cap seams on chest!) -->
            <Node x="0" y="-188" name="Chest_Ruff" id="0:54">
              <RootBone name="Chest_Ruff_Attachment" id="0:231"/>
              <Image x="-1.950" y="19.850" scaleX="0.5000" scaleY="0.5000" assetId="0:105" name="Chest_Ruff_Img">
                {neck_skin(430, 323, 254.05, 299.85, 231, 280)}
              </Image>
            </Node>

            <!-- 4c. Resting Front Paws (tucked cleanly under Chest_Ruff) -->
            <Node x="42" y="-154" opacity="1" name="Front_Paw_R_Rest" id="0:58">
              <Image x="7.050" y="54.550" scaleX="0.5000" scaleY="0.5000" assetId="0:107" name="Front_Paw_R_Img" id="0:51">{right_mesh}</Image>
            </Node>

            <Node x="-42" y="-154" name="Front_Paw_L_Pivot" id="0:53">
              <Image x="-9.300" y="55.000" scaleX="0.5000" scaleY="0.5000" assetId="0:106" name="Front_Paw_L_Img">{left_mesh}</Image>
            </Node>

            <!-- 4f. Curled tail rests in front of the haunch; the root stays at the hip -->
            <Node x="135.150" y="-105.828" scaleX="1.09239" scaleY="-0.40858" name="Tail_Anchor" id="0:60">
              <Image x="0" y="-114" assetId="0:101" name="Tail_Image" id="0:65">
                <Mesh triangleIndexBytes="AAoLAAsJCgECCgILCQsMCQwICwIDCwMMCAwNCA0HDAMEDAQNBw0OBw4GDQQFDQUO" name="Tail_Mesh" id="0:66">
                  <ContourMeshVertex x="-46" y="-134" u="0" v="0" name="TV0"><Weight values="255" indices="4"/></ContourMeshVertex>
                  <ContourMeshVertex x="46" y="-134" u="1" v="0" name="TV1"><Weight values="255" indices="4"/></ContourMeshVertex>
                  <ContourMeshVertex x="46" y="-67" u="1" v="0.25" name="TV2"><Weight values="32640" indices="1027"/></ContourMeshVertex>
                  <ContourMeshVertex x="46" y="0" u="1" v="0.5" name="TV3"><Weight values="32640" indices="770"/></ContourMeshVertex>
                  <ContourMeshVertex x="46" y="67" u="1" v="0.75" name="TV4"><Weight values="32640" indices="513"/></ContourMeshVertex>
                  <ContourMeshVertex x="46" y="134" u="1" v="1" name="TV5"><Weight values="255" indices="1"/></ContourMeshVertex>
                  <ContourMeshVertex x="-46" y="134" u="0" v="1" name="TV6"><Weight values="255" indices="1"/></ContourMeshVertex>
                  <ContourMeshVertex x="-46" y="67" u="0" v="0.75" name="TV7"><Weight values="32640" indices="513"/></ContourMeshVertex>
                  <ContourMeshVertex x="-46" y="0" u="0" v="0.5" name="TV8"><Weight values="32640" indices="770"/></ContourMeshVertex>
                  <ContourMeshVertex x="-46" y="-67" u="0" v="0.25" name="TV9"><Weight values="32640" indices="1027"/></ContourMeshVertex>
                  <MeshVertex x="0" y="-134" u="0.5" v="0" name="TV10"><Weight values="255" indices="4"/></MeshVertex>
                  <MeshVertex x="0" y="-67" u="0.5" v="0.25" name="TV11"><Weight values="32640" indices="1027"/></MeshVertex>
                  <MeshVertex x="0" y="0" u="0.5" v="0.5" name="TV12"><Weight values="32640" indices="770"/></MeshVertex>
                  <MeshVertex x="0" y="67" u="0.5" v="0.75" name="TV13"><Weight values="32640" indices="513"/></MeshVertex>
                  <MeshVertex x="0" y="134" u="0.5" v="1" name="TV14"><Weight values="255" indices="1"/></MeshVertex>
                  <Skin tx="352" ty="320" name="Tail_Skin">
                    <Tendon boneId="0:61" xx="0" xy="-1" yx="1" yy="0" tx="352" ty="434" name="T1"/>
                    <Tendon boneId="0:62" xx="0" xy="-1" yx="1" yy="0" tx="352" ty="374" name="T2"/>
                    <Tendon boneId="0:63" xx="0" xy="-1" yx="1" yy="0" tx="352" ty="314" name="T3"/>
                    <Tendon boneId="0:64" xx="0" xy="-1" yx="1" yy="0" tx="352" ty="254" name="T4"/>
                  </Skin>
                </Mesh>
              </Image>
              <RootBone x="0" y="0" length="60" rotation="-1.5707963" name="Tail_B1" id="0:61">
                <Bone length="60" rotation="0" name="Tail_B2" id="0:62">
                  <Bone length="60" rotation="0" name="Tail_B3" id="0:63">
                    <Bone length="60" rotation="0" name="Tail_B4" id="0:64"/>
                  </Bone>
                </Bone>
              </RootBone>
            </Node>

            <!-- 4d. Plush Torso -->
            <Node x="0" y="-24" name="Body_Torso" id="0:55">
              <RootBone name="Body_Torso_Attachment" id="0:232"/>
              <Image x="0.750" y="-115.050" scaleX="0.5000" scaleY="0.5000" assetId="0:104" name="Body_Torso_Img">
                {neck_skin(519, 485, 256.75, 328.95, 232, 444)}
              </Image>
            </Node>

            <!-- 4e. Seated / Crouched Hind Haunches -->
            <Node x="-82" y="-82" name="Hind_Leg_L" id="0:56">
              <Image x="-21.500" y="-27.050" scaleX="0.5000" scaleY="0.5000" assetId="0:102" name="Hind_Leg_L_Img">
                {neck_skin(209, 403, 152.5, 358.95, 233, 468)}
              </Image>
            </Node>
            <Node x="82" y="-82" name="Hind_Leg_R" id="0:57">
              <Image x="24.350" y="-24.650" scaleX="0.5000" scaleY="0.5000" assetId="0:103" name="Hind_Leg_R_Img">
                {neck_skin(208, 399, 362.35, 361.35, 233, 468)}
              </Image>
            </Node>




          </Node>
        </Node>
      </Node>
    </Solo>

    <!-- 5. Backmost: Soft Ground Contact Shadow -->
    <Shape x="256" y="466" name="ContactShadow" id="0:90">
      <Ellipse width="232" height="30" name="ShadowEllipse"/>
      <Fill name="ShadowFill">
        <SolidColor colorValue="2E383542" name="ShadowColor"/>
      </Fill>
    </Shape>

    <!-- ======================== STATE MACHINE ======================== -->
    <StateMachine name="PetStateMachine" id="0:500">
      {paw_inputs}
      <StateMachineNumber value="0" name="action" id="0:501"/>
      <StateMachineNumber value="0" name="posture" id="0:512"/>
      <StateMachineNumber value="0" name="mealPhase" id="0:513"/>
      <StateMachineNumber value="0" name="wandPhase" id="0:514"/>
      <StateMachineNumber value="0" name="invitePhase" id="0:515"/>
      <StateMachineNumber value="0" name="lookX" id="0:502"/>
      <StateMachineNumber value="0" name="lookY" id="0:503"/>
      <StateMachineNumber value="35" name="mood" id="0:504"/>
      <StateMachineNumber value="100" name="foodLevel" id="0:505"/>
      <StateMachineBool value="false" name="isHovering" id="0:506"/>
      <StateMachineBool value="false" name="isInviting" id="0:507"/>
      <StateMachineBool value="false" name="isWandGrabbing" id="0:508"/>
      <StateMachineNumber value="0" name="earDirection" id="0:511"/>
      <StateMachineTrigger name="tapBounce" id="0:509"/>
      <StateMachineTrigger name="petStroke" id="0:510"/>

      <!-- Layer 1: Primary Semantic Action Selector -->
      <StateMachineLayer name="BaseAction" id="0:520">
        <AnyState/><ExitState/>
        <EntryState><StateTransition stateToId="0:{entry_id}"/></EntryState>
{action_states}
      </StateMachineLayer>

      {paw_layers}
      <StateMachineLayer name="Listening" id="0:530">
        <AnyState/><ExitState/><EntryState><StateTransition stateToId="0:640"/></EntryState>
        <BlendState1DInput inputId="0:511" id="0:640">
          <BlendAnimation1D animationId="0:810" value="-100"/>
          <BlendAnimation1D animationId="0:811" value="0"/>
          <BlendAnimation1D animationId="0:812" value="100"/>
          <StateTransition stateToId="0:641" duration="0"><TransitionNumberCondition inputId="0:501" opValue="equal" value="16"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="4"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="8"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="9"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="10"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="12"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="17"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="18"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="19"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="20"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="21"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="22"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="23"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="24"/></StateTransition>
          <StateTransition stateToId="0:643" duration="120" enableEarlyExit="true"><TransitionNumberCondition inputId="0:514" opValue="greaterThanOrEqual" value="1"/></StateTransition>
        </BlendState1DInput>
        <AnimationState animationId="0:811" id="0:641">
          <StateTransition stateToId="0:640" duration="0"><TransitionNumberCondition inputId="0:501" opValue="notEqual" value="16"/></StateTransition>
          <StateTransition stateToId="0:642" duration="120" enableExitTime="true" exitTime="1250"><TransitionNumberCondition inputId="0:501" opValue="equal" value="16"/></StateTransition>
        </AnimationState>
        <BlendState1DInput inputId="0:511" id="0:642">
          <BlendAnimation1D animationId="0:813" value="-100"/>
          <BlendAnimation1D animationId="0:811" value="0"/>
          <BlendAnimation1D animationId="0:814" value="100"/>
          <StateTransition stateToId="0:640" duration="0"><TransitionNumberCondition inputId="0:501" opValue="notEqual" value="16"/></StateTransition>
        </BlendState1DInput>
        <AnimationState animationId="0:811" id="0:643">
          <StateTransition stateToId="0:640" duration="140" enableEarlyExit="true">
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="4"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="8"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="9"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="10"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="12"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="17"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="18"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="19"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="20"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="21"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="22"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="23"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="24"/>
            <TransitionNumberCondition inputId="0:514" opValue="equal" value="0"/>
          </StateTransition>
        </AnimationState>
      </StateMachineLayer>
      <!-- Layer 2: Continuous Organic Breathing (214f = 3.57s, decoupled from tail & blink!) -->
      <StateMachineLayer name="LifeLoop" id="0:521">
        <AnyState x="0" y="-100"/>
        <ExitState x="320" y="-100"/>
        <EntryState x="0" y="0">
          <StateTransition stateToId="0:621"/>
        </EntryState>
        <AnimationState x="180" y="0" animationId="0:720" id="0:621"/>
      </StateMachineLayer>

      <!-- Layer 2b: Independent Non-Harmonic Tail Life (673f = 11.22s with calm rest intervals, gcd(214, 673) == 1!) -->
      <StateMachineLayer name="TailLoop" id="0:527">
        <AnyState x="0" y="-100"/>
        <ExitState x="320" y="-100"/>
        <EntryState x="0" y="0">
          <StateTransition stateToId="0:634"/>
        </EntryState>
        <AnimationState x="180" y="0" animationId="0:723" id="0:634"/>
      </StateMachineLayer>

      <!-- Layer 3: Organic Multi-Interval Blink (827f = 13.78s: irregular + affectionate slow-blink + double-blink; muted across all closed-eye & full-body actions) -->
      <StateMachineLayer name="Blink" id="0:522">
        <AnyState x="0" y="-100"/>
        <ExitState x="320" y="-100"/>
        <EntryState x="0" y="0">
          <StateTransition stateToId="0:622"/>
        </EntryState>
        <AnimationState x="180" y="0" animationId="0:721" id="0:622">
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="1"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="2"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="3"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="4"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="7"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="8"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="9"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="10"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="11"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="12"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="16"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="17"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="18"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="19"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="20"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="21"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="22"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="23"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="24"/></StateTransition>
          <StateTransition stateToId="0:629" duration="80" enableEarlyExit="true"><TransitionNumberCondition inputId="0:514" opValue="greaterThanOrEqual" value="1"/></StateTransition>
        </AnimationState>
        <AnimationState x="360" y="0" animationId="0:722" id="0:629">
          <StateTransition stateToId="0:622" duration="80" enableEarlyExit="true">
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="1"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="2"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="3"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="4"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="7"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="8"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="9"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="10"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="11"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="12"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="16"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="17"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="18"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="19"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="20"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="21"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="22"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="23"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="24"/>
            <TransitionNumberCondition inputId="0:514" opValue="equal" value="0"/>
          </StateTransition>
        </AnimationState>
      </StateMachineLayer>

      <!-- Layer 4: 2.5D Horizontal Gaze (locks to neutral during Meal/Groom/Sleep/Stretch, gates loaf mesh to settled loaf only) -->
      <StateMachineLayer name="LookX_Layer" id="0:523">
        <AnyState x="0" y="-100"/>
        <ExitState x="320" y="-100"/>
        <EntryState x="0" y="0">
          <StateTransition stateToId="0:623"/>
        </EntryState>
        <BlendState1DInput x="180" y="0" inputId="0:502" id="0:623">
          <BlendAnimation1D animationId="0:730" value="-100"/>
          <BlendAnimation1D animationId="0:731" value="0"/>
          <BlendAnimation1D animationId="0:732" value="100"/>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="3"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="4"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="8"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="9"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="10"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="11"/></StateTransition>
          <StateTransition stateToId="0:630" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="12"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="17"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="18"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="19"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="20"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="21"/></StateTransition>
          <StateTransition stateToId="0:630" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="22"/></StateTransition>
          <StateTransition stateToId="0:630" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="23"/></StateTransition>
          <StateTransition stateToId="0:630" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="24"/></StateTransition>
          <StateTransition stateToId="0:630" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:514" opValue="greaterThanOrEqual" value="1"/></StateTransition>
          <StateTransition stateToId="0:632" duration="0"><TransitionNumberCondition inputId="0:501" opValue="equal" value="16"/></StateTransition>
        </BlendState1DInput>
        <AnimationState x="380" y="0" animationId="0:731" id="0:630">
          <StateTransition stateToId="0:623" duration="220" enableEarlyExit="true">
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="3"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="4"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="8"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="9"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="10"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="11"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="12"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="17"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="18"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="19"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="20"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="21"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="22"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="23"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="24"/>
            <TransitionNumberCondition inputId="0:514" opValue="equal" value="0"/>
          </StateTransition>
        </AnimationState>
        <AnimationState x="180" y="140" animationId="0:731" id="0:632">
          <StateTransition stateToId="0:623" duration="0"><TransitionNumberCondition inputId="0:501" opValue="notEqual" value="16"/></StateTransition>
          <StateTransition stateToId="0:633" duration="120" enableExitTime="true" exitTime="1250"><TransitionNumberCondition inputId="0:501" opValue="equal" value="16"/></StateTransition>
        </AnimationState>
        <BlendState1DInput x="380" y="140" inputId="0:502" id="0:633">
          <BlendAnimation1D animationId="0:738" value="-100"/>
          <BlendAnimation1D animationId="0:731" value="0"/>
          <BlendAnimation1D animationId="0:739" value="100"/>
          <StateTransition stateToId="0:623" duration="0"><TransitionNumberCondition inputId="0:501" opValue="notEqual" value="16"/></StateTransition>
        </BlendState1DInput>
      </StateMachineLayer>

      <!-- Layer 5: 2.5D Vertical Gaze (locks to neutral during Meal/Groom/Sleep/Stretch) -->
      <StateMachineLayer name="LookY_Layer" id="0:524">
        <AnyState x="0" y="-100"/>
        <ExitState x="320" y="-100"/>
        <EntryState x="0" y="0">
          <StateTransition stateToId="0:624"/>
        </EntryState>
        <BlendState1DInput x="180" y="0" inputId="0:503" id="0:624">
          <BlendAnimation1D animationId="0:733" value="-100"/>
          <BlendAnimation1D animationId="0:734" value="0"/>
          <BlendAnimation1D animationId="0:735" value="100"/>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="3"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="4"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="8"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="9"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="10"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="11"/></StateTransition>
          <StateTransition stateToId="0:631" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="12"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="17"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="18"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="19"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="20"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="21"/></StateTransition>
          <StateTransition stateToId="0:631" duration="200" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="22"/></StateTransition>
          <StateTransition stateToId="0:631" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="23"/></StateTransition>
          <StateTransition stateToId="0:631" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:501" opValue="equal" value="24"/></StateTransition>
          <StateTransition stateToId="0:631" duration="180" enableEarlyExit="true"><TransitionNumberCondition inputId="0:514" opValue="greaterThanOrEqual" value="1"/></StateTransition>
        </BlendState1DInput>
        <AnimationState x="380" y="0" animationId="0:734" id="0:631">
          <StateTransition stateToId="0:624" duration="220" enableEarlyExit="true">
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="3"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="4"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="8"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="9"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="10"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="11"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="12"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="17"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="18"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="19"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="20"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="21"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="22"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="23"/>
            <TransitionNumberCondition inputId="0:501" opValue="notEqual" value="24"/>
            <TransitionNumberCondition inputId="0:514" opValue="equal" value="0"/>
          </StateTransition>
        </AnimationState>
      </StateMachineLayer>

      <!-- Layer 6: Bowl Kibble Level (foodLevel: 0 .. 100) -->
      <StateMachineLayer name="FoodLevel_Layer" id="0:525">
        <AnyState x="0" y="-100"/>
        <ExitState x="320" y="-100"/>
        <EntryState x="0" y="0">
          <StateTransition stateToId="0:625"/>
        </EntryState>
        <BlendState1DInput x="180" y="0" inputId="0:505" id="0:625">
          <BlendAnimation1D animationId="0:736" value="0"/>
          <BlendAnimation1D animationId="0:737" value="100"/>
        </BlendState1DInput>
      </StateMachineLayer>

      <!-- Layer 7: Instant Squash & Ear-Flick Micro-Feedback Triggers -->
      <StateMachineLayer name="MicroFeedback" id="0:526">
        <AnyState x="0" y="-120">
          <StateTransition stateToId="0:627" duration="40" enableEarlyExit="true">
            <TransitionTriggerCondition inputId="0:509"/>
          </StateTransition>
          <StateTransition stateToId="0:628" duration="60" enableEarlyExit="true">
            <TransitionTriggerCondition inputId="0:510"/>
          </StateTransition>
        </AnyState>
        <ExitState x="440" y="-120"/>
        <EntryState x="0" y="0">
          <StateTransition stateToId="0:626"/>
        </EntryState>
        <AnimationState x="180" y="0" animationId="0:740" id="0:626"/>
        <AnimationState x="180" y="-220" reset="true" animationId="0:741" id="0:627">
          <StateTransition stateToId="0:626" duration="80" enableExitTime="true" exitTimeIsPercetange="true" exitTime="100"/>
        </AnimationState>
        <AnimationState x="360" y="-220" reset="true" animationId="0:742" id="0:628">
          <StateTransition stateToId="0:626" duration="100" enableExitTime="true" exitTimeIsPercetange="true" exitTime="100"/>
        </AnimationState>
      </StateMachineLayer>
    </StateMachine>

    <!-- ======================== TIMELINES (60 FPS) ======================== -->

    <!-- 0: Idle -->
    <LinearAnimation loopValue="loop" fps="60" duration="180" name="00_Idle" id="0:700">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:41" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:10">
        <KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="y"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:7">
        <KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="y"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="y"><KeyFrameDouble value="-220" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.012" frame="90" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0" frame="180"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:49"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:26"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:27"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <!-- 0b: Strict Neutral Seated Alignment Gate before Full-Body Handoff -->
    <LinearAnimation fps="60" duration="12" name="00b_Sit_Neutral_Align" id="0:799">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:41" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:10">
        <KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="y"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:7">
        <KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="y"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="y"><KeyFrameDouble value="-220" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:49"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:26"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:27"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <!-- 1: Petted -->
    <LinearAnimation loopValue="loop" fps="60" duration="120" name="01_Petted" id="0:701">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:42" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:10">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1.002" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.012" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.002" frame="120"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="0.998" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.992" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.998" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:7">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1.002" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.012" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.002" frame="120"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="0.998" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.992" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.998" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="y">
          <KeyFrameDouble value="-220" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-228" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-220" frame="120"/>
        </KeyedProperty>
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="-0.065" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.065" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-0.065" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:26"><KeyedProperty property="rotation">
        <KeyFrameDouble value="-0.12" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
        <KeyFrameDouble value="-0.06" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
        <KeyFrameDouble value="-0.12" frame="120"/>
      </KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:27"><KeyedProperty property="rotation">
        <KeyFrameDouble value="0.12" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
        <KeyFrameDouble value="0.06" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
        <KeyFrameDouble value="0.12" frame="120"/>
      </KeyedProperty></KeyedObject>
    </LinearAnimation>

    <!-- 2: Nuzzle -->
    <LinearAnimation loopValue="loop" fps="60" duration="120" name="02_Nuzzle" id="0:702">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:42" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:55">
        <KeyedProperty property="x">
          <KeyFrameDouble value="-6" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="8" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-6" frame="120"/>
        </KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1.012" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="0.98" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:7">
        <KeyedProperty property="x">
          <KeyFrameDouble value="-6" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="8" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-6" frame="120"/>
        </KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1.012" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="0.98" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="y">
          <KeyFrameDouble value="-216" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-224" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-216" frame="120"/>
        </KeyedProperty>
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="-0.14" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.11" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-0.14" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <!-- 5: Expecting -->
    <LinearAnimation loopValue="loop" fps="60" duration="120" name="05_Expecting" id="0:705">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:41" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:32" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:10">
        <KeyedProperty property="scaleX"><KeyFrameDouble value="0.98" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1.03" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.05" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.03" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:7">
        <KeyedProperty property="scaleX"><KeyFrameDouble value="0.98" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1.03" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.05" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.03" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="y">
          <KeyFrameDouble value="-228" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-232" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-228" frame="120"/>
        </KeyedProperty>
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="-0.08" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.06" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-0.08" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:26"><KeyedProperty property="rotation"><KeyFrameDouble value="0.08" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:27"><KeyedProperty property="rotation"><KeyFrameDouble value="-0.08" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

{paw_animations}
    <!-- Tracking and catching share planted shoulders. Paw displacement follows the feather. -->
    <LinearAnimation fps="60" duration="90" name="06_Play" id="0:706">
{reset_upright_blocks()}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:41" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:32" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <!-- 7: Drowsy -->
    <LinearAnimation loopValue="loop" fps="60" duration="210" name="07_Drowsy" id="0:707">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:43" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="y">
          <KeyFrameDouble value="-214" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-202" frame="130" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="-214" frame="210"/>
        </KeyedProperty>
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0.02" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.08" frame="130" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.02" frame="210"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:26"><KeyedProperty property="rotation"><KeyFrameDouble value="-0.1" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:27"><KeyedProperty property="rotation"><KeyFrameDouble value="0.1" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

{everyday_xml}

    <!-- 13: Tail -->
    <LinearAnimation loopValue="loop" fps="60" duration="150" name="13_Tail" id="0:713">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:41" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="y"><KeyFrameDouble value="-224" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="-0.04" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.04" frame="75" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-0.04" frame="150"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:60">
        <KeyedProperty property="rotation">
          {kf_double(0, 0.0)}{kf_double(46, 0.23)}{kf_double(108, -0.12)}{kf_double(150, 0.0, "hold")}
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <!-- 14: LookDown -->
    <LinearAnimation loopValue="loop" fps="60" duration="120" name="14_LookDown" id="0:714">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:41" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="y"><KeyFrameDouble value="-206" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="0.06" frame="0"/></KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <!-- 15: Shift -->
    <LinearAnimation loopValue="loop" fps="60" duration="120" name="15_Shift" id="0:715">
{reset_upright_blocks(0, False)}
      <KeyedObject objectId="0:40"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:41" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:30"><KeyedProperty property="activeComponentId"><KeyFrameId value="0:31" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:55">
        <KeyedProperty property="x">
          <KeyFrameDouble value="6" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="11" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="6" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:20">
        <KeyedProperty property="x">
          <KeyFrameDouble value="0" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="4" frame="60" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0" frame="120"/>
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <!-- LifeLoop: Asymmetric 3.57s Organic Breathing (214f, completely decoupled from tail & blink!) -->
    <LinearAnimation loopValue="loop" fps="60" duration="214" name="Life_Breath" id="0:720">
      <KeyedObject objectId="0:210"><KeyedProperty property="scaleY">
        {kf_double(0, 1)}{kf_double(88, 1.014)}{kf_double(214, 1)}
      </KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:11">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.007" frame="84" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="214"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.016" frame="84" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="214"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:6">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.003" frame="92" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="214"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1.006" frame="92" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="214"/>
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <!-- TailLoop: Independent Non-Harmonic 11.22s Tail Life (673f: 3.7s calm rest -> gentle S-wave -> 2.1s quiet rest -> subtle tip flick) -->
    <LinearAnimation loopValue="loop" fps="60" duration="673" name="Life_Tail_Sway" id="0:723">
      <KeyedObject objectId="0:61">
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="-1.575" frame="0"/>
          <KeyFrameDouble value="-1.575" frame="220" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-1.552" frame="302" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-1.575" frame="405"/>
          <KeyFrameDouble value="-1.575" frame="673"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:62">
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0.01" frame="0"/>
          <KeyFrameDouble value="0.01" frame="228" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-0.024" frame="316" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.01" frame="415"/>
          <KeyFrameDouble value="0.01" frame="673"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:63">
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0.008" frame="0"/>
          <KeyFrameDouble value="0.008" frame="238" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.046" frame="332" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.008" frame="425"/>
          <KeyFrameDouble value="0.008" frame="535" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.024" frame="585" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.008" frame="645"/>
          <KeyFrameDouble value="0.008" frame="673"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:64">
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0.01" frame="0"/>
          <KeyFrameDouble value="0.01" frame="248" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-0.068" frame="348" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.01" frame="438"/>
          <KeyFrameDouble value="0.01" frame="544" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="-0.042" frame="600" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0.01" frame="658"/>
          <KeyFrameDouble value="0.01" frame="673"/>
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <!-- Organic Multi-Interval Blink (827f = 13.78s: crisp blink @3.0s, affectionate slow-blink @8.0s, natural double-blink @12.4s) -->
    <LinearAnimation loopValue="loop" fps="60" duration="827" name="Life_Blink" id="0:721">
      <KeyedObject objectId="0:39">
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1" frame="0"/>
          <KeyFrameDouble value="1" frame="178" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.08" frame="183" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="191"/>
          <KeyFrameDouble value="1" frame="468" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.06" frame="480"/>
          <KeyFrameDouble value="0.06" frame="494" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="510"/>
          <KeyFrameDouble value="1" frame="742" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.08" frame="746" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.82" frame="754" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.08" frame="760" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="769"/>
          <KeyFrameDouble value="1" frame="827"/>
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Life_Blink_Mute" id="0:722">
      <KeyedObject objectId="0:39">
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="1" name="Listen_0" id="0:810">
      <KeyedObject objectId="0:201"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="-0.46"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:202"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>
    <LinearAnimation fps="60" duration="1" name="Listen_1" id="0:811">
      <KeyedObject objectId="0:201"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:202"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>
    <LinearAnimation fps="60" duration="1" name="Listen_2" id="0:812">
      <KeyedObject objectId="0:201"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:202"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0.46"/></KeyedProperty></KeyedObject>
    </LinearAnimation>
    <LinearAnimation fps="60" duration="1" name="Listen_Loaf_0" id="0:813">
      {loaf_attention('ear', -1)}
      <KeyedObject objectId="0:201"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="-0.46"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:202"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>
    <LinearAnimation fps="60" duration="1" name="Listen_Loaf_2" id="0:814">
      {loaf_attention('ear', 1)}
      <KeyedObject objectId="0:201"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:202"><KeyedProperty property="rotation"><KeyFrameDouble frame="0" value="0.46"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <!-- 2.5D Horizontal Parallax Poses -->
    <LinearAnimation fps="60" duration="10" name="Look_Left" id="0:730">
      <KeyedObject objectId="0:21"><KeyedProperty property="x"><KeyFrameDouble value="-4" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19">
        <KeyedProperty property="x"><KeyFrameDouble value="-5" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="-0.055" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="x"><KeyFrameDouble value="-57" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="x"><KeyFrameDouble value="67" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Look_Center_X" id="0:731">
      <KeyedObject objectId="0:21"><KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19">
        <KeyedProperty property="x"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="x"><KeyFrameDouble value="-62" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="x"><KeyFrameDouble value="62" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Look_Right" id="0:732">
      <KeyedObject objectId="0:21"><KeyedProperty property="x"><KeyFrameDouble value="4" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19">
        <KeyedProperty property="x"><KeyFrameDouble value="5" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="0.055" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="x"><KeyFrameDouble value="-67" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="x"><KeyFrameDouble value="57" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Look_Loaf_Left" id="0:738">
      {loaf_attention('head', -1)}
      <KeyedObject objectId="0:21"><KeyedProperty property="x"><KeyFrameDouble value="-4" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19">
        <KeyedProperty property="x"><KeyFrameDouble value="-5" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="-0.055" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="x"><KeyFrameDouble value="-57" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="x"><KeyFrameDouble value="67" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Look_Loaf_Right" id="0:739">
      {loaf_attention('head', 1)}
      <KeyedObject objectId="0:21"><KeyedProperty property="x"><KeyFrameDouble value="4" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19">
        <KeyedProperty property="x"><KeyFrameDouble value="5" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="0.055" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="x"><KeyFrameDouble value="-67" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="x"><KeyFrameDouble value="57" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <!-- 2.5D Vertical Parallax Poses -->
    <LinearAnimation fps="60" duration="10" name="Look_Up" id="0:733">
      <KeyedObject objectId="0:21"><KeyedProperty property="y"><KeyFrameDouble value="-55" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19"><KeyedProperty property="y"><KeyFrameDouble value="-6" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="y"><KeyFrameDouble value="-107" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="y"><KeyFrameDouble value="-107" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Look_Center_Y" id="0:734">
      <KeyedObject objectId="0:21"><KeyedProperty property="y"><KeyFrameDouble value="-52" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19"><KeyedProperty property="y"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="y"><KeyFrameDouble value="-112" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="y"><KeyFrameDouble value="-112" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Look_Down" id="0:735">
      <KeyedObject objectId="0:21"><KeyedProperty property="y"><KeyFrameDouble value="-49" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:19"><KeyedProperty property="y"><KeyFrameDouble value="7" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:15"><KeyedProperty property="y"><KeyFrameDouble value="-117" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:16"><KeyedProperty property="y"><KeyFrameDouble value="-117" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <!-- Bowl Kibble Depletion (foodLevel: 0=Clean Empty .. 100=Full, stepping 1 bite per lift!) -->
    <LinearAnimation fps="60" duration="10" name="Food_Empty" id="0:736">
      <KeyedObject objectId="0:82">
        <KeyedProperty property="y"><KeyFrameDouble value="11" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="0.72" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="0.22" frame="0"/></KeyedProperty>
        <KeyedProperty property="opacity"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="10" name="Food_Full" id="0:737">
      <KeyedObject objectId="0:82">
        <KeyedProperty property="y"><KeyFrameDouble value="-6" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="opacity"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <!-- MicroFeedback: Neutral, TapBounce (Q弹), PetStroke (抖耳软弹) — synchronized on Upper_Bounce (0:8) & Bounce_Wrap (0:9), bowl stays still! -->
    <LinearAnimation fps="60" duration="10" name="Feedback_Idle" id="0:740">
      <KeyedObject objectId="0:212">
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:9">
        <KeyedProperty property="y"><KeyFrameDouble value="468" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:8">
        <KeyedProperty property="y"><KeyFrameDouble value="468" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleX"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
        <KeyedProperty property="scaleY"><KeyFrameDouble value="1" frame="0"/></KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:17"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
      <KeyedObject objectId="0:18"><KeyedProperty property="rotation"><KeyFrameDouble value="0" frame="0"/></KeyedProperty></KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="26" name="Feedback_TapBounce" id="0:741">
      <KeyedObject objectId="0:212">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1.035" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.985" frame="10" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.012" frame="19" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="26"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="0.955" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.022" frame="10" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.992" frame="19" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="26"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:9">
        <KeyedProperty property="y">
          <KeyFrameDouble value="468" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="456" frame="11" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="468" frame="26"/>
        </KeyedProperty>
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1.08" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.95" frame="10" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.03" frame="19" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="26"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="0.92" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.06" frame="10" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.97" frame="19" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="26"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:8">
        <KeyedProperty property="y">
          <KeyFrameDouble value="468" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="456" frame="11" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="468" frame="26"/>
        </KeyedProperty>
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1.08" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.95" frame="10" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.03" frame="19" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="26"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="0.92" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.06" frame="10" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.97" frame="19" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="26"/>
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>

    <LinearAnimation fps="60" duration="30" name="Feedback_PetStroke" id="0:742">
      <KeyedObject objectId="0:212">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.018" frame="9" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="30"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.978" frame="9" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="30"/>
        </KeyedProperty>
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="-0.015" frame="8" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.008" frame="18" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0" frame="30"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:9">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.012" frame="8" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="30"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.99" frame="8" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="30"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:8">
        <KeyedProperty property="scaleX">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="1.012" frame="8" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="30"/>
        </KeyedProperty>
        <KeyedProperty property="scaleY">
          <KeyFrameDouble value="1" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.99" frame="8" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="1" frame="30"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:17">
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="-0.18" frame="7" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.08" frame="16" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0" frame="30"/>
        </KeyedProperty>
      </KeyedObject>
      <KeyedObject objectId="0:18">
        <KeyedProperty property="rotation">
          <KeyFrameDouble value="0" frame="0" interpolationType="cubic">{EASE_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="0.12" frame="11" interpolationType="cubic">{EASE_IN_OUT}</KeyFrameDouble>
          <KeyFrameDouble value="-0.08" frame="16" interpolationType="cubic">{EASE_STD}</KeyFrameDouble>
          <KeyFrameDouble value="0" frame="30"/>
        </KeyedProperty>
      </KeyedObject>
    </LinearAnimation>
  </Artboard>
</Rive>
"""

    # Rive retains unkeyed transforms. Give each base action a destination for
    # every transform owned by this layer so interrupted poses can blend out.
    artboard = ET.fromstring(scene).find("Artboard")
    nodes = {node.get("id"): node for node in artboard.iter() if node.get("id")}
    layer = artboard.find(".//StateMachineLayer[@name='BaseAction']")
    animations = [nodes[ident] for ident in dict.fromkeys(state.attrib["animationId"] for state in layer.findall("AnimationState"))]

    def keyed_transforms(animation):
        return {
            (obj.attrib["objectId"], prop.attrib["property"])
            for obj in animation.findall("KeyedObject")
            for prop in obj.findall("KeyedProperty")
            if prop.find("KeyFrameDouble") is not None and nodes[obj.attrib["objectId"]].tag != "MeshVertex"
        }

    owned = set().union(*(keyed_transforms(animation) for animation in animations))
    for animation in animations:
        if animation.get("name","").startswith(("Pose_", "Move_")):
            continue  # Static drawings mask both rigs and explicitly select their own image.
        missing = sorted(owned - keyed_transforms(animation))
        poses = {}
        for obj_id, prop in missing:
            value = nodes[obj_id].get(prop, "1" if prop in ("scaleX", "scaleY", "opacity") else "0")
            poses.setdefault(obj_id, []).append(f'<KeyedProperty property="{prop}"><KeyFrameDouble value="{value}" frame="0"/></KeyedProperty>')
        end = scene.index("    </LinearAnimation>", scene.index(f'name="{animation.attrib["name"]}"'))
        defaults = "".join(f'      <KeyedObject objectId="{obj_id}">{"".join(props)}</KeyedObject>\n' for obj_id, props in poses.items())
        scene = scene[:end] + defaults + scene[end:]
    return scene


if __name__ == "__main__":
    with open(OUT_PATH, "w", encoding="utf-8") as f:
        f.write(generate_rml())
    print(f"Wrote {OUT_PATH}")
