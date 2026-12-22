import Foundation

// Identifiers are persisted. Never renumber them when adding a new series.
enum Signal: Int, CaseIterable, Identifiable {
    case pulse = 1, motion = 2, gait = 3, exertion = 4, exercise = 5, temperature = 6
    case bedtime = 7, nightPulse = 8, breathing = 9, variability = 10, activity = 11
    case charge = 12, nightMovement = 13, oxygen = 14, captures = 15, sessions = 16
    case steps = 17, optical = 18, workoutPulse = 19
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .pulse: return "Heart rate"
        case .motion: return "Movement"
        case .steps: return "Estimated steps"
        case .gait: return "Gait windows"
        case .exertion: return "Workout intensity"
        case .exercise: return "Exercise traces"
        case .temperature: return "Ring temperature"
        case .bedtime: return "Bedtime window"
        case .nightPulse: return "Resting heart rate"
        case .breathing: return "Breathing rate"
        case .variability: return "Heart rate variability"
        case .activity: return "Activity level"
        case .charge: return "Ring battery"
        case .nightMovement: return "Sleep movement"
        case .oxygen: return "Blood oxygen"
        case .optical: return "Optical recordings"
        case .workoutPulse: return "Workout heart rate"
        case .captures: return "Records saved"
        case .sessions: return "Feature events"
        }
    }
    var unit: String {
        switch self {
        case .pulse, .nightPulse, .workoutPulse: return "bpm"
        case .optical: return "recordings"
        case .motion: return "sec"
        case .gait: return "windows"
        case .steps: return "steps"
        case .exertion: return "raw units"
        case .exercise: return "packets"
        case .temperature: return "°C"
        case .bedtime: return "min"
        case .breathing: return "breaths/min"
        case .variability: return "ms"
        case .activity: return "MET"
        case .charge, .oxygen: return "%"
        case .nightMovement: return "counts"
        case .captures, .sessions: return "events"
        }
    }
    var isTotal: Bool { [.steps,.gait,.motion,.exercise,.bedtime,.captures,.sessions,.optical].contains(self) }
    // Filter before applying the raw-record page limit. A dense stream on
    // another channel must not hide rare packets such as a bedtime window.
    var sourceTags: [UInt8]? {
        switch self {
        case .pulse: return [0x44,0x5d,0x60,0x6a,0x71,0x80]
        case .motion: return [0x47]
        case .activity: return [0x50]
        case .exertion: return [0x74]
        case .exercise: return [0x73]
        case .temperature: return [0x46,0x69,0x75]
        case .bedtime: return [0x76]
        case .nightPulse,.breathing,.nightMovement: return [0x6a]
        case .variability: return [0x5d]
        case .oxygen: return [0x6f]
        case .optical: return [0x81]
        case .sessions: return [0x6c]
        case .steps,.gait: return [0x47,0x50,0x6b,0x7e,0x7f]
        case .charge,.workoutPulse: return []
        case .captures: return nil
        }
    }
    var recording: RingFeature? {
        switch self {
        case .pulse: return .daytime
        case .nightPulse: return .resting
        case .steps: return .steps
        case .oxygen: return .oxygen
        case .optical: return .optical
        case .workoutPulse: return .workout
        default: return nil
        }
    }
    var precision: Int { self == .temperature ? 2 : ([.activity,.breathing,.exertion].contains(self) ? 1 : 0) }
    func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(precision)))
    }
    func elapsed(_ value: Double) -> String {
        let seconds = Int((self == .bedtime ? value * 60 : value).rounded())
        if seconds < 60 { return "\(seconds)s" }
        if seconds >= 3600 { return "\(seconds/3600)h \((seconds/60)%60)m" }
        return seconds%60 == 0 ? "\(seconds/60)m" : "\(seconds/60)m \(seconds%60)s"
    }
    var meaning: String {
        switch self {
        case .pulse: return "Estimated from accepted beat intervals or a recorded heart rate. Sampling is intermittent. The average covers recorded samples only."
        case .motion: return "Seconds of motion reported by the ring. Arm and hand movements can contribute."
        case .gait: return "Two matched gait packets make one window. A window contains motion features, with no direct step count or distance."
        case .steps: return "Estimated from sustained movement and ring activity levels. Recent counts can change as the ring reports activity. Short walks may be missed and hand movements can add steps."
        case .exertion: return "Accelerometer intensity during exercise in the ring’s own units. Compare the readings within your own history."
        case .exercise: return "Each packet contains frequency peaks observed during exercise. Multiple packets can describe the same workout."
        case .temperature: return "Temperature measured at the ring, including periods off your finger. This can change with your surroundings."
        case .bedtime: return "Duration between the start and end of each recorded bedtime window. This can include time awake."
        case .nightPulse: return "Average pulse in sleep-related periods. The ring can produce these signals while you’re awake."
        case .breathing: return "Estimated breathing rate reported in sleep-related records."
        case .variability: return "The ring’s reported RMSSD in milliseconds, available when HRV records arrive."
        case .activity: return "Estimated metabolic equivalents from activity records. The scale comes from community documentation."
        case .charge: return "Battery percentage reported at each completed sync."
        case .nightMovement: return "Motion counts in sleep-related periods. No sleep stage is inferred."
        case .optical: return "Short recordings of changes in reflected light. Each recording groups optical packets less than two seconds apart."
        case .workoutPulse: return "The ring’s last workout BPM, shown when the phone first received each changed reading. The measurement can be older."
        case .oxygen: return "Experimental overnight SpO₂ samples. The ring looks for sleep and a stable signal. These values can differ from Oura’s nightly average."
        case .captures: return "Sensor records grouped by estimated ring time. A single record can contain multiple samples."
        case .sessions: return "Markers for sensor activity, including automatic starts and stops."
        }
    }
}

enum Horizon: String, CaseIterable, Identifiable {
    case recent = "15m", hour = "1H", day = "24H", week = "7D", month = "30D", year = "1Y"
    var id: String { rawValue }
    var span: TimeInterval {
        switch self {
        case .recent: return 900
        case .hour: return 3600
        case .day: return 86400
        case .week: return 604800
        case .month: return 2592000
        case .year: return 31536000
        }
    }
    var bins: Int {
        switch self {
        case .recent: return 30
        case .hour: return 60
        case .day: return 96
        case .week: return 56
        case .month: return 60
        case .year: return 73
        }
    }
    var interval: Double { span / Double(bins) }
    var granularity: String {
        switch self {
        case .recent: return "30 sec"
        case .hour: return "1 min"
        case .day: return "15 min"
        case .week: return "3 hr"
        case .month: return "12 hr"
        case .year: return "5 days"
        }
    }
}

struct Bucket: Identifiable {
    let date: Date
    let value: Double
    let low: Double
    let high: Double
    let count: Int
    var id: Date { date }
}

struct Trend {
    let signal: Signal
    let horizon: Horizon
    let end: Date
    let points: [Bucket]
    let previous: Double?
    var start: Date { end.addingTimeInterval(-horizon.span) }
    var count: Int { points.reduce(0) { $0 + $1.count } }
    var value: Double? {
        guard count > 0 else { return nil }
        if signal.isTotal { return points.reduce(0) { $0 + $1.value } }
        return points.reduce(0) { $0 + $1.value * Double($1.count) } / Double(count)
    }
    var low: Double? { points.map(\.low).min() }
    var high: Double? { points.map(\.high).max() }
    var delta: Double? {
        guard let value, let previous, points.count >= 3 else { return nil }
        return value - previous
    }
}

extension SensorRecord {
    // A series retains the packet's time. Batches are not spread across
    // invented timestamps. The original payload remains the source of truth.
    var measurements: [Signal:[Double]] {
        let b = bytes
        var values: [Signal:[Double]] = [:]
        func words() -> [Int] {
            guard b.count.isMultiple(of: 2) else { return [] }
            return stride(from: 0, to: b.count, by: 2).map { Int(b[$0]) + 256 * Int(b[$0+1]) }
        }
        switch type {
        case 0x46, 0x69, 0x75:
            let temps = words().map { Double(Int16(bitPattern: UInt16($0))) / 100 }
            values[.temperature] = temps.filter { (-40...85).contains($0) && $0 != 0 }
        case 0x47 where b.count >= 4 && b.dropFirst(4).prefix(2).allSatisfy({ $0 & 64 == 0 }):
            values[.motion] = [Double(b[0] & 31)]
        case 0x50 where b.count > 1:
            values[.activity] = b.dropFirst().filter { $0 != 255 }.map { $0 < 128 ? Double($0)/10 : 12.8 + Double($0-128)/5 }
        case 0x5d where b.count.isMultiple(of: 2):
            values[.variability] = stride(from: 1, to: b.count, by: 2).compactMap { (1..<255).contains(b[$0]) ? Double(b[$0]) : nil }
        case 0x6a where b.count >= 10 && b[6] < 120 && b[7] < 3:
            if (60...254).contains(b[0]) { values[.nightPulse] = [Double(b[0])/2] }
            if (1..<255).contains(b[4]) { values[.breathing] = [Double(b[4])/8] }
            values[.nightMovement] = [Double(b[6])]
        case 0x6c where b.count >= 2: values[.sessions] = [1]
        case 0x6f where b.count >= 2: values[.oxygen] = b.dropFirst().filter { (1...100).contains($0) }.map(Double.init)
        case 0x73 where b.count >= 5 && (b.count-2).isMultiple(of: 3): values[.exercise] = [1]
        case 0x74: values[.exertion] = words().filter { $0 < 65535 }.map(Double.init)
        case 0x76 where b.count >= 8:
            let w = words()
            if w.count >= 4 {
                let length = Double(w[2]-w[0] + 65536 * (w[3]-w[1]))/600
                if length > 0 && length <= 1440 { values[.bedtime] = [length] }
            }
        default: break
        }
        if [0x44,0x5d,0x60,0x6a,0x71,0x80].contains(type) { values[.pulse] = heartRates.map(Double.init) }
        return values.filter { !$0.value.isEmpty }
    }
}

// Only the small dashboard charts trim empty time before and after the data.
// Keep the position of empty intervals inside a run, including on dense days.
struct TrendPreview {
    struct Column {
        let index: Int
        let value: Double
    }
    let slots: Int
    let columns: [Column]

    init(_ trend: Trend, limit: Int) {
        guard let first = trend.points.first, let last = trend.points.last else {
            slots = 0
            columns = []
            return
        }
        let interval = trend.horizon.interval
        let span = Int((last.date.timeIntervalSince(first.date) / interval).rounded()) + 1
        let width = max(1,min(span,limit))
        slots = width
        var sums = Array(repeating: 0.0, count: width)
        var counts = Array(repeating: 0, count: width)
        for point in trend.points {
            let bin = Int((point.date.timeIntervalSince(first.date) / interval).rounded())
            let i = min(width - 1, max(0, bin * width / span))
            sums[i] += point.value * (trend.signal.isTotal ? 1 : Double(point.count))
            counts[i] += point.count
        }
        columns = (0..<width).compactMap { i in
            guard counts[i] > 0 else { return nil }
            return Column(index:i, value:trend.signal.isTotal ? sums[i] : sums[i]/Double(counts[i]))
        }
    }
}
