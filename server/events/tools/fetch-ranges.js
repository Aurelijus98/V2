'use strict';
// Builds data/dc-ranges.txt ("<cidr> <provider>" per line) from the providers'
// own published lists. Run by deploy.sh; the file is not committed.
const fs = require('fs');
const path = require('path');

const get = async (url) => {
  const r = await fetch(url, { headers: { 'User-Agent': 'v2-events-range-fetch' } });
  if (!r.ok) throw new Error(`${url}: ${r.status}`);
  return r;
};
const lines = [];
const add = (cidr, provider) => cidr && lines.push(`${cidr} ${provider}`);

async function tryStep(name, fn) {
  try { await fn(); } catch (e) { console.error(`range source ${name} skipped: ${e.message}`); }
}

(async () => {
  await tryStep('aws', async () => {
    const j = await (await get('https://ip-ranges.amazonaws.com/ip-ranges.json')).json();
    j.prefixes.forEach((p) => add(p.ip_prefix, 'aws'));
    j.ipv6_prefixes.forEach((p) => add(p.ipv6_prefix, 'aws'));
  });
  await tryStep('gcp', async () => {
    const j = await (await get('https://www.gstatic.com/ipranges/cloud.json')).json();
    j.prefixes.forEach((p) => add(p.ipv4Prefix || p.ipv6Prefix, 'gcp'));
  });
  await tryStep('azure', async () => {
    const page = await (await get('https://www.microsoft.com/en-us/download/details.aspx?id=56519')).text();
    const m = page.match(/https:\/\/download\.microsoft\.com\/download\/[^"]*ServiceTags_Public[^"]*\.json/);
    if (!m) throw new Error('download link not found');
    const j = await (await get(m[0])).json();
    const tag = j.values.find((v) => v.name === 'AzureCloud');
    (tag ? tag.properties.addressPrefixes : []).forEach((p) => add(p, 'azure'));
  });
  const asns = { 24940: 'hetzner', 14061: 'digitalocean', 16276: 'ovh', 63949: 'linode', 20473: 'vultr' };
  for (const [asn, name] of Object.entries(asns)) {
    await tryStep(name, async () => {
      const j = await (await get(`https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS${asn}`)).json();
      j.data.prefixes.forEach((p) => add(p.prefix, name));
    });
  }
  const out = path.join(__dirname, '..', 'data', 'dc-ranges.txt');
  fs.writeFileSync(out, lines.join('\n') + '\n');
  console.log(`wrote ${lines.length} ranges`);
})();
