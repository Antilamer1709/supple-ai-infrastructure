import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

// Run the same standalone handler that Terraform publishes, without a module wrapper.
const code = readFileSync(new URL('../cloudfront/angular-routes.js', import.meta.url), 'utf8');
const handler = runInNewContext(code + '\nhandler');

for (const uri of ['/', '/main/products', '/main/onboarding/preview/', '/main/users/42', '/unknown']) {
  test(`Angular handles ${uri} on GET and HEAD`, () => {
    for (const method of ['GET', 'HEAD']) {
      const request = { method, uri };
      assert.deepEqual(handler({ request }), { method, uri: '/index.html' });
    }
  });
}

test('the sign-in callback preserves the original query and headers', () => {
  const request = {
    method: 'GET',
    uri: '/callback',
    querystring: { code: { value: 'code.example' }, state: { value: 'state' } },
    headers: { host: { value: 'app.example.org' } },
  };
  const expected = structuredClone(request);
  expected.uri = '/index.html';
  assert.deepEqual(handler({ request }), expected);
});

for (const uri of [
  '/index.html', '/main-ABC123.js', '/missing.css', '/logo.png', '/media/font.woff2',
  '/assets/icon', '/media/missing', '/.well-known/example', '/api', '/api/swagger-ui.html',
  '/api/external/secure/v1/onboarding/recommendations', '/api/external/open/v1/ingredients/2147483647',
]) {
  test(`leave ${uri} alone`, () => {
    assert.deepEqual(handler({ request: { method: 'GET', uri } }), { method: 'GET', uri });
  });
}

test('leave non-page methods alone', () => {
  for (const method of ['OPTIONS', 'POST']) {
    const uri = '/main/products';
    assert.deepEqual(handler({ request: { method, uri } }), { method, uri });
  }
});
