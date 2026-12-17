// /download → 302 na DMG najnovije verzije iz appcast-a.
import { latestRelease } from './_appcast.js';

export async function onRequestGet() {
  try {
    const { url } = await latestRelease();
    return Response.redirect(url, 302);
  } catch (err) {
    console.error('download redirect failed', err);
    return new Response('Preuzimanje trenutno nije dostupno. Pokušaj ponovo za minut.', {
      status: 503,
      headers: { 'content-type': 'text/plain; charset=utf-8', 'retry-after': '60' },
    });
  }
}
