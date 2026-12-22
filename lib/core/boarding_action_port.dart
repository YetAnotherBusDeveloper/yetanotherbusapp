import 'boarding_action_port_stub.dart'
    if (dart.library.io) 'boarding_action_port_io.dart'
    as impl;

void ensureBoardingActionPortRegistered(
  void Function(bool boarded, String promptId) onAction,
) => impl.ensureBoardingActionPortRegistered(onAction);

void postBoardingActionToMainIsolate(bool boarded, String promptId) =>
    impl.postBoardingActionToMainIsolate(boarded, promptId);
