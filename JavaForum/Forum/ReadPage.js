// Inert same-origin requests use the persistent WebKit session. No form fields are exported.
async function readPage(address, identifier, limit) {
    if (new URL(address).origin !== location.origin) return {error: 'origin'};
    const controller = new AbortController();
    const pending = globalThis.forumRequests ??= new Map();
    pending.set(identifier, controller);
    const timer = setTimeout(() => controller.abort(), limit ? 6500 : 20000);
    try {
        const response = await fetch(address, {credentials: 'same-origin', mode: 'same-origin',
            cache: 'no-store', signal: controller.signal});
        const actual = new URL(response.url);
        if (actual.origin !== location.origin) return {error: 'origin'};
        if (actual.pathname === '/doc/driver-verify' || actual.pathname === '/forum/member.php')
            return {error: 'login'};
        if (!response.ok) return {error: response.status >= 500 ? 'network' : 'layout'};
        const max = limit || 8 * 1024 * 1024;
        if (+response.headers.get('content-length') > max) {
            controller.abort();
            return {error:'limit'};
        }
        const reader = response.body.getReader();
        const decoder = new TextDecoder();
        let bytes = 0, html = '';
        while (true) {
            const {done, value} = await reader.read();
            if (done) break;
            bytes += value.byteLength;
            if (bytes > max) {
                controller.abort();
                return {error: 'limit'};
            }
            html += decoder.decode(value, {stream: true});
        }
        html += decoder.decode();
        const doc = new DOMParser().parseFromString(html, 'text/html');
        const base = doc.createElement('base');
        base.href = actual.href;
        doc.head.prepend(base);
        const json = parseDocument(doc, actual);
        if (actual.pathname === '/forum/home.php' && actual.searchParams.get('do') === 'favorite') {
            delete globalThis.forumSavedIDs;
        }
        return {url: actual.href, json, bytes};
    } catch (error) {
        return {error: error.name === 'TypeError' || error.name === 'AbortError' ? 'network' : 'layout'};
    } finally {
        clearTimeout(timer);
        pending.delete(identifier);
    }
}
