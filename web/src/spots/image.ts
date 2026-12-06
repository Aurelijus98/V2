// Kliento pusės paruošimas: GPS iš EXIF, sumažinimas (greitas įkėlimas mobiliu internetu), miniatiūra, spalva

// Fotografavimo laikas (EXIF DateTimeOriginal + OffsetTimeOriginal, jei yra) → ISO UTC
export async function readTakenAt(file: File): Promise<string | null> {
  try {
    const { parse } = await import('exifr');
    const x = await parse(file, ['DateTimeOriginal', 'OffsetTimeOriginal']);
    const d: Date | undefined = x?.DateTimeOriginal; if (!d || isNaN(+d)) return null;
    // exifr interpretuoja be zonos kaip vietinį naršyklės laiką; jei yra offset – perskaičiuojam tiksliai
    if (x.OffsetTimeOriginal) { const local = new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 19); return new Date(local + x.OffsetTimeOriginal).toISOString(); }
    return d.toISOString();
  } catch { return null; }
}

export async function readGps(file: File): Promise<{ lat: number; lon: number } | null> {
  try { const { gps } = await import('exifr'); const g = await gps(file); return g && Number.isFinite(g.latitude) ? { lat: g.latitude, lon: g.longitude } : null; }
  catch { return null; }
}

async function decode(file: Blob): Promise<ImageBitmap> {
  try { return await createImageBitmap(file, { imageOrientation: 'from-image' } as any); }
  catch { return await createImageBitmap(file); }
}

const toBlob = (c: HTMLCanvasElement, q: number) =>
  new Promise<Blob>((res, rej) => c.toBlob(b => (b ? res(b) : rej(new Error('encode'))), 'image/jpeg', q));

export async function preparePhoto(file: File) {
  const bmp = await decode(file);
  const k = Math.min(1, 2048 / Math.max(bmp.width, bmp.height));
  const w = Math.round(bmp.width * k), h = Math.round(bmp.height * k);
  const c = document.createElement('canvas'); c.width = w; c.height = h;
  c.getContext('2d')!.drawImage(bmp, 0, 0, w, h);
  const t = document.createElement('canvas'); t.width = t.height = 256;
  const s = Math.min(bmp.width, bmp.height), tg = t.getContext('2d')!;
  tg.drawImage(bmp, (bmp.width - s) / 2, (bmp.height - s) / 2, s, s, 0, 0, 256, 256);
  const px = document.createElement('canvas'); px.width = px.height = 1;
  const pg = px.getContext('2d')!; pg.drawImage(t, 0, 0, 1, 1);
  const [r, g, b] = pg.getImageData(0, 0, 1, 1).data;
  bmp.close();
  return { photo: await toBlob(c, 0.86), thumb: await toBlob(t, 0.8), width: w, height: h,
    color: '#' + [r, g, b].map(v => v.toString(16).padStart(2, '0')).join(''), preview: c.toDataURL('image/jpeg', 0.6) };
}
