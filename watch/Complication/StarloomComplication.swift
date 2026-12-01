import SwiftUI
import WidgetKit

// Watch-face complication: a moon that opens Starloom when tapped.
// It shows no song info, because that would need a shared "app group",
// which free Apple IDs can't always sign. The system's own Now Playing
// complication already shows the song while Starloom plays.

struct LaunchEntry: TimelineEntry {
  let date: Date
}

struct LaunchProvider: TimelineProvider {
  func placeholder(in context: Context) -> LaunchEntry { LaunchEntry(date: .now) }

  func getSnapshot(in context: Context, completion: @escaping (LaunchEntry) -> Void) {
    completion(LaunchEntry(date: .now))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<LaunchEntry>) -> Void) {
    completion(Timeline(entries: [LaunchEntry(date: .now)], policy: .never))
  }
}

private let candle = Color(red: 0.95, green: 0.65, blue: 0.25)

struct StarloomComplicationView: View {
  @Environment(\.widgetFamily) private var family

  var body: some View {
    switch family {
    case .accessoryCorner:
      Image(systemName: "moon.stars.fill")
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(candle)
        .widgetLabel("Starloom")
    case .accessoryInline:
      Label("Starloom", systemImage: "moon.stars.fill")
    case .accessoryRectangular:
      HStack(spacing: 8) {
        Image(systemName: "moon.stars.fill")
          .font(.system(size: 26))
          .foregroundStyle(candle)
        VStack(alignment: .leading, spacing: 1) {
          Text("Starloom").font(.headline)
          Text("Tap to play").font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      }
    default:
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: "moon.stars.fill")
          .font(.system(size: 22, weight: .semibold))
          .foregroundStyle(candle)
      }
    }
  }
}

@main
struct StarloomComplication: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "StarloomLaunch", provider: LaunchProvider()) { _ in
      StarloomComplicationView()
        .containerBackground(for: .widget) { Color.clear }
    }
    .configurationDisplayName("Starloom")
    .description("Opens Starloom.")
    .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
  }
}
