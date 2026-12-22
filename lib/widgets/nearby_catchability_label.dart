import 'dart:async';

import 'package:flutter/material.dart';

import '../core/catchability_estimator.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';

class NearbyCatchabilityLabel extends StatefulWidget {
  const NearbyCatchabilityLabel({
    required this.stop,
    required this.distanceMeters,
    required this.locationAccuracyMeters,
    this.active = true,
    this.now = DateTime.now,
    super.key,
  });

  final StopInfo stop;
  final double distanceMeters;
  final double? locationAccuracyMeters;

  /// Whether the label is on screen. While false it keeps only the expiry
  /// deadline instead of rechecking every second, and catches up when it
  /// becomes active again.
  final bool active;
  final DateTime Function() now;

  @override
  State<NearbyCatchabilityLabel> createState() =>
      _NearbyCatchabilityLabelState();
}

class _NearbyCatchabilityLabelState extends State<NearbyCatchabilityLabel> {
  Timer? _updateTimer;
  CatchabilityAssessment? _assessment;

  @override
  void initState() {
    super.initState();
    _refreshAssessment();
  }

  @override
  void didUpdateWidget(NearbyCatchabilityLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stop != widget.stop ||
        oldWidget.distanceMeters != widget.distanceMeters ||
        oldWidget.locationAccuracyMeters != widget.locationAccuracyMeters ||
        oldWidget.active != widget.active ||
        oldWidget.now != widget.now) {
      _refreshAssessment();
    }
  }

  static (CatchabilityStatus, int?)? _displayedAdvice(
    CatchabilityAssessment? assessment,
  ) {
    if (assessment == null) return null;
    return (
      assessment.status,
      switch (assessment.status) {
        CatchabilityStatus.likely => assessment.remainingMinutes,
        CatchabilityStatus.possible ||
        CatchabilityStatus.unlikely => assessment.walkingMinutes,
        CatchabilityStatus.departed => null,
      },
    );
  }

  // A one-shot timer rechecks only this label (not all Nearby rows), with no
  // network request. Repaint only when the advice changes. Once the ETA reaches
  // zero, just keep the expiry deadline; missing timestamps cannot count down.
  void _refreshAssessment({bool repaint = false}) {
    _updateTimer?.cancel();
    final now = widget.now();
    final stop = widget.stop;
    final next = estimateStopCatchability(
      stop,
      distanceMeters: widget.distanceMeters,
      locationAccuracyMeters: widget.locationAccuracyMeters,
      now: now,
    );
    if (repaint && _displayedAdvice(next) != _displayedAdvice(_assessment)) {
      setState(() => _assessment = next);
    } else {
      _assessment = next;
    }

    final updatedAt = stopRealtimeUpdatedAt(stop, now: now);
    if (next == null || updatedAt == null) return;
    final expiry = updatedAt.add(maxRealtimeStopAge);
    final untilExpiry =
        expiry.difference(now) + const Duration(milliseconds: 1);
    const second = Duration(seconds: 1);
    final delay =
        widget.active &&
            next.status != CatchabilityStatus.departed &&
            untilExpiry > second
        ? second
        : untilExpiry;
    _updateTimer = Timer(delay, () {
      if (mounted) _refreshAssessment(repaint: true);
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final assessment = _assessment;
    if (assessment == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final (icon, color, message) = switch (assessment.status) {
      CatchabilityStatus.likely => (
        Icons.directions_walk_rounded,
        theme.colorScheme.tertiary,
        l10n.nearbyCatchLikely(assessment.remainingMinutes ?? 0),
      ),
      CatchabilityStatus.possible => (
        Icons.access_time_rounded,
        theme.colorScheme.primary,
        l10n.nearbyCatchPossible(assessment.walkingMinutes ?? 0),
      ),
      CatchabilityStatus.unlikely => (
        Icons.warning_amber_rounded,
        theme.colorScheme.error,
        l10n.nearbyCatchUnlikely(assessment.walkingMinutes ?? 0),
      ),
      CatchabilityStatus.departed => (
        Icons.directions_bus_filled_rounded,
        theme.colorScheme.onSurfaceVariant,
        l10n.nearbyCatchDeparted,
      ),
    };

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Tooltip(
        message: '$message\n${l10n.nearbyCatchHint}',
        child: Row(
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.labelSmall?.copyWith(color: color),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
