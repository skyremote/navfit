import SwiftUI

struct ContentView: View {
  let engine: SyncEngine
  @State private var tokenText = ""
  @State private var addressText = ""
  @State private var addressProblem: String?
  /// When the NavFit server last gave a good answer (seconds since 1970, 0 for never).
  @AppStorage(NavFitServer.lastGoodKey) private var lastGood: Double = 0
  var food = FoodModel.shared
  var strength = StrengthModel.shared
  var watch = WatchLink.shared

  var body: some View {
    NavigationStack {
      Form {
        Section("Last sync") {
          if let at = engine.lastSyncAt {
            LabeledContent("When", value: at.formatted(date: .abbreviated, time: .shortened))
          } else {
            LabeledContent("When", value: "Never")
          }
          Label(engine.lastResult, systemImage: engine.lastSucceeded ? "checkmark.circle" : "exclamationmark.triangle")
            .foregroundStyle(engine.lastSucceeded ? Color.primary : Color.red)
          LabeledContent("Days sent", value: "\(engine.daysSent)")
          if let line = engine.watchLine {
            Text(line).font(.footnote).foregroundStyle(.secondary)
          }
          Button {
            Task { await engine.sync() }
          } label: {
            if engine.isSyncing { ProgressView() } else { Text("Sync now") }
          }
          .disabled(engine.isSyncing)
        }

        Section {
          Text(strength.syncLine)
          LabeledContent("Waiting to send", value: "\(strength.book.pending.count)")
          Button {
            Task { await strength.refresh() }
          } label: {
            if strength.isSyncing { ProgressView() } else { Text("Sync workouts now") }
          }
          .disabled(strength.isSyncing)
          if watch.paired {
            Toggle("Save NavFit workouts to Apple Health", isOn: Binding(get: { watch.saveToHealth }, set: { watch.saveToHealth = $0 }))
              .accessibilityIdentifier("settings.saveToHealth")
          }
        } header: {
          Text("Workouts")
        } footer: {
          Text("Workouts, plans and your own exercises are kept on this phone and sent to the server. NavFit writes to Apple Health only the strength workouts you record with NavFit on your Watch, with their heart rate and energy; everything else is only read.")
        }

        Section {
          NavigationLink {
            FoodGoalsView()
          } label: {
            LabeledContent("Food goals", value: FoodRules.goalsSummary(food.goals))
          }
          .accessibilityIdentifier("settings.foodGoals")
        } header: {
          Text("Food")
        } footer: {
          Text("The Food ring fills as what you eat reaches your kcal goal. Set kcal, or protein, carbs and fat.")
        }
        .task { await food.load() }

        Section("Latest readings") {
          ForEach(TodayRow.all, id: \.title) { row in
            LabeledContent(row.title, value: row.text(engine.today, engine.carried))
          }
        }

        Section {
          if !engine.hasToken {
            Label("No token yet. Sync needs the phone token from your server.", systemImage: "key")
              .foregroundStyle(.red)
          }
          SecureField(engine.hasToken ? "Token saved. Paste to replace it." : "Paste the token", text: $tokenText)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          HStack {
            Button("Save token") {
              engine.saveToken(tokenText)
              tokenText = ""
            }
            .disabled(tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Spacer()
            if engine.hasToken { Button("Remove", role: .destructive) { engine.removeToken() } }
          }
        } header: {
          Text("Token")
        } footer: {
          Text("The phone token is in your server's secrets folder (phone.token). It is kept in this phone's Keychain.")
        }

        Section {
          if !engine.hasAddress {
            Label("No server yet. Type the address of your NavFit server.", systemImage: "server.rack")
              .foregroundStyle(.red)
          }
          TextField(engine.hasAddress ? NavFitServer.host : "navfit.example.com", text: $addressText)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .accessibilityIdentifier("settings.serverAddress")
          if let addressProblem {
            Text(addressProblem).font(.footnote).foregroundStyle(.red)
          }
          HStack {
            Button("Save address") {
              if engine.saveAddress(addressText) { addressText = ""; addressProblem = nil }
              else { addressProblem = "That is not a server address. Type only the name, for example navfit.example.com." }
            }
            .disabled(addressText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Spacer()
            if engine.hasAddress { Button("Remove", role: .destructive) { engine.removeAddress() } }
          }
          VStack(alignment: .leading, spacing: 3) {
            Text(engine.hasAddress ? "Server: \(NavFitServer.host)" : "Server: not set")
            Text(lastGood > 0 ? "Last good answer \(Date(timeIntervalSince1970: lastGood).formatted(date: .abbreviated, time: .shortened))" : "No answer yet")
              .font(.footnote).foregroundStyle(.secondary)
            Text("Build \(NavFitServer.commit)").font(.footnote.monospaced()).foregroundStyle(.secondary)
          }
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("settings.server")
        } header: {
          Text("Server")
        } footer: {
          Text("The address of your own NavFit server, reached over https. NavFit sends your data there and nowhere else.")
        }

        Section("Background") {
          Text(engine.backgroundNote).font(.footnote)
          Button("Allow Health access") { Task { await engine.allowHealthAccess() } }
        }
      }
      .navigationTitle("Settings")
    }
  }
}

/// One line of readings, written the way the Health card shows them. A measure Health holds only
/// now and then (weight, body fat, VO2 max) shows its newest reading with its date, never a blank.
private struct TodayRow {
  let title: String
  let text: (HealthDay?, [String: Carried]) -> String

  private static func value(_ v: Double?, _ format: (Double) -> String) -> String { v.map(format) ?? "No reading" }
  private static func number(_ v: Double, _ digits: Int) -> String { v.formatted(.number.precision(.fractionLength(0...digits))) }
  private static func daily(_ title: String, _ path: KeyPath<HealthDay, Double?>, _ format: @escaping (Double) -> String) -> TodayRow {
    TodayRow(title: title) { day, _ in value(day?[keyPath: path], format) }
  }
  private static func nowAndThen(_ title: String, _ name: String, _ path: KeyPath<HealthDay, Double?>, _ format: @escaping (Double) -> String) -> TodayRow {
    TodayRow(title: title) { day, carried in
      if let today = day?[keyPath: path] { return format(today) }
      guard let last = carried[name] else { return "No reading in Health" }
      return "\(format(last.value)), \(last.dayText)"
    }
  }

  static let all: [TodayRow] = [
    daily("Steps (Watch)", \.watchSteps) { number($0, 0) },
    daily("Sleep last night", \.watchSleepSeconds) { s in
      let minutes = Int((s / 60).rounded())
      return "\(minutes / 60) h \(minutes % 60) min"
    },
    daily("Heart rate variability", \.watchHrv) { number($0, 0) + " ms" },
    daily("Resting heart rate", \.watchRestingHeartRate) { number($0, 0) + " bpm" },
    nowAndThen("VO2 max", "vo2Max", \.vo2Max) { number($0, 1) + " ml/kg/min" },
    nowAndThen("Heart rate recovery", "heartRateRecovery", \.heartRateRecovery) { number($0, 0) + " bpm" },
    nowAndThen("Weight", "weightKg", \.weightKg) { number($0, 1) + " kg" },
    nowAndThen("Body fat", "bodyFatPercent", \.bodyFatPercent) { number($0, 1) + " %" },
    nowAndThen("Lean mass", "leanMassKg", \.leanMassKg) { number($0, 1) + " kg" },
    daily("Workout time", \.workoutMinutes) { number($0, 0) + " min" },
    daily("Workouts", \.workoutCount) { number($0, 0) },
  ]
}
