import WebKit

extension Rules {
    var fallback: String { options.hideDirect ? feedPath : "/direct/inbox/" }

    func shareURL(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", ["www.instagram.com", "instagram.com"].contains(url.host),
              url.user == nil, url.password == nil, url.port == nil,
              let first = url.pathComponents.dropFirst().first?.lowercased() else { return nil }
        if ["reel", "reels", "p", "stories", "tv"].contains(first), url.pathComponents.count >= 3 {
            return cleaned(url)
        }
        guard url.pathComponents.count == 2,
              !["direct", "accounts", "login", "auth", "challenge", "create", "oauth", "privacy", "two_factor",
                "signup", "onetap", "emails", "session", "explore", "settings", "password", "web"].contains(first),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    func cleaned(_ url: URL) -> URL {
        guard options.cleanLinks, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if parts.host == "l.instagram.com", let link = parts.queryItems?.first(where: { $0.name == "u" })?.value,
           let target = URLComponents(string: link), target.scheme == "https", target.host != nil,
           target.user == nil, target.password == nil {
            parts = target
        }
        let query = parts.percentEncodedQuery?.split(separator: "&").filter {
            let name = String($0.prefix(while: { $0 != "=" })).removingPercentEncoding?.lowercased() ?? ""
            return !name.hasPrefix("utm_") && !["igsh", "igshid", "ig_rid", "fbclid", "source_ve_path"].contains(name)
        }.joined(separator: "&")
        parts.percentEncodedQuery = query == "" ? nil : query
        return parts.url ?? url
    }

    // Only block dedicated endpoints. General GraphQL and messaging connections
    // also carry unrelated actions and must keep working.
    var requestFilters: [String] {
        let domain = #"^https://([a-z0-9-]+\.)*instagram\.com/"#
        var paths: [String] = []
        if hideAds {
            paths += ["stories", "stories/tray", "feed/timeline", "feed/reels_tray", "feed/saved",
                      "clips", "clips/home", "clips/stream"].map { "api/v1/" + $0 + "/ads" }
        }
        if options.hideSeen { paths += ["stories/reel/seen", "api/v1/stories/reel/seen", "api/v1/stories/update_seen"] }
        let direct = "api/v1/direct_v2/threads/([^/]+/)?"
        if options.hideRead { paths += ["seen", "mark_read", "mark_seen"].map { direct + "(items/[^/]+/)?" + $0 } }
        if options.hideTyping { paths += ["typing", "indicate_activity", "typing_indicator"].map { direct + $0 } }
        return paths.flatMap { [domain + $0 + "[/?]", domain + $0 + "$"] }
    }

    @MainActor
    func blockers() async throws -> WKContentRuleList? {
        let filters = requestFilters
        guard !filters.isEmpty else { return nil }
        let rules = filters.map { ["trigger": ["url-filter": $0], "action": ["type": "block"]] }
        let json = String(decoding: try JSONEncoder().encode(rules), as: UTF8.self)
        let id = [hideAds, options.hideRead, options.hideTyping, options.hideSeen].map { $0 ? "1" : "0" }.joined()
        return try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "focusgram.v1." + id, encodedContentRuleList: json)
    }
}
