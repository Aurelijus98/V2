// Kur programėlė jungiasi (nustatoma kompiliuojant: --dart-define=API_BASE=... --dart-define=MAP_URL=...).
//  • API_BASE – mūsų serveris (Fastify API po /api). Tuščias → demo režimas: pavyzdinės vietos, balsai ir komentarai lieka telefone.
//  • MAP_URL – svetainė su 3D gaubliu (MapLibre). Programėlė ją rodo „įterptu“ režimu (?embed=1) ir piešia savo sąsają virš jo.
const apiBase = String.fromEnvironment('API_BASE');
const mapUrl = String.fromEnvironment('MAP_URL', defaultValue: 'https://aurelijus98.github.io/V2/');

/// MAP_URL kaip pilnas adresas (web versijoje gali būti santykinis, pvz. „../“).
Uri get mapBase => Uri.base.resolve(mapUrl.endsWith('/') ? mapUrl : '$mapUrl/');
Uri get apiRoot => Uri.base.resolve(apiBase.endsWith('/') ? apiBase : '$apiBase/');
