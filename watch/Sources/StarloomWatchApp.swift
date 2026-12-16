import SwiftUI

@main
struct StarloomWatchApp: App {
  @StateObject private var library = WatchLibrary.shared
  @StateObject private var player = WatchPlayer.shared
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environmentObject(library)
        .environmentObject(player)
    }
    .onChange(of: scenePhase) { _, phase in
      // Listening history: keep the listen in progress, and send what the
      // phone hasn't confirmed yet whenever the app comes back.
      if phase == .active {
        WatchListens.shared.sendPending()
      } else {
        WatchListens.shared.flush()
      }
    }
  }
}
