# App and API routing

The back office and API share one CloudFront hostname. This keeps relative `/api` URLs,
avoids cross-origin browser requests and preserves the mobile client's API address.
CloudFront selects a behavior by path before running any associated viewer-request function.

| Request | Origin and response |
| --- | --- |
| `/api/*`, including Swagger | Beanstalk, with caching disabled. Viewer headers except `Host`, cookies and query parameters reach the backend. API errors keep their original status and body. |
| `/` and Angular routes, including `/callback` and `/main/onboarding/preview` | The frontend function requests `/index.html` from the private S3 bucket. The browser keeps the requested URL, including the sign-in query string. |
| Static assets | CloudFront uses the original S3 key. Missing files return 404. |

## Why routing happens before cache lookup

CloudFront custom error responses affect both origins. Mapping 404 to `/index.html` would
turn a missing API resource into a successful HTML response even with API caching disabled.
Revalidating that response with the page's ETag could return 304 and reuse the HTML.
The distribution therefore has no custom error responses.

Only the default S3 behavior runs the [Angular router](../cloudfront/angular-routes.js).
It runs before cache lookup, including on asset requests and cache hits. Requests under
`/api/*` and requests to the separate media distribution never invoke it.

The function rewrites GET and HEAD paths without a dot to `/index.html`, reserving
`/api`, `/assets`, `/media` and their descendants. This lets Angular handle deep links,
trailing slashes and its wildcard redirect from one cached entry point. The function
leaves file paths and OPTIONS requests unchanged. The frontend bucket grants the app
distribution `s3:ListBucket` so missing objects return 404.
