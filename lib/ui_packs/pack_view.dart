import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_motion.dart';
import '../l10n/app_localizations.dart';
import '../widgets/app_content_transition.dart';
import 'pack.dart';
import 'pack_health.dart';
import 'pack_theme.dart';
import 'pack_widgets.dart';

/// The entire data surface available to declarative blocks. null means that
/// favorites are not hydrated, not that a rider has none.
typedef PackData = ({int? favorites, int regions});

/// The same renderer runs in the preview and on the real bus home screen.
/// Only the host supplies native views and actions; there is no dynamic lookup
/// of methods, routes, storage keys, bindings or Flutter classes.
class PackView extends StatefulWidget {
  const PackView({
    required this.pack,
    required this.data,
    required this.open,
    required this.departures,
    this.midpoint,
    this.footer,
    this.initialPage,
    this.previewMinute,
    this.onFrame,
    super.key,
  });

  final UiPack pack;
  final PackData data;
  final ValueChanged<PackAction> open;
  final Widget Function(PackDepartures block) departures;
  final Widget? midpoint;
  final Widget? footer;
  final String? initialPage;

  /// Set by the trusted sample host only; never read from the document.
  final int? previewMinute;
  final ValueChanged<bool>? onFrame;

  @override
  State<PackView> createState() => _PackViewState();
}

class _PackViewState extends State<PackView> with WidgetsBindingObserver {
  late List<String> _history;
  late Map<String, bool> _flags;
  final _time = ValueNotifier(TimeOfDay.now());
  Timer? _timer;
  ThemeData? _base;
  late ThemeData _theme;
  bool _checkScheduled = false;
  bool _visible = false;
  bool? _wide;
  bool _sideBySide = false;
  // Only used by pages with a breakpoint. Keep the lazy children (including
  // the live ETA island) alive when reparenting the lanes on window resize.
  late final _primaryLane = GlobalKey();
  late final _secondaryLane = GlobalKey();

  UiPack get pack => widget.pack;
  PackPage get _page => pack.pages.firstWhere((p) => p.id == _history.last);
  bool get _canReturn => _history.length > 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  void _start() {
    _flags = {...pack.initialFlags};
    final page = pack.pages
        .where((p) => p.id == widget.initialPage)
        .firstOrNull;
    _history = [page?.id ?? pack.pages.first.id];
    _base = null;
    _checkFrame();
  }

  @override
  void didUpdateWidget(PackView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (pack != oldWidget.pack || widget.initialPage != oldWidget.initialPage) {
      _start();
      _syncTheme();
      _syncClock();
    } else {
      if (oldWidget.previewMinute != widget.previewMinute) _syncClock();
      if (oldWidget.data.favorites != widget.data.favorites) _checkFrame();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        ModalRoute.isCurrentOf(context) != false &&
        TickerMode.valuesOf(context).enabled;
    final oldBrightness = _base?.brightness;
    _syncTheme();
    if (oldBrightness != _theme.brightness) _checkFrame();
    _syncClock();
  }

  void _syncTheme() {
    final base = Theme.of(context);
    if (identical(base, _base)) return;
    _base = base;
    _theme = pack.theme.resolve(base);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncClock();

  int _minute(TimeOfDay time) => time.hour * 60 + time.minute;

  void _updateTime(TimeOfDay next) {
    final before = _minute(_time.value);
    final after = _minute(next);
    if (before == after) return;
    _time.value = next;
    // Only rebuild structural content when a boundary was crossed. Clock
    // labels alone listen to every tick. Re-reading local time handles resume,
    // clock corrections and daylight-saving changes without scheduling alarms.
    if (pack.timeChanges.isEmpty) return;
    int phase(int minute) {
      final index = pack.timeChanges.indexWhere((time) => time > minute);
      return index == -1 ? 0 : index;
    }

    if (phase(before) != phase(after)) {
      setState(() {});
      _checkFrame();
    }
  }

  // All clock labels and conditions share one timer, only on a visible page.
  void _syncClock() {
    _timer?.cancel();
    if (widget.previewMinute case final minute?) {
      _updateTime(TimeOfDay(hour: minute ~/ 60, minute: minute % 60));
      return;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_visible || (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    bool usesClock(PackBlock b) =>
        b.when?.window != null ||
        (b is PackLabel && b.binding == PackBinding.clock) ||
        (b is PackPanel && b.blocks.any(usesClock));
    if (!_page.blocks.any(usesClock)) return;
    final now = DateTime.now();
    _updateTime(TimeOfDay.fromDateTime(now));
    _timer = Timer(
      Duration(seconds: 60 - now.second, milliseconds: -now.millisecond),
      _syncClock,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _time.dispose();
    super.dispose();
  }

  /// A synchronous try/catch cannot catch child build failures in Flutter.
  /// Inspect only this bounded subtree after mount or a structural change, not
  /// on ETA ticks. Never replace the app's global error handling hooks.
  void _checkFrame() {
    if (_checkScheduled || widget.onFrame == null) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (!mounted) return;
      widget.onFrame?.call(packFrameHealthy(context));
    });
  }

  void _showPage(String id) {
    if (_history.last == id) return;
    setState(() {
      if (pack.navigation == PackNavigation.tabs) {
        _history = [id];
      } else if (_history.contains(id)) {
        _history.length = _history.indexOf(id) + 1;
      } else {
        _history.add(id);
      }
    });
    _syncClock();
    _checkFrame();
  }

  void _back() {
    if (_canReturn) _showPage(_history[_history.length - 2]);
  }

  bool _matches(PackCondition? condition) {
    if (condition == null) return true;
    final result = switch (condition.test) {
      PackTest.dark => _theme.brightness == Brightness.dark,
      PackTest.wide => _wide,
      PackTest.hasFavorites =>
        widget.data.favorites == null ? null : widget.data.favorites! > 0,
      PackTest.flag => _flags[condition.flag],
      PackTest.time => condition.window!.contains(_minute(_time.value)),
    };
    return result != null && result != condition.inverted;
  }

  String _localized(PackText value) =>
      value.inLanguage(Localizations.localeOf(context).languageCode);

  Widget _navigation() {
    if (pack.navigation == PackNavigation.stack) {
      return Row(
        children: [
          if (_canReturn) BackButton(onPressed: _back),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                _localized(_page.title),
                style: _theme.textTheme.titleMedium,
              ),
            ),
          ),
        ],
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final page in pack.pages)
          ChoiceChip(
            selected: _history.last == page.id,
            showCheckmark: false,
            side: BorderSide.none,
            backgroundColor: _theme.colorScheme.surface,
            selectedColor: _theme.colorScheme.primary,
            labelStyle: _theme.textTheme.labelLarge?.copyWith(
              color: _history.last == page.id
                  ? _theme.colorScheme.onPrimary
                  : _theme.colorScheme.onSurface,
            ),
            label: Text(_localized(page.title)),
            onSelected: (_) => _showPage(page.id),
          ),
      ],
    );
  }

  Widget _label(BuildContext context, PackLabel label) {
    final l10n = AppLocalizations.of(context);
    final style = switch (label.style) {
      PackTextStyle.eyebrow => _theme.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      PackTextStyle.headline => _theme.textTheme.headlineLarge?.copyWith(
        fontWeight: FontWeight.w800,
        height: 1.12,
        fontSize: label.binding == PackBinding.clock ? 46 : null,
      ),
      PackTextStyle.title => _theme.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      PackTextStyle.body => _theme.textTheme.bodyLarge,
    };
    Widget text(String value) => Semantics(
      header:
          label.style == PackTextStyle.headline ||
          label.style == PackTextStyle.title,
      child: Text(
        value,
        style: style?.copyWith(color: DefaultTextStyle.of(context).style.color),
      ),
    );
    return switch (label.binding) {
      null => text(_localized(label.text!)),
      PackBinding.favorites => text(
        widget.data.favorites == null
            ? '…'
            : l10n.packFavorites(widget.data.favorites!),
      ),
      PackBinding.regions => text(
        l10n.homeSelectedRegions(widget.data.regions),
      ),
      PackBinding.clock => ValueListenableBuilder(
        valueListenable: _time,
        builder: (context, time, _) => text(time.format(context)),
      ),
    };
  }

  Widget _block(PackBlock block) {
    final child = switch (block) {
      PackLabel() => Builder(builder: (context) => _label(context, block)),
      PackPanel() => PackPanelView(
        tone: block.tone,
        style: pack.theme,
        children: [
          for (final nested in block.blocks)
            if (_matches(nested.when)) _block(nested),
        ],
      ),
      PackActions() => PackActionList(
        block: block,
        style: pack.theme,
        pages: pack.pages,
        onOpen: (item) => item.page == null
            ? widget.open(item.action)
            : _showPage(item.page!),
      ),
      PackToggle() => Builder(
        builder: (context) => SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(
            _localized(block.label),
            style: TextStyle(color: DefaultTextStyle.of(context).style.color),
          ),
          value: _flags[block.key]!,
          onChanged: (value) {
            setState(() => _flags[block.key] = value);
            _checkFrame();
          },
        ),
      ),
      PackDepartures() => widget.departures(block),
      PackDivider() => const Divider(height: 1),
    };
    return KeyedSubtree(key: ObjectKey(block), child: child);
  }

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final wide = constraints.maxWidth >= 680;
    if (_wide != wide) {
      _wide = wide;
      _checkFrame();
    }
    final page = _page;
    final split = page.splitAfter;
    final blocks = page.blocks.indexed
        .where((pair) => _matches(pair.$2.when))
        .toList();
    final gap = pack.theme.gap;
    Widget pad(Widget child) => Padding(
      key: child.key,
      padding: EdgeInsets.only(bottom: gap),
      child: child,
    );
    final header = <Widget>[
      if (pack.pages.length > 1 &&
          (pack.navigation == PackNavigation.tabs || _canReturn))
        _navigation(),
      if (blocks.isEmpty) Text(AppLocalizations.of(context).packEmpty),
    ].map(pad);
    final main = <Widget>[];
    final aside = <Widget>[];
    for (final (i, (sourceIndex, block)) in blocks.indexed) {
      final lane = split != null && sourceIndex >= split ? aside : main;
      if (i == blocks.length ~/ 2 && widget.midpoint != null) {
        lane.add(pad(widget.midpoint!));
      }
      lane.add(pad(_block(block)));
    }
    final footer = widget.footer == null ? null : pad(widget.footer!);
    const insets = EdgeInsets.fromLTRB(16, 4, 16, 24);
    final key = ValueKey(page.id);
    final Widget list;
    if (split == null || blocks.isEmpty) {
      list = ListView(
        key: key,
        padding: insets,
        children: [...header, ...main, ?footer],
      );
    } else {
      final two =
          main.isNotEmpty &&
          aside.isNotEmpty &&
          constraints.maxWidth >= 840 &&
          MediaQuery.textScalerOf(context).scale(16) <= 22;
      if (_sideBySide != two) {
        _sideBySide = two;
        _checkFrame();
      }
      final lanes = [
        if (main.isNotEmpty)
          SliverPadding(
            key: _primaryLane,
            padding: EdgeInsets.only(right: two ? gap / 2 : 0),
            sliver: SliverList.list(children: main),
          ),
        if (aside.isNotEmpty)
          SliverPadding(
            key: _secondaryLane,
            padding: EdgeInsets.only(left: two ? gap / 2 : 0),
            sliver: SliverList.list(children: aside),
          ),
      ];
      list = CustomScrollView(
        key: key,
        slivers: [
          SliverPadding(
            padding: insets,
            sliver: SliverMainAxisGroup(
              slivers: [
                for (final child in header) SliverToBoxAdapter(child: child),
                if (two)
                  SliverCrossAxisGroup(slivers: lanes)
                else
                  SliverMainAxisGroup(slivers: lanes),
                if (footer != null) SliverToBoxAdapter(child: footer),
              ],
            ),
          ),
        ],
      );
    }
    return pack.theme.motion == PackMotion.none || AppMotion.isReduced(context)
        ? list
        : AppContentTransition(state: _history.last, child: list);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !_canReturn || !_visible,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _visible) _back();
      },
      child: Theme(
        data: _theme,
        child: Material(
          color: _theme.scaffoldBackgroundColor,
          child: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: _page.splitAfter == null ? 880 : 1240,
                ),
                child: LayoutBuilder(builder: _layout),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
