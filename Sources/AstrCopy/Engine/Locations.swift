import Foundation

/// Stable volume evidence and the directory entry selected by the user.
/// A display name, path, or recycled device number is never a volume UUID.
struct Endpoint: Codable, Sendable {
    let root: FileID
    let volume: String?
    let share: String?
    let network: Bool
    let removable: Bool
    let birth: BirthTime
    var cloud: CloudLocation?

    struct BirthTime: Codable, Equatable, Sendable {
        let seconds: Int
        let nanos: Int
    }

    static func read(_ url: URL) throws -> Self {
        let s = try Disk.info(url)
        let values = try url.resourceValues(forKeys: [
            .volumeUUIDStringKey, .volumeIsLocalKey, .volumeIsInternalKey,
            .volumeURLForRemountingKey, .volumeIsRemovableKey,
        ])
        let network = values.volumeIsLocal == false
        let cloud = cloudLocation(url, info: s, network: network)
        return Self(
            root: FileID(s), volume: values.volumeUUIDString,
            share: network ? sanitizedShare(values.volumeURLForRemounting) : nil,
            network: network,
            removable: values.volumeIsInternal == false || values.volumeIsRemovable == true,
            birth: .init(seconds: s.st_birthtimespec.tv_sec, nanos: s.st_birthtimespec.tv_nsec), cloud: cloud)
    }

    static func cloudLocation(_ url: URL, info: stat, network: Bool) -> CloudLocation? {
        guard !network else { return nil }
        return CloudLocation.detect(
            url, ubiquitous: FileManager.default.isUbiquitousItem(at: url),
            dataless: CloudFiles.isPlaceholder(info))
    }

    // Never persist the user name, credentials, or query of a mount URL.
    static func sanitizedShare(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(),
            !host.isEmpty, !url.path.isEmpty, url.path != "/"
        else { return nil }
        return "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "") + url.path
    }

    func matches(_ other: Self, readOnly: Bool = false) -> Bool {
        guard network == other.network, root.inode == other.root.inode,
            volume == other.volume, share == other.share, birth == other.birth
        else { return false }
        if root.device == other.root.device { return true }
        // Rebinding an inode to a different device is only permitted when we
        // can corroborate the volume. A weak network identity fails closed.
        // SMB often has no UUID. Reading a re-mounted source additionally
        // checks server, share, root ID, creation time and every file stamp.
        // Writing to a different device always requires durable proof.
        if network { return share != nil && (volume != nil || (readOnly && birth.seconds > 0)) }
        return volume != nil
    }
}

struct Locations: Codable, Sendable {
    let target: Endpoint
    let sources: [Endpoint]

    static func read(_ job: Transfer) throws -> Self {
        let target = try Endpoint.read(job.destination)
        var volumes: [dev_t: Endpoint] = [:]
        var sources: [Endpoint] = []
        for source in job.sources {
            try Task.checkCancellation()
            let s = try Disk.info(source)
            if let volume = volumes[s.st_dev] {
                sources.append(
                    Endpoint(
                        root: FileID(s), volume: volume.volume, share: volume.share,
                        network: volume.network, removable: volume.removable,
                        birth: .init(seconds: s.st_birthtimespec.tv_sec, nanos: s.st_birthtimespec.tv_nsec),
                        cloud: Endpoint.cloudLocation(source, info: s, network: volume.network)))
            } else {
                let endpoint = try Endpoint.read(source)
                sources.append(endpoint)
                volumes[s.st_dev] = endpoint
            }
        }
        return Self(target: target, sources: sources)
    }

    var usesExternalStorage: Bool {
        target.network || target.removable || sources.contains { $0.network || $0.removable }
    }

    func matches(_ current: Self) -> Bool {
        target.matches(current.target) && sources.count == current.sources.count
            && zip(sources, current.sources).allSatisfy { $0.matches($1, readOnly: true) }
    }
}

extension FileID {
    func mounted(on device: dev_t) -> Self {
        var copy = self
        copy.device = device
        return copy
    }
}

extension Fingerprint {
    func mounted(on device: dev_t) -> Self {
        var copy = self
        copy.id = id.mounted(on: device)
        return copy
    }
}
