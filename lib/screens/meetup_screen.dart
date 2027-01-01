import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../app/bus_app.dart';
import '../core/api_http.dart';
import '../core/app_route_observer.dart';
import '../core/meetup_api.dart';
import '../core/models.dart';

class MeetupScreen extends StatelessWidget {
  const MeetupScreen({super.key, this.createApi});

  @visibleForTesting
  final MeetupApi Function(String token)? createApi;

  @override
  Widget build(BuildContext context) {
    final session = AppControllerScope.of(context).authSession;
    if (session == null || !session.isAuthenticated) {
      return Scaffold(
        appBar: AppBar(title: const Text('好友會合')),
        body: const Center(child: Text('請先登入')),
      );
    }
    return _Meetups(
      key: ObjectKey(session),
      token: session.token,
      createApi: createApi ?? MeetupApi.new,
    );
  }
}

class _Meetups extends StatefulWidget {
  const _Meetups({super.key, required this.token, required this.createApi});
  final String token;
  final MeetupApi Function(String token) createApi;

  @override
  State<_Meetups> createState() => _MeetupsState();
}

class _MeetupsState extends State<_Meetups>
    with WidgetsBindingObserver, RouteAware {
  late final _api = widget.createApi(widget.token);
  final _input = TextEditingController();
  List<MeetupContact> _contacts = const [];
  MeetupCode? _code;
  String? _editing;
  String? _disconnecting;
  String? _message;
  Timer? _poll, _expiry;
  int _epoch = 0;
  ModalRoute<dynamic>? _route;
  bool _busy = false, _revoking = false, _active = false;
  bool _visible = false, _foreground = true;
  // The rows are from before a failed refresh.
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && _route != route) {
      appRouteObserver.unsubscribe(this);
      _route = route;
      appRouteObserver.subscribe(this, route);
      _setVisible(route.isCurrent);
    }
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _expiry?.cancel();
    _input.dispose();
    _api.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _setVisible(_visible);
  }

  @override
  void didPushNext() => _setVisible(false);

  @override
  void didPopNext() => _setVisible(true);

  @override
  void didPop() => _setVisible(false);

  void _setVisible(bool visible) {
    _visible = visible;
    if (_active == (_foreground && _visible)) return;
    _active = _foreground && _visible;
    if (_active) {
      unawaited(_run());
      return;
    }
    _epoch++;
    _poll?.cancel();
    _expiry?.cancel();
    setState(() {
      _clearPrivateData();
      _busy = _revoking = false;
      _message = null;
    });
  }

  void _clearPrivateData() {
    _input.clear();
    _code = null;
    _clearContacts();
  }

  void _clearContacts() {
    _contacts = const [];
    _editing = _disconnecting = null;
    _stale = false;
  }

  /// Worth retrying as is: a timeout, no connection, 429 or a server error.
  bool _isTransient(Object error) => switch (error) {
    MeetupFailure(:final status) => status >= 500,
    http.ClientException() || TimeoutException() => true,
    _ => false,
  };

  void _schedulePoll([DateTime? notBefore]) {
    const interval = Duration(seconds: 10);
    final wait = notBefore?.difference(DateTime.now()) ?? interval;
    _poll = Timer(wait > interval ? wait : interval, () => unawaited(_run()));
  }

  // Expire locally even if the next request hangs. No background polling.
  void _scheduleExpiry() {
    _expiry?.cancel();
    final deadlines = <DateTime?>[
      _code?.expires,
      for (final contact in _contacts) ...[
        contact.pendingUntil,
        contact.mine?.expires,
        contact.theirs?.expires,
      ],
    ].nonNulls.toList()..sort();
    if (deadlines.isEmpty) return;
    final deadline = deadlines.first;
    _expiry = Timer(deadline.difference(DateTime.now()), () {
      bool valid(DateTime? date) => date != null && date.isAfter(deadline);
      setState(() {
        if (!valid(_code?.expires)) _code = null;
        _contacts = [
          for (final c in _contacts)
            if (c.fingerprint != null || valid(c.pendingUntil))
              (
                id: c.id,
                fingerprint: c.fingerprint,
                pendingUntil: c.pendingUntil,
                revision: c.revision,
                mine: valid(c.mine?.expires) ? c.mine : null,
                theirs: valid(c.theirs?.expires) ? c.theirs : null,
              ),
        ];
      });
      _scheduleExpiry();
    });
  }

  Future<void> _run({
    Future<void> Function()? action,
    String? revocation,
    String? success,
    String? Function(int status)? recoverRejection,
  }) async {
    final revoke = revocation != null;
    if (!_active || _revoking || (_busy && !revoke)) return;
    final epoch = ++_epoch;
    bool current() => mounted && _active && epoch == _epoch;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _revoking = revoke;
      // A refresh leaves the last message up until it has a result.
      if (action != null) _message = null;
      if (revoke) _clearPrivateData();
    });
    var confirmed = false, reading = false;
    final confirmation = revoke ? '已$revocation。' : success;
    var notice = confirmation;
    try {
      if (action != null) {
        try {
          await action();
          confirmed = true;
        } on MeetupFailure catch (error) {
          if (!current()) return;
          notice = recoverRejection?.call(error.status);
          if (notice == null) rethrow;
          // An invalid invitation does not stop existing shares. Re-read
          // their controls once, never replay the write or reuse old rows.
          setState(_clearContacts);
        }
        if (!current()) return;
        _editing = _disconnecting = null;
      }
      reading = true;
      final contacts = await _api.contacts();
      if (!current()) return;
      setState(() {
        _contacts = contacts;
        _stale = false;
        _message = notice;
      });
      _scheduleExpiry();
      if (contacts.isNotEmpty) _schedulePoll();
    } catch (error) {
      if (!current()) return;
      final transient = _isTransient(error);
      final retryRead = reading && transient;
      setState(() {
        if (retryRead && action == null) {
          _stale = true;
        } else if (retryRead || (transient && !revoke)) {
          // The rows predate a write that did, or may have, gone through.
          _clearContacts();
        } else {
          _clearPrivateData();
        }
        _message = confirmed && confirmation != null
            ? '$confirmation 名單暫時無法更新。'
            : retryRead && (action == null || confirmed)
            ? '名單暫時無法更新，稍後會自動重試。若擔心仍在分享，請按「停止全部」。'
            : switch (error) {
                MeetupFailure(status: 401) => '請重新登入。',
                MeetupFailure(status: 404) => '配對碼已失效，或伺服器未開放好友會合。',
                MeetupFailure(status: 409) => '配對或分享狀態已改變，請重新整理後再確認。',
                MeetupFailure(status: 422) => '請確認配對碼，或重新選擇有效站牌。',
                ApiRequestException(:final retryAt) when revocation != null =>
                  _unconfirmedRevocation(revocation, retryAt),
                ApiRequestException(statusCode: 429) => '操作過於頻繁，請稍後重新整理。',
                _ => '無法確認結果，請重新整理。若擔心仍在分享，請按「停止全部」。',
              };
      });
      if (retryRead) {
        _schedulePoll(error is ApiRequestException ? error.retryAt : null);
      }
    } finally {
      if (current()) setState(() => _busy = _revoking = false);
    }
  }

  // All revocations share one cooldown. A blocked stop-all can be rejected
  // locally. Show the same deadline, rounded up, without replaying a write.
  String _unconfirmedRevocation(String action, DateTime retryAt) {
    final retry = retryAt.toLocal().add(const Duration(seconds: 1));
    final time = retry.toString().split('.').first;
    return '未確認$action。對方可能仍看得到分享。請於 $time 後手動重試。';
  }

  Future<void> _approve(String code) => _run(
    action: () => _api.approve(code),
    success: '已同意配對。雙方同意後，請先核對號碼再分享。',
    recoverRejection: (status) => switch (status) {
      404 => '配對碼已失效，請好友產生新碼。',
      409 => '已同意過這組配對，或好友名單已滿。',
      422 => '配對碼格式不正確，請核對後再試。',
      _ => null,
    },
  );

  Future<void> _newCode() async {
    final epoch = _epoch;
    // Even a request that seems to fail may have voided the old code.
    setState(() => _code = null);
    final code = await _api.code();
    if (mounted && epoch == _epoch) {
      setState(() => _code = code);
      _scheduleExpiry();
    }
  }

  String _until(DateTime time) => TimeOfDay.fromDateTime(time).format(context);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('好友會合'),
      actions: [
        IconButton(
          tooltip: '重新整理',
          icon: const Icon(Icons.refresh),
          onPressed: _busy ? null : () => _run(),
        ),
        TextButton(
          onPressed: _revoking
              ? null
              : () => _run(action: () => _api.stop(), revocation: '停止全部分享'),
          child: const Text('停止全部'),
        ),
      ],
    ),
    body: !_active
        ? const SizedBox.shrink()
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('你們各產生一組配對碼，5 分鐘內互相輸入。配對後不會自動分享，也不會要求定位。'),
                  if (_code case final code?) ...[
                    const SizedBox(height: 12),
                    SelectableText(
                      code.code,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text('長按複製，只給要會合的好友。有效至 ${_until(code.expires)}。'),
                  ],
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => _run(action: _newCode),
                      child: Text(_code == null ? '產生配對碼' : '產生新碼，舊碼失效'),
                    ),
                  ),
                  TextField(
                    controller: _input,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      labelText: '好友的配對碼',
                      suffixIcon: TextButton(
                        onPressed: _busy
                            ? null
                            : () {
                                final code = _input.text.trim();
                                if (code.isEmpty) return;
                                _input.clear();
                                _approve(code);
                              },
                        child: const Text('同意配對'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_busy) const LinearProgressIndicator(),
                  if (_message case final message?) Text(message),
                  if (_contacts.isNotEmpty)
                    const Text('快照不會跟著你移動。停止後，已看過或截圖的內容無法收回。'),
                  for (final contact in _contacts) _contact(contact),
                ],
              ),
            ),
          ),
  );

  Widget _contact(MeetupContact c) {
    final pending = c.pendingUntil;
    final confirm = _disconnecting == c.id;
    return Column(
      key: ValueKey(c.id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 28),
        Text(
          pending == null
              ? '核對碼 ${c.fingerprint}'
              : '等好友輸入你的碼，至 ${_until(pending)}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        // Never show a share the friend may have withdrawn since.
        if (_stale && pending == null)
          const Text('暫時無法確認好友是否仍在分享')
        else if (c.theirs case final snapshot?)
          Text('好友：${snapshot.label}，至 ${_until(snapshot.expires)}')
        else if (pending == null)
          const Text('好友尚未分享'),
        if (c.mine case final snapshot?)
          Text('我：${snapshot.label}，至 ${_until(snapshot.expires)}'),
        Wrap(
          spacing: 8,
          children: [
            if (pending == null)
              FilledButton.tonal(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _editing = _editing == c.id ? null : c.id;
                        _disconnecting = null;
                      }),
                child: Text(_editing == c.id ? '取消' : '選擇站牌或路線'),
              ),
            if (c.mine != null)
              TextButton(
                onPressed: () => _run(
                  action: () => _api.stop(id: c.id),
                  revocation: '停止分享',
                ),
                child: const Text('停止分享'),
              ),
            TextButton(
              onPressed: () {
                if (!confirm && pending == null) {
                  setState(() {
                    _disconnecting = c.id;
                    _editing = null;
                  });
                } else {
                  _run(action: () => _api.disconnect(c.id), revocation: '解除配對');
                }
              },
              child: Text(
                confirm
                    ? '確定解除雙方配對'
                    : pending == null
                    ? '解除配對'
                    : '取消配對',
              ),
            ),
            if (confirm)
              TextButton(
                onPressed: () => setState(() => _disconnecting = null),
                child: const Text('保留'),
              ),
          ],
        ),
        if (_editing == c.id && pending == null)
          _ShareForm(
            key: ValueKey((c.id, c.revision)),
            fingerprint: c.fingerprint!,
            busy: _busy,
            submit: (route, stop, minutes) => _run(
              action: () => _api.share(
                c,
                routeId: route,
                rawStopId: stop,
                minutes: minutes,
              ),
              success: '已分享，期限 $minutes 分鐘。',
            ),
          ),
      ],
    );
  }
}

class _ShareForm extends StatefulWidget {
  const _ShareForm({
    super.key,
    required this.fingerprint,
    required this.busy,
    required this.submit,
  });
  final String fingerprint;
  final bool busy;
  final void Function(String, String?, int) submit;

  @override
  State<_ShareForm> createState() => _ShareFormState();
}

class _ShareFormState extends State<_ShareForm> {
  final _query = TextEditingController();
  List<StopRouteSearchResult> _choices = const [];
  StopRouteSearchResult? _selection;
  bool _loading = false, _verified = false, _includeStop = false;
  int _minutes = 5;
  String? _notice;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _selection = null;
      _choices = const [];
      _notice = null;
      _verified = _includeStop = false;
    });
    try {
      final choices = await AppControllerScope.read(
        context,
      ).searchRoutesByStopFromApi(query);
      if (!mounted) return;
      setState(() {
        _choices = choices
            .where(
              (r) =>
                  r.route.routeId.isNotEmpty &&
                  (r.matchedStop.rawStopId?.isNotEmpty ?? false),
            )
            .toList();
        if (_choices.isEmpty) _notice = '找不到站牌，請換個站名。';
      });
    } catch (_) {
      if (mounted) setState(() => _notice = '站牌查詢失敗，請再試一次。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextField(
        controller: _query,
        enabled: !_loading,
        textInputAction: TextInputAction.search,
        onChanged: (_) {
          if (_choices.isEmpty && _notice == null) return;
          setState(() {
            _choices = const [];
            _notice = null;
            _selection = null;
            _verified = _includeStop = false;
          });
        },
        onSubmitted: (_) => _search(),
        decoration: InputDecoration(
          labelText: '搜尋站名，例如「臺中高工」',
          suffixIcon: IconButton(
            tooltip: '搜尋站名',
            onPressed: _search,
            icon: const Icon(Icons.search),
          ),
        ),
      ),
      if (_loading) const LinearProgressIndicator(),
      if (_notice case final message?) Text(message),
      if (_selection case final selected?) ...[
        Text('路線：${selected.route.routeName}'),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('一併分享「${selected.matchedStop.stopName}」站'),
          value: _includeStop,
          onChanged: (value) => setState(() => _includeStop = value!),
        ),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            for (final m in [5, 15, 30])
              ButtonSegment(value: m, label: Text('$m 分鐘')),
          ],
          selected: {_minutes},
          onSelectionChanged: (v) => setState(() => _minutes = v.single),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('已和好友核對 ${widget.fingerprint}'),
          value: _verified,
          onChanged: (value) => setState(() => _verified = value!),
        ),
        FilledButton(
          onPressed: !_verified || widget.busy
              ? null
              : () => widget.submit(
                  selected.route.routeId,
                  _includeStop ? selected.matchedStop.rawStopId : null,
                  _minutes,
                ),
          child: Text(_includeStop ? '分享路線和站牌' : '只分享路線'),
        ),
      ] else
        for (final choice in _choices)
          ListTile(
            title: Text(
              '${choice.route.routeName} · ${choice.matchedStop.stopName}',
            ),
            subtitle: Text(choice.route.description),
            onTap: () => setState(() => _selection = choice),
          ),
    ],
  );
}
