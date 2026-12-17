import Foundation

/// Somewhere a flow can run.
public struct Device: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case device, simulator }
    public enum Connection: String, Codable, Sendable { case usb, network, none }

    public var kind: Kind
    public var udid: String
    public var name: String
    public var model: String
    public var family: DeviceFamily
    public var system: String?
    public var connection: Connection

    public var summary: String { "\(name) (\(model)\(system.map { ", iOS \($0)" } ?? ""))" }
}

public enum Devices {
    /// Physical iPhones and iPads this Mac knows, connected ones first.
    public static func physical() throws -> [Device] {
        let file = FileManager.default.temporaryDirectory.appending(path: "asp-devices-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let output = try Shell.xcrun(["devicectl", "list", "devices", "--quiet", "--json-output", file.path])
        guard output.status == 0 else { throw PackError("devicectl failed: \(output.text)") }
        return try parsePhysical(Data(contentsOf: file))
    }

    static func parsePhysical(_ data: Data) throws -> [Device] {
        struct Root: Decodable { var result: Result }
        struct Result: Decodable { var devices: [Entry] }
        struct Entry: Decodable {
            var hardwareProperties: Hardware
            var deviceProperties: Properties
            var connectionProperties: Connection
        }
        struct Hardware: Decodable {
            var udid: String?
            var marketingName: String?
            var productType: String?
            var platform: String?
            var reality: String?
        }
        struct Properties: Decodable {
            var name: String?
            var osVersionNumber: String?
        }
        struct Connection: Decodable {
            var transportType: String?
            var tunnelState: String?
        }
        return try JSONDecoder().decode(Root.self, from: data).result.devices.compactMap { entry -> Device? in
            let hardware = entry.hardwareProperties
            guard hardware.reality != "virtual", let udid = hardware.udid, let type = hardware.productType else {
                return nil
            }
            let family: DeviceFamily
            if type.hasPrefix("iPhone") {
                family = .iphone
            } else if type.hasPrefix("iPad") {
                family = .ipad
            } else {
                return nil
            }
            let connection: Device.Connection =
                switch entry.connectionProperties.transportType {
                case "wired": .usb
                case "localNetwork": .network
                default: .none
                }
            return Device(
                kind: .device, udid: udid, name: entry.deviceProperties.name ?? udid,
                model: hardware.marketingName ?? type,
                family: family, system: entry.deviceProperties.osVersionNumber, connection: connection)
        }
        .sorted { rank($0.connection) < rank($1.connection) }
    }

    private static func rank(_ connection: Device.Connection) -> Int {
        switch connection {
        case .usb: 0
        case .network: 1
        case .none: 2
        }
    }

    public static func simulators() throws -> [Device] {
        let output = try Shell.xcrun(["simctl", "list", "devices", "available", "--json"])
        guard output.status == 0 else { throw PackError("simctl failed: \(output.text)") }
        return try parseSimulators(Data(output.text.utf8))
    }

    static func parseSimulators(_ data: Data) throws -> [Device] {
        struct Root: Decodable { var devices: [String: [Entry]] }
        struct Entry: Decodable {
            var udid: String
            var name: String
            var state: String
            var deviceTypeIdentifier: String?
        }
        return try JSONDecoder().decode(Root.self, from: data).devices.flatMap { runtime, entries -> [Device] in
            guard let range = runtime.range(of: "SimRuntime.iOS-") else { return [] }
            let system = runtime[range.upperBound...].replacingOccurrences(of: "-", with: ".")
            return entries.map { entry in
                let isPad = (entry.deviceTypeIdentifier ?? entry.name).contains("iPad")
                return Device(
                    kind: .simulator, udid: entry.udid, name: entry.name, model: entry.name,
                    family: isPad ? .ipad : .iphone,
                    system: system, connection: .none)
            }
        }
        .sorted { one, other in
            // 26.10 is newer than 26.2.
            let order = (one.system ?? "").compare(other.system ?? "", options: .numeric)
            return order == .orderedSame ? one.name > other.name : order == .orderedDescending
        }
    }

    /// Picks a simulator the same way, and says where to get one when this Mac has none.
    public static func chooseSimulator(_ wanted: String?, from simulators: [Device]) throws -> Device {
        guard !simulators.isEmpty else {
            throw PackError("this Mac has no iOS simulator; add one under Xcode → Settings → Components")
        }
        return try choose(wanted, from: simulators)
    }

    /// Picks the device a person meant by part of its name, its UDID, or nothing at all.
    public static func choose(_ wanted: String?, from devices: [Device]) throws -> Device {
        let what = devices.first?.kind == .simulator ? "simulator" : "device"
        if let wanted {
            let exact = devices.first { $0.udid == wanted || $0.name == wanted }
            let partial = devices.filter {
                $0.name.localizedCaseInsensitiveContains(wanted) || $0.model.localizedCaseInsensitiveContains(wanted)
            }
            if let device = exact ?? partial.first { return device }
            let list = devices.map(\.summary).joined(separator: ", ")
            throw PackError("no \(what) matches \"\(wanted)\"; there is \(list.isEmpty ? "none" : list)")
        }
        let reachable = devices.filter { $0.kind == .simulator || $0.connection != .none }
        guard let device = reachable.first else {
            throw PackError("no iPhone or iPad is connected; connect one by USB, unlock it and trust this Mac")
        }
        return device
    }
}

/// The teams this Mac can sign for, read from its development certificates.
public enum Signing {
    public static func teams() throws -> [String] {
        let identities = try Shell.run("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"]).text
        let names = identities.matches(of: /"((?:Apple Development|iPhone Developer): [^"]+)"/).map { String($0.1) }
        var teams: [String] = []
        for name in Set(names).sorted() {
            let pem = try Shell.run("/usr/bin/security", ["find-certificate", "-c", name, "-p"]).text
            guard let data = certificate(fromPEM: pem), let team = organizationalUnit(data), !teams.contains(team)
            else { continue }
            teams.append(team)
        }
        return teams
    }

    private static func certificate(fromPEM pem: String) -> SecCertificate? {
        guard let start = pem.range(of: "-----BEGIN CERTIFICATE-----"),
            let end = pem.range(of: "-----END CERTIFICATE-----", range: start.upperBound..<pem.endIndex),
            let data = Data(base64Encoded: pem[start.upperBound..<end.lowerBound].filter { !$0.isWhitespace })
        else { return nil }
        return SecCertificateCreateWithData(nil, data as CFData)
    }

    private static func organizationalUnit(_ certificate: SecCertificate) -> String? {
        let key = kSecOIDX509V1SubjectName
        let values = SecCertificateCopyValues(certificate, [key] as CFArray, nil) as? [CFString: [CFString: Any]]
        let subject = values?[key]?[kSecPropertyKeyValue] as? [[CFString: Any]]
        return subject?.first { ($0[kSecPropertyKeyLabel] as? String) == kSecOIDOrganizationalUnitName as String }?[
            kSecPropertyKeyValue]
            as? String
    }
}
