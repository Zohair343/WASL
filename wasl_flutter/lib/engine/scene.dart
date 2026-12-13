// Minimal scene graph (the subset of three.js Object3D that the WASL rig and
// pose solver rely on): hierarchy, local TRS, world matrices, Euler helpers.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import '../avatar/mesh.dart';

/// Rotate [v] by [q] (v' = q v q^-1). NOTE: vector_math's Quaternion.rotate applies the
/// inverse rotation, so all code in this project uses this helper instead.
Vector3 qrot(Quaternion q, Vector3 v) {
  final qv = Vector3(q.x, q.y, q.z);
  final t = qv.cross(v) * 2.0;
  return v + t * q.w + qv.cross(t);
}

enum EulerOrder { xyz, zxy }

Quaternion quatFromEuler(double x, double y, double z, [EulerOrder order = EulerOrder.xyz]) {
  final qx = Quaternion.axisAngle(Vector3(1, 0, 0), x);
  final qy = Quaternion.axisAngle(Vector3(0, 1, 0), y);
  final qz = Quaternion.axisAngle(Vector3(0, 0, 1), z);
  switch (order) {
    case EulerOrder.xyz:
      return qx * qy * qz;
    case EulerOrder.zxy:
      return qz * qx * qy;
  }
}

/// Euler angles (x, y, z) of [q] for the given order (three.js formulas).
List<double> eulerFromQuat(Quaternion q, [EulerOrder order = EulerOrder.xyz]) {
  final m = Matrix3.zero();
  final r = Matrix4.compose(Vector3.zero(), q, Vector3.all(1));
  final e = r.storage; // column-major
  double m11 = e[0], m12 = e[4], m13 = e[8];
  double m21 = e[1], m22 = e[5], m23 = e[9];
  double m31 = e[2], m32 = e[6], m33 = e[10];
  m.setIdentity();
  double x, y, z;
  if (order == EulerOrder.xyz) {
    y = math.asin(m13.clamp(-1.0, 1.0));
    if (m13.abs() < 0.9999999) {
      x = math.atan2(-m23, m33);
      z = math.atan2(-m12, m11);
    } else {
      x = math.atan2(m32, m22);
      z = 0;
    }
  } else {
    x = math.asin(m32.clamp(-1.0, 1.0));
    if (m32.abs() < 0.9999999) {
      y = math.atan2(-m31, m33);
      z = math.atan2(-m12, m22);
    } else {
      y = 0;
      z = math.atan2(m21, m11);
    }
  }
  return [x, y, z];
}

class Node {
  Node(this.name, [this.parent]) {
    parent?.children.add(this);
  }

  final String name;
  Node? parent;
  final List<Node> children = [];
  final Vector3 position = Vector3.zero();
  Quaternion quaternion = Quaternion.identity();
  final Vector3 scale = Vector3.all(1);
  final Matrix4 world = Matrix4.identity();

  /// Optional renderable attached to this node (drawn with this node's world matrix).
  Geometry? geometry;
  Material? material;
  bool visible = true;

  Node add(Node child) {
    child.parent?.children.remove(child);
    child.parent = this;
    children.add(child);
    return child;
  }

  void setEuler(double x, double y, double z, [EulerOrder order = EulerOrder.xyz]) {
    quaternion = quatFromEuler(x, y, z, order);
  }

  Matrix4 get local => Matrix4.compose(position, quaternion, scale);

  /// Update this node's world matrix; [parents] first refreshes ancestors, [kids] descendants.
  void updateWorldMatrix({bool parents = false, bool kids = false}) {
    if (parents) parent?.updateWorldMatrix(parents: true);
    if (parent != null) {
      world
        ..setFrom(parent!.world)
        ..multiply(local);
    } else {
      world.setFrom(local);
    }
    if (kids) {
      for (final c in children) {
        c.updateWorldMatrix(kids: true);
      }
    }
  }

  Vector3 worldPosition([Vector3? out]) {
    updateWorldMatrix(parents: true);
    return (out ?? Vector3.zero())..setFrom(world.getTranslation());
  }

  Quaternion worldQuaternion() {
    updateWorldMatrix(parents: true);
    final rot = world.getRotation();
    // remove scale
    final cols = [
      Vector3(rot.entry(0, 0), rot.entry(1, 0), rot.entry(2, 0)).normalized(),
      Vector3(rot.entry(0, 1), rot.entry(1, 1), rot.entry(2, 1)).normalized(),
      Vector3(rot.entry(0, 2), rot.entry(1, 2), rot.entry(2, 2)).normalized(),
    ];
    final m = Matrix3.columns(cols[0], cols[1], cols[2]);
    return Quaternion.fromRotation(m);
  }

  Vector3 localToWorld(Vector3 v) {
    updateWorldMatrix(parents: true);
    return world.transformed3(v);
  }

  Vector3 worldToLocal(Vector3 v) {
    updateWorldMatrix(parents: true);
    final inv = Matrix4.copy(world)..invert();
    return inv.transformed3(v);
  }

  void traverse(void Function(Node) f) {
    f(this);
    for (final c in children) {
      c.traverse(f);
    }
  }
}
