import Foundation
import WebKit

enum SiteDirectory {
    // Require the permanent address and the matching visible HTTPS links in the same published row.
    static let parser = #"""
    function publishedSites(doc) {
        for (const row of doc.querySelectorAll('div.row')) {
            let confirmed = false;
            const names = new Set();
            for (const label of row.querySelectorAll(':scope > div > strong')) {
                const a = label.nextElementSibling;
                if (!a?.matches('a[href]')) continue;
                const raw = a.getAttribute('href').trim();
                if (!/^https:\/\/www\.[a-z0-9-]+\.[a-z]+\/?$/.test(raw) ||
                    raw.replace(/\/$/,'') !== a.textContent.trim().replace(/\/$/,'')) continue;
                const name = new URL(raw).hostname;
                const title = label.textContent.replace(/[：:\s]/g,'');
                if (title === '永久域名' && name === 'www.javbus.com') confirmed = true;
                if (title === '防屏蔽地址' && name !== 'www.javbus.com') names.add(name);
            }
            if (confirmed && names.size) return Array.from(names).slice(0, 10);
        }
        return [];
    }
    """#

    // The main site requires age verification. Fetch within its own persistent origin.
    // The index is parsed as an inert document without loading ads, images or scripts.
    static func fetch() async throws -> [String] {
        let view = WKWebView()
        defer { view.stopLoading() }
        let html = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'self'">"#
        guard view.loadHTMLString(html, baseURL: ForumSite.primary.root) != nil else { throw ForumError.unavailable }
        for _ in 0..<150 {
            if !view.isLoading && view.url == ForumSite.primary.root { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard !view.isLoading, view.url == ForumSite.primary.root else { throw ForumError.unavailable }
        let script = parser + """

        const response = await fetch(root, {credentials:'same-origin', mode:'same-origin',
            cache:'no-store', redirect:'error', signal:AbortSignal.timeout(10000)});
        if (!response.ok || response.url !== root) return [];
        const doc = new DOMParser().parseFromString(await response.text(), 'text/html');
        return publishedSites(doc);
        """
        let result = try await view.callAsyncJavaScript(script,
            arguments: ["root": ForumSite.primary.root.absoluteString], in: nil, contentWorld: .defaultClient)
        guard let names = result as? [String], !names.isEmpty else { throw ForumError.layout }
        return names
    }
}
