import AppKit
import DiskArbitration

/// Identify only our read-only Finder installer. A volume name alone is not
/// sufficient, and the device at a mount point can change during the prompt.
public struct InstallerDisk: Sendable, Equatable {
    let volume: URL
    let uuid: String
    let device: String

    public static func isInstalled(_ app: URL) -> Bool {
        app.pathExtension == "app" && app.resolvingSymlinksInPath().path == app.path &&
        Inventory.roots.contains { $0.path == app.deletingLastPathComponent().path }
    }

    static func possibleMount(_ url: URL) -> Bool {
        url.deletingLastPathComponent().path == "/Volumes" &&
        url.lastPathComponent.wholeMatch(of: /Hoot-Up(?: [0-9]+)?/) != nil
    }

    static func matchesCopy(_ app: URL, on volume: URL) -> Bool {
        let files = FileManager.default
        let copy = volume.appendingPathComponent("Hoot-Up.app")
        guard (try? files.destinationOfSymbolicLink(atPath: volume.appendingPathComponent("Applications").path)) == "/Applications",
              Installer.realFile(["Hoot-Up.app", "Contents", "Info.plist"], in: volume),
              Installer.realFile(["Hoot-Up.app", "Contents", "MacOS", "Hoot-Up"], in: volume) else { return false }
        for path in ["Contents/Info.plist", "Contents/MacOS/Hoot-Up"] {
            let item = copy.appendingPathComponent(path)
            guard (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  files.contentsEqual(atPath: item.path, andPath: app.appendingPathComponent(path).path) else { return false }
        }
        return true
    }

    static func identify(_ url: URL, app: URL) -> Self? {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL),
              let info = DADiskCopyDescription(disk) as? [String: Any],
              info[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image",
              info[kDADiskDescriptionDeviceProtocolKey as String] as? String == "Virtual Interface",
              info[kDADiskDescriptionVolumeNameKey as String] as? String == "Hoot-Up",
              info[kDADiskDescriptionMediaWritableKey as String] as? Bool == false,
              let device = info[kDADiskDescriptionMediaBSDNameKey as String] as? String,
              let values = try? url.resourceValues(forKeys: [.isVolumeKey, .volumeIsReadOnlyKey, .volumeUUIDStringKey]),
              values.isVolume == true, values.volumeIsReadOnly == true, let uuid = values.volumeUUIDString,
              matchesCopy(app, on: url) else { return nil }
        return Self(volume: url, uuid: uuid, device: device)
    }

    public static func find(for app: URL) -> Self? {
        guard isInstalled(app) else { return nil }
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        let matches = volumes.filter(possibleMount).compactMap { identify($0, app: app) }
        return matches.count == 1 ? matches.first : nil
    }

    public func eject(for app: URL) throws {
        guard Self.find(for: app) == self else { throw Issue("The mounted installer changed.") }
        try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
    }
}
