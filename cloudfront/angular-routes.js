// Viewer request on the frontend behavior only. CloudFront keeps the query string separate.
function handler(event) {
    var request = event.request;
    var uri = request.uri;
    var read = request.method === 'GET' || request.method === 'HEAD';

    // Leave files and reserved paths alone, including missing assets.
    if (read && !uri.includes('.') && !/^\/(api|assets|media)(\/|$)/.test(uri)) {
        request.uri = '/index.html';
    }
    return request;
}
