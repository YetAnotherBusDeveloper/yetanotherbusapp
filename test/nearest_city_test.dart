import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/cwa_geo_index.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/nearest_city.dart';

void main() {
  for (final (place, latitude, longitude, city) in const [
    ('西門', 25.0421, 121.5082, BusProvider.tpe),
    ('公館', 25.0149, 121.5342, BusProvider.tpe),
    ('關渡', 25.1255, 121.4671, BusProvider.tpe),
    ('南港', 25.0522, 121.6066, BusProvider.tpe),
    ('板橋', 25.0143, 121.4637, BusProvider.nwt),
    ('頂溪', 25.0137, 121.5153, BusProvider.nwt),
    ('三重國小', 25.0705, 121.4967, BusProvider.nwt),
    ('江子翠', 25.0300, 121.4724, BusProvider.nwt),
    ('紅樹林', 25.1541, 121.4589, BusProvider.nwt),
    ('林口', 25.0777, 121.3918, BusProvider.nwt),
    ('基隆', 25.1319, 121.7390, BusProvider.kee),
    ('長庚醫院', 25.0612, 121.3677, BusProvider.tao),
    ('新竹科學園區', 24.7860, 121.0130, BusProvider.hsz),
    ('高鐵新竹站', 24.8081, 121.0403, BusProvider.hsq),
    ('逢甲', 24.1790, 120.6460, BusProvider.txg),
    ('彰化', 24.0817, 120.5385, BusProvider.cha),
    ('嘉義', 23.4791, 120.4411, BusProvider.cyi),
    ('高鐵嘉義站', 23.4596, 120.3234, BusProvider.cyq),
    ('台南', 22.9971, 120.2127, BusProvider.tnn),
    ('左營', 22.6874, 120.3081, BusProvider.khh),
    ('墾丁', 21.9460, 120.7980, BusProvider.pif),
    ('台東', 22.7937, 121.1233, BusProvider.ttt),
    ('金城', 24.4341, 118.3171, BusProvider.kin),
  ]) {
    test('$place is in ${city.label}', () {
      expect(
        nearestBusProvider(latitude: latitude, longitude: longitude),
        city,
      );
    });
  }

  test('every township belongs to a city', () {
    for (final township in cwaTownships) {
      final city = nearestBusProvider(
        latitude: township.latitude,
        longitude: township.longitude,
      );
      expect(city.label.replaceFirst('台', '臺'), township.county);
    }
  });
}
