import Foundation
import SwiftUI
import Observation
import CoreLocation
import LorvexCore
import ZmanimLocationCore
import ZmanimLocationModels
import ZmanimSolarCore
import ZmanimWeatherEngine
import OneBusAwayWeatherUI

// The task store is intentionally not involved: only an explicitly selected
// city goes to the original Zmanim providers. All preferences are device-local.
private enum Keys {
  static let city = "today.environment.city"
  static let solarCache = "today.environment.solarCache"
  static let weather = "today.environment.weather"
  static let sky = "today.environment.sky"
}

private struct SolarCache: Codable {
  let city: ResolvedLocation
  let times: SolarDayTimes
}

private struct RefreshKey: Equatable {
  let city: ResolvedLocation?
  let weather: Bool
  let sky: Bool
  let active: Bool
  let locale: String
}

@MainActor @Observable
private final class EnvironmentState {
  var city: ResolvedLocation?
  var solar: SolarDayTimes?
  var display: WeatherDisplay?
  var condition: WeatherCondition?
  var clouds: Double = 0
  var expiry: Date?
  var showSettings = false
  var showWeather = false
  private let engine = WeatherSceneModel()
  private var generation = 0

  func reset(for selected: ResolvedLocation?) {
    generation += 1
    city = selected
    solar = nil
    display = nil
    condition = nil
    expiry = nil
    showWeather = false
    engine.resetForLocationChange()
  }

  func refresh(_ key: RefreshKey, now: Date) async {
    if city != key.city { reset(for: key.city) }
    guard key.active, let selected = key.city,
          let zone = TimeZone(identifier: selected.timeZoneID) else { return }
    let currentGeneration = generation
    let day = HebcalDayTransport.dateKey(now, timeZone: zone)
    if solar?.dayKey != day {
      solar = nil
      if let data = UserDefaults.standard.data(forKey: Keys.solarCache),
         let cached = try? JSONDecoder().decode(SolarCache.self, from: data),
         cached.city == selected, cached.times.dayKey == day,
         cached.times.timeZoneID == zone.identifier {
        solar = cached.times
      }
    }
    if solar == nil {
      let result = try? await SolarDayTimes.fetch(latitude: selected.latitude,
        longitude: selected.longitude, timeZone: zone, date: now)
      guard !Task.isCancelled, generation == currentGeneration else { return }
      solar = result
      if let result, let data = try? JSONEncoder().encode(SolarCache(city: selected, times: result)) {
        UserDefaults.standard.set(data, forKey: Keys.solarCache)
      }
    }
    guard !Task.isCancelled, generation == currentGeneration else { return }
    guard key.weather || key.sky else {
      display = nil; condition = nil; expiry = nil; showWeather = false
      return
    }
    let locale = Locale(identifier: key.locale)
    let language = locale.language.languageCode?.identifier == "he" ? "he" : "en"
    await engine.update(location: CLLocationCoordinate2D(latitude: selected.latitude, longitude: selected.longitude),
      cityName: selected.displayName, timeZone: zone, now: now,
      sunrise: solar?.sunrise, sunset: solar?.sunset, locale: locale, language: language)
    guard !Task.isCancelled, generation == currentGeneration else { return }
    // No invented forecast; expired snapshots do not paint the sky or popup.
    display = engine.weatherDisplay
    condition = engine.condition
    clouds = engine.effectiveCloudCover
    expiry = engine.currentSnapshot?.expiresAt
  }

  func validSolar(at now: Date, selected: ResolvedLocation?) -> SolarDayTimes? {
    guard city == selected, let selected, let solar,
      solar.timeZoneID == selected.timeZoneID,
      solar.dayKey == HebcalDayTransport.dateKey(now, timeZone: selected.timeZone) else { return nil }
    return solar
  }

  func validWeather(at now: Date, selected: ResolvedLocation?) -> Bool {
    guard selected != nil, city == selected, let expiry else { return false }
    return expiry > now && display != nil
  }
}

private func chosenCity(_ data: Data) -> ResolvedLocation? {
  guard let city = try? JSONDecoder().decode(ResolvedLocation.self, from: data),
        city.latitude.isFinite, city.longitude.isFinite,
        (-90...90).contains(city.latitude), (-180...180).contains(city.longitude),
        TimeZone(identifier: city.timeZoneID) != nil else { return nil }
  return city
}

// The sky is one background across all Today panes, not a separate animated
// surface per list, rail or task. The original wash remains the offline fallback.
public struct TodayEnvironmentScope<Content: View>: View {
  private let fallbackMinutes: Int?
  private let content: Content
  @State private var model = EnvironmentState()
  @AppStorage(Keys.city) private var cityData = Data()
  @AppStorage(Keys.weather) private var weatherEnabled = true
  @AppStorage(Keys.sky) private var skyEnabled = true
  @Environment(\.locale) private var locale
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(fallbackMinutes: Int? = nil, @ViewBuilder content: () -> Content) {
    self.fallbackMinutes = fallbackMinutes
    self.content = content()
  }

  public var body: some View {
    @Bindable var model = model
    let selected = chosenCity(cityData)
    let key = RefreshKey(city: selected, weather: weatherEnabled, sky: skyEnabled,
      active: scenePhase == .active, locale: locale.identifier)
    content
      .environment(model)
      .background {
        TimelineView(.everyMinute) { tick in
          let now = tick.date
          let solar = model.validSolar(at: now, selected: selected)
          if skyEnabled, model.validWeather(at: now, selected: selected),
            let selected, let condition = model.condition {
            ZmanimSkyBackdrop(date: now, timeZone: selected.timeZone, sunrise: solar?.sunrise,
              sunset: solar?.sunset, condition: condition, cloudCover: model.clouds,
              isPaused: reduceMotion || scenePhase != .active,
              pageColor: LorvexDesign.Palette.groupedBackground)
              // Keep the planner's existing semantic task/date colors readable.
              .opacity(0.50)
          } else {
            LorvexSkyWash(nowMinutes: fallbackMinutes ?? Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now))
          }
        }
        .ignoresSafeArea(edges: [.top, .horizontal])
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .background(LorvexDesign.Palette.groupedBackground)
      .overlay {
        if model.showWeather, weatherEnabled {
          TimelineView(.everyMinute) { tick in
            WeatherDetailPopup(display: model.validWeather(at: tick.date, selected: selected) ? model.display : nil,
              isPresented: $model.showWeather)
          }
        }
      }
      .sheet(isPresented: $model.showSettings) {
        EnvironmentSettings(cityData: $cityData, weatherEnabled: $weatherEnabled, skyEnabled: $skyEnabled)
      }
      .task(id: key) {
        guard key.active else { return }
        repeat {
          let requestedAt = Date.now
          await model.refresh(key, now: requestedAt)
          let completedAt = Date.now
          let timeZone = key.city?.timeZone
          let wait = TodayEnvironmentRefreshSchedule.sleepInterval(
            refreshedDayKey: timeZone.map { HebcalDayTransport.dateKey(requestedAt, timeZone: $0) },
            currentDayKey: timeZone.map { HebcalDayTransport.dateKey(completedAt, timeZone: $0) },
            now: completedAt, timeZone: timeZone)
          do { try await Task.sleep(for: .seconds(wait)) } catch { break }
        } while !Task.isCancelled
      }
      .onChange(of: weatherEnabled) { _, enabled in
        if !enabled { model.showWeather = false }
      }
  }
}

public struct TodayEnvironmentHeader: View {
  @Environment(EnvironmentState.self) private var model: EnvironmentState?
  @Environment(\.locale) private var locale
  private let suppliedDate: Date?
  @AppStorage(Keys.city) private var cityData = Data()
  @AppStorage(Keys.weather) private var weatherEnabled = true

  /// Standalone hosts, including macOS, retain the original per-minute clock.
  public init() {
    suppliedDate = nil
  }

  /// A host that already owns a per-minute timeline supplies that same tick.
  public init(now: Date) {
    suppliedDate = now
  }

  public var body: some View {
    if let suppliedDate {
      content(at: suppliedDate)
    } else {
      TimelineView(.everyMinute) { tick in
        content(at: tick.date)
      }
    }
  }

  @ViewBuilder private func content(at now: Date) -> some View {
    let selected = chosenCity(cityData)
    let solar = model?.validSolar(at: now, selected: selected)
    let phase = SolarPhase.resolve(now: now, sunrise: solar?.sunrise, sunset: solar?.sunset)
    let start = title("Sunrise", "זריחה") + " " + time(solar?.sunrise, zone: selected?.timeZone)
    let end = title("Sunset", "שקיעה") + " " + time(solar?.sunset, zone: selected?.timeZone)
    VStack(alignment: .leading, spacing: LorvexDesign.Spacing.s) {
      if let model {
        ViewThatFits(in: .horizontal) {
          HStack { cityButton(model, selected); Spacer(minLength: LorvexDesign.Spacing.s); forecast(model, selected, now) }
          VStack(alignment: .leading) { cityButton(model, selected); forecast(model, selected, now) }
        }
      }
      LorvexSunArc(daylightProgress: phase.isDaylight ? phase.progress : nil,
        startLabel: start, endLabel: end)
        .frame(height: 112)
        .accessibilityIdentifier("today.sun")
      if selected != nil {
        Text(title("Sun times: Hebcal · Weather: MET Norway (CC BY 4.0)", "זמני השמש: Hebcal · מזג האוויר: MET Norway (CC BY 4.0)"))
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, LorvexDesign.Spacing.s)
  }

  private func cityButton(_ model: EnvironmentState, _ selected: ResolvedLocation?) -> some View {
    Button { model.showSettings = true } label: {
      Label(selected?.displayName ?? title("Choose city", "בחירת עיר"), systemImage: "location")
        .font(.subheadline)
        .foregroundStyle(.primary)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("today.environment.settings")
  }

  @ViewBuilder private func forecast(_ model: EnvironmentState, _ selected: ResolvedLocation?, _ now: Date) -> some View {
    if weatherEnabled, model.validWeather(at: now, selected: selected) {
      WeatherHeaderButton(display: model.display, textColor: .primary,
        accessibilityFormat: title("%@, %@", "%@, %@"),
        accessibilityHint: title("Open forecast", "פתיחת תחזית")) {
          model.showWeather = true
        }
        .accessibilityIdentifier("today.environment.weather")
    }
  }

  private func title(_ en: String, _ he: String) -> String {
    locale.language.languageCode?.identifier == "he" ? he : en
  }
  private func time(_ value: Date?, zone: TimeZone?) -> String {
    guard let value, let zone else { return "—" }
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = zone
    formatter.timeStyle = .short
    return formatter.string(from: value)
  }
}

private struct EnvironmentSettings: View {
  @Binding var cityData: Data
  @Binding var weatherEnabled: Bool
  @Binding var skyEnabled: Bool
  @StateObject private var search = CitySearchService()
  @State private var query = ""
  @State private var resolving = false
  @State private var failure = false
  @State private var resolutionTask: Task<Void, Never>?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.locale) private var locale
  private func title(_ en: String, _ he: String) -> String {
    locale.language.languageCode?.identifier == "he" ? he : en
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Toggle(title("Weather", "מזג אוויר"), isOn: $weatherEnabled)
          Toggle(title("Live sky background", "רקע שמיים חי"), isOn: $skyEnabled)
        }
        Section {
          TextField(title("Search for a city", "חיפוש עיר"), text: $query)
            .onChange(of: query) { _, value in search.updateQuery(value) }
            .disabled(resolving)
          if resolving || search.isSearching { ProgressView() }
          if failure { Text(title("Could not resolve this city. Please try again.", "לא ניתן לאתר את העיר. נא לנסות שוב.")).foregroundStyle(.secondary) }
          ForEach(search.suggestions) { suggestion in
            Button {
              resolving = true; failure = false
              resolutionTask?.cancel()
              resolutionTask = Task {
                do {
                  let city = try await search.resolve(suggestion: suggestion)
                  guard !Task.isCancelled else { return }
                  let data = try JSONEncoder().encode(city)
                  UserDefaults.standard.removeObject(forKey: Keys.solarCache)
                  cityData = data
                  search.clear(); dismiss()
                } catch {
                  guard !Task.isCancelled else { return }
                  failure = true
                }
                resolving = false
              }
            } label: {
              VStack(alignment: .leading) {
                Text(suggestion.title)
                if !suggestion.subtitle.isEmpty { Text(suggestion.subtitle).font(.caption).foregroundStyle(.secondary) }
              }
            }
            .disabled(resolving)
          }
          if let city = chosenCity(cityData) {
            Button(role: .destructive) {
              // A pending replacement city must not restore a selection after removal.
              resolutionTask?.cancel()
              resolutionTask = nil
              resolving = false
              failure = false
              cityData = Data()
              UserDefaults.standard.removeObject(forKey: Keys.solarCache)
            } label: { Text(title("Remove city", "הסרת עיר") + " — " + city.displayName) }
          }
        } footer: {
          Text(title("City search uses Apple Maps. Selecting a city sends its coordinates to MET Norway and Hebcal for weather and sunlight times. No task or calendar data is sent. Your selection is stored on this device.",
            "חיפוש העיר משתמש ב־Apple Maps. בחירת עיר שולחת את הקואורדינטות שלה ל־MET Norway ול־Hebcal לצורך מזג האוויר וזמני השמש בלבד. לא נשלחים נתוני משימות או יומן. הבחירה נשמרת במכשיר זה."))
        }
      }
      .navigationTitle(title("Today appearance", "תצוגת היום"))
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(title("Done", "סיום")) { dismiss() }
        }
      }
      .onDisappear { resolutionTask?.cancel(); search.clear() }
    }
    #if os(macOS)
    .frame(minWidth: 380, idealWidth: 440, minHeight: 440)
    #endif
  }
}
