# Pixel Pals

A personal desktop pet inspired by the sense of companionship and growth in classic virtual pets, without social features.

## Language

**Visual reference**:
The [seated cat artwork](assets/design/blue-cat-seated.png) defines the neutral silhouette, facial proportions and colours. The [expression sheet](assets/design/blue-cat-character-sheet.jpg) supplies the matching illustrated expressions.
_Avoid_: Sprite sheet

**Character design**:
The recognizable blue-grey British Shorthair appearance (broad round cheeks, large gold eyes, blue-grey cel shading, rounded paws and a curled tail) rendered with articulated image layers and a skinned tail in Rive.
_Avoid_: A single animation frame

**Action**:
A named pet behavior driven semantically by the coordinator (such as idle, petted, feeding, play, or drowsy) and blended smoothly by the Rive state machine (or legacy frame sequences while migrating).
_Avoid_: Frame, state

**Animation frame**:
A single still image in an action's visible sequence. Frames from the same action must depict the same character and remain visually coherent when played consecutively.
_Avoid_: Action, character design
