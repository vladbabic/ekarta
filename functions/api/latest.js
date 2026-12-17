// /api/latest → { version, size, minimumSystemVersion } najnovijeg izdanja, za tekst na sajtu.
import { latestRelease } from '../_appcast.js';

export async function onRequestGet() {
  try {
    const { version, size, minimumSystemVersion } = await latestRelease();
    return Response.json({ version, size, minimumSystemVersion }, {
      headers: { 'cache-control': 'public, max-age=300' },
    });
  } catch (err) {
    console.error('latest release lookup failed', err);
    return Response.json({ error: 'appcast unavailable' }, { status: 503 });
  }
}
