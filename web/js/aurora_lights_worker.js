// Aurora city lights, off the main thread.
//
// NASA Black Marble tiles are warm lights on a dark bluish ground. Here the
// ground becomes transparent, each light keeps a warm colour with its
// brightness as alpha, the tile is upsampled 2x with smooth filtering and a
// soft glow is added, so the lights read as a gentle glow instead of hard
// orange squares. All of it runs in this worker: zooming over the lights
// costs the map's thread nothing but the texture upload.
//
//   postMessage({id, url})  ->  {id, image: ImageBitmap} | {id, error}
//   postMessage({cancel: id})
'use strict';

var SIZE = 512;
var controllers = new Map();
var canFilter = (function () {
  try {
    var c = new OffscreenCanvas(1, 1).getContext('2d');
    return c && 'filter' in c;
  } catch (e) { return false; }
})();

function transfer(d) {
  for (var i = 0; i < d.length; i += 4) {
    // The ground is bluish (red under ~35), the lamps warm: red alone tells
    // them apart. Faint sodium-orange for dim lights, warm white cores.
    var r = d[i];
    var a = (r - 30) / 225;
    if (a <= 0) { d[i + 3] = 0; continue; }
    var t = Math.min(1, Math.max(0, (r - 60) / 170));
    d[i] = 255;
    d[i + 1] = 170 + 56 * t;
    d[i + 2] = 90 + 80 * t;
    d[i + 3] = 150 * Math.pow(Math.min(1, a), 1.9);
  }
}

async function render(id, url) {
  var ctrl = new AbortController();
  controllers.set(id, ctrl);
  try {
    var res = await fetch(url, { signal: ctrl.signal });
    if (!res.ok) throw new Error('HTTP ' + res.status);
    var bmp = await createImageBitmap(await res.blob());
    var base = new OffscreenCanvas(SIZE, SIZE);
    var g = base.getContext('2d', { willReadFrequently: true });
    g.imageSmoothingEnabled = true;
    g.imageSmoothingQuality = 'high';
    g.drawImage(bmp, 0, 0, SIZE, SIZE);
    if (bmp.close) bmp.close();
    var img = g.getImageData(0, 0, SIZE, SIZE);
    transfer(img.data);
    g.putImageData(img, 0, 0);

    var out = new OffscreenCanvas(SIZE, SIZE);
    var o = out.getContext('2d');
    if (canFilter) {
      // A wide soft glow under slightly softened cores.
      o.filter = 'blur(5px)';
      o.globalAlpha = 0.85;
      o.drawImage(base, 0, 0);
      o.globalCompositeOperation = 'lighter';
      o.filter = 'blur(1px)';
      o.globalAlpha = 1;
      o.drawImage(base, 0, 0);
    } else {
      o.drawImage(base, 0, 0);
    }
    if (ctrl.signal.aborted) return;
    var image = out.transferToImageBitmap();
    postMessage({ id: id, image: image }, [image]);
  } catch (e) {
    if (!ctrl.signal.aborted) postMessage({ id: id, error: String(e && e.message || e) });
  } finally {
    controllers.delete(id);
  }
}

self.onmessage = function (e) {
  var m = e.data || {};
  if (m.cancel !== undefined) {
    var c = controllers.get(m.cancel);
    if (c) c.abort();
    return;
  }
  render(m.id, m.url);
};
