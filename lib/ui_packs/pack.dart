import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../core/departure_style.dart';

export '../core/departure_style.dart';

part 'pack_decoder.dart';
part 'pack_import.dart';
part 'transit_template.dart';
part 'transit_decoder.dart';

/// Validated, immutable presentation data. Neither the CLI nor the decoder
/// depends on Flutter, an application controller, or a network client.
final class UiPack {
  UiPack._({
    required this.source,
    required this.id,
    required this.version,
    required this.name,
    required this.author,
    required this.description,
    required this.theme,
    required this.navigation,
    required this.modes,
    required this.pages,
    required this.search,
    required this.station,
    required this.transit,
    required this.route,
    required this.arrival,
    required this.initialFlags,
    required this.usesFavorites,
    required this.hasDepartures,
    required this.timeChanges,
  });

  factory UiPack.decode(String source) => _PackDecoder().decode(source);

  static const schema = 1;
  static const maxBytes = 16 * 1024;
  static const maxBlocks = 48;
  static const maxTargets = 48;
  static const maxSiblings = 16;
  static const maxPages = 5;
  static const maxTimeChanges = 12;
  static const maxVersion = 999999;
  static const defaultModes = ['bus', 'metro', 'thsr', 'tra', 'youbike'];

  /// The sole export format. Never serialize widget state or resolved values.
  final String source;
  late final String digest = sha256.convert(utf8.encode(source)).toString();
  final String id;
  final int version;
  final PackText name;
  final String author;
  final PackText? description;
  final PackTheme theme;
  final PackNavigation navigation;
  final List<String> modes;
  final List<PackPage> pages;
  final PackSearch? search;
  final PackStation? station;
  final PackTransit? transit;
  final PackRoute? route;
  final TransitTemplate? arrival;
  final Map<String, bool> initialFlags;
  final bool usesFavorites;
  final bool hasDepartures;
  final List<int> timeChanges;

  /// Reviewed capabilities include hidden branches and secondary pages.
  /// These are static declarations, not the current rider's resolved data.
  Iterable<PackBlock> get allBlocks sync* {
    for (final page in pages) {
      for (final block in page.blocks) {
        yield block;
        if (block is PackPanel) yield* block.blocks;
      }
    }
  }

  Set<PackAction> get nativeShortcuts => {
    for (final block in allBlocks.whereType<PackActions>())
      for (final target in block.items)
        if (target.action != PackAction.page) target.action,
  };

  Set<PackBinding> get bindings => {
    for (final label in allBlocks.whereType<PackLabel>()) ?label.binding,
  };

  bool get hasSplit => pages.any((page) => page.splitAfter != null);

  /// Includes conditional buttons and nested references on every live surface.
  Set<TransitAction> get transitActions => {
    ...?route?.dock,
    ...?route?.header?.actions,
    ...?route?.item.actions,
    ...?arrival?.actions,
  };

  /// Editing always starts on a detached copy and ends with another decode.
  Map<String, dynamic> draft() => jsonDecode(source) as Map<String, dynamic>;
}

typedef PackText = ({String zh, String en});

extension LocalizedPackText on PackText {
  String inLanguage(String code) => code == 'zh' ? zh : en;
}

enum PackNavigation { tabs, stack }

enum PackShape { square, soft, round }

enum PackSpacing { compact, regular, airy }

enum PackMotion { fade, none }

enum PackFont { system, serif, mono }

enum PackColor {
  primary,
  onPrimary,
  background,
  surface,
  card,
  text,
  mutedText,
  border,
  headerText,
}

typedef PackPalette = ({Map<PackColor, int> colors, List<int> header});

typedef PackTheme = ({
  int? seed,
  PackShape shape,
  PackSpacing spacing,
  PackMotion motion,
  PackFont font,
  bool bold,
  int scale,
  int? cardRadius,
  int? timeRadius,
  int borderWidth,
  PackPalette? light,
  PackPalette? dark,
});

enum PackPageIcon { page, bus, rail, clock, walk, bike }

typedef PackPage = ({
  String id,
  PackText title,
  PackPageIcon icon,
  int? splitAfter,
  List<PackBlock> blocks,
});

enum PackInputPosition { top, bottom }

enum PackResultLayout { cards, lines }

enum PackBadgePosition { leading, trailing, above }

enum PackResultField { stop, route, details }

/// The pack specifies ordering, never the values or launch arguments.
typedef PackSearch = ({
  PackInputPosition input,
  PackResultLayout layout,
  PackBadgePosition badge,
  List<PackResultField> fields,
});

enum PackStationSides { tabs, overview }

enum PackMobileNavigation { bar, express }

enum PackRailSide { start, end }

typedef PackTransit = ({PackMobileNavigation mobile, PackRailSide rail});

typedef PackStation = ({
  PackStationSides sides,
  DepartureLayout layout,
  DepartureTimeStyle times,
});

enum PackTest { dark, wide, hasFavorites, flag, time }

typedef PackCondition = ({
  PackTest test,
  String? flag,
  PackTimeWindow? window,
  bool inverted,
});

/// Recurring local time, not an alarm. Midnight belongs to the following
/// clock day and intervals are half-open, so adjacent shifts never overlap.
final class PackTimeWindow {
  const PackTimeWindow(this.start, this.end);
  final int start;
  final int end;

  bool contains(int minute) => start < end
      ? minute >= start && minute < end
      : minute >= start || minute < end;

  static String label(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

  String get wireName => 'time:${label(start)}-${label(end)}';

  static final _pattern = RegExp(
    r'^time:([01][0-9]|2[0-3]):([0-5][0-9])-([01][0-9]|2[0-3]):([0-5][0-9])$',
  );

  static PackTimeWindow? tryParse(String name) {
    final match = _pattern.firstMatch(name);
    if (match == null) return null;
    int read(int i) => int.parse(match[i]!) * 60 + int.parse(match[i + 1]!);
    final start = read(1);
    final end = read(3);
    if (start == end) return null;
    return PackTimeWindow(start, end);
  }
}

sealed class PackBlock {
  const PackBlock(this.when);
  final PackCondition? when;
}

enum PackTextStyle { eyebrow, headline, title, body }

enum PackBinding {
  clock('clock'),
  favorites('favorites.count'),
  regions('regions.count');

  const PackBinding(this.wireName);
  final String wireName;
}

final class PackLabel extends PackBlock {
  const PackLabel._(super.when, this.style, this.text, this.binding);

  final PackTextStyle style;
  final PackText? text;
  final PackBinding? binding;
}

enum PackTone { card, soft, ink }

final class PackPanel extends PackBlock {
  const PackPanel._(super.when, this.tone, this.blocks);

  final PackTone tone;
  final List<PackBlock> blocks;
}

enum PackLayout { rows, grid, pills }

enum PackAction {
  search,
  favorites,
  nearby,
  map,
  metro,
  thsr,
  tra,
  youbike,
  page,
}

typedef PackTarget = ({PackAction action, String? page});

final class PackActions extends PackBlock {
  const PackActions._(super.when, this.layout, this.items);

  final PackLayout layout;
  final List<PackTarget> items;
}

final class PackToggle extends PackBlock {
  const PackToggle._(super.when, this.key, this.label);

  final String key;
  final PackText label;
}

final class PackDepartures extends PackBlock {
  const PackDepartures._(super.when, this.layout, this.limit, this.times);

  final DepartureLayout layout;
  final int limit;
  final DepartureTimeStyle times;
}

final class PackDivider extends PackBlock {
  const PackDivider._(super.when);
}

enum PackIssue {
  syntax,
  unsupportedSchema,
  unknownField,
  invalidValue,
  limit,
  duplicate,
  reference,
  unreachable,
}

/// Paths contain only known field names and bounded array indexes. Avoid
/// including arbitrary imported data in errors, analytics or terminal output.
final class PackFormatException implements Exception {
  const PackFormatException(this.path, this.issue, {this.line, this.hint});

  final String path;
  final PackIssue issue;
  final int? line;
  final String? hint;

  @override
  String toString() =>
      '$path: ${issue.name}'
      '${line == null ? '' : ' (line $line)'}'
      '${hint == null ? '' : ' (did you mean $hint?)'}';
}
