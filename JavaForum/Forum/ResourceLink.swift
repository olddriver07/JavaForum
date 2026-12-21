import Foundation

nonisolated struct ResourceLink: Decodable, Sendable, Equatable {
    enum Kind: String, Decodable {
        case magnet, thunder, ed2k, baidu, drive115, xunlei, quark, ali

        var title: String {
            switch self {
            case .magnet: "磁力链接"
            case .thunder: "迅雷下载"
            case .ed2k: "电驴"
            case .baidu: "百度网盘"
            case .drive115: "115 网盘"
            case .xunlei: "迅雷云盘"
            case .quark: "夸克网盘"
            case .ali: "阿里云盘"
            }
        }
    }

    let kind: Kind
    let address: String
    let code: String?

    func caption(_ label: String) -> String {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let descriptive = !text.isEmpty && !text.contains("://") && !text.lowercased().hasPrefix("magnet:")
            && !address.hasSuffix(text) && text != kind.title
        let detail = descriptive ? text : (displayName ?? text)
        let short = detail.count > 48 && !descriptive ? "\(detail.prefix(24))…\(detail.suffix(12))" : detail
        let prefix = short.isEmpty || short == kind.title ? "" : "\(short) · "
        return "\(prefix)\(kind.title)"
    }

    var copyText: String {
        guard let code else { return address }
        return "\(address)\n提取码：\(code)"
    }

    var displayName: String? {
        switch kind {
        case .magnet:
            return URLComponents(string: address)?.queryItems?.first(where: { $0.name == "dn" })?.value
        case .ed2k:
            let parts = address.components(separatedBy: "|")
            return parts.count > 2 ? parts[2].removingPercentEncoding : nil
        default:
            return nil
        }
    }
}
