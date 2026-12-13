# Using a different character model (GLB)

The app draws the character from `assets/avatar/` and animates it with the existing sign engine.
Nothing about the signs changes when the model changes.

## How it works

```
sign data ─► timeline ─► Animator ─► IK solver ─► "driver rig" (invisible procedural skeleton)
                                                       │  retarget (lib/avatar/retarget.dart)
                                                       ▼
                         model bones  ──► skinning ──► software renderer ──► image
```

* `tool/convert_avatar_glb.py` turns a GLB into `model.json` / `model.bin` / `*.webp` (skeleton, skinned meshes,
  diffuse textures ≤ 1024 px) **and** `profile.json` — the character's measured proportions (arm lengths, shoulder,
  hip, neck, head heights) and body/face landmarks (forehead, eye, nose, mouth, chin, cheek, ear, chest…).
  The solver uses the profile so signs that touch the face/body land on *this* character.
* `lib/avatar/retarget.dart` maps driver bones onto model bones: `R_model = R_driver · C` with a constant per-bone
  correction `C`, so differences in bone axes between skeletons don't matter.
* Face: brows, eyelids, jaw, lip corners and eyes are driven from the animator's facial state by moving the model's
  `DEF-*` face bones.

## Requirements for a replacement model

* Skinned humanoid, **one mesh, one skin**, Y-up, facing +Z, arms in an A/T pose, metres.
* Bone names as used in `retarget.dart` (Unreal-mannequin style body/finger bones: `pelvis`, `spine_01..05`,
  `clavicle_l`, `upperarm_l`, `lowerarm_l`, `hand_l`, `index_01_l`…, `thumb_01_l`…, `neck_01`, `head`, and `_r`
  equivalents). Another naming scheme only needs the table in `ModelRetarget._calibrate` changed.
* Face (optional but needed for expressions): Rigify-style `DEF-brow_*`, `DEF-lid_T_*`, `DEF-lid_B_*`,
  `DEF-jaw*`, `DEF-lip_*`, `DEF-eye_L/R` bones; `profile.json` landmarks are computed from the head skin vertices
  (`Std_Skin_Head`) and `Toon_Hoodie`, hair `mat_hair_short_straight_Transparency` — rename in the converter for other materials.
* Keep the triangle count moderate (the shown model: 35 k triangles incl. 22 k of hair cards). Rendering is
  software rasterisation on a background isolate.

## Replace the model

```bash
python3 tool/convert_avatar_glb.py path/to/NewModel.glb      # needs numpy + Pillow (WebP)
flutter test test/glb_accuracy_test.dart                      # wrist/elbow follow the IK targets?
SHOTS_DIR=/tmp/shots flutter test test/glb_retarget_test.dart # PNGs of several signs + expressions in /tmp
```

## Known limits

* Twist bones (`*_twist_*`), metacarpals, legs and feet are not driven (they follow their parents / rest pose).
* Normal/roughness maps are not used; skin has no sub-surface scattering. Hair is alpha-tested cards.
* Skin / hair swatches tint the textures; the outfit colours come from the model's texture.
