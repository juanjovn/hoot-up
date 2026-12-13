import Foundation

/// A download catalog can be ahead of an individual Chrome rollout. Ask for
/// live stable releases, without sending the local version or a device ID.
enum ChromeReleases {
    static let bundleID = "com.google.Chrome"
    #if arch(arm64)
    static let platform = "mac_arm64"
    #else
    static let platform = "mac"
    #endif
    private static let channel = "chrome/platforms/\(platform)/channels/stable/versions/"
    static let endpoint = URL(string: "https://versionhistory.googleapis.com/v1/\(channel)all/releases?filter=endtime%3Dnone&order_by=version%20desc&page_size=100")!

    private struct Response: Decodable {
        let releases: [Row]
        let nextPageToken: String?
    }

    private struct Row: Decodable {
        struct Interval: Decodable {
            let startTime: String
            let endTime: String?
        }
        let name: String
        let version: String
        let fraction: Double
        let fractionGroup: String?
        let serving: Interval
        let pinnable: Bool?
    }

    static func check(_ data: Data, app: LocalApp) throws -> Status {
        guard app.bundleID == bundleID, let installed = Version(app.version) else {
            return .managed("Check Chrome → About Google Chrome")
        }
        let unavailable = Issue("Couldn’t confirm Google’s rollout. Check Chrome → About Google Chrome.")
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.nextPageToken?.isEmpty != false, !response.releases.isEmpty else { throw unavailable }
        var active: [(version: Version, label: String)] = []
        var groups = Set<String>()
        var total = 0.0
        for row in response.releases {
            guard row.name.hasPrefix(channel + row.version + "/releases/"),
                  !row.serving.startTime.isEmpty, (0...1).contains(row.fraction),
                  row.version.wholeMatch(of: /[0-9]+(?:\.[0-9]+){3}/) != nil,
                  let version = Version(row.version) else { throw unavailable }
            guard row.fraction > 0, row.serving.endTime == nil else { continue }
            // Enterprise pinning can list a version with a fraction of 1 in
            // parallel with a staged rollout. It isn't an offer for this Mac.
            if row.pinnable == true { continue }
            total += row.fraction
            groups.insert(row.fractionGroup ?? "")
            active.append((version, row.version))
        }
        // A 0.5% test on its own tells us nothing about the remaining Macs.
        guard groups.count == 1, abs(total - 1) < 0.000001,
              let oldest = active.min(by: { $0.version < $1.version }) else { throw unavailable }
        let help = app.source == .brew ? "Managed by Homebrew" : "Choose Chrome → About Google Chrome."
        if active.contains(where: { $0.version == installed }) {
            if active.contains(where: { $0.version > installed }) {
                return .advisory("Newer builds are rolling out. Your version is still active.")
            }
            return .current
        }
        // A point release in between two live versions may belong to another
        // channel. Only count an update when every active build is newer.
        guard installed < oldest.version else { return .managed(help) }
        return .update(Release(version: oldest.label, build: nil, notes: nil, file: nil,
                               manualReason: help, manualOnly: true))
    }
}
