// Žvaigždėtas fonas: piešiamas paketais (kelios beginPath/fill grupės vietoje 10k pavienių) ir tik kai matomas
export function initStars(c: HTMLCanvasElement) {
  let drawn = false, pending = false;
  const draw = () => {
    pending = false;
    if (c.style.visibility === 'hidden') return;
    drawn = true;
    const dpr = Math.min(devicePixelRatio, 1.5), w = (c.width = Math.round(innerWidth * dpr)), h = (c.height = Math.round(innerHeight * dpr));
    const g = c.getContext('2d')!;
    let seed = 7; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
    const bg = g.createRadialGradient(w / 2, h / 2, 0, w / 2, h / 2, Math.max(w, h) * 0.75);
    bg.addColorStop(0, '#0b1430'); bg.addColorStop(0.6, '#040814'); bg.addColorStop(1, '#000');
    g.fillStyle = bg; g.fillRect(0, 0, w, h);

    // Paukščių tako juosta: 3 permatomumo grupės vietoje 9000 atskirų fillStyle keitimų
    g.save(); g.translate(w / 2, h / 2); g.rotate(-0.5);
    const band = g.createLinearGradient(0, -h * 0.25, 0, h * 0.25);
    band.addColorStop(0, 'rgba(120,130,200,0)'); band.addColorStop(0.5, 'rgba(140,150,220,0.07)'); band.addColorStop(1, 'rgba(120,130,200,0)');
    g.fillStyle = band; g.fillRect(-w, -h * 0.25, w * 2, h * 0.5);
    const mwBuckets: [number, number][][] = [[], [], []];
    for (let i = 0; i < 6500; i++) {
      const a = rnd();
      mwBuckets[a < 0.34 ? 0 : a < 0.67 ? 1 : 2].push([(rnd() - 0.5) * w * 1.8, (rnd() + rnd() + rnd() + rnd() - 2) * h * 0.09]);
    }
    const sz = dpr * 0.85;
    (['rgba(220,225,255,.09)', 'rgba(220,225,255,.19)', 'rgba(220,225,255,.31)'] as const).forEach((col, bi) => {
      g.fillStyle = col; g.beginPath();
      for (const [x, y] of mwBuckets[bi]) g.rect(x, y, sz, sz);
      g.fill();
    });
    g.restore();

    // Žvaigždės sugrupuotos į 6 (spalva × ryškumas) paketus
    const cols = ['255,255,255', '200,215,255', '255,230,200'];
    const starBuckets: [number, number, number][][] = Array.from({ length: 6 }, () => []);
    const nStars = Math.min(1800, Math.floor((w * h) / 2200));
    for (let i = 0; i < nStars; i++) {
      const bright = rnd() > 0.5 ? 1 : 0;
      const x = rnd() * w, y = rnd() * h, r = rnd() ** 6 * 1.6 * dpr + 0.35;
      starBuckets[(i % 3) * 2 + bright].push([x, y, r]);
    }
    for (let bi = 0; bi < 6; bi++) {
      g.fillStyle = `rgba(${cols[bi >> 1]},${bi & 1 ? 0.85 : 0.52})`;
      g.beginPath();
      for (const [x, y, r] of starBuckets[bi]) { g.moveTo(x + r, y); g.arc(x, y, r, 0, Math.PI * 2); }
      g.fill();
    }
  };
  const schedule = () => {
    if (pending) return;
    pending = true;
    const ric = (window as any).requestIdleCallback;
    if (ric) ric(draw, { timeout: 250 }); else requestAnimationFrame(draw);
  };
  schedule();
  c.addEventListener('show', () => { if (!drawn) schedule(); });
  let to: number | undefined;
  addEventListener('resize', () => { clearTimeout(to); to = window.setTimeout(schedule, 220); });
  return { ensure() { if (!drawn) schedule(); } };
}
