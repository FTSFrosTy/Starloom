# Listening parties v2: requests, search, your own songs, YouTube

Guests (and the host) can add music to a party three ways:

1. **Search the host's library** and request a song.
2. **Send one of your own songs**: the guest's file is uploaded to the host for
   this party only, then plays for everyone like any other song.
3. **Paste a YouTube link**: everyone plays the video through **YouTube's own
   embedded player** (IFrame Player API), kept in step with the party. Starloom
   never downloads or rebroadcasts YouTube audio. That's a hard rule: no yt-dlp,
   no extracting stream URLs, no proxying googlevideo.com.

Existing code to read first: `lib/services/party.dart` (host web service,
guest sync loop), `lib/services/player_service.dart` (queue, `playNext`,
`addToQueue`, `queuedAhead`, `remote` map), `lib/services/party_types.dart`
(shared types: `PartyItem`, `RemoteSong`, `youTubeId()`), `lib/widgets/party.dart`
(party sheet + corner pill), `lib/widgets/clay.dart` + `lib/theme/palette.dart`
(look: `ClayButton`, `ClayBox`, `Clay.title/book`, colors `Clay.candle/bone/ash/
plum/bruise/rose`).

No Flutter SDK is installable in the sandbox. Compile-check by pushing your
branch (`party-<name>`): `.github/workflows/analyze.yml` runs `flutter analyze`
on it. Fetch errors with
`gh api repos/FTSFrosTy/Starloom/actions/runs/<id>/jobs` and
`gh api repos/FTSFrosTy/Starloom/actions/jobs/<job id>/logs`.

## How the pieces fit

The host's party service (`PartyService._handle` in party.dart) serves
everything under `/p/<token>/`. It already calls
`PartyQueue.handle(req, what)` first for every request; anything it returns
`true` for is done. `what` is the path segment after the token.

### HTTP protocol (all under `/p/<token>/`)

| Route | Who calls | Request | Response JSON |
|---|---|---|---|
| `GET search?q=<text>` | guests | | `{"results": [RemoteSong…]}`, at most 40, host library only, matches title/artist/album (case-insensitive, all words must match). Empty q → `[]`. |
| `POST request` | guests | JSON `{"by": name, "kind": "song", "id": hostSongId}` or `{"by": name, "kind": "youtube", "url": "<YouTube link>"}` | `{"ok": true, "item": PartyItem, "pending": bool}` or `{"ok": false, "error": "…"}` |
| `POST upload?by=&title=&artist=&name=<file name>` | guests | raw audio bytes as the body, `Content-Length` required, max 80 MB, extension from `name` must be an audio type (mp3, m4a, aac, flac, wav, ogg, opus, alac, aiff) | same as `request` |
| `GET queue` | guests, page | | `{"items": [PartyItem…], "autoAccept": bool}` (not-yet-played and recent items, newest last, at most 50) |
| `POST ytinfo` | the YouTube player pages | JSON `{"v": videoId, "durationMs": n}` or `{"v": videoId, "error": code}` (`"player": 1` when the player itself failed, e.g. 153), plus `"k"` from the host panel's URL | `{"ok": true}` |
| `GET yt?v=<id>[&role=host]` | app webviews | | HTML (served by party.dart via `partyYouTubeHtml`) |
| `GET state` (exists) | everyone | | now also has, inside `song`: `"kind": "song"/"upload"/"youtube"`, `"yt": videoId or null`, `"by": requester name or null` |

All JSON responses: `Content-Type: application/json`. Bad input → 400 with
`{"ok": false, "error": "…"}`. Guests' names are cut to 32 chars.

### YouTube items: how timing works

The host's player (mpv) can't play YouTube. So a YouTube item goes into the
host's normal queue as a **stand-in song**: `Song(id: 'yt::<videoId>::<n>',
path: <workDir>/silence.wav, title/artist from YouTube's public oEmbed
endpoint `https://www.youtube.com/oembed?url=…&format=json` (title,
author_name), durationMs = 0 until known)`. The silent WAV is long (1 hour,
4 kHz mono 8-bit ≈ 14 MB, generated once into `workDir`). Register the stand-in
in `player.remote[id]` so the player shows its title.

So the host's play/pause/seek/skip and the party clock all work unchanged:
`state.posMs` is the position in the video. Everyone's YouTube player (the
host's own panel, guests' panels, browser guests) keeps itself in step with
`state` exactly like the audio guests do (poll `state` each second, clock
offset from `time`, seek when off by > 1.5 s, play/pause to match).

When a player page learns the video's length it POSTs `ytinfo`; the host
records it (`PartyItem.durationMs` and the stand-in Song's `durationMs`).
`PartyQueue.tick()` (called each second) skips to the next song when the
stand-in's position reaches the duration (or right away if `ytinfo` reports an
error, e.g. embedding disabled: 101/150/153). If it's the last thing queued,
pause instead.

The host hears YouTube through its own panel: party.dart sets
`PartyService.youtubeUrl` to `http://127.0.0.1:<port>/p/<token>/yt?v=<id>&role=host`
while a stand-in is current. Guests' party.dart sets `youtubeUrl` to
`<base>/yt?v=<id>` and pauses their own player. The app shows
`PartyYouTubeOverlay`, a webview of `youtubeUrl`.

## Who builds what (each in their own files only)

### A. Host queue: `lib/services/party_queue.dart`

Replace the stub, keeping its public API (party.dart already calls it):
`PartyQueue({library, player, workDir, hostName})`, `autoAccept`, `items`,
`pending`, `handle(req, what)`, `addYouTube(url, by:)`, `approve(key)`,
`deny(key)`, `setAutoAccept(v)`, `youTubeIdOf(Song?)`, `itemOf(Song?)`,
`tick()`, `close()`. It's a `ChangeNotifier`, so notify on every change.

- Requests go into the host's queue **after the current song and after
  earlier requests** (fair order), not at the very end of the playlist. Use the
  player's existing "play next" machinery (`playNext` / `queuedAhead`); read
  player_service.dart to get the order right.
- `autoAccept` off → items wait as `pending` until `approve`.
- Uploads: stream the body to `<workDir>/uploads/<key><ext>` (never load
  80 MB into memory), enforce the size limit while streaming, delete on
  `deny` and in `close()`. Make a `Song` for it (id `up::<key>`, title/artist
  from the query, fall back to the file name) and register it in
  `player.remote`.
- Limits: at most 5 pending/queued items per guest name; reject duplicates of
  something already queued and not yet played.
- Status: mark items `playing`/`played` as the player moves through them
  (`tick()` can compare `player.current?.id` with `item.songId`).
- `close()` deletes `workDir/uploads` and forgets everything (keep
  `silence.wav` for next time).
- The `search` route reads the library (`library.songs`, check Library's real
  API) and returns `RemoteSong`s (`art: song.artKey != null`).

### B. Web pages: `lib/services/party_page.dart`

- `partyPageHtml(title:, desc:)`: keep everything that works now (Open in
  Starloom button, Listen in this browser, sync loop) and add:
  - a **search box** (debounced, `search?q=`) with results that each have a
    **Request** button (`POST request`);
  - a **YouTube link** field + Add (`POST request` kind youtube);
  - **Send a song from this device** (file input → `POST upload` with
    `fetch(…, {method:'POST', body:file})`, progress text if possible);
  - an **Up next** list from `GET queue` (refresh every 3 s), showing who
    asked for each and "waiting for the host" for pending ones;
  - when `state.song.yt` is set: hide the audio player and show a synced
    YouTube player (IFrame API, `https://www.youtube.com/iframe_api`,
    `playerVars: {playsinline:1, controls:0, rel:0, modestbranding:1}`),
    following state like the audio path; POST `ytinfo` with the duration when
    it's known, or the error code on `onError`. In the browser the user's
    "Listen in this browser" click is the gesture that allows playback.
- `partyYouTubeHtml(host:)`: a full-window page with just the synced YouTube
  player (black background, video fills the window, 16:9). It follows `state`
  the whole time (when the song changes to another video, load that one; when
  it isn't a YouTube item, stop and show nothing). Use the page's own origin
  for the API calls (`location.pathname` minus `/yt`). Autoplay: call
  `playVideo()`; the app's webview allows media without a gesture. POST
  `ytinfo` like above.
- All JS lives inside Dart `'''` strings: escape every `$` as `\$` unless it's
  meant as Dart interpolation. Escape user text before putting it in HTML (in
  JS, use `textContent`, never `innerHTML` with names/titles).

### C. App UI + guest client

Files: `lib/services/party_client.dart`, `lib/widgets/party_requests.dart`,
`lib/widgets/youtube_panel.dart`, and `pubspec.yaml` (add the webview package).
Keep the stubs' public API: `PartyClient(base, name)` with `search`,
`requestSong`, `requestYouTube`, `uploadSong(Song, onProgress:)`, `queue`,
`artUrl`; `showPartyRequests(context)`; `PartyHostRequests`;
`PartyYouTubeOverlay`.

- `PartyClient`: `dart:io` HttpClient, 10–15 s timeouts, send `by` = `name`.
  `uploadSong` streams the file (`File(s.path).openRead()`), sets
  Content-Length, reports progress; refuse songs whose path starts with http
  (streamed from the PC, no local file) with a friendly message.
- `showPartyRequests(context)`: a bottom sheet (use the root navigator like
  `showParty` in widgets/party.dart). If `PartyService.instance.client != null`
  (guest): three tabs: **Their songs** (search box → results with cover from
  `artUrl`, Request button), **YouTube** (paste field + Paste button + Add),
  **Your songs** (search your own library, Send button with upload progress).
  Below: Up next (from `client.queue()`, refresh every 3 s while open). If
  hosting (`PartyService.instance.queue != null`): just the YouTube tab
  (calls `queue.addYouTube(url, by: PartyService.instance.name)`).
  Show results/errors as text in the sheet.
- `PartyHostRequests`: listens to `PartyService.instance` (and its `queue`);
  shows a switch "Let guests add songs without asking" (`setAutoAccept`), the
  pending requests with ✓ / ✕ (`approve`/`deny`), and the last few queued
  ones with who asked. Hidden when not hosting.
- `PartyYouTubeOverlay`: listens to `PartyService.instance`; when
  `youtubeUrl != null`, shows a floating rounded panel (bottom-left, 16:9,
  about 360 px wide on PC and full width minus margins on phones, with a
  minimise button that shrinks it to a small 160 px pill but **keeps the
  webview alive and playing**). Use `flutter_inappwebview` (works on iOS and
  Windows/WebView2): allow inline media without a user gesture
  (`mediaPlaybackRequiresUserGesture: false`, `allowsInlineMediaPlayback:
  true`), transparent/black background. Reload when the URL changes. It sits
  in `MaterialApp.builder` above the Navigator: no Tooltips (no Overlay
  there), wrap in `Material(type: MaterialType.transparency)`.
- iOS: background audio from a webview stops when the screen locks; that's
  expected, just say so in the panel ("YouTube pauses if your screen locks").

## Done means

- Your branch passes `analyze.yml` (no errors).
- Don't edit files owned by another part. If you truly need a change in
  party.dart, describe it in your final report instead.

## YouTube hardening (Dec 1)

- The embed iframe is built by hand with `referrerpolicy="strict-origin-when-cross-origin"`,
  `origin` and `widget_referrer`, so YouTube always knows the embedding site (fixes error 153).
- Autoplay: if the video hasn't started 2.5 s after we asked, it's muted and played,
  and a **Tap for sound** button appears.
- Only errors about the video (2, 100, 101, 150) skip it. Player errors (152, 153, 5…)
  are reported with `player: 1` and never skip on their own.
- The host trusts `ytinfo` only from its own panel (`k=` in its URL, `PartyQueue.ytKey`).
  Guests' reports are used only if the host's panel says nothing for 20 s.
- The silent stand-in is 6 hours (2 kHz 8-bit mono, ~43 MB).
- The panel can be dragged to any corner (grip button next to minimise).
- **Solo YouTube** (`lib/services/youtube_solo.dart`): Home › ▶ button › paste a link. A loopback-only
  web server (127.0.0.1, random token path) serves a page with YouTube's own embedded player, shown in
  the same floating panel with a close button. Your music pauses. Refused while in a party.

## YouTube search (Dec 1)

- `lib/services/youtube_search.dart`: YouTube Data API v3 search with the user's own free key
  (saved in `youtube.json`). `search` + `videos?part=contentDetails` = 101 units of 10,000/day,
  so ~99 searches a day; results cached 6 h; 20 searches/minute cap. Only embeddable videos.
- `GET ytsearch?q=` on the party (party_queue.dart): the host searches with its key for guests.
  Without a key: `{needKey: true, searchPage}`.
- Party web page: one box ("Song name, or paste a YouTube link") searches the host's music live;
  "Search YouTube for …" button (on demand, to save quota); a pasted link shows "Add" at once;
  without a key it links to YouTube's own search page.
- App: `lib/widgets/youtube_picker.dart` (party YouTube tab + Home's "Play a YouTube link"):
  search, paste button, clipboard link auto-fills (also when coming back from YouTube),
  Open YouTube (url_launcher), "Turn on YouTube search" key setup with plain steps.

## Videos that only play on YouTube (Dec 2)

Some owners (often labels, e.g. official music videos) turn off playing outside YouTube.
oEmbed answers 401 for those (`checkYouTubeVideo`). Instead of failing, Starloom plays the same
song another way: the host's/your own library copy (`findLocalCopy`), else another upload found
with search (`findPlayableVersion`: prefers "- Topic" audio, lyric/audio uploads, skips remixes),
and says so in a note. Without a search key the title can't be looked up, so it asks to turn
search on. If the player refuses mid-play (error 101/150), the host's panel report (party) or the
solo page's `ytRefused` JS handler triggers the same swap.

## The player page lives on the web (Dec 2)

Tested on Jacob's PC: Juice WRLD's official video plays fine embedded on a real site but YouTube
answers "Video unavailable" when the embedding page is `http://127.0.0.1` (labels block
local/IP embedders; no referrer at all gives 153). So the panel now loads
`https://ftsfrosty.github.io/Starloom/player.html` (`site/player.html`, published to `gh-pages` by
`.github/workflows/pages.yml`). The app drives it: party → `window.starloom.sync({v,pos,playing})`
every 0.7 s from `PartyService.youtubeNow`; solo → `?mode=solo&v=`. The page reports back through
the `starloomYt` handler (`page`, `ready`, `duration`, `error` with YouTube's code, `state`,
`muted`); the host's panel feeds `PartyQueue.panelReport`. If the page doesn't say hello within
12 s (offline, blocked), the panel falls back to the app's own local page for the rest of the run.
Swaps for refused videos happen at most once (solo `_swapped`, party `_ytFromSwap`), no loops.

## YouTube songs in the normal player

- A YouTube video is a real song (`yt:<videoId>`, `lib/services/youtube_tracks.dart`): now-playing bar,
  queue, next/previous, shuffle, media keys, lock screen, cover art (the video thumbnail). Its file is a
  silent WAV of the video's length; the floating panel plays the real video through YouTube's embedded
  player (site/player.html in sync mode) and follows the player: play/pause, seek, skip, volume.
  Nothing is downloaded from YouTube except the thumbnail. Songs are saved in `youtube_songs.json` and
  resolved through `Library.extraLookup`, so the queue survives restarts.
- Blocked videos (101/150) swap once for your own copy or another upload, else they're skipped.
- Lyrics (lib/services/online_lyrics.dart): every song without its own lyrics (files, imports, party songs,
  YouTube songs) looks up LRCLIB (lrclib.net, free, no key) by the cleaned song name and artist, then by the
  file name, preferring the closest length. Synced lyrics (LRCLIB or a .lrc file) follow the song and lines
  can be tapped to seek; results are cached in lyrics_cache.json (misses retried after 3 days).
- No ads: only with YouTube Premium. Settings › YouTube › Sign in to YouTube opens Google's own sign-in in
  the same webview storage as the player. Google can refuse sign-in in embedded browsers; on iPhone,
  Apple's tracking protection may keep the sign-in away from the embedded player. No ad blocking.
