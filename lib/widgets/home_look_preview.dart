import 'package:flutter/material.dart';

import '../app/app_theme.dart';
import '../core/json_theme.dart';
import '../core/models.dart';
import '../screens/home_classic_view.dart';
import '../screens/home_favorites_view.dart';

/// A made-up bus.
class PreviewBus {
  PreviewBus(this.route, this.towards, this.name, int seconds)
    : stop = StopInfo(
        routeKey: 0,
        pathId: 0,
        stopId: 0,
        stopName: '',
        sequence: 0,
        lon: 0,
        lat: 0,
        sec: seconds,
      );

  final String route;
  final String towards;
  final String name;
  final StopInfo stop;
}

/// The front page in the theme around it, made of its real parts.
class HomeLookPreview extends StatelessWidget {
  const HomeLookPreview({this.isLow = false, super.key});

  /// Whether there is only room for the most important parts.
  final bool isLow;

  static const lowSize = Size(540, 150);

  static final _buses = [
    PreviewBus('307', '往 撫遠街', '捷運西門站', 40),
    PreviewBus('234', '往 板橋', '臺北車站', 150),
    PreviewBus('669', '往 臺大醫院', '國父紀念館', 540),
  ];

  @override
  Widget build(BuildContext context) {
    // It is drawn at this size and then made to fit.
    final size = isLow ? lowSize : const Size(340, 420);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final look = theme.look;
    final isFloating = look.hasFloatingBar;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: FittedBox(
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          clipBehavior: Clip.hardEdge,
          child: SizedBox.fromSize(
            size: size,
            child: MediaQuery(
              // The same picture for everyone, whatever their text size is.
              data: MediaQueryData(size: size),
              child: Material(
                color: theme.scaffoldBackgroundColor,
                child: Stack(
                  children: [
                    ListView(
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      children: look.isListHome
                          ? homeListPreview(
                              context,
                              buses: _buses
                                  .take(
                                    isLow
                                        ? 1
                                        // Cards are higher, and end above the bar.
                                        : look.rows == HomeRowStyle.cards
                                        ? 2
                                        : 3,
                                  )
                                  .toList(),
                              isLow: isLow,
                            )
                          : homeClassicPreview(
                              context,
                              buses: _buses.take(isLow ? 1 : 2).toList(),
                              isLow: isLow,
                            ),
                    ),
                    if (!isLow)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: 54,
                          margin: isFloating
                              ? const EdgeInsets.fromLTRB(14, 0, 14, 12)
                              : EdgeInsets.zero,
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHigh,
                            borderRadius: isFloating
                                ? BorderRadius.circular(27)
                                : null,
                            border: isFloating
                                ? Border.all(color: colors.outlineVariant)
                                : Border(
                                    top: BorderSide(
                                      color: colors.outlineVariant,
                                    ),
                                  ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              for (final (index, icon) in const [
                                Icons.directions_bus_rounded,
                                Icons.subway_rounded,
                                Icons.train_rounded,
                                Icons.pedal_bike_rounded,
                              ].indexed)
                                Icon(
                                  icon,
                                  size: 26,
                                  color: index == 0
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
