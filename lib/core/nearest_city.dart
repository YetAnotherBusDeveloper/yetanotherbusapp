import 'models.dart';
import 'weather_service.dart' show distanceKm, nearestTownship;

/// The city or county around a place: that of its nearest township.
///
/// Townships are small enough to follow most borders. Comparing the centres of
/// whole cities put western Taipei into New Taipei.
BusProvider nearestBusProvider({
  required double latitude,
  required double longitude,
}) {
  final township = nearestTownship(latitude, longitude);
  final county = township.county.replaceFirst('臺', '台');
  var nearest = BusProvider.values.firstWhere((city) => city.label == county);
  var shortest = distanceKm(
    latitude,
    longitude,
    township.latitude,
    township.longitude,
  );
  for (final (city, placeLatitude, placeLongitude) in _borderPlaces) {
    final distance = distanceKm(
      latitude,
      longitude,
      placeLatitude,
      placeLongitude,
    );
    if (distance < shortest) {
      nearest = city;
      shortest = distance;
    }
  }
  return nearest;
}

/// Places that are far from the centre of their township, but close to one
/// across the border. With them, 99 instead of 96 percent of the YouBike
/// stations in Taiwan get their own city.
const _borderPlaces = [
  (BusProvider.tpe, 25.0293, 121.4994), // 萬華國中
  (BusProvider.nwt, 25.0300, 121.4720), // 江子翠
  (BusProvider.nwt, 25.0704, 121.4971), // 三重國小
  (BusProvider.nwt, 25.1536, 121.4591), // 紅樹林
  (BusProvider.tao, 25.0459, 121.3708), // 華亞科技園區
  (BusProvider.hsz, 24.7768, 120.9951), // 新竹科學園區
  (BusProvider.txg, 24.3896, 120.6543), // 日南國小
  (BusProvider.tnn, 22.9239, 120.2405), // 仁德車站
];
