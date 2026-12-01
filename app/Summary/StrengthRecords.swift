import Foundation

// Plain Swift, no UI: the workout records exactly as the contract with the server describes them
// (schema 1). Every record keeps the fields it does not
// know and writes them back unchanged, at every depth (record, item, set). A missing value is left
// out of the JSON, never written as null.

// MARK: - Any JSON value

nonisolated enum JSONValue: Codable, Equatable, Hashable, Sendable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case object([String: JSONValue])
  case array([JSONValue])
  case null

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .null }
    else if let b = try? c.decode(Bool.self) { self = .bool(b) }
    else if let n = try? c.decode(Double.self) { self = .number(n) }
    else if let s = try? c.decode(String.self) { self = .string(s) }
    else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
    else { self = .object(try c.decode([String: JSONValue].self)) }
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .string(let s): try c.encode(s)
    case .number(let n):
      // Whole numbers go out without a decimal point, as they came in.
      if n.rounded() == n, abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
    case .bool(let b): try c.encode(b)
    case .object(let o): try c.encode(o)
    case .array(let a): try c.encode(a)
    case .null: try c.encodeNil()
    }
  }
}

nonisolated struct AnyKey: CodingKey {
  var stringValue: String
  var intValue: Int? { nil }
  init(_ s: String) { stringValue = s }
  init?(stringValue: String) { self.stringValue = stringValue }
  init?(intValue: Int) { return nil }
}

/// A record's own fields, named once so the rest can be kept.
nonisolated protocol KnownFields: Codable, Equatable, Sendable {
  static var known: Set<String> { get }
}

/// A record plus every field it did not know. `record.name` reads and writes the known field.
@dynamicMemberLookup
nonisolated struct Kept<Core: KnownFields>: Codable, Equatable, Sendable {
  var core: Core
  var extra: [String: JSONValue] = [:]

  init(_ core: Core, extra: [String: JSONValue] = [:]) {
    self.core = core
    self.extra = extra
  }

  subscript<T>(dynamicMember path: WritableKeyPath<Core, T>) -> T {
    get { core[keyPath: path] }
    set { core[keyPath: path] = newValue }
  }

  init(from decoder: Decoder) throws {
    core = try Core(from: decoder)
    let all = try decoder.container(keyedBy: AnyKey.self)
    var kept: [String: JSONValue] = [:]
    for key in all.allKeys where !Core.known.contains(key.stringValue) {
      kept[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
    }
    extra = kept
  }

  func encode(to encoder: Encoder) throws {
    try core.encode(to: encoder)
    var c = encoder.container(keyedBy: AnyKey.self)
    for (key, value) in extra.sorted(by: { $0.key < $1.key }) where !Core.known.contains(key) {
      try c.encode(value, forKey: AnyKey(key))
    }
  }
}

nonisolated extension Kept: Identifiable where Core: Identifiable {
  var id: Core.ID { core.id }
}

// MARK: - The words the contract allows

nonisolated enum Equipment: String, CaseIterable, Sendable {
  case barbell, dumbbell, machine, cable, bodyweight, band, kettlebell, other

  var label: String {
    switch self {
    case .bodyweight: "Bodyweight"
    default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }
  }

  static func label(_ raw: String) -> String { Equipment(rawValue: raw)?.label ?? raw.capitalized }
}

nonisolated enum Muscle: String, CaseIterable, Sendable {
  case chest, back, shoulders, biceps, triceps, forearms, core, glutes, quads, hamstrings, calves, full

  var label: String { self == .full ? "Full body" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

nonisolated enum ExerciseKind: String, CaseIterable, Sendable {
  /// Weight and reps.
  case weightReps = "weight_reps"
  /// Reps only (bodyweight).
  case reps
  /// Seconds (a plank, a hold).
  case duration
}

// MARK: - Records

nonisolated struct ExerciseCore: KnownFields, Identifiable {
  var id: String
  var name: String
  var equipment: String
  var primary: [String]
  var secondary: [String]
  var kind: String
  var custom: Bool?
  var by: String
  var updatedAt: Date
  var deleted: Bool?
  static let known: Set<String> = ["id", "name", "equipment", "primary", "secondary", "kind", "custom", "by", "updatedAt", "deleted"]
}

nonisolated struct PlanSetCore: KnownFields {
  var kind: String
  var kg: Double?
  var reps: Int?
  var seconds: Int?
  var restSeconds: Int
  static let known: Set<String> = ["kind", "kg", "reps", "seconds", "restSeconds"]
}

nonisolated struct PlanItemCore: KnownFields, Identifiable {
  var id: String
  var exerciseId: String
  var exerciseName: String
  var supersetGroup: String?
  var note: String?
  var sets: [PlanSet]
  static let known: Set<String> = ["id", "exerciseId", "exerciseName", "supersetGroup", "note", "sets"]
}

nonisolated struct PlanCore: KnownFields, Identifiable {
  var id: String
  var name: String
  var note: String?
  var by: String
  var updatedAt: Date
  var deleted: Bool?
  var items: [PlanItem]
  static let known: Set<String> = ["id", "name", "note", "by", "updatedAt", "deleted", "items"]
}

nonisolated struct SessionSetCore: KnownFields, Identifiable {
  var id: String
  var kind: String
  var plannedKg: Double?
  var plannedReps: Int?
  var plannedSeconds: Int?
  var plannedRestSeconds: Int?
  var kg: Double?
  var reps: Int?
  var seconds: Int?
  var startedAt: Date?
  var endedAt: Date?
  var restTakenSeconds: Int?
  var done: Bool
  static let known: Set<String> = ["id", "kind", "plannedKg", "plannedReps", "plannedSeconds", "plannedRestSeconds", "kg", "reps", "seconds",
                                   "startedAt", "endedAt", "restTakenSeconds", "done"]
}

nonisolated struct SessionItemCore: KnownFields, Identifiable {
  var id: String
  var exerciseId: String
  var exerciseName: String
  var equipment: String
  var supersetGroup: String?
  var note: String?
  var sets: [SessionSet]
  static let known: Set<String> = ["id", "exerciseId", "exerciseName", "equipment", "supersetGroup", "note", "sets"]
}

nonisolated struct SessionCore: KnownFields, Identifiable {
  var id: String
  var planId: String?
  var name: String
  var startedAt: Date
  var endedAt: Date?
  var effort: Int?
  var note: String?
  var device: String
  var healthWorkoutId: String?
  var avgHeartRate: Double?
  var energyKcal: Double?
  var by: String
  var updatedAt: Date
  var deleted: Bool?
  var items: [SessionItem]
  static let known: Set<String> = ["id", "planId", "name", "startedAt", "endedAt", "effort", "note", "device", "healthWorkoutId", "avgHeartRate",
                                   "energyKcal", "by", "updatedAt", "deleted", "items"]
}

typealias Exercise = Kept<ExerciseCore>
typealias PlanSet = Kept<PlanSetCore>
typealias PlanItem = Kept<PlanItemCore>
typealias Plan = Kept<PlanCore>
typealias SessionSet = Kept<SessionSetCore>
typealias SessionItem = Kept<SessionItemCore>
typealias Session = Kept<SessionCore>

/// What every synced record shares: an id, the time of its last change and the tombstone.
nonisolated protocol StampedCore: KnownFields, Identifiable where ID == String {
  var id: String { get }
  var updatedAt: Date { get set }
  var deleted: Bool? { get set }
}

nonisolated extension ExerciseCore: StampedCore {}
nonisolated extension PlanCore: StampedCore {}
nonisolated extension SessionCore: StampedCore {}

nonisolated extension Kept where Core: StampedCore {
  var isDeleted: Bool { core.deleted == true }
}

nonisolated extension Session {
  var isRunning: Bool { core.endedAt == nil && core.deleted != true }
}

nonisolated extension Exercise {
  var exerciseKind: ExerciseKind { ExerciseKind(rawValue: core.kind) ?? .weightReps }
}

// MARK: - Wire format

nonisolated enum Wire {
  /// "2026-11-29T18:10:00+01:00": whole seconds with the phone's own offset, as in the contract's examples.
  static func text(_ date: Date, timeZone: TimeZone = .current) -> String {
    let f = ISO8601DateFormatter()
    f.timeZone = timeZone
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: date)
  }

  static func date(_ text: String) -> Date? {
    if let d = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
    return try? Date(text, strategy: Date.ISO8601FormatStyle())
  }

  static func encoder(timeZone: TimeZone = .current, pretty: Bool = false) -> JSONEncoder {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .custom { date, encoder in
      var c = encoder.singleValueContainer()
      try c.encode(text(date, timeZone: timeZone))
    }
    e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
    return e
  }

  static func decoder() -> JSONDecoder {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .custom { decoder in
      let c = try decoder.singleValueContainer()
      let s = try c.decode(String.self)
      guard let date = date(s) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an ISO 8601 date: \(s)") }
      return date
    }
    return d
  }

  /// Weights to two decimals at most (1.25 kg plates make 81.25 kg possible), between 0 and 1,000 kg.
  static func kg(_ value: Double?) -> Double? {
    value.map { min(1000, max(0, ($0 * 100).rounded() / 100)) }
  }

  /// A moment cut to the whole second (what the wire can carry).
  static func whole(_ date: Date) -> Date {
    Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
  }
}

/// Decodes one list item, or nothing when that item is malformed, so one bad record does not lose the rest.
nonisolated struct LenientItem<Value: Decodable & Sendable>: Decodable, Sendable {
  let value: Value?
  init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
