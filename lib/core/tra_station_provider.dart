import 'models.dart';
import 'transit_repository.dart';

/// Route a TRA transfer to one municipal bus network, not the closest city
/// center. For a newly opened station not yet in the index, keep the existing
/// geographic fallback rather than silently defaulting to Taipei.
BusProvider traStationBusProvider(RailStation station) {
  final id = station.stationId.trim();
  // 南靖 is in Chiayi County, but the stops at the station are served by
  // Tainan's Yellow 9 in both directions. Use one network, not a second scan.
  // https://busmap.tainan.gov.tw/ebus/pathInfo.jsp?pathId=1509
  if (id == '4100') return BusProvider.tnn;

  for (final entry in _stationIds.entries) {
    if (entry.value.contains(id)) return entry.key;
  }
  return nearestBusProvider(latitude: station.lat, longitude: station.lon);
}

// 國營臺灣鐵路股份有限公司, 臺鐵車站基本資料集, 2026-12-13.
// https://data.gov.tw/dataset/33425 (Open Government Data License 1.0).
// Group stationCode strings, including leading zeros, by the municipality
// prefix of stationAddrTw. Omit the shunting yard (1998, no address).
// The lookup itself needs no extra request or location permission.
// dart format off
const _stationIds = <BusProvider, Set<String>>{
  BusProvider.kee: {
    '0900', '0910', '0920', '0930', '0940', '7361', '7390',
  },
  BusProvider.nwt: {
    '0950', '0960', '0970', '1020', '1030', '1040', '1050', '1060', '1070',
    '1075', '7290', '7300', '7310', '7320', '7330', '7331', '7332', '7333',
    '7334', '7335', '7336', '7350', '7360', '7362', '7380',
  },
  BusProvider.tpe: {
    '0980', '0990', '1000', '1001', '1010',
  },
  BusProvider.tao: {
    '1080', '1090', '1100', '1105', '1110', '1120', '1130', '1140',
  },
  BusProvider.hsq: {
    '1150', '1160', '1170', '1180', '1193', '1194', '1201', '1202', '1203',
    '1204', '1205', '1206', '1207', '1208',
  },
  BusProvider.hsz: {
    '1190', '1191', '1192', '1210', '1220', '1230',
  },
  BusProvider.mia: {
    '1240', '1250', '2110', '2120', '2130', '2140', '2150', '2160', '2170',
    '2180', '3140', '3150', '3160', '3170', '3180', '3190',
  },
  BusProvider.txg: {
    '2190', '2200', '2210', '2220', '2230', '2240', '2250', '2260', '3210',
    '3220', '3230', '3240', '3250', '3260', '3270', '3280', '3290', '3300',
    '3310', '3320', '3330', '3340', '3350',
  },
  BusProvider.cha: {
    '3360', '3370', '3380', '3390', '3400', '3410', '3420', '3430', '3431',
  },
  BusProvider.nan: {
    '3432', '3433', '3434', '3435', '3436',
  },
  BusProvider.yun: {
    '3450', '3460', '3470', '3480', '3490',
  },
  BusProvider.cyq: {
    '4050', '4060', '4090', '4100',
  },
  BusProvider.cyi: {
    '4070', '4080',
  },
  BusProvider.tnn: {
    '4110', '4120', '4130', '4140', '4150', '4160', '4170', '4180', '4190',
    '4200', '4210', '4220', '4250', '4260', '4270', '4271', '4272',
  },
  BusProvider.khh: {
    '4290', '4300', '4310', '4320', '4330', '4340', '4350', '4360', '4370',
    '4380', '4390', '4400', '4410', '4420', '4430', '4440', '4450', '4460',
  },
  BusProvider.pif: {
    '4470', '5000', '5010', '5020', '5030', '5040', '5050', '5060', '5070',
    '5080', '5090', '5100', '5110', '5120', '5130', '5140', '5160', '5170',
    '5998', '5999',
  },
  BusProvider.ttt: {
    '5190', '5200', '5210', '5220', '5230', '5240', '6000', '6010', '6020',
    '6030', '6040', '6050', '6060', '6070',
  },
  BusProvider.hua: {
    '6080', '6090', '6100', '6110', '6120', '6130', '6140', '6150', '6160',
    '6170', '6180', '6190', '6200', '6210', '6220', '6230', '6240', '6250',
    '7000', '7010', '7020', '7030', '7040', '7050', '7060',
  },
  BusProvider.ila: {
    '7070', '7080', '7090', '7100', '7110', '7120', '7130', '7140', '7150',
    '7160', '7170', '7180', '7190', '7200', '7210', '7220', '7230', '7240',
    '7250', '7260', '7270', '7280',
  },
};
// dart format on
