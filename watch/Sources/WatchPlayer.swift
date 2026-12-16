import AVFoundation
import Foundation
import MediaPlayer

/// EQ for the watch: bass, mids, treble and the hi-hat tamer.
struct EQSettings: Codable, Equatable {
  var bass: Double = 0      // 0...12 dB
  var mid: Double = 0       // -6...6 dB
  var treble: Double = 0    // -6...6 dB
  var hats: Bool = false
  var preset: String = "Flat"

  static let presets: [(String, Double, Double, Double)] = [
    ("Flat", 0, 0, 0),
    ("Bass Boost", 6, 0, 0),
    ("Bass Max", 10, -1, -1),
    ("V-Shape", 6, -2, 4),
    ("Vocals", -1, 3, 2),
    ("Treble", 0, 0, 5),
    ("Late Night", 3, 1, -3),
  ]
}

/// Off -> whole queue on loop -> one song on loop.
enum RepeatMode: String, Codable {
  case off, all, one
  var next: RepeatMode { self == .off ? .all : (self == .all ? .one : .off) }
  var icon: String { self == .one ? "repeat.1" : "repeat" }
}

/// Plays songs stored on the watch through AirPods / Bluetooth headphones,
/// with an EQ in between. Works with the phone left at home.
final class WatchPlayer: ObservableObject {
  static let shared = WatchPlayer()

  @Published private(set) var queue: [WSong] = []
  @Published private(set) var index = 0
  @Published private(set) var playing = false
  @Published private(set) var shuffle = false
  @Published var repeatMode: RepeatMode = .off { didSet { saveSession() } }
  @Published private(set) var sourceName = ""
  @Published var message: String?
  @Published var volume: Double = 0.85 {
    didSet {
      engine.mainMixerNode.outputVolume = Float(volume)
      UserDefaults.standard.set(volume, forKey: "volume")
    }
  }
  @Published var eq = EQSettings() {
    didSet {
      applyEQ()
      if let data = try? JSONEncoder().encode(eq) { UserDefaults.standard.set(data, forKey: "eq") }
    }
  }

  private var resumeAfterInterruption = false

  var current: WSong? { queue.indices.contains(index) ? queue[index] : nil }

  private let engine = AVAudioEngine()
  private let node = AVAudioPlayerNode()
  // The watch has no built-in EQ effect, so the EQ runs on the audio as it
  // is read from the file, a chunk at a time, on this queue.
  private let io = DispatchQueue(label: "starloom.watch.audio")
  private let dsp = EQProcessor()
  private var file: AVAudioFile?
  private var inFlight = 0
  private var reachedEnd = false
  private var format: AVAudioFormat?
  private var startFrame: AVAudioFramePosition = 0
  private var generation = 0
  private var sessionReady = false
  private var original: [WSong] = []
  /// Where to pick up when nothing is loaded yet (after a relaunch) or the
  /// engine was stopped while paused.
  private var heldPosition: Double?
  /// Songs in a row that wouldn't open, so a bad queue can't loop forever.
  private var failStreak = 0
  private var lastSave = Date.distantPast
  /// Listening history (sent to the iPhone for Rewind).
  private let listens = WatchListens.shared

  init() {
    if let data = UserDefaults.standard.data(forKey: "eq"), let e = try? JSONDecoder().decode(EQSettings.self, from: data) {
      eq = e
    }
    if UserDefaults.standard.object(forKey: "volume") != nil {
      volume = UserDefaults.standard.double(forKey: "volume")
    }
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: nil)
    engine.mainMixerNode.outputVolume = Float(volume)
    setUpRemote()
    restoreSession()
    // Keep the saved position fresh while playing, in case the app is killed.
    Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      if self?.playing == true { self?.saveSession(force: true) }
    }
    // Listening history: counts the time that really played, once a second.
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      self?.recordListen()
    }
    NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
      guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
      if type == .began {
        self.resumeAfterInterruption = self.playing
        self.pause()
      } else if self.resumeAfterInterruption,
                let o = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) {
        // A call or alarm ended: carry on like other music apps.
        self.resumeAfterInterruption = false
        self.resume()
      }
    }
    NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
      // AirPods taken out / disconnected: pause like every music app.
      guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
      self?.pause()
      self?.sessionReady = false
    }
    NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
      guard let self else { return }
      if self.playing { self.load(self.index, autoplay: true, at: self.position) }
    }
  }

  // MARK: EQ

  func applyPreset(_ p: (String, Double, Double, Double)) {
    eq = EQSettings(bass: p.1, mid: p.2, treble: p.3, hats: eq.hats, preset: p.0)
  }

  /// New EQ takes effect from the next chunk (a fraction of a second).
  private func applyEQ() {
    let s = eq
    let sr = format?.sampleRate ?? 44100
    io.async { self.dsp.configure(s, sampleRate: sr) }
  }

  // MARK: Playback

  /// The watch only plays through Bluetooth headphones; activating the
  /// session shows the "connect AirPods" picker if none are connected.
  private func ensureSession(_ done: @escaping (Bool) -> Void) {
    if sessionReady { done(true); return }
    let s = AVAudioSession.sharedInstance()
    do {
      try s.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
    } catch {
      message = "Audio setup failed"
      done(false)
      return
    }
    s.activate(options: []) { ok, _ in
      DispatchQueue.main.async {
        self.sessionReady = ok
        self.message = ok ? nil : "Connect AirPods or Bluetooth headphones to play"
        done(ok)
      }
    }
  }

  func play(_ songs: [WSong], at i: Int, from name: String, shuffled: Bool = false) {
    guard !songs.isEmpty else { return }
    // A new queue: whatever was playing ends here.
    recordListen()
    listens.switchTo(nil)
    original = songs
    sourceName = name
    failStreak = 0
    shuffle = shuffled
    if shuffled {
      var rest = songs
      let first = rest.remove(at: min(i, rest.count - 1))
      queue = [first] + rest.shuffled()
      index = 0
    } else {
      queue = songs
      index = min(i, songs.count - 1)
    }
    ensureSession { ok in if ok { self.load(self.index, autoplay: true) } }
  }

  func toggle() { playing ? pause() : resume() }

  func pause() {
    guard playing else { return }
    recordListen()
    heldPosition = position
    node.pause()
    playing = false
    updateNowPlaying()
    saveSession(force: true)
    listens.flush()
  }

  func resume() {
    guard current != nil else { return }
    ensureSession { ok in
      guard ok else { return }
      if self.file == nil || !self.engine.isRunning {
        self.load(self.index, autoplay: true, at: self.position)
        return
      }
      self.node.play()
      self.playing = true
      self.updateNowPlaying()
    }
  }

  func next() {
    guard !queue.isEmpty else { return }
    failStreak = 0
    load(index + 1 < queue.count ? index + 1 : 0, autoplay: playing || index + 1 < queue.count)
  }

  func previous() {
    guard !queue.isEmpty else { return }
    if position > 3 { seek(to: 0); return }
    load(max(0, index - 1), autoplay: playing)
  }

  func jump(to i: Int) {
    failStreak = 0
    ensureSession { ok in if ok { self.load(i, autoplay: true) } }
  }

  /// Puts a song right after the current one (behind other "play next"s).
  func playNext(_ s: WSong) {
    guard current != nil else { play([s], at: 0, from: s.title); return }
    queue.insert(s, at: min(queue.count, index + 1 + upNextCount))
    upNextCount += 1
    if let cur = current, let o = original.firstIndex(of: cur) { original.insert(s, at: o + 1) }
    flash("Playing next: \(s.title)")
    saveSession(force: true)
  }

  /// Adds a song at the end of the queue.
  func addToQueue(_ s: WSong) {
    guard current != nil else { play([s], at: 0, from: s.title); return }
    queue.append(s)
    original.append(s)
    flash("Added to queue")
    saveSession(force: true)
  }

  func removeFromQueue(at i: Int) {
    guard queue.indices.contains(i), i != index else { return }
    if i > index && i <= index + upNextCount { upNextCount -= 1 }
    let s = queue.remove(at: i)
    if i < index { index -= 1 }
    if let o = original.firstIndex(of: s) { original.remove(at: o) }
    saveSession(force: true)
  }

  /// Shows a short note under the controls for a few seconds.
  func flash(_ text: String) {
    message = text
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      if self?.message == text { self?.message = nil }
    }
  }

  /// Hand-queued songs waiting right after the current one.
  private var upNextCount = 0

  func seek(to seconds: Double) {
    load(index, autoplay: playing, at: max(0, min(seconds, duration - 0.5)))
  }

  func toggleShuffle() {
    guard let cur = current else { shuffle.toggle(); return }
    shuffle.toggle()
    if shuffle {
      var rest = queue
      rest.remove(at: index)
      queue = [cur] + rest.shuffled()
      index = 0
    } else {
      queue = original
      index = original.firstIndex(of: cur) ?? 0
    }
    upNextCount = 0
    saveSession(force: true)
  }

  var duration: Double {
    guard let f = file else { return Double(current?.durationMs ?? 0) / 1000 }
    return Double(f.length) / f.processingFormat.sampleRate
  }

  var position: Double {
    if let h = heldPosition, !playing || file == nil { return h }
    guard let f = file else { return 0 }
    let sr = f.processingFormat.sampleRate
    if let nt = node.lastRenderTime, let pt = node.playerTime(forNodeTime: nt) {
      return min(duration, Double(startFrame + pt.sampleTime) / sr)
    }
    return Double(startFrame) / sr
  }

  private func load(_ i: Int, autoplay: Bool, at seconds: Double = 0) {
    guard queue.indices.contains(i) else { return }
    // Count what played up to here; a different queue slot is a new listen
    // (the same slot again is a seek, which isn't).
    recordListen()
    if i != index { listens.switchTo(queue[i]) }
    generation += 1
    let gen = generation
    node.stop()
    if i != index, upNextCount > 0 { upNextCount = max(0, upNextCount - abs(i - index)) }
    index = i
    heldPosition = nil
    let song = queue[i]
    do {
      let f = try AVAudioFile(forReading: WatchLibrary.shared.url(of: song))
      file = f
      let fmt = f.processingFormat
      if format == nil || format! != fmt {
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        format = fmt
      }
      startFrame = AVAudioFramePosition(seconds * fmt.sampleRate)
      guard f.length - startFrame > 0 else { finished(); return }
      let s = eq
      io.sync {
        f.framePosition = startFrame
        inFlight = 0
        reachedEnd = false
        dsp.configure(s, sampleRate: fmt.sampleRate)
        dsp.reset()
        // Keep about a second of audio queued ahead.
        for _ in 0..<4 { scheduleNext(f, gen: gen) }
      }
      if !engine.isRunning { try engine.start() }
      if autoplay {
        node.play()
        playing = true
      } else {
        playing = false
      }
      message = nil
      failStreak = 0
      // Counting goes on from where the song starts now (a seek's jump
      // isn't counted).
      listens.rebase()
      recordListen()
    } catch {
      playing = false
      failStreak += 1
      // A missing or broken file: skip it instead of stopping the music.
      if autoplay && failStreak < queue.count && queue.count > 1 {
        load(i + 1 < queue.count ? i + 1 : 0, autoplay: true)
        flash("Skipped \(song.title) (couldn't open it)")
        return
      }
      message = "Couldn't play \(song.title)"
    }
    updateNowPlaying()
    saveSession(force: true)
  }

  /// Reads, EQs and queues the next chunk. Runs on `io`.
  private func scheduleNext(_ f: AVAudioFile, gen: Int) {
    guard gen == generation, !reachedEnd else { return }
    guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 12000) else { return }
    do {
      try f.read(into: buf)
    } catch {
      buf.frameLength = 0
    }
    if buf.frameLength == 0 {
      reachedEnd = true
      if inFlight == 0 { DispatchQueue.main.async { if gen == self.generation { self.finished() } } }
      return
    }
    dsp.process(buf)
    inFlight += 1
    node.scheduleBuffer(buf, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
      guard let self else { return }
      self.io.async {
        guard gen == self.generation else { return }
        self.inFlight -= 1
        if self.reachedEnd {
          if self.inFlight == 0 { DispatchQueue.main.async { if gen == self.generation { self.finished() } } }
        } else {
          self.scheduleNext(f, gen: gen)
        }
      }
    }
  }

  private func finished() {
    // Played to the end: one listen done (each repeat-one loop is its own).
    recordListen()
    listens.reachedEnd()
    if repeatMode == .one { load(index, autoplay: true); return }
    if index + 1 < queue.count {
      load(index + 1, autoplay: true)
    } else if repeatMode == .all {
      load(0, autoplay: true)
    } else {
      playing = false
      load(0, autoplay: false)
    }
  }

  /// Hands the current position to the listening history.
  private func recordListen() {
    guard let s = current else { return }
    listens.position(position, of: s, durationMs: Int(duration * 1000))
  }

  // MARK: Remember where we were

  private struct Session: Codable {
    var queue: [String]
    var original: [String]
    var index: Int
    var position: Double
    var source: String
    var shuffle: Bool
    var repeatMode: RepeatMode
  }

  /// Saves the queue and position so reopening the app picks up where it
  /// left off. Cheap, but throttled while playing.
  func saveSession(force: Bool = false) {
    if !force && Date().timeIntervalSince(lastSave) < 10 { return }
    lastSave = Date()
    let s = Session(queue: queue.map(\.key), original: original.map(\.key), index: index,
                    position: position, source: sourceName, shuffle: shuffle, repeatMode: repeatMode)
    if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: "session") }
  }

  private func restoreSession() {
    guard let data = UserDefaults.standard.data(forKey: "session"),
          let s = try? JSONDecoder().decode(Session.self, from: data) else { return }
    let lib = WatchLibrary.shared.songs
    let q = s.queue.compactMap { lib[$0] }
    guard !q.isEmpty else { return }
    queue = q
    original = s.original.compactMap { lib[$0] }
    if original.isEmpty { original = q }
    // The song may have been removed from the watch since.
    if s.queue.indices.contains(s.index), let at = q.firstIndex(where: { $0.key == s.queue[s.index] }) {
      index = at
      heldPosition = s.position
    } else {
      index = min(s.index, q.count - 1)
    }
    sourceName = s.source
    shuffle = s.shuffle
    repeatMode = s.repeatMode
    updateNowPlaying()
  }

  // MARK: Lock screen / AirPods controls

  private func setUpRemote() {
    let c = MPRemoteCommandCenter.shared()
    c.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
    c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
    c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
    c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
    c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
    c.changePlaybackPositionCommand.addTarget { [weak self] e in
      guard let self, let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      self.seek(to: e.positionTime)
      return .success
    }
  }

  private func updateNowPlaying() {
    guard let s = current else {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      return
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: s.title,
      MPMediaItemPropertyArtist: s.artist,
      MPMediaItemPropertyAlbumTitle: s.album,
      MPMediaItemPropertyPlaybackDuration: duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
    ]
  }
}
