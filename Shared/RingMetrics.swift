import Foundation

enum RingFeature: UInt8, CaseIterable {
    case daytime = 2, workout = 3, oxygen = 4, resting = 8, steps = 11, optical = 13, light = 15
    var label: String {
        switch self {
        case .daytime: return "Daytime HR"
        case .workout: return "Workout HR"
        case .oxygen: return "Blood oxygen"
        case .resting: return "Resting HR"
        case .steps: return "Step tracking"
        case .optical: return "Optical pulse samples"
        case .light: return "Ambient light"
        }
    }
    var statusRequest: Data { Data([47, 2, 32, rawValue]) }
    func mode(_ packet: Data) -> UInt8? {
        let b = Array(packet)
        guard b.count >= 8, b[0] == 47, Int(b[1]) == b.count-2, b[2] == 33, b[3] == rawValue else { return nil }
        return b[4]
    }
}

enum HeartRate {
    static func fromInterval(_ ms: Int) -> Int? {
        guard (300...2000).contains(ms) else { return nil }
        return Int((60_000.0 / Double(ms)).rounded())
    }

    static func cached(_ body: Data) -> Int? {
        let b = Array(body)
        guard b.count == 9 else { return nil }
        return fromInterval(Int(b[0]) + Int(b[1]) * 256)
    }
}

extension SensorRecord {
    var bytes: [UInt8] {
        let chars = Array(payloadHex.utf8)
        return stride(from: 0, to: chars.count-1, by: 2).compactMap {
            UInt8(String(decoding: chars[$0...($0+1)], as: UTF8.self), radix: 16)
        }
    }

    // Keep unrecognized shapes in the archive. Only known formats produce estimates.
    var heartRates: [Int] {
        let b = bytes
        switch type {
        case 0x80 where b.count.isMultiple(of: 2):
            return stride(from: 0, to: b.count, by: 2).compactMap { i in
                guard (b[i+1] >> 3) & 3 == 1 else { return nil }
                return HeartRate.fromInterval(Int(b[i]) * 8 + Int(b[i+1] & 7))
            }
        case 0x44 where b.count == 14,
             0x60 where b.count == 14,
             0x71 where b.count == 14 && (b[13] & 8) == 0:
            let count = type == 0x71 ? 5 : 6
            return (0..<count).compactMap { i in
                let pairedBits = (b[12 + i/4] >> (6 - 2*(i%4))) & 3
                let interval = Int(b[i])*8 + Int(pairedBits)*2 + Int(b[i+6] & 1)
                return HeartRate.fromInterval(interval)
            }
        case 0x6a where b.count >= 10 && b[6] < 120 && b[7] < 3 && (60...254).contains(b[0]):
            return [Int((Double(b[0])/2).rounded())]
        case 0x5d where b.count.isMultiple(of: 2):
            return stride(from: 0, to: b.count, by: 2).map { Int(b[$0]) }.filter { (30...200).contains($0) }
        default: return []
        }
    }

    var detail: String? {
        let b = bytes
        switch type {
        case 0x47 where b.count >= 4:
            let axes = b[1...3].map { String(Int(Int8(bitPattern: $0)) * 8) }
            return "\(b[0] & 31) s motion · XYZ " + axes.joined(separator: " / ")
        case 0x76 where b.count >= 8:
            func ticks(_ i: Int) -> Int {
                (0..<4).reduce(0) { $0 + (Int(b[i+$1]) << ($1 * 8)) }
            }
            let minutes = (ticks(4) - ticks(0)) / 600
            guard (1...1440).contains(minutes) else { return nil }
            return "Bedtime window · \(minutes/60) h \(minutes%60) min"
        case 0x6c where b.count >= 2:
            let state = [0:"Started by user", 1:"Automatic start", 2:"Stopped by user", 3:"Ended", 12:"Started by ring"]
            return state[Int(b[1])] ?? "Session status \(b[1])"
        case 0x74 where b.count >= 2 && b.count.isMultiple(of: 2):
            return "Intensity · " + stride(from: 0, to: b.count, by: 2).map { String(Int(b[$0]) + 256 * Int(b[$0+1])) }.joined(separator: " / ")
        default:
            let rates = heartRates
            return rates.isEmpty ? nil : rates.map(String.init).joined(separator: " / ") + " bpm"
        }
    }
}

extension RingFeature {
    var optionalSensor: Bool { self == .optical || self == .light }
    var canConfigure: Bool { self == .workout || self == .steps || self == .oxygen || optionalSensor }

    func change(from current: UInt8, to target: UInt8) -> Data? {
        guard canConfigure, current <= 1, target <= 1, current != target else { return nil }
        return Data([0x2f, 3, 0x22, rawValue, target])
    }

    func acknowledgement(_ packet: Data) -> UInt8? {
        guard packet.count == 5, packet.starts(with: [0x2f, 3, 0x23, rawValue]) else { return nil }
        return packet.last
    }

    static func workoutRate(_ packet: Data) -> Int? {
        let b = Array(packet)
        guard b.count >= 14, b[0] == 0x2f, Int(b[1]) == b.count - 2,
              b[2] == 0x25, b[3] == 3, b[4] == 0, (30...220).contains(b[13]) else { return nil }
        return Int(b[13])
    }
}

/// Capability pages list (feature, version) pairs. Version zero is a valid
/// revision. The separate status reply tells us whether the feature is on.
struct RingCapabilities {
    private(set) var versions = [UInt8:UInt8]()
    private(set) var page: UInt8 = 0
    private var count: UInt8?
    var complete: Bool { count == page }
    var request: Data { Data([47,2,1,page]) }

    func supports(_ feature: RingFeature) -> Bool {
        complete && versions[feature.rawValue] != nil
    }

    mutating func receive(_ data: Data) -> Bool {
        let b = Array(data)
        guard !complete, b.count >= 6, b.count.isMultiple(of:2),
              b[0] == 47, Int(b[1]) == b.count - 2, b[2] == 2,
              (1...8).contains(b[3]), count == nil || count == b[3] else { return false }
        var next = versions
        for i in stride(from:4,to:b.count,by:2) {
            guard next[b[i]] == nil else { return false }
            next[b[i]] = b[i+1]
        }
        count = b[3]
        versions = next
        page += 1
        return true
    }
}
