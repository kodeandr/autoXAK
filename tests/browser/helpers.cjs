// Shared helpers for the browser regressions.
const zlib = require('node:zlib');

// The finish path compresses the session upload, so a route interceptor can no
// longer assume the body is JSON text. Decode by the request's own header.
function requestJSON(request) {
    const raw = request.postDataBuffer();
    if (!raw) return null;
    const encoding = (request.headers()['content-encoding'] || '').toLowerCase();
    const text = encoding === 'gzip' ? zlib.gunzipSync(raw).toString('utf8') : raw.toString('utf8');
    return JSON.parse(text);
}

module.exports = {requestJSON};
