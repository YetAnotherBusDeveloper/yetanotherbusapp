import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;

import 'package:ffi/ffi.dart';

import 'discord_presence_status.dart';

// Builds without DISCORD_APP_ID drop the whole Android path as dead code,
// and the AOT snapshotter then crashes on these struct classes ("Class with
// illegal cid"). Keeping them as entry points avoids that.

// Every SDK object in the C API is a struct holding one opaque pointer.
@pragma('vm:entry-point')
final class _Handle extends ffi.Struct {
  external ffi.Pointer<ffi.Void> opaque;
}

@pragma('vm:entry-point')
final class _DiscordString extends ffi.Struct {
  external ffi.Pointer<ffi.Uint8> ptr;

  @ffi.Size()
  external int size;
}

typedef _HandleC = ffi.Void Function(ffi.Pointer<_Handle>);
typedef _HandleDart = void Function(ffi.Pointer<_Handle>);
typedef _SetU64C = ffi.Void Function(ffi.Pointer<_Handle>, ffi.Uint64);
typedef _SetU64Dart = void Function(ffi.Pointer<_Handle>, int);
typedef _SetI32C = ffi.Void Function(ffi.Pointer<_Handle>, ffi.Int32);
typedef _SetI32Dart = void Function(ffi.Pointer<_Handle>, int);
typedef _SetStrC = ffi.Void Function(ffi.Pointer<_Handle>, _DiscordString);
typedef _SetStrDart = void Function(ffi.Pointer<_Handle>, _DiscordString);
typedef _SetStrPtrC =
    ffi.Void Function(ffi.Pointer<_Handle>, ffi.Pointer<_DiscordString>);
typedef _SetStrPtrDart =
    void Function(ffi.Pointer<_Handle>, ffi.Pointer<_DiscordString>);
typedef _SetHandleC =
    ffi.Void Function(ffi.Pointer<_Handle>, ffi.Pointer<_Handle>);
typedef _SetHandleDart =
    void Function(ffi.Pointer<_Handle>, ffi.Pointer<_Handle>);
typedef _BoolC = ffi.Bool Function(ffi.Pointer<_Handle>);
typedef _BoolDart = bool Function(ffi.Pointer<_Handle>);
typedef _ResultCallbackC =
    ffi.Void Function(ffi.Pointer<_Handle>, ffi.Pointer<ffi.Void>);
typedef _FreeUserDataC = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _UpdatePresenceC =
    ffi.Void Function(
      ffi.Pointer<_Handle>,
      ffi.Pointer<_Handle>,
      ffi.Pointer<ffi.NativeFunction<_ResultCallbackC>>,
      ffi.Pointer<ffi.NativeFunction<_FreeUserDataC>>,
      ffi.Pointer<ffi.Void>,
    );
typedef _UpdatePresenceDart =
    void Function(
      ffi.Pointer<_Handle>,
      ffi.Pointer<_Handle>,
      ffi.Pointer<ffi.NativeFunction<_ResultCallbackC>>,
      ffi.Pointer<ffi.NativeFunction<_FreeUserDataC>>,
      ffi.Pointer<ffi.Void>,
    );
typedef _VersionC = ffi.Int32 Function();
typedef _VersionDart = int Function();

/// Rich Presence through the Discord Social SDK on Android, without account
/// linking: the SDK hands the activity to the Discord app over its RPC
/// service, so the Discord app has to be installed and signed in.
///
/// One native client lives for the whole process.
class AndroidDiscordSocialSdk {
  AndroidDiscordSocialSdk._(ffi.DynamicLibrary lib, int applicationId)
    : _runCallbacks = lib.lookupFunction<ffi.Void Function(), void Function()>(
        'Discord_RunCallbacks',
      ),
      _free = lib
          .lookupFunction<
            ffi.Void Function(ffi.Pointer<ffi.Void>),
            void Function(ffi.Pointer<ffi.Void>)
          >('Discord_Free'),
      _activityInit = lib.lookupFunction<_HandleC, _HandleDart>(
        'Discord_Activity_Init',
      ),
      _activityDrop = lib.lookupFunction<_HandleC, _HandleDart>(
        'Discord_Activity_Drop',
      ),
      _activitySetType = lib.lookupFunction<_SetI32C, _SetI32Dart>(
        'Discord_Activity_SetType',
      ),
      _activitySetName = lib.lookupFunction<_SetStrC, _SetStrDart>(
        'Discord_Activity_SetName',
      ),
      _activitySetDetails = lib.lookupFunction<_SetStrPtrC, _SetStrPtrDart>(
        'Discord_Activity_SetDetails',
      ),
      _activitySetState = lib.lookupFunction<_SetStrPtrC, _SetStrPtrDart>(
        'Discord_Activity_SetState',
      ),
      _activitySetTimestamps = lib.lookupFunction<_SetHandleC, _SetHandleDart>(
        'Discord_Activity_SetTimestamps',
      ),
      _timestampsInit = lib.lookupFunction<_HandleC, _HandleDart>(
        'Discord_ActivityTimestamps_Init',
      ),
      _timestampsDrop = lib.lookupFunction<_HandleC, _HandleDart>(
        'Discord_ActivityTimestamps_Drop',
      ),
      _timestampsSetStart = lib.lookupFunction<_SetU64C, _SetU64Dart>(
        'Discord_ActivityTimestamps_SetStart',
      ),
      _updateRichPresence = lib
          .lookupFunction<_UpdatePresenceC, _UpdatePresenceDart>(
            'Discord_Client_UpdateRichPresence',
          ),
      _clearRichPresence = lib.lookupFunction<_HandleC, _HandleDart>(
        'Discord_Client_ClearRichPresence',
      ),
      _resultSuccessful = lib.lookupFunction<_BoolC, _BoolDart>(
        'Discord_ClientResult_Successful',
      ),
      _resultToString = lib.lookupFunction<_SetStrPtrC, _SetStrPtrDart>(
        'Discord_ClientResult_ToString',
      ),
      _resultDrop = lib.lookupFunction<_HandleC, _HandleDart>(
        'Discord_ClientResult_Drop',
      ) {
    final major = lib.lookupFunction<_VersionC, _VersionDart>(
      'Discord_Client_GetVersionMajor',
    );
    final minor = lib.lookupFunction<_VersionC, _VersionDart>(
      'Discord_Client_GetVersionMinor',
    );
    final patch = lib.lookupFunction<_VersionC, _VersionDart>(
      'Discord_Client_GetVersionPatch',
    );
    version = '${major()}.${minor()}.${patch()}';

    lib.lookupFunction<_HandleC, _HandleDart>('Discord_Client_Init')(_client);
    lib.lookupFunction<_SetU64C, _SetU64Dart>(
      'Discord_Client_SetApplicationId',
    )(_client, applicationId);

    // Results only arrive inside Discord_RunCallbacks, which runs on this
    // isolate's thread, so an isolate-local callback is safe.
    _onPresenceResult = ffi.NativeCallable<_ResultCallbackC>.isolateLocal(
      _handlePresenceResult,
    );
    _pump = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _runCallbacks(),
    );
  }

  static Future<AndroidDiscordSocialSdk?>? _loading;
  static const _updateTimeout = Duration(seconds: 5);

  /// Loads the SDK once. Completes with null when this build has no SDK or
  /// no application ID.
  static Future<AndroidDiscordSocialSdk?> load() {
    return _loading ??= _load();
  }

  static Future<AndroidDiscordSocialSdk?> _load() async {
    final applicationId = int.tryParse(androidDiscordAppId);
    if (applicationId == null) {
      discordPresenceError.value = 'DISCORD_APP_ID is not set.';
      return null;
    }
    // The Java side has to load the library first: that runs JNI_OnLoad
    // and gives the SDK the activity it binds Discord's service through.
    final ready =
        await androidDiscordSdkChannel.invokeMethod<bool>('init') ?? false;
    if (!ready) {
      discordPresenceError.value =
          'This build does not include the Discord Social SDK.';
      return null;
    }
    return AndroidDiscordSocialSdk._(
      ffi.DynamicLibrary.open('libdiscord_partner_sdk.so'),
      applicationId,
    );
  }

  late final String version;

  final ffi.Pointer<_Handle> _client = calloc<_Handle>();
  late final ffi.NativeCallable<_ResultCallbackC> _onPresenceResult;
  final _pendingUpdates = <int, Completer<void>>{};
  int _nextUpdateId = 0;
  // Kept so the pump lives as long as the native client.
  // ignore: unused_field
  late final Timer _pump;

  final void Function() _runCallbacks;
  final void Function(ffi.Pointer<ffi.Void>) _free;
  final _HandleDart _activityInit;
  final _HandleDart _activityDrop;
  final _SetI32Dart _activitySetType;
  final _SetStrDart _activitySetName;
  final _SetStrPtrDart _activitySetDetails;
  final _SetStrPtrDart _activitySetState;
  final _SetHandleDart _activitySetTimestamps;
  final _HandleDart _timestampsInit;
  final _HandleDart _timestampsDrop;
  final _SetU64Dart _timestampsSetStart;
  final _UpdatePresenceDart _updateRichPresence;
  final _HandleDart _clearRichPresence;
  final _BoolDart _resultSuccessful;
  final _SetStrPtrDart _resultToString;
  final _HandleDart _resultDrop;

  /// Sends a "Playing" activity and waits for its native result. The SDK
  /// copies the activity before the temporary native objects are released.
  Future<void> update({
    required String name,
    required String details,
    String? state,
    required DateTime startedAt,
  }) async {
    final updateId = ++_nextUpdateId;
    final completion = Completer<void>();
    _pendingUpdates[updateId] = completion;
    try {
      using((arena) {
        final activity = arena<_Handle>();
        final timestamps = arena<_Handle>();
        _activityInit(activity);
        _timestampsInit(timestamps);
        try {
          _activitySetType(activity, 0); // Discord_ActivityTypes_Playing
          _activitySetName(activity, _string(arena, name).ref);
          _activitySetDetails(activity, _string(arena, details));
          if (state != null) {
            _activitySetState(activity, _string(arena, state));
          }
          _timestampsSetStart(
            timestamps,
            startedAt.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond,
          );
          _activitySetTimestamps(activity, timestamps);
          _updateRichPresence(
            _client,
            activity,
            _onPresenceResult.nativeFunction,
            ffi.nullptr,
            // The SDK echoes this opaque ID back without dereferencing it.
            ffi.Pointer<ffi.Void>.fromAddress(updateId),
          );
        } finally {
          _timestampsDrop(timestamps);
          _activityDrop(activity);
        }
      });
      await completion.future.timeout(_updateTimeout);
    } on TimeoutException {
      throw StateError(
        'Discord Social SDK $version: presence update timed out.',
      );
    } finally {
      _pendingUpdates.remove(updateId);
    }
  }

  void clear() {
    for (final completion in _pendingUpdates.values) {
      completion.completeError(StateError('Discord presence was cleared.'));
    }
    _pendingUpdates.clear();
    _clearRichPresence(_client);
  }

  ffi.Pointer<_DiscordString> _string(Arena arena, String value) {
    final bytes = utf8.encode(value);
    final data = arena<ffi.Uint8>(bytes.isEmpty ? 1 : bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    final string = arena<_DiscordString>();
    string.ref
      ..ptr = data
      ..size = bytes.length;
    return string;
  }

  void _handlePresenceResult(
    ffi.Pointer<_Handle> result,
    ffi.Pointer<ffi.Void> userData,
  ) {
    // The callback owns the result and has to drop it.
    try {
      final completion = _pendingUpdates.remove(userData.address);
      if (completion == null) {
        return;
      }
      if (_resultSuccessful(result)) {
        completion.complete();
        return;
      }
      final text = calloc<_DiscordString>();
      try {
        _resultToString(result, text);
        final message = utf8.decode(
          text.ref.ptr.asTypedList(text.ref.size),
          allowMalformed: true,
        );
        _free(text.ref.ptr.cast());
        completion.completeError(
          StateError('Discord Social SDK $version: $message'),
        );
      } finally {
        calloc.free(text);
      }
    } finally {
      _resultDrop(result);
    }
  }
}
