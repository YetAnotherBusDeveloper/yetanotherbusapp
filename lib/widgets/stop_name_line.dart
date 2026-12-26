import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

enum StopNameSlot { name, mark, trailing }

/// The name of a stop with its status at the end of the row, and a line across
/// the space between them.
///
/// Rows come in by the dozen while a finger is on the list. The line is drawn
/// from where the parts ended up, so no text has to be measured beforehand.
class StopNameLine
    extends SlottedMultiChildRenderObjectWidget<StopNameSlot, RenderBox> {
  const StopNameLine({
    required this.name,
    required this.lineColor,
    this.mark,
    this.trailing,
    super.key,
  });

  final Widget name;

  /// A small sign right behind the name.
  final Widget? mark;

  /// As high as the row.
  final Widget? trailing;
  final Color lineColor;

  @override
  Iterable<StopNameSlot> get slots => StopNameSlot.values;

  @override
  Widget? childForSlot(StopNameSlot slot) => switch (slot) {
    StopNameSlot.name => name,
    StopNameSlot.mark => mark,
    StopNameSlot.trailing => trailing,
  };

  @override
  RenderStopNameLine createRenderObject(BuildContext context) =>
      RenderStopNameLine(lineColor);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderStopNameLine renderObject,
  ) => renderObject.lineColor = lineColor;
}

class RenderStopNameLine extends RenderBox
    with SlottedContainerRenderObjectMixin<StopNameSlot, RenderBox> {
  RenderStopNameLine(this._lineColor);

  static const _minHeight = 40.0;
  static const _markGap = 6.0;
  static const _trailingGap = 8.0;
  static const _lineGap = 16.0;

  /// Shorter ones look like a dash that belongs to the name.
  static const _shortestLine = 24.0;

  Color _lineColor;
  set lineColor(Color value) {
    if (value == _lineColor) return;
    _lineColor = value;
    markNeedsPaint();
  }

  /// Where the line starts and ends, or null without room for it.
  @visibleForTesting
  (double, double)? line;

  @override
  Iterable<RenderBox> get children => [
    // In the order of hit tests.
    ?childForSlot(StopNameSlot.trailing),
    ?childForSlot(StopNameSlot.mark),
    ?childForSlot(StopNameSlot.name),
  ];

  static void _place(RenderBox child, Offset offset) =>
      (child.parentData! as BoxParentData).offset = offset;

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final name = childForSlot(StopNameSlot.name)!;
    final mark = childForSlot(StopNameSlot.mark);
    final trailing = childForSlot(StopNameSlot.trailing);
    BoxConstraints asHighAs(double height) =>
        BoxConstraints(maxWidth: width, minHeight: height, maxHeight: height);

    trailing?.layout(asHighAs(_minHeight), parentUsesSize: true);
    mark?.layout(const BoxConstraints(), parentUsesSize: true);
    final trailingSpace = trailing == null
        ? 0.0
        : trailing.size.width + _trailingGap;
    final markSpace = mark == null ? 0.0 : mark.size.width + _markGap;
    name.layout(
      BoxConstraints(
        maxWidth: math.max(0, width - trailingSpace - markSpace - 4),
      ),
      parentUsesSize: true,
    );
    final height = math.max(_minHeight, name.size.height);
    // Only names in two languages are higher.
    if (height > _minHeight) {
      trailing?.layout(asHighAs(height), parentUsesSize: true);
    }
    size = constraints.constrain(Size(width, height));

    _place(name, Offset(0, (height - name.size.height) / 2));
    if (mark != null) {
      _place(
        mark,
        Offset(name.size.width + _markGap, (height - mark.size.height) / 2),
      );
    }
    if (trailing != null) {
      _place(trailing, Offset(width - trailing.size.width, 0));
    }
    final start = name.size.width + markSpace + _lineGap;
    final end = width - trailingSpace;
    line = end - start < _shortestLine ? null : (start, end);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (line case (final start, final end)) {
      final top = offset.dy + (size.height - 1) / 2;
      context.canvas.drawRect(
        Rect.fromLTRB(offset.dx + start, top, offset.dx + end, top + 1),
        Paint()..color = _lineColor,
      );
    }
    for (final child in children) {
      final parentData = child.parentData! as BoxParentData;
      context.paintChild(child, offset + parentData.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in children) {
      final parentData = child.parentData! as BoxParentData;
      final isHit = result.addWithPaintOffset(
        offset: parentData.offset,
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (isHit) return true;
    }
    return false;
  }
}
