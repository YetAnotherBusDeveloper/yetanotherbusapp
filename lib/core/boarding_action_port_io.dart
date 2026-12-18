import 'dart:isolate';
import 'dart:ui';

const String _boardingActionPortName = 'yabus_boarding_action_port';

ReceivePort? _receivePort;
void Function(bool boarded)? _activeCallback;

void ensureBoardingActionPortRegistered(void Function(bool boarded) onAction) {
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
    if (message is bool) {
      _activeCallback?.call(message);
    }
  });
  _receivePort = port;
}

void postBoardingActionToMainIsolate(bool boarded) {
  final sendPort = IsolateNameServer.lookupPortByName(_boardingActionPortName);
  sendPort?.send(boarded);
}
