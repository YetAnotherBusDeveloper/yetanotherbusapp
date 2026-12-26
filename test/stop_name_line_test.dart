import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/widgets/stop_name_line.dart';

void main() {
  const name = Key('name');
  const mark = Key('mark');
  const trailing = Key('trailing');

  Future<RenderStopNameLine> pump(
    WidgetTester tester, {
    double width = 300,
    Size nameSize = const Size(80, 22),
    bool hasMark = false,
    VoidCallback? onTrailing,
  }) async {
    await tester.pumpWidget(
      Center(
        child: SizedBox(
          width: width,
          child: StopNameLine(
            lineColor: Colors.black,
            name: SizedBox.fromSize(key: name, size: nameSize),
            mark: hasMark
                ? const SizedBox.square(key: mark, dimension: 10)
                : null,
            trailing: onTrailing == null
                ? null
                : GestureDetector(
                    key: trailing,
                    behavior: HitTestBehavior.opaque,
                    onTap: onTrailing,
                    child: const SizedBox(width: 38),
                  ),
          ),
        ),
      ),
    );
    return tester.renderObject(find.byType(StopNameLine));
  }

  testWidgets('the line fills the room behind the name', (tester) async {
    final row = await pump(tester);
    expect(row.size, const Size(300, 40));
    expect(row.line, (96, 300));
    // In the middle of the row.
    expect(
      tester.getCenter(find.byKey(name)).dy,
      tester.getCenter(find.byType(StopNameLine)).dy,
    );
  });

  testWidgets('the line stops before the status, which can be tapped', (
    tester,
  ) async {
    var taps = 0;
    final row = await pump(tester, hasMark: true, onTrailing: () => taps++);
    expect(row.line, (112, 254));
    expect(
      tester.getRect(find.byKey(mark)).left -
          tester.getRect(find.byKey(name)).right,
      6,
    );
    expect(
      tester.getRect(find.byKey(trailing)).right,
      tester.getRect(find.byType(StopNameLine)).right,
    );
    await tester.tap(find.byKey(trailing));
    expect(taps, 1);
  });

  testWidgets('a long name leaves room for the status, but not for a line', (
    tester,
  ) async {
    final row = await pump(
      tester,
      width: 200,
      nameSize: const Size(900, 52),
      onTrailing: () {},
    );
    expect(tester.getSize(find.byKey(name)).width, 200 - 38 - 8 - 4);
    expect(row.line, isNull);
    // Both names of a stop in two languages fit.
    expect(row.size.height, 52);
    expect(tester.getSize(find.byKey(trailing)).height, 52);
  });
}
