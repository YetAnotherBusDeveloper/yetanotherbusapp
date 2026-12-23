import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Two widgets below each other in a scroll view. The [bottom] one is as high
/// as it needs to be, and the [top] one fills what is left of the [height], but
/// never gets less than [minTop].
class FillAbove extends MultiChildRenderObjectWidget {
  FillAbove({
    required this.height,
    required this.minTop,
    required Widget top,
    required Widget bottom,
    super.key,
  }) : super(children: [top, bottom]);

  final double height;
  final double minTop;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFillAbove(height, minTop);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderFillAbove)
      ..height = height
      ..minTop = minTop;
  }
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

class _RenderFillAbove extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  _RenderFillAbove(this._height, this._minTop);

  double _height;
  set height(double value) {
    if (value == _height) return;
    _height = value;
    markNeedsLayout();
  }

  double _minTop;
  set minTop(double value) {
    if (value == _minTop) return;
    _minTop = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  @override
  void performLayout() {
    final top = firstChild!;
    final bottom = lastChild!;
    final width = constraints.maxWidth;
    bottom.layout(
      BoxConstraints(minWidth: width, maxWidth: width),
      parentUsesSize: true,
    );
    final above = math.max(_minTop, _height - bottom.size.height);
    top.layout(BoxConstraints.tightFor(width: width, height: above));
    (bottom.parentData! as _Slot).offset = Offset(0, above);
    size = constraints.constrain(Size(width, above + bottom.size.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
