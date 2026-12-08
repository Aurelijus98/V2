import '../../core/geo/geo_point.dart';
import 'place.dart';

/// Curated global catalogue of Popular, Secret and Nature spots across all
/// longitudes so the dynamic `Naktis` filter always surfaces destinations.
abstract final class PlacesCatalog {
  static const Place vilnius = Place(
    id: 'vilnius-snipiskes',
    name: 'Vilnius',
    country: 'Lietuva',
    subtitle: 'Šnipiškės ir Senamiestis',
    target: GeoPoint(54.69610, 25.27650),
    tier: PlaceTier.popular,
    bearing: 155,
    zoom: 15.6,
    pitch: 58,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1583692331507-fc0bd348695d?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place tokyo = Place(
    id: 'tokyo-shinjuku',
    name: 'Tokijas',
    country: 'Japonija',
    subtitle: 'Šindžiuku',
    target: GeoPoint(35.69050, 139.69600),
    tier: PlaceTier.popular,
    bearing: 300,
    zoom: 15.8,
    pitch: 60,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1540959733332-eab4deabeeaf?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place newYork = Place(
    id: 'nyc-manhattan',
    name: 'Niujorkas',
    country: 'JAV',
    subtitle: 'Manhatanas',
    target: GeoPoint(40.75460, -73.98420),
    tier: PlaceTier.popular,
    bearing: 29,
    zoom: 15.8,
    pitch: 60,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1496442226666-8d4d0e62e6e9?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place dubai = Place(
    id: 'dubai-burj-khalifa',
    name: 'Dubajus',
    country: 'JAE',
    subtitle: 'Burdž Chalifa',
    target: GeoPoint(25.19720, 55.27440),
    tier: PlaceTier.popular,
    bearing: 320,
    zoom: 15.8,
    pitch: 60,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1512453979798-5ea266f8880c?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place paris = Place(
    id: 'paris-eiffel',
    name: 'Paryžius',
    country: 'Prancūzija',
    subtitle: 'Eifelio bokštas',
    target: GeoPoint(48.85840, 2.29450),
    tier: PlaceTier.popular,
    bearing: 135,
    zoom: 15.6,
    pitch: 58,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1502602898657-3e91760cbb34?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place singapore = Place(
    id: 'singapore-marina-bay',
    name: 'Singapūras',
    country: 'Singapūras',
    subtitle: 'Marina Bay',
    target: GeoPoint(1.28340, 103.86070),
    tier: PlaceTier.popular,
    bearing: 225,
    zoom: 15.6,
    pitch: 58,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1525625293386-3f8f99389edd?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place sydney = Place(
    id: 'sydney-harbour',
    name: 'Sidnėjus',
    country: 'Australija',
    subtitle: 'Operos rūmai',
    target: GeoPoint(-33.85680, 151.21530),
    tier: PlaceTier.popular,
    bearing: 210,
    zoom: 15.5,
    pitch: 56,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1506973035872-a4ec16b8e8d9?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place santorini = Place(
    id: 'santorini-oia',
    name: 'Santorinis',
    country: 'Graikija',
    subtitle: 'Ojos kaldera',
    target: GeoPoint(36.46180, 25.37530),
    tier: PlaceTier.popular,
    isNature: true,
    bearing: 195,
    zoom: 15.4,
    pitch: 54,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1570077188670-e3a8d69ac5ff?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place nida = Place(
    id: 'nida-parnidis',
    name: 'Nida',
    country: 'Lietuva',
    subtitle: 'Parnidžio kopa',
    target: GeoPoint(55.29430, 20.99120),
    tier: PlaceTier.secret,
    isNature: true,
    bearing: 210,
    zoom: 14.8,
    pitch: 52,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1507525428034-b723cf961d3e?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place fanalForest = Place(
    id: 'madeira-fanal',
    name: 'Fanalio miškas',
    country: 'Portugalija',
    subtitle: 'Madeiros laurų giria',
    target: GeoPoint(32.80870, -17.14190),
    tier: PlaceTier.secret,
    isNature: true,
    bearing: 40,
    zoom: 14.6,
    pitch: 54,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1448375240586-882707db888b?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place reine = Place(
    id: 'lofoten-reine',
    name: 'Reine',
    country: 'Norvegija',
    subtitle: 'Lofotenų fiordai',
    target: GeoPoint(67.93250, 13.08860),
    tier: PlaceTier.secret,
    isNature: true,
    bearing: 315,
    zoom: 14.6,
    pitch: 55,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1506701160839-34cfdecaf53c?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place kyoto = Place(
    id: 'kyoto-gion',
    name: 'Kiotas',
    country: 'Japonija',
    subtitle: 'Giono gatvelės',
    target: GeoPoint(35.00370, 135.77860),
    tier: PlaceTier.secret,
    bearing: 85,
    zoom: 15.8,
    pitch: 56,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1493976040374-85c8e12f0c0e?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place saksun = Place(
    id: 'faroe-saksun',
    name: 'Saksunas',
    country: 'Farerų salos',
    subtitle: 'Lagūna tarp uolų',
    target: GeoPoint(62.24890, -7.17580),
    tier: PlaceTier.secret,
    isNature: true,
    bearing: 280,
    zoom: 14.6,
    pitch: 54,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1504893524553-b855bce32c67?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place wadiRum = Place(
    id: 'jordan-wadi-rum',
    name: 'Vadi Ramas',
    country: 'Jordanija',
    subtitle: 'Mėnulio slėnis',
    target: GeoPoint(29.57650, 35.41940),
    tier: PlaceTier.secret,
    isNature: true,
    bearing: 120,
    zoom: 14.4,
    pitch: 52,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1509316975850-ff9c5deb0cd9?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place elChalten = Place(
    id: 'patagonia-fitz-roy',
    name: 'El Čaltenas',
    country: 'Argentina',
    subtitle: 'Ficrojaus viršūnė',
    target: GeoPoint(-49.33150, -72.88630),
    tier: PlaceTier.secret,
    isNature: true,
    bearing: 300,
    zoom: 14.2,
    pitch: 56,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1464822759023-fed622ff2c3b?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const Place seceda = Place(
    id: 'dolomites-seceda',
    name: 'Sečeda',
    country: 'Italija',
    subtitle: 'Dolomitų viršukalnės',
    target: GeoPoint(46.60010, 11.72440),
    tier: PlaceTier.secret,
    isNature: true,
    bearing: 75,
    zoom: 14.6,
    pitch: 56,
    thumbnailUrl:
        'https://images.unsplash.com/photo-1519681393784-d120267933ba?auto=format&fit=crop&w=160&q=70&fm=webp',
  );

  static const List<Place> all = <Place>[
    vilnius,
    tokyo,
    newYork,
    dubai,
    nida,
    reine,
    paris,
    fanalForest,
    singapore,
    kyoto,
    santorini,
    seceda,
    sydney,
    wadiRum,
    saksun,
    elChalten,
  ];

  static Place? byId(String id) {
    for (final place in all) {
      if (place.id == id) return place;
    }
    return null;
  }
}
