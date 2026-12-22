import Foundation

// Ring timestamps count 100 ms ticks. Do not label them as wall-clock dates.
struct SensorRecord: Codable, Hashable {
    let ringTicks: UInt32
    let type: UInt8
    let payloadHex: String

    var category: String {
        switch type {
        case 0x46, 0x69: return "Temperature"
        case 0x47, 0x66, 0x6b: return "Movement"
        case 0x50: return "Activity"
        case 0x7e, 0x7f: return "Step features"
        case 0x6c: return payloadHex.hasPrefix("03") ? "Workout" : "Feature session"
        case 0x73, 0x74: return "Workout"
        case 0x48, 0x49, 0x4b...0x4f, 0x58, 0x5a, 0x6a, 0x72, 0x75: return "Sleep signals"
        case 0x76: return "Bedtime"
        case 0x62, 0x65: return "On demand"
        case 0x44, 0x60, 0x71, 0x80: return "Beat intervals"
        case 0x59: return "Ambient"
        case 0x4a, 0x67, 0x68, 0x81: return "Optical"
        case 0x5d: return "HRV"
        case 0x6e, 0x6f, 0x70, 0x77, 0x7b, 0x7c, 0x8b: return "Oxygen sensing"
        default: return "Other"
        }
    }
}

struct HistoryPage {
    enum Fault: Error, Equatable { case malformed, authenticationRequired, limit }
    static let size = 128
    private(set) var events = 0
    private(set) var tags: [UInt8: Int] = [:]
    private(set) var records = [SensorRecord]()
    private(set) var lastTick: UInt32?
    private(set) var complete = false
    private(set) var bytesRemaining: UInt32?
    let start: UInt32

    init(start: UInt32) { self.start = start }

    var request: Data {
        let ticks = (0..<4).map { UInt8(truncatingIfNeeded: start >> ($0 * 8)) }
        return Data([0x10,9] + ticks + [UInt8(Self.size),255,255,255,255])
    }

    private func number(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        var value: UInt32 = 0
        for offset in 0..<4 { value |= UInt32(bytes[index+offset]) << (8 * offset) }
        return value
    }

    // A single BLE notification may contain more than one event.
    mutating func receive(_ notification: Data) throws {
        let b = Array(notification)
        var index = 0
        guard !complete, !b.isEmpty else { throw Fault.malformed }
        while index < b.count {
            guard index + 2 <= b.count else { throw Fault.malformed }
            let tag = b[index], length = Int(b[index + 1])
            let next = index + 2 + length
            guard next <= b.count else { throw Fault.malformed }
            defer { index = next }
            if tag == 0x2f, length == 2, b[index+2] == 0x2f {
                throw Fault.authenticationRequired
            }
            if tag == 0x11 {
                guard length >= 1, next == b.count, Int(b[index+2]) == events else { throw Fault.malformed }
                if length >= 6 { bytesRemaining = number(b, index+4) }
                complete = true
                return
            }
            guard (0x41...0x8b).contains(tag) else { continue }
            guard length >= 4 else { throw Fault.malformed }
            guard events < Self.size else { throw Fault.limit }
            events += 1
            tags[tag, default: 0] += 1
            let ticks = number(b, index+2)
            guard ticks >= start else { continue }
            lastTick = max(ticks, lastTick ?? 0)
            let hex = b[(index+6)..<next].map { String(format: "%02x", $0) }.joined()
            let record = SensorRecord(ringTicks: ticks, type: tag, payloadHex: hex)
            if record.category != "Other" { records.append(record) }
        }
    }

    var nextStart: UInt32? {
        guard complete, let lastTick, lastTick < .max,
              (events == Self.size && lastTick > start) || (bytesRemaining ?? 0) > 0 else { return nil }
        return lastTick + 1
    }
}

extension SensorRecord {
    static func csv(_ records: [SensorRecord]) -> String {
        let header = "ring_ticks_100ms,event_type,category,payload_hex"
        let rows = records.map { record in
            let tag = String(format: "0x%02X", record.type)
            return "\(record.ringTicks),\(tag),\(record.category),0x\(record.payloadHex)"
        }
        return ([header] + rows).joined(separator: "\n")
    }
}

extension HistoryPage {
    // Overlap a full page at its last timestamp to include ties. If an entire
    // batch has one timestamp, the protocol has no finer offset.
    var resume: UInt32? {
        guard let nextStart, let lastTick else { return nil }
        return events == Self.size && lastTick > start ? lastTick : nextStart
    }
}
