/// One opt-in flag, also consumed by Gradle and the Windows runner.
const isSuperAlphaBuild = bool.fromEnvironment('YABUS_SUPER_ALPHA');
const appDisplayName = isSuperAlphaBuild ? 'YABus Super Alpha' : 'YABus';

void requireAccountBackend() {
  if (isSuperAlphaBuild) {
    throw StateError('Super Alpha has no authorized staging account backend.');
  }
}
