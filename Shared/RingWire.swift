import Foundation

// Read requests and response layout from ringverse/protocol and open_oura.
// A GATT write carries a query. There are no setters or arbitrary writes.
enum RingQuery: String, CaseIterable {
    case firmware = "Firmware"
    case battery = "Battery"
    case heart = "Daytime heart rate"

    var request: Data {
        switch self {
        case .firmware: return Data([0x08, 3, 0, 0, 0])
        case .battery: return Data([0x0c, 0])
        case .heart: return Data([0x2f, 2, 0x24, 2])
        }
    }

    // Ignore notifications unrelated to the outstanding query. Do not log the
    // raw firmware response, which can include a Bluetooth device address.
    func parse(_ data: Data) -> RingResult? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2, Int(bytes[1]) == bytes.count - 2 else { return nil }
        if bytes == [0x2f, 2, 0x2f, 1] { return .locked }
        switch (self, bytes[0]) {
        case (.firmware, 0x09):
            guard bytes.count >= 8 else { return .malformed }
            return .firmware(bytes[5...7].map(String.init).joined(separator: "."))
        case (.battery, 0x0d):
            guard bytes.count > 2, bytes[2] <= 100 else { return .malformed }
            return .battery(Int(bytes[2]))
        case (.heart, 0x2f):
            guard bytes.count >= 5, bytes[2] == 0x25, bytes[3] == 2 else { return nil }
            guard bytes[4] == 0 else { return .unavailable }
            guard bytes.count > 9 else { return .malformed }
            // This is a feature payload. It is not a raw optical waveform.
            return .heartPayload(Data(bytes.dropFirst(9)))
        default: return nil
        }
    }
}

enum RingResult: Equatable {
    case firmware(String), battery(Int), heartPayload(Data), locked, unavailable, malformed
    var description: String {
        switch self {
        case let .firmware(v): return v
        case let .battery(level): return "\(level)%"
        case let .heartPayload(payload): return "\(payload.count) bytes received"
        case .locked: return "Authentication required"
        case .unavailable: return "No sample available"
        case .malformed: return "Unexpected response"
        }
    }
}

enum RingID {
    static let service = "98ED0001-A541-11E4-B6A0-0002A5D5C51B"
    static let request = "98ED0002-A541-11E4-B6A0-0002A5D5C51B"
    static let response = "98ED0003-A541-11E4-B6A0-0002A5D5C51B"
}

// Only the four public version fields are displayed. Skip the hardware address.
struct RingVersions: Equatable {
    let api: String
    let firmware: String
    let bootloader: String
    let bluetooth: String

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count == 20, b[0] == 9, b[1] == 18 else { return nil }
        func version(at start: Int) -> String {
            b[start...start + 2].map(String.init).joined(separator: ".")
        }
        api = version(at: 2)
        firmware = version(at: 5)
        bootloader = version(at: 8)
        bluetooth = version(at: 11)
    }
}
