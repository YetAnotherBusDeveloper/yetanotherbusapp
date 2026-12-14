import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';

/// The route may still be mounted underneath another page or a picker.
/// Drop the whole subtree immediately so its subscriptions and timers stop.
/// Re-enabling a feature must not revive a previously closed route.
class FeatureRoute extends StatefulWidget {
  const FeatureRoute({required this.feature, required this.child, super.key});

  final AppFeature feature;
  final Widget child;

  @override
  State<FeatureRoute> createState() => _FeatureRouteState();
}

class _FeatureRouteState extends State<FeatureRoute> {
  bool _closed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = AppControllerScope.of(context).settings;
    if (_closed || settings.featureEnabled(widget.feature)) return;
    _closed = true;
    final route = ModalRoute.of(context);
    if (route == null || route.isFirst) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Never pop a different screen (e.g. the open settings page).
      if (mounted && route.isActive && !route.isFirst) {
        route.navigator?.removeRoute(route);
      }
    });
  }

  @override
  Widget build(BuildContext context) => _closed
      ? SafeArea(
          child: Center(
            child: Text(AppLocalizations.of(context).featureDisabled),
          ),
        )
      : widget.child;
}
