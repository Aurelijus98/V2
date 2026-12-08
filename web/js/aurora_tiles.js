// Aurora Globe: building tiles fetched ahead of a flight.
//
// The Overture buildings come from one PMTiles archive read with HTTP range
// requests, which the browser cache does not reliably keep. Tiles around a
// flight's destination are therefore read into memory while the globe is
// still flying, and the pmtiles:// protocol hands them to MapLibre when it
// asks (each once), so buildings stand there on arrival instead of popping
// up afterwards.
(function () {
  'use strict';

  var MAX_TILES = 48;
  var ready = new Map(); // 'pmtiles://…/z/x/y' → Promise<data | null>

  /// MapLibre protocol function around a pmtiles.Protocol instance.
  function wrap(protocol) {
    return function (params, abort) {
      var hit = params.type !== 'json' ? ready.get(params.url) : undefined;
      if (!hit) return protocol.tile(params, abort);
      ready.delete(params.url);
      return hit.then(function (data) {
        return data ? { data: data } : protocol.tile(params, abort);
      }, function () {
        return protocol.tile(params, abort);
      });
    };
  }

  /// Starts reading tile z/x/y of [source] ('pmtiles://https://…').
  function prefetch(protocol, source, z, x, y) {
    var url = source + '/' + z + '/' + x + '/' + y;
    if (ready.has(url)) return;
    var p = Promise.resolve(protocol.tile({ url: url, type: 'arrayBuffer' }, new AbortController()))
      .then(function (res) { return res && res.data && res.data.byteLength ? res.data : null; })
      .catch(function () { return null; });
    ready.set(url, p);
    // Unused after two minutes (the user went elsewhere): let it go.
    setTimeout(function () { if (ready.get(url) === p) ready.delete(url); }, 120000);
    while (ready.size > MAX_TILES) ready.delete(ready.keys().next().value);
  }

  globalThis.AuroraTiles = { wrap: wrap, prefetch: prefetch };
})();
