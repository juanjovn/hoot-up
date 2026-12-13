import Foundation
import HootUpKit

let results = await Scanner.scan()
for item in results {
    let v = item.release.map { " → " + $0.version } ?? ""
    let state = item.canInstall ? (item.permitsAuto ? "AUTO" : "REVIEW") : item.release == nil ? "" : "HANDOFF"
    print(state, item.app.name, item.app.version + v, item.app.source.rawValue, item.detail, item.app.isRunning ? "(open)" : "")
}
print("\(results.count) found • \(results.filter(\.checked).count) checked • \(results.filter { $0.release != nil }.count) updates • \(results.filter(\.canInstall).count) installable")
await verifyDownloads(results)
