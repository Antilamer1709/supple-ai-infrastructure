// Read-only smoke test against the deployed app. No login or account data required.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { test } from 'node:test';

const base = new URL(process.argv[2]);
const get = (path, headers) =>
  fetch(new URL(path, base), { headers, redirect: 'manual', signal: AbortSignal.timeout(15000) });

const index = await get('/index.html');
assert.equal(index.status, 200);
const etag = index.headers.get('etag');
assert.ok(etag, 'Missing index.html ETag');
const html = await index.text();
assert.match(html, /<app-root[ >]/);

for (const path of ['/', '/callback?state=test', '/main/products', '/main/onboarding/preview/']) {
  test(`Angular refresh at ${path}`, async () => {
    const response = await get(path);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type'), /^text\/html\b/);
    assert.ok((await response.text()) === html, 'Expected the current index.html');
  });
}

test('Missing static assets keep their error status', async () => {
  const response = await get('/missing-cloudfront-test.js');
  assert.equal(response.status, 404);
});

test('Recommendations still require a mobile access token', async () => {
  const response = await get('/api/external/secure/v1/onboarding/recommendations');
  assert.equal(response.status, 401);
  assert.equal(await response.text(), '');
});

for (const conditional of [false, true]) {
  test(`Missing ingredient${conditional ? ' with the Angular ETag' : ''}`, async () => {
    const requestId = randomUUID();
    const headers = { 'X-Request-Id': requestId };
    if (conditional) headers['If-None-Match'] = etag;
    const response = await get('/api/external/open/v1/ingredients/2147483647', headers);
    assert.equal(response.status, 404);
    assert.match(response.headers.get('content-type'), /^application\/problem\+json\b/);
    assert.equal(response.headers.get('x-request-id'), requestId);
    const problem = await response.json();
    assert.equal(problem.status, 404);
    assert.match(problem.detail, /2147483647/);
    assert.equal(problem.requestId, requestId);
  });
}
