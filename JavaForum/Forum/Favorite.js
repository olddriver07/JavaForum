// Runs inside an authenticated forum tab. Neither form data nor action URLs leave WebKit.
async function favoriteAction(operation, tid, favoritesURL, threadURL) {
    const root = new URL(favoritesURL);
    const urlFor = (a, base) => new URL(a.getAttribute('href') || a.getAttribute('action'), base);
    const home = url => url.origin === root.origin && url.pathname === root.pathname &&
        !url.username && !url.password;
    const param = (url, key) => url.searchParams.getAll(key).length === 1 ? url.searchParams.get(key) : null;
    const control = url => home(url) && param(url, 'mod') === 'spacecp' && param(url, 'ac') === 'favorite';
    const topic = url => url.origin === root.origin && url.pathname === '/forum/forum.php' &&
        param(url, 'mod') === 'viewthread' && param(url, 'tid') === tid;

    async function request(url, form) {
        const init = {credentials: 'same-origin', mode: 'same-origin', cache: 'no-store',
                      signal: AbortSignal.timeout(15000)};
        if (form) {
            init.method = 'POST';
            init.body = new URLSearchParams(form);
        }
        const res = await fetch(url.href, init);
        if (!res.ok) throw Error('unavailable');
        const doc = new DOMParser().parseFromString(await res.text(), 'text/html');
        const path = new URL(res.url).pathname;
        if (doc.querySelector('input[type=password]') || path === '/doc/driver-verify' ||
            path === '/forum/member.php') throw Error('login');
        return doc;
    }

    const memo = new Set();
    let complete = false;
    async function findBookmark() {
        let url = root;
        while (url) {
            const doc = await request(url);
            if (!doc.querySelector('#favorite_ul, form#delform, #ct .mn .emp')) throw Error('layout');
            for (const row of doc.querySelectorAll('#favorite_ul > li[id^="fav_"]')) {
                const a = row.querySelector(':scope > a[href*="mod=viewthread"][href*="tid="]');
                if (!a) continue;
                const target = urlFor(a, url);
                if (operation === 'status' && target.origin === root.origin &&
                    target.pathname === '/forum/forum.php' && param(target, 'mod') === 'viewthread') {
                    const id = param(target, 'tid');
                    if (/^\d+$/.test(id)) memo.add(id);
                }
                if (topic(target)) return {row, url};
            }
            const link = doc.querySelector('.pg a.nxt[href]');
            if (!link) { complete = true; return null; }
            const next = urlFor(link, url);
            if (!home(next) || param(next,'mod') !== 'space' || param(next,'do') !== 'favorite' ||
                param(next,'view') !== 'me' || Number(param(next,'page')) !== Number(param(url,'page') || 1) + 1) {
                throw Error('layout');
            }
            url = next;
        }
    }

    async function add() {
        const source = new URL(threadURL);
        if (!topic(source)) throw Error('layout');
        let a = document.querySelector('#postlist #p_btn a#k_favorite[href]');
        if (!a) a = (await request(source)).querySelector('#postlist #p_btn a#k_favorite[href]');
        if (!a) throw Error('layout');
        const url = urlFor(a, source);
        if (!control(url) || param(url, 'type') !== 'thread' || param(url, 'id') !== tid ||
            url.searchParams.has('op')) throw Error('layout');
        const doc = await request(url);
        // Some pages return the site's confirmation form, others finish on the first request.
        for (const form of doc.querySelectorAll('form[method="post" i][action]')) {
            const action = urlFor(form, url);
            if (!control(action) || action.searchParams.has('op')) continue;
            const submit = form.querySelector('button[type=submit],input[type=submit],button:not([type])');
            const data = submit ? new FormData(form, submit) : new FormData(form);
            if ((param(action,'id') || data.get('id')) !== tid ||
                (param(action,'type') || data.get('type')) !== 'thread') throw Error('layout');
            await request(action, data);
            break;
        }
    }

    async function remove(match) {
        const {row, url} = match;
        const form = row.closest('form#delform');
        const link = row.querySelector(':scope > a[id^="a_delete_"]');
        const box = row.querySelector('input[type=checkbox][name="favorite[]"]');
        const submit = form?.querySelector('button[name=delsubmit]');
        if (!link || !box || !submit || form.method !== 'post') throw Error('layout');
        const action = urlFor(form, url);
        const single = urlFor(link, url);
        if (![action,single].every(u => control(u) && param(u,'op') === 'delete') ||
            !/^\d+$/.test(box.value) || row.id !== 'fav_' + box.value ||
            param(single,'favid') !== box.value) throw Error('layout');
        // Never include any other selected row or the select-all field.
        const data = new FormData(form, submit);
        data.delete('chkall');
        data.set(box.name, box.value);
        if (data.getAll(box.name).length !== 1) throw Error('layout');
        await request(action, data);
    }

    try {
        const shell = document.body?.id === 'javaforum-reader';
        if (location.origin !== root.origin || !topic(new URL(threadURL)) ||
            (!shell && !topic(new URL(location.href)))) return 'layout';
        // Memoize IDs only inside the isolated document. Mutations always re-read the site.
        if (operation === 'status') {
            const previous = globalThis.forumSavedIDs;
            if (previous && Date.now() - previous.time < 60000) {
                if (previous.ids.has(tid)) return 'saved';
                if (previous.complete) return 'absent';
            }
        } else {
            delete globalThis.forumSavedIDs;
        }
        if (operation === 'add') await add();
        if (operation === 'remove') {
            const match = await findBookmark();
            if (match) await remove(match);
        }
        const saved = !!(await findBookmark());
        if (operation === 'status') globalThis.forumSavedIDs = {ids: memo, complete, time: Date.now()};
        if ((operation === 'add' && !saved) || (operation === 'remove' && saved)) return 'unconfirmed';
        return saved ? 'saved' : 'absent';
    } catch (error) {
        return ['login','layout'].includes(error.message) ? error.message : 'unavailable';
    }
}
