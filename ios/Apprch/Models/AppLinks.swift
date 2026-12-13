import Foundation

enum AppLinks {
    static let tagHostCandidates = ["apprch.app", "www.apprch.app", "apprch.web.app"]

    static func triggerId(from url: URL) -> String? {
        guard accepts(url) else { return nil }
        if let id = queryTriggerId(from: url) { return id }

        let pathParts = url.pathComponents.filter { $0 != "/" }

        // https://apprch.web.app/t/{id}  and  apprch:///t/{id}
        if pathParts.count >= 2, pathParts[0] == "t", !pathParts[1].isEmpty {
            return pathParts[1]
        }

        // apprch://t/{id} — host is "t", path is /{id}
        if url.scheme?.lowercased() == "apprch",
           url.host?.lowercased() == "t",
           let id = pathParts.first, !id.isEmpty {
            return id
        }

        return nil
    }

    /// https links have to be on a claimed Apprch host. Anything else is a website, and iOS opens Safari.
    private static func accepts(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "apprch" { return true }
        guard url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" else { return false }
        guard let host = url.host?.lowercased() else { return false }
        return tagHostCandidates.contains(host)
    }

    private static func queryTriggerId(from url: URL) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        guard let id = items?.first(where: { $0.name == "id" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }
        return id
    }

    static func tagURL(triggerId: String) -> String {
        webURL(triggerId: triggerId)
    }

    static func webURL(triggerId: String) -> String {
        "https://apprch.web.app/t/\(triggerId)"
    }
}
