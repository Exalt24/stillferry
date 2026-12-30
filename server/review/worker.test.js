import assert from 'node:assert/strict';
import { beforeEach, test } from 'node:test';

import { UPSTREAM, forgetSession, handle } from './public/_worker.js';

const env = { REVIEW_KEY: 'review-key' };
const album = '11111111-1111-4111-8111-111111111111';

beforeEach(forgetSession);

/** A demo server that knows only the newest session, as after its database is restored. */
function demo() {
  const server = { calls: [], logins: 0, valid: null };
  server.reset = () => (server.valid = null);
  server.fetch = async (url, init) => {
    const path = url.slice(UPSTREAM.length);
    if (path === '/api/auth/login') {
      server.valid = `session-${++server.logins}`;
      return Response.json({ accessToken: server.valid }, { status: 201 });
    }
    const headers = new Headers(init.headers);
    if (headers.get('authorization') !== `Bearer ${server.valid}`) return new Response('', { status: 401 });
    server.calls.push({ path, method: init.method, headers, body: init.body });
    if (path === '/api/search/metadata') {
      return Response.json({ assets: { items: [{ id: 'a' }], nextPage: '2' } });
    }
    return Response.json([{ id: album }], { headers: { 'set-cookie': 'x=1' } });
  };
  return server;
}

function call(server, method, path, { key = 'review-key', body, headers = {} } = {}) {
  const request = new Request(`https://review.example${path}`, {
    method,
    headers: { 'x-api-key': key, ...headers },
    body,
    duplex: 'half',
  });
  return handle(request, env, server.fetch);
}

test('a wrong or missing key reaches nothing', async () => {
  const server = demo();
  assert.equal((await call(server, 'GET', '/api/albums', { key: 'other' })).status, 401);
  const unset = await handle(new Request('https://review.example/api/albums'), {}, server.fetch);
  assert.equal(unset.status, 401);
  assert.equal(server.logins, 0);
});

test('reads are forwarded with a session and never with the review key or a cookie back', async () => {
  const server = demo();
  const answer = await call(server, 'GET', '/api/albums?isOwned=true', { headers: { range: 'bytes=5-' } });
  assert.equal(answer.status, 200);
  assert.equal(answer.headers.get('set-cookie'), null);
  assert.equal(server.calls[0].path, '/api/albums?isOwned=true');
  assert.equal(server.calls[0].headers.get('x-api-key'), null);
  assert.equal(server.calls[0].headers.get('range'), 'bytes=5-');
});

test('signs in again after the demo forgets the session', async () => {
  const server = demo();
  await call(server, 'GET', '/api/albums');
  server.reset();
  assert.equal((await call(server, 'GET', `/api/albums/${album}`)).status, 200);
  assert.equal(server.logins, 2);
});

test('nothing that changes the demo is forwarded', async () => {
  const server = demo();
  for (const [method, path] of [
    ['DELETE', `/api/albums/${album}`],
    ['PUT', `/api/albums/${album}`],
    ['POST', '/api/albums'],
    ['POST', '/api/api-keys'],
    ['GET', '/api/admin/users'],
    ['POST', '/api/uploads'],
  ]) {
    assert.equal((await call(server, method, path)).status, 404, `${method} ${path}`);
  }
  assert.equal(server.calls.length, 0);
});

test('the key check says the key may do what the app needs', async () => {
  const answer = await call(demo(), 'GET', '/api/api-keys/me');
  assert.deepEqual((await answer.json()).permissions, ['all']);
});

test('the whole library is one page, a filtered search is left as it is', async () => {
  const server = demo();
  const all = await call(server, 'POST', '/api/search/metadata', { body: '{"page":1,"size":1000,"withExif":false}' });
  assert.equal((await all.json()).assets.nextPage, null);
  const one = await call(server, 'POST', '/api/search/metadata', { body: `{"page":1,"albumIds":["${album}"]}` });
  assert.equal((await one.json()).assets.nextPage, '2');
  assert.equal((await call(server, 'POST', '/api/search/metadata', { body: 'no' })).status, 400);
});

test('backup is accepted and nothing reaches the demo', async () => {
  const server = demo();
  const check = await call(server, 'POST', '/api/assets/bulk-upload-check', {
    body: '{"assets":[{"id":"7","checksum":"ab"}]}',
  });
  assert.deepEqual(await check.json(), { results: [{ id: '7', action: 'accept' }] });
  const upload = await call(server, 'POST', '/api/assets', { body: 'photo bytes' });
  assert.equal(upload.status, 201);
  assert.equal((await upload.json()).status, 'created');
  assert.equal(server.calls.length, 0);
});

/** The database calls the server makes, held in a map. */
function database() {
  const rows = new Map();
  const statement = (sql, values = []) => ({
    bind: (...next) => statement(sql, next),
    all: async () => ({ results: values.filter((v) => rows.has(v)).map((v) => ({ checksum: v, id: rows.get(v).id })) }),
    run: () => {
      if (sql.startsWith('DELETE')) for (const [k, row] of rows) if (row.at < values[0]) rows.delete(k);
      if (sql.startsWith('INSERT')) rows.set(values[0], { id: values[1], at: values[2] });
    },
  });
  return { rows, prepare: (sql) => statement(sql), batch: async (all) => all.forEach((s) => s.run()) };
}

test('a file that was sent is reported as held from then on, past the query limit too', async () => {
  const db = database();
  const post = (path, body, headers = {}) => handle(
    new Request(`https://review.example/api${path}`, { method: 'POST', headers: { 'x-api-key': 'review-key', ...headers }, body }),
    { ...env, DB: db },
  );
  const checksum = 'a'.repeat(40);
  const upload = await post('/assets', 'photo bytes', { 'x-immich-checksum': checksum });
  const { id } = await upload.json();
  const assets = Array.from({ length: 250 }, (_, i) => ({ id: `${i}`, checksum: i.toString(16).padStart(40, '0') }));
  assets[240].checksum = checksum;
  const { results } = await (await post('/assets/bulk-upload-check', JSON.stringify({ assets }))).json();
  assert.deepEqual(results[240], { id: '240', action: 'reject', reason: 'duplicate', assetId: id, isTrashed: false });
  assert.equal(results.filter((r) => r.action === 'accept').length, 249);
  await post('/assets', 'x', { 'x-immich-checksum': 'not a checksum' });
  assert.equal(db.rows.size, 1);
});

test('a demo that is down is a server error the app retries, not a refused key', async () => {
  const server = { fetch: async () => new Response('', { status: 503 }) };
  assert.equal((await call(server, 'GET', '/api/albums')).status, 502);
});
