import Foundation
import Observation

@Observable
final class ForumRoutes {
    enum Mode: String, Codable, CaseIterable {
        case recommend = "仅推荐"
        case automatic = "自动选择"
        case fixed = "固定当前"
    }

    private struct Preferences: Codable {
        var active = ForumSite.primary.host
        var mode = Mode.recommend
        var approved: [String] = []
        var pending: [String] = []
        var updated: Date?
        var measured: Date?
        var history: [String: [RouteReading]] = [:]
    }

    static let initial = [ForumSite.primary.host, "www.busdmm.casa", "www.cdnbus.casa", "www.buscdn.casa"]
    private static let storageKey = "forum.routes.v1"
    private let storage: UserDefaults?
    private var prefs: Preferences
    private(set) var measuring = false
    private(set) var updating = false
    private(set) var verifying: String?
    private(set) var directoryError = false
    private(set) var preparing = false
    private var launched = false
    private var temporaryHost: String?
    var alternative: String?
    var verificationFailed = false

    init(storage: UserDefaults? = .standard) {
        #if DEBUG
        self.storage = Reader.isPreview && storage === UserDefaults.standard ? nil : storage
        #else
        self.storage = storage
        #endif
        var saved = self.storage?.data(forKey: Self.storageKey).flatMap {
            try? JSONDecoder().decode(Preferences.self, from: $0)
        } ?? Preferences()
        saved.approved = saved.approved.filter { ForumSite(host: $0) != nil }
        if !(Self.initial + saved.approved).contains(saved.active) { saved.active = ForumSite.primary.host }
        prefs = saved
        preparing = saved.mode == .automatic
    }

    var site: ForumSite { ForumSite(host: temporaryHost ?? prefs.active) ?? .primary }
    var pinnedHost: String? { mode == .fixed ? prefs.active : nil }
    var hosts: [String] { Self.initial + prefs.approved }
    var pending: [String] { prefs.pending }
    var updated: Date? { prefs.updated }
    var measured: Date? { prefs.measured }
    var mode: Mode {
        get { prefs.mode }
        set {
            prefs.active = site.host
            temporaryHost = nil
            prefs.mode = newValue
            save()
        }
    }
    var busy: Bool { measuring || verifying != nil }
    var recommended: String? { best(excluding: nil) }
    func history(for host: String) -> [RouteReading] { prefs.history[host] ?? [] }

    private func save() {
        if let data = try? JSONEncoder().encode(prefs) { storage?.set(data, forKey: Self.storageKey) }
    }

    // Prefer a responsive line that also worked on recent launches. Never recommend a failed probe.
    private func best(excluding excluded: String?) -> String? {
        var winner: String?
        var lowest = Double.infinity
        for host in hosts where host != excluded {
            let samples = history(for: host)
            guard let latest = samples.last, latest.usable, let ms = latest.milliseconds else { continue }
            let successful = samples.compactMap(\.milliseconds)
            let average = Double(successful.reduce(0, +)) / Double(successful.count)
            let score = 0.75 * Double(ms) + 0.25 * average + Double(samples.count - successful.count) * 500
            if score < lowest { lowest = score; winner = host }
        }
        return winner
    }

    func select(_ host: String) {
        guard hosts.contains(host) else { return }
        temporaryHost = nil
        prefs.active = host
        alternative = nil
        save()
    }

    func acceptFallback(_ host: String) {
        guard hosts.contains(host) else { return }
        if mode == .fixed {
            temporaryHost = host
            alternative = nil
        } else {
            select(host)
        }
    }

    func launch() async {
        guard !launched else { return }
        launched = true
        await measureAll(atLaunch: true)
        preparing = false
        await updateDirectory()
    }

    func measureAll(atLaunch: Bool = false) async {
        guard !busy else { return }
        measuring = true
        defer { measuring = false }
        var results: [String: RouteReading] = [:]
        let targets = hosts
        await withTaskGroup(of: (String, RouteReading).self) { group in
            for host in targets {
                guard let site = ForumSite(host: host) else { continue }
                group.addTask { (host, await Self.measure(site)) }
            }
            for await (host, result) in group { results[host] = result }
        }
        guard !Task.isCancelled else { return }
        record(results, atLaunch: atLaunch)
    }

    private static func measure(_ site: ForumSite) async -> RouteReading {
        #if DEBUG
        if Reader.isPreview {
            let latencies = [430, 165, 280, 560]
            let ms = initial.firstIndex(of: site.host).map { latencies[$0] } ?? 395
            return .init(page: .verification, milliseconds: ms)
        }
        #endif
        return await RouteProbe(site: site).measure()
    }

    func record(_ results: [String: RouteReading], atLaunch: Bool) {
        for host in hosts {
            guard let reading = results[host] else { continue }
            prefs.history[host] = Array((history(for: host) + [reading]).suffix(5))
        }
        prefs.measured = Date()
        if atLaunch, mode == .automatic, let best = recommended, best != prefs.active,
           let fast = results[best]?.milliseconds {
            // Avoid new login prompts for small timing changes.
            if let current = results[prefs.active]?.milliseconds {
                if current - fast >= max(150, current / 5) { prefs.active = best }
            } else {
                prefs.active = best
            }
        }
        save()
    }

    func connectionFailed(on failedSite: ForumSite) async {
        guard failedSite == site, alternative == nil else { return }
        if !busy { await measureAll() }
        while measuring && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        guard !Task.isCancelled, failedSite == site else { return }
        alternative = best(excluding: failedSite.host)
    }

    func updateDirectory(force: Bool = false) async {
        guard !updating, verifying == nil else { return }
        if !force, let last = updated, Calendar.current.isDateInToday(last) { return }
        updating = true
        defer { updating = false }
        do {
            let names: [String]
            #if DEBUG
            if Reader.isPreview { names = ["www.sample.example"] }
            else { names = try await SiteDirectory.fetch() }
            #else
            names = try await SiteDirectory.fetch()
            #endif
            guard !Task.isCancelled else { return }
            mergePublished(names)
        } catch { directoryError = true }
    }

    func mergePublished(_ names: [String]) {
        let valid = names.filter { $0 != ForumSite.primary.host && ForumSite(host: $0) != nil }
        guard !valid.isEmpty else { directoryError = true; return }
        var seen = Set(hosts)
        // The home page rotates the advertised mirrors. Keep earlier finds between updates.
        prefs.pending = Array((valid + pending).filter { seen.insert($0).inserted }.prefix(12))
        prefs.updated = Date()
        directoryError = false
        save()
    }

    func approve(_ host: String) async {
        guard !busy, !updating, pending.contains(host), !hosts.contains(host),
              let candidate = ForumSite(host: host) else { return }
        verifying = host
        defer { verifying = nil }
        let reading = await Self.measure(candidate)
        guard !Task.isCancelled else { return }
        guard reading.usable else { verificationFailed = true; return }
        prefs.approved.append(host)
        prefs.pending.removeAll { $0 == host }
        prefs.history[host] = [reading]
        save()
    }

    func disable(_ host: String) {
        guard !busy, prefs.approved.contains(host), site.host != host, prefs.active != host else { return }
        prefs.approved.removeAll { $0 == host }
        prefs.history[host] = nil
        prefs.pending.insert(host, at: 0)
        save()
    }
}
