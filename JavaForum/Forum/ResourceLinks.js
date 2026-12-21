function parseResource(value) {
    let address = value.replace(/[\u200b\u2060\ufeff]/g, '').trim();
    if (/^magnet:\?(?:[^\s]*&)?xt=urn:(?:btih|btmh|ed2k):[^&\s]+/i.test(address)) {
        return {kind: 'magnet', address};
    }
    if (/^thunder:\/\/[a-z\d+/_=%-]+$/i.test(address)) return {kind: 'thunder', address};
    if (/^ed2k:\/\/\|file\|[^|\r\n]+\|\d+\|.+\|\/$/i.test(address)) return {kind: 'ed2k', address};
    if (!/^https?:\/\//i.test(address)) {
        if (!/^(?:\/\/)?[\w.-]+\//.test(address)) return null;
        address = 'https://' + address.replace(/^\/\//, '');
    }
    let url;
    try { url = new URL(address); } catch { return null; }
    if (url.username || url.password || url.port) return null;
    const host = url.hostname.replace(/^www\./, '');
    const kinds = {
        'pan.baidu.com': 'baidu', 'yun.baidu.com': 'baidu',
        '115.com': 'drive115', '115cdn.com': 'drive115', 'anxia.com': 'drive115',
        'pan.xunlei.com': 'xunlei', 'pan.quark.cn': 'quark',
        'alipan.com': 'ali', 'aliyundrive.com': 'ali'
    };
    const kind = kinds[host];
    if (typeof kind !== 'string' || !/^\/(?:s|share|file)\/[^/]+/i.test(url.pathname)) return null;
    const item = {kind, address};
    for (const [key, value] of [...url.searchParams, ...new URLSearchParams(url.hash.slice(1))]) {
        if (/^(pwd|password|passcode|access_code|code)$/i.test(key) && /^[a-z\d]{3,12}$/i.test(value)) {
            item.code = value;
            break;
        }
    }
    return item;
}

// Only actual web addresses can be passed through to the system browser.
// Download schemes are handled separately by the resource buttons.
function postLink(value, base) {
    const raw = value.replace(/[\u200b\u2060\ufeff]/g, '').trim();
    if (!raw || raw.startsWith('#')) return null;
    const resource = parseResource(raw);
    if (resource) return {resource};
    if (/^(?:magnet:|ed2k:|thunder:)/i.test(raw)) return null;
    try {
        const url = base ? new URL(raw, base) : new URL(/^https?:\/\//i.test(raw) ? raw : 'https://' + raw);
        if (!['https:', 'http:'].includes(url.protocol) || !url.hostname || url.username || url.password) return null;
        return {link: url.href};
    } catch { return null; }
}

// Keep one tappable span per occurrence. Use the actual href even for a shortened caption.
function inlineResources(runs) {
    const pieces = [''];
    const output = [];
    const linkPattern = /ed2k:\/\/\|file\|[^|\r\n\x00]+\|\d+\|[^\s<>\x00]+?\|\/|thunder:\/\/[a-z\d+/_=%-]+|magnet:\?[^\s\x00<>"'，。！；、【】「」（）]+|(?:https?:\/\/|(?<![\w.@/])(?=www\.|(?:[a-z\d-]+\.)+(?:com|net|org|cn|io|casa|me|tv|cc|co|dev|app|xyz|info)(?![\w-])))(?:(?!(?:提取|[访訪][问問]|密)[码碼])[^\s\x00<>"'，。！？；、：【】「」《》（）])+/gi;

    // Scan across adjacent style boundaries. Slice the original styles back onto the
    // surrounding prose, without moving the link past a label or an illustration.
    const pending = [];
    function emit(run, item) {
        if (item || run.link) {
            if (item) run.resource = item;
            pieces.push(item || null, '');
        } else {
            pieces[pieces.length - 1] += run.text;
        }
        output.push(run);
    }
    function flush() {
        if (!pending.length) return;
        const source = pending.map(r => r.text).join('');
        let index = 0, start = 0, cursor = 0;
        function consume(end, keep) {
            while (cursor < end && index < pending.length) {
                const run = pending[index];
                const limit = start + run.text.length;
                if (keep) emit({...run, text: run.text.slice(cursor - start, end - start)});
                cursor = Math.min(end, limit);
                if (cursor === limit) { start = limit; index++; }
            }
        }
        for (const match of source.matchAll(linkPattern)) {
            let raw = match[0].replace(/[.,!;:）\]]+$/, '');
            if (raw.endsWith(')')) {
                const unmatched = raw.split(')').length - raw.split('(').length;
                if (unmatched > 0) raw = raw.slice(0, -Math.min(unmatched, raw.match(/\)+$/)[0].length));
            }
            const link = postLink(raw);
            consume(match.index, true);
            if (link) {
                emit({...pending[index], text: raw, link: link.link}, link.resource);
                consume(match.index + raw.length, false);
            } else {
                consume(match.index + raw.length, true);
            }
        }
        consume(source.length, true);
        pending.length = 0;
    }

    const codePattern = /(?:提取[码碼]|提[码碼]|提取密[码碼]|[访訪][问問][码碼]|存取[码碼]|[领領]取[码碼]|[分共]享[码碼]|(?<![压壓缩縮包])密[码碼]|\bpwd\b|\bpasscode\b)\s*(?:[：:=是为為]\s*)?[【[(（]?([a-z\d]{3,12})(?![a-z\d])/i;
    const codeFrom = text => text.match(codePattern)?.[1];

    function adjacentCode(index) {
        const after = pieces[index + 1].slice(0, 90).split(/\n\s*/);
        const before = pieces[index - 1].slice(-60).split(/\n\s*/);
        const inline = codeFrom(after[0]);
        if (inline) return inline;

        const prefix = index === 1 || before.length > 1 ? codeFrom(before.at(-1)) : null;
        if (prefix) return prefix;

        // A code on the same line as the next link belongs to that link alone.
        const nextHasPrefix = index + 2 < pieces.length && after.length === 2 &&
            pieces[index + 1].length <= 90;
        if (!nextHasPrefix) {
            const following = codeFrom(after.slice(0, 2).join(' '));
            if (following) return following;
        }
        if (index === 1) return codeFrom(before.slice(-2).join(' '));
    }
    for (const span of runs) {
        const {resource: item, ...run} = span;
        if (item || run.link) {
            flush();
            if (item && !item.code && /^https?:/i.test(item.address)) item.code = codeFrom(run.text);
            emit(run, item);
        } else {
            run.text = run.text.replace(/[\u200b\u2060\ufeff]/g, '');
            if (run.text) pending.push(run);
        }
    }
    flush();
    for (let i = 1; i < pieces.length; i += 2) {
        const item = pieces[i];
        if (item && !item.code && /^https?:/i.test(item.address)) item.code = adjacentCode(i);
    }
    return output;
}
