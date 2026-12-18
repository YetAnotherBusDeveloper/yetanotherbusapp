import 'boarding_action_port_stub.dart'
    if (dart.library.io) 'boarding_action_port_io.dart' as impl;

void ensureBoardingActionPortRegistered(void Function(bool boarded) onAction) =>
    impl.ensureBoardingActionPortRegistered(onAction);

void postBoardingActionToMainIsolate(bool boarded) =>
    impl.postBoardingActionToMainIsolate(boarded);
