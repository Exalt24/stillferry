// The server a Google Play reviewer signs in to. It speaks just the part of Immich's interface that
// Stillferry calls, and forwards reads to Immich's public demo. A key made on the demo does not last: the
// demo restores its database every few hours. So this holds its own review key and signs in to the demo by
// itself, again whenever the demo forgets the session. A backed up photo is read and thrown away; only its
// checksum is remembered, so the app goes on showing it as backed up. Without that the next look at the
// server calls every sent file deleted.

export const UPSTREAM = 'https://demo.immich.app';
// Printed on the demo's own login page.
const DEMO_LOGIN = { email: 'demo@immich.app', password: 'demo' };

const READS = [
  /^\/server\/(about|version|ping)$/,
  /^\/users\/me$/,
  /^\/albums(\/[0-9a-f-]{36})?$/,
  /^\/people(\/[0-9a-f-]{36})?$/,
  /^\/assets\/[0-9a-f-]{36}\/(thumbnail|original)$/,
];
// A search with only these fields asks for the whole library.
const LISTING_FIELDS = new Set(['page', 'cursor', 'size', 'withExif']);
const FORWARDED = ['accept', 'content-type', 'range', 'if-range', 'if-none-match', 'user-agent'];

let session = null;

export function forgetSession() {
  session = null;
}

async function signIn(fetcher) {
  const answer = await fetcher(`${UPSTREAM}/api/auth/login`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(DEMO_LOGIN),
  });
  if (!answer.ok) throw new Error(`demo sign in answered ${answer.status}`);
  return (await answer.json()).accessToken;
}

function token(fetcher) {
  session ??= signIn(fetcher).catch((error) => {
    session = null;
    throw error;
  });
  return session;
}

async function forward(fetcher, request, url, body) {
  const headers = new Headers();
  for (const name of FORWARDED) {
    const value = request.headers.get(name);
    if (value) headers.set(name, value);
  }
  const send = async () => {
    headers.set('authorization', `Bearer ${await token(fetcher)}`);
    return fetcher(`${UPSTREAM}${url.pathname}${url.search}`, {
      method: request.method,
      headers,
      body,
      redirect: 'manual',
    });
  };
  let answer = await send();
  if (answer.status === 401) {
    session = null;
    answer = await send();
  }
  const out = new Headers(answer.headers);
  out.delete('set-cookie');
  return new Response(answer.body, { status: answer.status, headers: out });
}

const json = (value, status = 200) => Response.json(value, { status });

const KEPT_MS = 30 * 24 * 60 * 60 * 1000;
// The most values one database query takes.
const PER_QUERY = 100;

/** The ids given to the files already sent, by checksum. */
async function sent(db, checksums) {
  const found = new Map();
  for (let i = 0; db && i < checksums.length; i += PER_QUERY) {
    const slice = checksums.slice(i, i + PER_QUERY);
    const marks = slice.map(() => '?').join(',');
    const { results } = await db.prepare(`SELECT checksum, id FROM uploads WHERE checksum IN (${marks})`).bind(...slice).all();
    for (const row of results) found.set(row.checksum, row.id);
  }
  return found;
}

async function remember(db, checksum, id, now = Date.now()) {
  if (!db || !/^[0-9a-f]{40}$/.test(checksum ?? '')) return;
  await db.batch([
    db.prepare('DELETE FROM uploads WHERE at < ?').bind(now - KEPT_MS),
    db.prepare('INSERT OR REPLACE INTO uploads (checksum, id, at) VALUES (?, ?, ?)').bind(checksum, id, now),
  ]);
}

export async function handle(request, env, fetcher = (url, init) => fetch(url, init)) {
  const url = new URL(request.url);
  if (!url.pathname.startsWith('/api/')) {
    return new Response('Stillferry review server. It answers the Stillferry app only.\n', {
      headers: { 'content-type': 'text/plain; charset=utf-8' },
    });
  }
  if (!env.REVIEW_KEY || request.headers.get('x-api-key') !== env.REVIEW_KEY) {
    // COPY-OK: Immich's own wording for a refused key, sent to a program and never drawn
    return json({ message: 'Invalid API key' }, 401);
  }
  const path = url.pathname.slice('/api'.length);
  const method = request.method;
  try {
    if ((method === 'GET' || method === 'HEAD') && READS.some((r) => r.test(path))) {
      return await forward(fetcher, request, url);
    }
    if (method === 'GET' && path === '/api-keys/me') {
      return json({ id: '00000000-0000-4000-8000-000000000000', name: 'Play review', permissions: ['all'] });
    }
    if (method === 'POST' && path === '/search/metadata') {
      const text = await request.text();
      const wanted = JSON.parse(text);
      const answer = await forward(fetcher, request, url, text);
      if (!answer.ok || !Object.keys(wanted).every((k) => LISTING_FIELDS.has(k))) return answer;
      // The demo holds tens of thousands of files. One page is enough to try backup against.
      const found = await answer.json();
      found.assets.nextPage = null;
      found.assets.nextCursor = null;
      return json(found);
    }
    if (method === 'POST' && path === '/assets/bulk-upload-check') {
      const { assets } = await request.json();
      const held = await sent(env.DB, assets.map((a) => a.checksum));
      const results = assets.map((a) => {
        const assetId = held.get(a.checksum);
        if (!assetId) return { id: a.id, action: 'accept' };
        return { id: a.id, action: 'reject', reason: 'duplicate', assetId, isTrashed: false };
      });
      return json({ results });
    }
    if (method === 'POST' && path === '/assets') {
      await request.body?.pipeTo(new WritableStream());
      const id = crypto.randomUUID();
      await remember(env.DB, request.headers.get('x-immich-checksum'), id);
      return json({ id, status: 'created' }, 201);
    }
    return json({ message: 'Not on the review server' }, 404);
  } catch (error) {
    if (error instanceof SyntaxError) return json({ message: 'Bad request' }, 400);
    return json({ message: 'The demo server did not answer. Try again in a few minutes.' }, 502);
  }
}

export default {
  fetch: (request, env) => handle(request, env),
};
