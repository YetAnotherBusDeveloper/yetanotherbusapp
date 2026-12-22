import 'dart:isolate';
import 'dart:ui';

const String _boardingActionPortName = 'yabus_boarding_action_port';

ReceivePort? _receivePort;
void Function(bool boarded, String promptId)? _activeCallback;

void ensureBoardingActionPortRegistered(
  void Function(bool boarded, String promptId) onAction,
) {
  _activeCallback = onAction;
  if (_receivePort != null) {
    return;
  }
  final port = ReceivePort();
  IsolateNameServer.removePortNameMapping(_boardingActionPortName);
  IsolateNameServer.registerPortWithName(
    port.sendPort,
    _boardingActionPortName,
  );
  port.listen((message) {
    if (message case [bool boarded, String promptId]) {
      _activeCallback?.call(boarded, promptId);
    }
  });
  _receivePort = port;
}

void postBoardingActionToMainIsolate(bool boarded, String promptId) {
  final sendPort = IsolateNameServer.lookupPortByName(_boardingActionPortName);
  sendPort?.send([boarded, promptId]);
}
