import 'dart:convert';

import 'pack.dart';

typedef _Snapshot = ({String source, int page});
typedef _Json = Map<String, dynamic>;

/// Session-local visual history. A snapshot is a detached document, never a
/// live data projection. A continuous edit to one text field is one operation.
class PackDraftHistory {
  static const capacity = 16;
  final _past = <_Snapshot>[];
  final _future = <_Snapshot>[];
  String? _typing;

  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  void beforeEdit(Map<String, dynamic> draft, int page, {String? field}) {
    if (field != null && _typing == field) return;
    _typing = field;
    _future.clear();
    _save(_past, draft, page);
  }

  static void _save(List<_Snapshot> list, _Json draft, int page) {
    final source = jsonEncode(draft);
    // Invalid, oversized intermediate edits can still be undone; never grow
    // the retained history above one bounded document per step.
    if (source.length > UiPack.maxBytes ||
        utf8.encode(source).length > UiPack.maxBytes) {
      return;
    }
    if (list.length >= capacity) list.removeAt(0);
    list.add((source: source, page: page));
  }

  int restore(Map<String, dynamic> draft, int page, {required bool redo}) {
    final from = redo ? _future : _past;
    if (from.isEmpty) return page;
    _typing = null;
    _save(redo ? _past : _future, draft, page);
    final previous = from.removeLast();
    draft
      ..clear()
      ..addAll(jsonDecode(previous.source) as _Json);
    return previous.page;
  }
}

/// Iterate only the two permitted structural levels. Keep reference repair
/// consistent between the page editor and individual block edits.
Iterable<Map<String, dynamic>> draftBlocks(List blocks) sync* {
  for (final block in blocks.cast<_Json>()) {
    yield block;
    if (block['type'] == 'panel') {
      yield* (block['blocks'] as List).cast<_Json>();
    }
  }
}

List<Map<String, dynamic>> dependentConditions(List pages, List removing) {
  final removed = draftBlocks(removing).toSet();
  final flags = <String>{
    for (final block in removed)
      if (block['type'] == 'toggle') ...{
        'flag.${block['key']}',
        '!flag.${block['key']}',
      },
  };
  if (flags.isEmpty) return const [];
  return [
    for (final page in pages)
      for (final block in draftBlocks(page['blocks'] as List))
        if (!removed.contains(block) && flags.contains(block['when'])) block,
  ];
}

/// Deleting a final block or its only page link must not leave a split past
/// the end of the document. Do not invent new blocks to fill an empty lane.
void repairSplit(Map<String, dynamic> page) {
  final split = page['splitAfter'] as int?;
  if (split == null) return;
  final count = (page['blocks'] as List).length;
  if (count < 2) {
    page.remove('splitAfter');
  } else if (split >= count) {
    page['splitAfter'] = count - 1;
  }
}
