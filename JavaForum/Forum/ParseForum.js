// Runs in WKContentWorld.defaultClient. Never read form values or cookies.
(() => {
    const first = (node, selector) => node?.querySelector(selector);
    const all = (node, selector) => Array.from(node.querySelectorAll(selector));
    const clean = text => (text || '').replace(/\s+/g, ' ').trim();
    const text = node => clean(node?.textContent);
    const date = node => clean(first(node, '[title]')?.title || node?.title || text(node))
        .replace(/^發表於\s*|^发表于\s*/, '');
    const page = { kind: 'unknown', topics: [], posts: [], title: '', next: null };
    const encode = () => JSON.stringify(page);
    if (location.pathname === '/doc/driver-verify' || first(document, 'input[type=password]')) {
        page.kind = 'login';
        return encode();
    }

    function picture(img) {
        if (!img) return null;
        const source = img.getAttribute('zoomfile') || img.getAttribute('file') || img.getAttribute('src');
        if (!source) return null;
        try {
            const url = new URL(source, document.baseURI);
            if (url.protocol === 'http:') url.protocol = 'https:';
            return url.protocol === 'https:' && !url.username && !url.password ? url.href : null;
        } catch { return null; }
    }

    function userID(anchor) {
        if (!anchor?.href) return '';
        try {
            const url = new URL(anchor.href);
            const ids = url.searchParams.getAll('uid');
            return url.origin === location.origin && url.pathname === '/forum/home.php' &&
                url.searchParams.get('mod') === 'space' && ids.length === 1 && /^[1-9]\d*$/.test(ids[0])
                ? ids[0] : '';
        } catch { return ''; }
    }
    function user(name, avatar) {
        const authorID = userID(name);
        const matches = authorID && userID(avatar?.closest('a')) === authorID;
        return {author: text(name), authorID, avatar: matches ? picture(avatar) : null};
    }

    function addTopic(link, fields) {
        if (!link || !text(link)) return;
        const id = new URL(link.href).searchParams.get('tid');
        if (!id) return;
        page.topics.push({ id, url: link.href, title: text(link),
            author: '', date: '', replies: '', pinned: false, images: [], ...fields });
    }

    const list = first(document, '#threadlisttableid');
    const thread = first(document, '#postlist');
    page.next = all(document, '.pg a.nxt[href]').find(a => !a.closest('.cm,.t_f'))?.href || null;
    const query = new URL(location.href).searchParams;
    // Discuz uses #delform for both lists. Match the active tab, not the form ID alone.
    if (location.pathname === '/forum/home.php' && query.get('do') === 'thread') {
        const active = first(document, '#ct .tbmu a.a[href]');
        const table = first(document, '#ct .tl form#delform table');
        if (!table || !userID(active) || userID(active) !== query.get('uid') ||
            new URL(active.href).searchParams.get('type') !== 'thread') return encode();
        for (const row of all(table, ':scope > tbody > tr:not(.th)')) {
            const link = first(row, ':scope > th > a[href*="mod=viewthread"][href*="tid="]');
            addTopic(link, {
                section: text(first(row, ':scope > td > a[href*="mod=forumdisplay"]')),
                replies: text(first(row, ':scope > td.num > a')),
                date: date(first(row, ':scope > td.by > em'))
            });
        }
        if (page.topics.length || first(table, '.emp')) page.kind = 'authorTopics';
        return encode();
    }
    if (location.pathname === '/forum/home.php' && query.get('do') === 'favorite' &&
        first(document, '#favorite_ul, form#delform, #ct .mn .emp')) {
        page.kind = 'favorites';
        for (const row of all(document, '#favorite_ul > li[id^="fav_"]')) {
            const link = first(row, ':scope > a[href*="mod=viewthread"][href*="tid="]');
            addTopic(link, {date: date(link?.nextElementSibling)});
        }
        return encode();
    }

    if (first(document, 'form.searchform #scform_srchtxt')) {
        const results = first(document, '#threadlist.slst');
        page.kind = results || first(document, '.sttl') ? 'results' : 'searchForm';
        for (const row of all(document, '#threadlist.slst > ul > li.pbw')) {
            const author = first(row, 'p span a[href*="mod=space"][href*="uid="]');
            const section = first(row, 'p span a[href*="mod=forumdisplay"]');
            const stamp = all(row, 'p > span').find(node => !first(node, 'a') && /\d{1,4}[-/:]\d/.test(text(node)));
            addTopic(first(row, 'h3 > a[href*="mod=viewthread"][href*="tid="]'), {
                ...user(author), date: date(stamp), section: text(section)
            });
        }
        return encode();
    }

    if (list) {
        page.kind = 'board';
        // Discuz emits the next valid combination in each href. Some actions reset other filters.
        // An active category points back to "all", and its .num span is a changing count.
        function choices(selector, group) {
            return all(document, selector).flatMap(a => {
                const label = a.cloneNode(true);
                first(label, '.num')?.remove();
                const name = text(label);
                if (!name || name.length > 32) return [];
                let url;
                try { url = new URL(a.href); } catch { return []; }
                if (url.origin !== location.origin || url.pathname !== location.pathname ||
                    url.searchParams.get('mod') !== 'forumdisplay' ||
                    url.searchParams.get('fid') !== query.get('fid')) return [];
                const option = url.searchParams;
                let selected = false;
                switch (group) {
                case 'category': selected = a.parentElement.classList.contains('a'); break;
                case 'quick': selected = query.has('filter') && query.get('filter') === option.get('filter'); break;
                case 'order': selected = query.get('orderby') === option.get('orderby'); break;
                case 'time': selected = query.get('dateline') === option.get('dateline'); break;
                case 'special': selected = query.get('specialtype') === option.get('specialtype'); break;
                }
                return [{name, url: url.href, selected}];
            });
        }
        page.boardMenu = {
            category: choices('#thread_types > li > a[href]', 'category'),
            special: choices('#filter_special_menu a[href]', 'special'),
            time: choices('#filter_time_menu a[href]', 'time'),
            order: choices('#filter_orderby_menu a[href]', 'order'),
            quick: choices('#threadlist .tf > .y > a[href]', 'quick'),
            empty: !!first(list, 'th p.emp')
        };
        // Query both kinds of row together to preserve the exact visual order.
        for (const row of all(list, ':scope > tbody:is([id^="stickthread_"],[id^="normalthread_"])')) {
            const link = first(row, '.post_infolist_tit > a[href*="mod=viewthread"][href*="tid="]');
            if (!link) continue;
            const tid = new URL(link.href).searchParams.get('tid');
            const info = first(row, '.post_infolist_other');
            const previews = all(row, '.post_infolist_tit > a[href*="mod=viewthread"] > img[src]')
                .filter(img => new URL(img.parentElement.href).searchParams.get('tid') === tid)
                .map(picture).filter(src => src && !src.includes('/static/'));
            addTopic(link, {
                images: [...new Set(previews)],
                ...user(first(info, '.author a[href*="uid="]') || first(info, '.author'), first(row, '.post_avatar a img')),
                date: date(first(info, '.dateline')),
                replies: text(first(info, '.nums .reply')),
                pinned: row.id.startsWith('stickthread_')
            });
        }
        return encode();
    }
    if (!thread) return encode();
    page.kind = 'thread';
    const header = first(thread, '.nthread_info');
    const subject = first(header, '#thread_subject')?.cloneNode(true);
    first(subject, 'small')?.remove();
    page.title = text(subject);

    // Keep author-supplied formatting, without importing the forum's global fonts or theme.
    const colors = document.createElement('canvas').getContext('2d');
    function color(value) {
        if (!value || !colors || !CSS.supports('color', value)) return;
        colors.fillStyle = value;
        if (/^#[a-f0-9]{6}$/i.test(colors.fillStyle)) return parseInt(colors.fillStyle.slice(1), 16);
    }

    function styleFor(node, inherited) {
        const style = {...inherited};
        const css = node.style;
        if (node.matches('b,strong,h1,h2,h3') || css.fontWeight === 'bold' || +css.fontWeight >= 600) style.bold = true;
        if (node.matches('em,i') || css.fontStyle === 'italic') style.italic = true;
        if (node.matches('u') || css.textDecorationLine.includes('underline')) style.underline = true;
        if (node.matches('s,del,strike') || css.textDecorationLine.includes('line-through')) style.strike = true;
        if (node.matches('pre,code,tt,.blockcode')) style.mono = true;
        const ink = color(css.color || node.getAttribute('color'));
        const fill = color(css.backgroundColor || (node.tagName === 'MARK' ? 'yellow' : null));
        if (ink !== undefined) style.color = ink;
        if (fill !== undefined) style.background = fill;
        const size = node.tagName === 'FONT' && Number(node.getAttribute('size'));
        if (size >= 1 && size <= 7) style.scale = [1, .8, .9, 1, 1.17, 1.34, 1.5, 1.7][size];
        const pixels = css.fontSize.match(/^([\d.]+)(px|pt|em|%)$/);
        if (pixels) style.scale = +pixels[1] / ({px:16, pt:12, em:1, '%':100}[pixels[2]]);
        return style;
    }

    function readBody(body) {
        const blocks = [];
        let runs = [];
        function add(value, style, target) {
            if (!value && !target) return;
            runs.push({text:value, ...style, ...target});
        }
        function flush(quote, alignment) {
            while (runs.length && !runs[0].text.trim() && !runs[0].resource && !runs[0].link) runs.shift();
            while (runs.length && !runs.at(-1).text.trim() && !runs.at(-1).resource && !runs.at(-1).link) runs.pop();
            if (!runs.length) return;
            runs[0].text = runs[0].text.trimStart();
            runs.at(-1).text = runs.at(-1).text.trimEnd();
            blocks.push({runs: inlineResources(runs), quote, alignment});
            runs = [];
        }
        function visit(node, parentStyle = {}, quote = false, alignment = 'left') {
            if (node.nodeType === Node.TEXT_NODE) {
                const value = node.textContent.replace(/\u00a0/g,' ');
                add(parentStyle.mono ? value : value.replace(/[\t\r\n ]+/g, ' '), parentStyle);
                return;
            }
            if (node.nodeType !== Node.ELEMENT_NODE ||
                node.matches('script,style,noscript,iframe,form,button,input,[hidden],.pstatus,.d_none') ||
                node.style.display === 'none') return;
            if (node.tagName === 'BR') { add('\n'); return; }
            if (node.tagName === 'IMG') {
                if (node.src.includes('/static/image/smiley/')) { add(node.alt, parentStyle); return; }
                const image = picture(node);
                if (image) {
                    flush(quote, alignment);
                    blocks.push({image, quote});
                }
                return;
            }
            const style = styleFor(node, parentStyle);
            const target = node.matches('a[href]') && postLink(node.getAttribute('href'), document.baseURI);
            if (target && !first(node, 'img')) {
                const labelStyle = first(node, 'font,b,strong,em,i,span');
                add(text(node), labelStyle ? styleFor(labelStyle, style) : style, target);
                return;
            }
            const separate = node.matches('p,div,li,tr,pre,blockquote,center,h1,h2,h3');
            const align = node.style.textAlign || node.getAttribute('align') || (node.tagName === 'CENTER' ? 'center' : alignment);
            const quoted = quote || node.matches('.quote,blockquote');
            const changed = align !== alignment || quoted !== quote;
            if (changed) flush(quote, alignment);
            else if (separate && runs.length && !runs.at(-1).text.endsWith('\n')) add('\n');
            if (node.tagName === 'LI') {
                const order = node.parentElement.tagName === 'OL';
                add(order ? (Array.from(node.parentElement.children).indexOf(node)+1)+'. ' : '• ', style);
            }
            for (const child of node.childNodes) visit(child, style, quoted, align);
            // An image can be the only label. Keep tap-to-zoom and put the link directly after it.
            if (target) add('', style, target);
            if (changed) flush(quoted, align);
            else if (separate && runs.length && !runs.at(-1).text.endsWith('\n')) add('\n');
        }
        visit(body);
        flush(false, 'left');
        return blocks;
    }

    function readComments(container) {
        if (!container) return [];
        return all(container, ':scope > .pstl').flatMap(row => {
            const author = first(row, '.psta a.xw1') || all(row, '.psta a').find(a => text(a));
            const content = first(row, '.psti')?.cloneNode(true);
            if (!content) return [];
            const stamp = first(content, ':scope > .xg1');
            const time = date(stamp);
            stamp?.remove();
            return [{...user(author, first(row, '.psta a img')), date: time, blocks: readBody(content)}];
        });
    }

    for (const box of all(thread, ':scope > .nthread_postbox[id^="post_"]')) {
        const original = box.classList.contains('nthread_firstpostbox');
        const meta = first(original ? header : box, original ? '.nthread_other .authi' : '.pi .authi');
        const author = first(meta, 'a[href*="mod=space"][href*="uid="]');
        const avatar = original ? first(document, '.viewthread_authorinfo .avatar a.avtm img') :
            first(box, '.favatar .avatar a.avtm img');
        const time = first(meta, original ? ':scope > span[class*="mr"]:not(.y)' : 'em[id^="authorposton"]');
        const body = first(box, 'td.t_f[id^="postmessage_"]');
        const comments = first(box, '.cm[id="comment_' + box.id.slice(5) + '"]');
        page.posts.push({
            id: box.id.slice(5), original,
            ...user(author, avatar),
            date: date(time),
            floor: original ? '1' : text(first(box, '.pi strong a[id^="postnum"] em')),
            blocks: body ? readBody(body) : [],
            comments: readComments(comments), source: location.href,
            moreComments: !!first(comments, '.pg a[href]'),
            canComment: !!first(box, '.pob a[href*="comment"],.pob a[onclick*="comment"]')
        });
    }
    return encode();
})()
