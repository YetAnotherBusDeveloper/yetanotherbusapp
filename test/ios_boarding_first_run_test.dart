import 'route_detail_screen_loading_test.dart' show iosBoardingReplay;

void main() {
  // Exercise the actual reminder button in a fresh isolate. The notification
  // plugin caches its initialization Future, which belongs to the FakeAsync
  // zone of the first test that uses it, even if that test just dismissed a trip.
  iosBoardingReplay(busFirst: false, firstRun: true);
}
