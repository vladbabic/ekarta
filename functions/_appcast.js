// Čita Sparkle appcast (isti fid koji koristi aplikacija) i vraća najnovije izdanje.
// Sajt tako nikad ne pokazuje staru verziju: release.sh objavi appcast, sajt ga pročita.

export const FEED_URL = 'https://pub-be0b55b9e6cd4d4fb4eae595e19438dd.r2.dev/ekarta/macos/appcast.xml';
const CACHE_SECONDS = 300;

const tag = (xml, name) => xml.match(new RegExp(`<${name}>([^<]*)</${name}>`))?.[1]?.trim() ?? null;
const attr = (xml, name) => xml.match(new RegExp(`${name}="([^"]*)"`))?.[1] ?? null;

/** "1.0.10" > "1.0.9" — poredi brojeve, ne tekst. */
function compareVersions(a, b) {
  const pa = a.split('.').map(Number);
  const pb = b.split('.').map(Number);
  for (let i = 0; i < Math.max(pa.length, pb.length); i++) {
    const d = (pa[i] ?? 0) - (pb[i] ?? 0);
    if (d !== 0) return d;
  }
  return 0;
}

export function parseLatest(xml) {
  const items = [...xml.matchAll(/<item>([\s\S]*?)<\/item>/g)].map(([, item]) => {
    const enclosure = item.match(/<enclosure\b[^>]*>/)?.[0] ?? '';
    return {
      version: tag(item, 'sparkle:shortVersionString') ?? tag(item, 'sparkle:version'),
      url: attr(enclosure, 'url'),
      size: Number(attr(enclosure, 'length')) || null,
      minimumSystemVersion: tag(item, 'sparkle:minimumSystemVersion'),
      published: tag(item, 'pubDate'),
    };
  }).filter((r) => r.version && r.url?.startsWith('https://'));
  if (items.length === 0) throw new Error('appcast has no usable items');
  return items.sort((a, b) => compareVersions(b.version, a.version))[0];
}

export async function latestRelease() {
  const res = await fetch(FEED_URL, { cf: { cacheTtl: CACHE_SECONDS, cacheEverything: true } });
  if (!res.ok) throw new Error(`appcast fetch failed: ${res.status}`);
  return parseLatest(await res.text());
}
