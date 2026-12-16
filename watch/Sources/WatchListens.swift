import Foundation
import WatchConnectivity

/// One listen of one song, in the same shape as the phone's `Listen`
/// (lib/services/listen_log.dart), so the phone can merge it as it is.
struct WListen: Codable, Equatable {
  var id: String
  var startedMs: Int64
  var tzMin: Int
  var songId: String
  var key: String
  var title: String
  var artist: String
  var album: String
  var durationMs: Int
  var listenedMs: Int
  var end: String // finished / skipped / stopped

  /// Property-list form for transferUserInfo (the phone's Listen.fromJson).
  var plist: [String: Any] {
    [
      "id": id,
      "startedMs": NSNumber(value: startedMs),
      "tzMin": tzMin,
      "songId": songId,
      "key": key,
      "title": title,
      "artist": artist,
      "album": album,
      "durationMs": durationMs,
      "listenedMs": listenedMs,
      "end": end,
      "device": "watch",
      "source": "starloom",
    ]
  }
}

/// Listening history on the watch. Same rules as the phone's ListenTracker:
/// time counts only while the song really plays (the position moves about
/// as fast as the clock; pauses add nothing, seeks jump too far to count),
/// a play is decided on the phone from the raw time (30 s, or half a song
/// under a minute), and every repeat-one loop is its own listen.
///
/// Finished listens wait in `listens.json` and go to the iPhone with
/// transferUserInfo; they are deleted here only once the phone says it has
/// them. Sending twice is harmless: the phone merges by id.
final class WatchListens {
  static let shared = WatchListens()

  private struct Store: Codable {
    var pending: [WListen]
    var open: WListen?
  }

  private let fileURL: URL
  /// Finished listens the phone hasn't confirmed yet.
  private(set) var pending: [WListen] = []
  /// The listen in progress.
  private var open: WListen?
  private var song: WSong?
  private var lastPosMs: Int?
  private var lastAt: TimeInterval?
  private var savedListened = 0
  /// When each pending id was last handed to WatchConnectivity.
  private var sentAt: [String: Date] = [:]

  /// How far the position may run ahead of the clock and still count.
  private let slackMs = 1500
  private let edgeMs = 3000
  /// Listens per transferUserInfo.
  private let batchSize = 100

  init() {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    fileURL = docs.appendingPathComponent("listens.json")
    if let data = try? Data(contentsOf: fileURL), let s = try? JSONDecoder().decode(Store.self, from: data) {
      pending = s.pending
      // A listen still open when the app was closed ended there.
      if var o = s.open {
        o.end = "stopped"
        if o.listenedMs >= 500 && !pending.contains(where: { $0.id == o.id }) { pending.append(o) }
      }
    }
    save()
  }

  // MARK: Following the player (main thread)

  /// A different song (or another copy of it in the queue) is loading.
  func switchTo(_ s: WSong?) {
    close(endNow())
    song = s
    rebase()
  }

  /// The song played to its end (repeat-one: the loop starts a new listen).
  func reachedEnd() {
    close("finished")
    rebase()
  }

  /// The next position reading is only a starting point (the player just
  /// jumped: a seek, a new song, a loop).
  func rebase() {
    lastPosMs = nil
    lastAt = nil
  }

  /// A position reading from the player (about once a second, and right
  /// before the player jumps somewhere else).
  func position(_ seconds: Double, of s: WSong?, durationMs: Int) {
    guard let s else { return }
    if song?.key != s.key { switchTo(s) }
    let p = Int((seconds * 1000).rounded())
    let now = ProcessInfo.processInfo.systemUptime
    defer {
      lastPosMs = p
      lastAt = now
    }
    guard let last = lastPosMs, let at = lastAt else { return }
    let d = p - last
    let wall = Int(((now - at) * 1000).rounded())
    if d > 0 && d <= wall + slackMs { count(d, s: s, durationMs: durationMs) }
  }

  private func count(_ ms: Int, s: WSong, durationMs: Int) {
    if var o = open {
      o.listenedMs += ms
      if o.durationMs <= 0 && durationMs > 0 { o.durationMs = durationMs }
      open = o
      // Keep the listen in progress on disk now and then, in case the app
      // is closed mid-song.
      if o.listenedMs - savedListened >= 15000 { save() }
      return
    }
    let startedMs = Int64((Date().timeIntervalSince1970 * 1000).rounded()) - Int64(ms)
    let startDate = Date(timeIntervalSince1970: Double(startedMs) / 1000)
    open = WListen(
      id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
      startedMs: startedMs,
      tzMin: TimeZone.current.secondsFromGMT(for: startDate) / 60,
      songId: "key:" + s.key,
      key: s.key,
      title: s.title,
      artist: s.artist,
      album: s.album,
      durationMs: durationMs > 0 ? durationMs : s.durationMs,
      listenedMs: ms,
      end: "stopped"
    )
    save()
  }

  private func endNow() -> String {
    guard let o = open else { return "stopped" }
    let dur = o.durationMs
    let at = lastPosMs ?? 0
    if dur > 0 { return at >= dur - edgeMs ? "finished" : "skipped" }
    return o.listenedMs >= 30000 ? "finished" : "skipped"
  }

  private func close(_ end: String) {
    guard var o = open else { return }
    open = nil
    o.end = end
    // Tiny blips (skipping through a list) aren't worth keeping.
    if o.listenedMs >= 500 { pending.append(o) }
    save()
    sendPending()
  }

  /// Saves the listen in progress (app going to the background).
  func flush() {
    if let o = open, o.listenedMs != savedListened { save() }
  }

  // MARK: Disk

  private func save() {
    savedListened = open?.listenedMs ?? 0
    let s = Store(pending: pending, open: open)
    if let data = try? JSONEncoder().encode(s) { try? data.write(to: fileURL, options: .atomic) }
  }

  // MARK: To the iPhone

  /// Hands unconfirmed listens to WatchConnectivity, which delivers them
  /// when the phone is around. Ones already queued (or sent a little while
  /// ago and not confirmed yet) aren't queued again.
  func sendPending() {
    guard WCSession.isSupported(), WCSession.default.activationState == .activated, !pending.isEmpty else { return }
    var inFlight = Set<String>()
    for t in WCSession.default.outstandingUserInfoTransfers {
      if let list = t.userInfo["listens"] as? [[String: Any]] {
        for l in list { if let id = l["id"] as? String { inFlight.insert(id) } }
      }
    }
    let now = Date()
    let due = pending.filter { l in
      if inFlight.contains(l.id) { return false }
      if let at = sentAt[l.id], now.timeIntervalSince(at) < 600 { return false }
      return true
    }
    guard !due.isEmpty else { return }
    var i = 0
    while i < due.count {
      let batch = Array(due[i..<min(i + batchSize, due.count)])
      WCSession.default.transferUserInfo(["listens": batch.map { $0.plist }])
      for l in batch { sentAt[l.id] = now }
      i += batchSize
    }
  }

  /// The phone saved these: they can go.
  func acknowledge(_ ids: [String]) {
    let done = Set(ids)
    guard !done.isEmpty else { return }
    let before = pending.count
    pending.removeAll { done.contains($0.id) }
    for id in done { sentAt[id] = nil }
    if pending.count != before { save() }
  }
}
