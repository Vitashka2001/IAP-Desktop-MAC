import Foundation

/// Елемент `gcloud auth list --format=json`.
struct GCloudAccount: Decodable, Hashable, Sendable {
    let account: String
    let status: String?

    var isActive: Bool { status?.uppercased() == "ACTIVE" }
}

/// Елемент `gcloud projects list --format=json`.
struct GCloudProject: Decodable, Hashable, Identifiable, Sendable {
    let projectId: String
    let name: String?

    var id: String { projectId }

    var displayName: String {
        if let name, !name.isEmpty, name != projectId {
            return "\(name) (\(projectId))"
        }
        return projectId
    }
}

enum InstanceStatus: Sendable, Equatable {
    case running
    case stopped
    case transitioning
    case unknown

    init(rawStatus: String) {
        switch rawStatus.uppercased() {
        case "RUNNING":
            self = .running
        case "TERMINATED", "STOPPED", "SUSPENDED":
            self = .stopped
        case "PROVISIONING", "STAGING", "STOPPING", "SUSPENDING", "REPAIRING":
            self = .transitioning
        default:
            self = .unknown
        }
    }
}

/// Однозначна адреса ВМ: проєкт + зона + назва.
struct InstanceKey: Hashable, Sendable, CustomStringConvertible {
    let project: String
    let zone: String
    let name: String

    var description: String { "\(project)/\(zone)/\(name)" }
}

/// Елемент `gcloud compute instances list --format=json` (лише потрібні поля).
struct ComputeInstance: Decodable, Hashable, Identifiable, Sendable {
    struct Disk: Decodable, Hashable, Sendable {
        struct Feature: Decodable, Hashable, Sendable {
            let type: String
        }

        let boot: Bool?
        let licenses: [String]?
        let guestOsFeatures: [Feature]?
    }

    struct NetworkInterface: Decodable, Hashable, Sendable {
        let networkIP: String?
    }

    let id: String
    let name: String
    /// Повний URL зони, напр. `https://www.googleapis.com/compute/v1/projects/p/zones/europe-west3-c`.
    let zoneURL: String
    let rawStatus: String
    let machineTypeURL: String?
    let disks: [Disk]
    let networkInterfaces: [NetworkInterface]

    private enum CodingKeys: String, CodingKey {
        case id, name, zone, status, machineType, disks, networkInterfaces
    }

    init(
        id: String,
        name: String,
        zoneURL: String,
        rawStatus: String,
        machineTypeURL: String? = nil,
        disks: [Disk] = [],
        networkInterfaces: [NetworkInterface] = []
    ) {
        self.id = id
        self.name = name
        self.zoneURL = zoneURL
        self.rawStatus = rawStatus
        self.machineTypeURL = machineTypeURL
        self.disks = disks
        self.networkInterfaces = networkInterfaces
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        // gcloud віддає id рядком, але про всяк випадок приймаємо й число.
        if let stringID = try? c.decode(String.self, forKey: .id) {
            id = stringID
        } else if let numericID = try? c.decode(UInt64.self, forKey: .id) {
            id = String(numericID)
        } else {
            id = name
        }
        zoneURL = try c.decodeIfPresent(String.self, forKey: .zone) ?? ""
        rawStatus = try c.decodeIfPresent(String.self, forKey: .status) ?? "UNKNOWN"
        machineTypeURL = try c.decodeIfPresent(String.self, forKey: .machineType)
        disks = try c.decodeIfPresent([Disk].self, forKey: .disks) ?? []
        networkInterfaces = try c.decodeIfPresent([NetworkInterface].self, forKey: .networkInterfaces) ?? []
    }

    var zone: String { Self.lastPathComponent(zoneURL) }
    var machineType: String? { machineTypeURL.map(Self.lastPathComponent) }
    var status: InstanceStatus { InstanceStatus(rawStatus: rawStatus) }
    var internalIP: String? { networkInterfaces.first?.networkIP }

    func key(project: String) -> InstanceKey {
        InstanceKey(project: project, zone: zone, name: name)
    }

    private var bootDisk: Disk? { disks.first { $0.boot == true } ?? disks.first }

    private var bootLicenses: [String] {
        (bootDisk?.licenses ?? []).map(Self.lastPathComponent)
    }

    var isWindows: Bool {
        if bootLicenses.contains(where: { $0.lowercased().contains("windows") }) { return true }
        return bootDisk?.guestOsFeatures?.contains { $0.type.uppercased() == "WINDOWS" } ?? false
    }

    /// Людиночитний опис ОС на основі ліцензії завантажувального диска.
    var osDescription: String {
        if let license = bootLicenses.first(where: { $0.lowercased().contains("windows") }) ?? bootLicenses.first {
            return Self.prettify(license: license)
        }
        return isWindows ? "Windows" : "—"
    }

    static func lastPathComponent(_ url: String) -> String {
        url.split(separator: "/").last.map(String.init) ?? url
    }

    /// `windows-server-2022-dc` → `Windows Server 2022 DC`.
    static func prettify(license: String) -> String {
        let upperTokens: Set<String> = ["dc", "lts", "sql", "byol", "rhel", "sles", "cos"]
        return license
            .split(separator: "-")
            .map { token -> String in
                let t = String(token)
                if upperTokens.contains(t.lowercased()) { return t.uppercased() }
                return t.prefix(1).uppercased() + t.dropFirst()
            }
            .joined(separator: " ")
    }
}
