// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

import '../../widgets/exercise_skeleton.dart';

/// Joint-map builder for side-view poses: the near side (L) is given
/// explicitly and the far side (R) defaults to the same coordinates
/// (side-view overlap; the painter dims the far side). Individual
/// far-side joints can be overridden (dead bug's opposite leg, etc.).
Map<Joint, Offset> _j({
  required Offset head,
  required Offset neck,
  required Offset shoulder,
  required Offset elbow,
  required Offset wrist,
  required Offset hip,
  required Offset knee,
  required Offset ankle,
  Offset? shoulderR,
  Offset? elbowR,
  Offset? wristR,
  Offset? hipR,
  Offset? kneeR,
  Offset? ankleR,
}) => {
  Joint.head: head,
  Joint.neck: neck,
  Joint.shoulderL: shoulder,
  Joint.elbowL: elbow,
  Joint.wristL: wrist,
  Joint.shoulderR: shoulderR ?? shoulder,
  Joint.elbowR: elbowR ?? elbow,
  Joint.wristR: wristR ?? wrist,
  Joint.hipL: hip,
  Joint.kneeL: knee,
  Joint.ankleL: ankle,
  Joint.hipR: hipR ?? hip,
  Joint.kneeR: kneeR ?? knee,
  Joint.ankleR: ankleR ?? ankle,
};

const _ground = LineProp(Offset(0.03, 0.88), Offset(0.97, 0.88), width: 0.04);

/// Animated-skeleton keyframes for the Phase-2 pilot 10, keyed by
/// `svgPoseKey` (== exercise id). All poses are **side view** — no
/// front-view exception in the pilot set: every movement here is
/// sagittal (press/row/dip/leg-raise/dead-bug planes), and side view
/// reads the bench angle, dip-bar support and limb extension best.
/// `frontView` stays false for all 10.
///
/// Field semantics (see `SkeletonPose`): `start` = bottom/stretched,
/// `peak` = top/contracted, coordinates normalized 0..1 (y down).
/// `dead_bug_bench` is the only `startAtPeak` pose: its `start` is the
/// returned 90/90 tabletop and its cycle leads with Extend toward
/// `peak` (one arm overhead, opposite leg straight), matching its
/// written steps, before Returning.
///
/// Equipment geometry follows the seeded setups: flat 0° benches,
/// 30° incline pads (press + chest-supported row), the floor for the
/// floor press, high (93 cm) dip bars for chest dips / upright dips /
/// leg raises, and the mid (86 cm) bar for the inverted row.
final Map<String, SkeletonPose> kSkeletonPoses = {
  // Supine on the flat bench, head left, feet planted right. Arms
  // bend at the chest (start) and press straight up (peak).
  'flat_db_press': SkeletonPose(
    start: _j(
      head: const Offset(0.13, 0.52),
      neck: const Offset(0.22, 0.56),
      shoulder: const Offset(0.27, 0.57),
      elbow: const Offset(0.30, 0.72),
      wrist: const Offset(0.27, 0.55),
      hip: const Offset(0.52, 0.58),
      knee: const Offset(0.68, 0.60),
      ankle: const Offset(0.68, 0.84),
    ),
    peak: _j(
      head: const Offset(0.13, 0.52),
      neck: const Offset(0.22, 0.56),
      shoulder: const Offset(0.27, 0.57),
      elbow: const Offset(0.27, 0.40),
      wrist: const Offset(0.27, 0.24),
      hip: const Offset(0.52, 0.58),
      knee: const Offset(0.68, 0.60),
      ankle: const Offset(0.68, 0.84),
    ),
    props: const [
      LineProp(Offset(0.04, 0.64), Offset(0.74, 0.64), width: 0.055),
      _ground,
      DumbbellProp(Joint.wristL),
      DumbbellProp(Joint.wristR),
    ],
  ),
  // Supine on the 30° incline pad, head up-left. Arms press up away
  // from the upper chest perpendicular-ish to the pad.
  'incline_db_press': SkeletonPose(
    start: _j(
      head: const Offset(0.15, 0.36),
      neck: const Offset(0.21, 0.42),
      shoulder: const Offset(0.25, 0.46),
      elbow: const Offset(0.26, 0.58),
      wrist: const Offset(0.25, 0.42),
      hip: const Offset(0.50, 0.63),
      knee: const Offset(0.66, 0.64),
      ankle: const Offset(0.66, 0.84),
    ),
    peak: _j(
      head: const Offset(0.15, 0.36),
      neck: const Offset(0.21, 0.42),
      shoulder: const Offset(0.25, 0.46),
      elbow: const Offset(0.20, 0.30),
      wrist: const Offset(0.16, 0.15),
      hip: const Offset(0.50, 0.63),
      knee: const Offset(0.66, 0.64),
      ankle: const Offset(0.66, 0.84),
    ),
    props: const [
      LineProp(Offset(0.14, 0.38), Offset(0.54, 0.68), width: 0.055),
      LineProp(Offset(0.50, 0.68), Offset(0.70, 0.68), width: 0.055),
      _ground,
      DumbbellProp(Joint.wristL),
      DumbbellProp(Joint.wristR),
    ],
  ),
  // Supine on the floor, knees bent, feet flat. Elbows touch the
  // floor line at the bottom (start), arms straight up at peak.
  'floor_press_db': SkeletonPose(
    start: _j(
      head: const Offset(0.14, 0.66),
      neck: const Offset(0.23, 0.70),
      shoulder: const Offset(0.28, 0.71),
      elbow: const Offset(0.29, 0.79),
      wrist: const Offset(0.28, 0.62),
      hip: const Offset(0.54, 0.71),
      knee: const Offset(0.70, 0.68),
      ankle: const Offset(0.70, 0.80),
    ),
    peak: _j(
      head: const Offset(0.14, 0.66),
      neck: const Offset(0.23, 0.70),
      shoulder: const Offset(0.28, 0.71),
      elbow: const Offset(0.28, 0.52),
      wrist: const Offset(0.28, 0.34),
      hip: const Offset(0.54, 0.71),
      knee: const Offset(0.70, 0.68),
      ankle: const Offset(0.70, 0.80),
    ),
    props: const [
      LineProp(Offset(0.03, 0.82), Offset(0.97, 0.82), width: 0.055),
      DumbbellProp(Joint.wristL),
      DumbbellProp(Joint.wristR),
    ],
  ),
  // On the high (93 cm) dip bars, torso leaning slightly forward
  // (facing right), ankles crossed behind. Wrists stay gripped on
  // the bar; the body lowers (start) and presses up (peak).
  'chest_dips': SkeletonPose(
    start: _j(
      head: const Offset(0.41, 0.42),
      neck: const Offset(0.39, 0.52),
      shoulder: const Offset(0.38, 0.60),
      elbow: const Offset(0.30, 0.54),
      wrist: const Offset(0.31, 0.52),
      hip: const Offset(0.34, 0.74),
      knee: const Offset(0.31, 0.76),
      ankle: const Offset(0.27, 0.80),
    ),
    peak: _j(
      head: const Offset(0.39, 0.17),
      neck: const Offset(0.37, 0.26),
      shoulder: const Offset(0.36, 0.34),
      elbow: const Offset(0.33, 0.44),
      wrist: const Offset(0.31, 0.52),
      hip: const Offset(0.33, 0.56),
      knee: const Offset(0.29, 0.69),
      ankle: const Offset(0.26, 0.80),
    ),
    props: const [
      LineProp(Offset(0.16, 0.52), Offset(0.46, 0.52), width: 0.06),
      LineProp(Offset(0.20, 0.52), Offset(0.20, 0.88), width: 0.045),
      _ground,
    ],
  ),
  // On the high (93 cm) dip bars, torso vertical, elbows tucked,
  // legs suspended straight down. Body lowers (start) / presses
  // back up to straight arms (peak); wrists stay on the bar.
  'upright_tricep_dips': SkeletonPose(
    start: _j(
      head: const Offset(0.36, 0.24),
      neck: const Offset(0.36, 0.32),
      shoulder: const Offset(0.35, 0.40),
      elbow: const Offset(0.33, 0.50),
      wrist: const Offset(0.34, 0.45),
      hip: const Offset(0.35, 0.58),
      knee: const Offset(0.36, 0.72),
      ankle: const Offset(0.36, 0.84),
    ),
    peak: _j(
      head: const Offset(0.36, 0.10),
      neck: const Offset(0.36, 0.18),
      shoulder: const Offset(0.35, 0.23),
      elbow: const Offset(0.34, 0.34),
      wrist: const Offset(0.34, 0.45),
      hip: const Offset(0.35, 0.46),
      knee: const Offset(0.35, 0.60),
      ankle: const Offset(0.35, 0.74),
    ),
    props: const [
      LineProp(Offset(0.20, 0.45), Offset(0.48, 0.45), width: 0.06),
      LineProp(Offset(0.22, 0.45), Offset(0.22, 0.88), width: 0.045),
      _ground,
    ],
  ),
  // Prone, chest on the 30° pad, head up-left, feet resting behind
  // the bench. Arms hang straight down (start) and row to the ribs
  // with elbows driving back (peak).
  'cs_db_row_neutral': SkeletonPose(
    start: _j(
      head: const Offset(0.18, 0.30),
      neck: const Offset(0.24, 0.36),
      shoulder: const Offset(0.28, 0.40),
      elbow: const Offset(0.29, 0.58),
      wrist: const Offset(0.30, 0.74),
      hip: const Offset(0.52, 0.60),
      knee: const Offset(0.63, 0.71),
      ankle: const Offset(0.69, 0.85),
    ),
    peak: _j(
      head: const Offset(0.18, 0.30),
      neck: const Offset(0.24, 0.36),
      shoulder: const Offset(0.28, 0.40),
      elbow: const Offset(0.42, 0.60),
      wrist: const Offset(0.36, 0.62),
      hip: const Offset(0.52, 0.60),
      knee: const Offset(0.63, 0.71),
      ankle: const Offset(0.69, 0.85),
    ),
    props: const [
      LineProp(Offset(0.15, 0.38), Offset(0.57, 0.66), width: 0.055),
      LineProp(Offset(0.50, 0.62), Offset(0.50, 0.90), width: 0.045),
      _ground,
      DumbbellProp(Joint.wristL),
      DumbbellProp(Joint.wristR),
    ],
  ),
  // Under the mid (86 cm) bar, body one straight line, heels planted
  // right. Arms straight with the body lowered (start); chest rows
  // up to the bar with elbows back (peak). Wrists stay on the bar.
  'inv_row_overhand': SkeletonPose(
    start: _j(
      head: const Offset(0.19, 0.44),
      neck: const Offset(0.25, 0.48),
      shoulder: const Offset(0.30, 0.52),
      elbow: const Offset(0.29, 0.41),
      wrist: const Offset(0.28, 0.30),
      hip: const Offset(0.56, 0.68),
      knee: const Offset(0.70, 0.78),
      ankle: const Offset(0.84, 0.86),
    ),
    peak: _j(
      head: const Offset(0.20, 0.30),
      neck: const Offset(0.26, 0.34),
      shoulder: const Offset(0.31, 0.38),
      elbow: const Offset(0.40, 0.52),
      wrist: const Offset(0.28, 0.30),
      hip: const Offset(0.54, 0.58),
      knee: const Offset(0.68, 0.71),
      ankle: const Offset(0.82, 0.84),
    ),
    props: const [
      LineProp(Offset(0.14, 0.30), Offset(0.52, 0.30), width: 0.06),
      LineProp(Offset(0.16, 0.30), Offset(0.16, 0.88), width: 0.045),
      _ground,
    ],
  ),
  // Supine lengthwise on the flat bench, head at the left end. The
  // single PowerBell arcs behind the head (start, stretched) and
  // pulls over the chest (peak, arms straight up).
  'flat_db_pullover': SkeletonPose(
    start: _j(
      head: const Offset(0.12, 0.54),
      neck: const Offset(0.20, 0.58),
      shoulder: const Offset(0.25, 0.59),
      elbow: const Offset(0.13, 0.53),
      wrist: const Offset(0.03, 0.50),
      hip: const Offset(0.52, 0.60),
      knee: const Offset(0.66, 0.62),
      ankle: const Offset(0.66, 0.84),
    ),
    peak: _j(
      head: const Offset(0.12, 0.54),
      neck: const Offset(0.20, 0.58),
      shoulder: const Offset(0.25, 0.59),
      elbow: const Offset(0.24, 0.40),
      wrist: const Offset(0.23, 0.22),
      hip: const Offset(0.52, 0.60),
      knee: const Offset(0.66, 0.62),
      ankle: const Offset(0.66, 0.84),
    ),
    props: const [
      LineProp(Offset(0.04, 0.64), Offset(0.70, 0.64), width: 0.055),
      _ground,
      DumbbellProp(Joint.wristL),
    ],
  ),
  // Suspended from the high (93 cm) dip bars on straight arms.
  // Legs hang straight down (start); knees tuck toward the chest
  // with the pelvis curled up (peak).
  'dip_bar_leg_raise': SkeletonPose(
    start: _j(
      head: const Offset(0.37, 0.12),
      neck: const Offset(0.36, 0.20),
      shoulder: const Offset(0.35, 0.25),
      elbow: const Offset(0.34, 0.32),
      wrist: const Offset(0.34, 0.40),
      hip: const Offset(0.35, 0.50),
      knee: const Offset(0.35, 0.65),
      ankle: const Offset(0.35, 0.81),
    ),
    peak: _j(
      head: const Offset(0.37, 0.12),
      neck: const Offset(0.36, 0.20),
      shoulder: const Offset(0.35, 0.25),
      elbow: const Offset(0.34, 0.32),
      wrist: const Offset(0.34, 0.40),
      hip: const Offset(0.34, 0.48),
      knee: const Offset(0.54, 0.52),
      ankle: const Offset(0.52, 0.68),
    ),
    props: const [
      LineProp(Offset(0.18, 0.40), Offset(0.50, 0.40), width: 0.06),
      LineProp(Offset(0.20, 0.40), Offset(0.20, 0.88), width: 0.045),
      _ground,
    ],
  ),
  // Supine on the flat bench. Start (returned): arms toward the
  // ceiling, thighs at 90/90. Peak (extended): near (L) arm extends
  // overhead past the head while the opposite (R) leg straightens
  // along the bench; the other limbs hold. startAtPeak makes the
  // cycle lead with Extend, per the written steps.
  'dead_bug_bench': SkeletonPose(
    start: _j(
      head: const Offset(0.13, 0.52),
      neck: const Offset(0.21, 0.56),
      shoulder: const Offset(0.26, 0.58),
      elbow: const Offset(0.26, 0.40),
      wrist: const Offset(0.26, 0.24),
      hip: const Offset(0.52, 0.59),
      knee: const Offset(0.53, 0.38),
      ankle: const Offset(0.39, 0.38),
    ),
    peak: _j(
      head: const Offset(0.13, 0.52),
      neck: const Offset(0.21, 0.56),
      shoulder: const Offset(0.26, 0.58),
      elbow: const Offset(0.17, 0.40),
      wrist: const Offset(0.04, 0.37),
      elbowR: const Offset(0.26, 0.40),
      wristR: const Offset(0.26, 0.24),
      hip: const Offset(0.52, 0.59),
      knee: const Offset(0.53, 0.38),
      ankle: const Offset(0.39, 0.38),
      kneeR: const Offset(0.68, 0.60),
      ankleR: const Offset(0.82, 0.58),
    ),
    startAtPeak: true,
    props: const [
      LineProp(Offset(0.04, 0.64), Offset(0.78, 0.64), width: 0.055),
      _ground,
    ],
  ),
};
