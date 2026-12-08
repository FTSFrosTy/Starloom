# Installing Starloom

Starloom is a music player for your own music files (.mp3, .m4a, .flac and so on). It runs on Windows PCs and iPhones. Everything comes from one place: the **[latest release on GitHub](https://github.com/FTSFrosTy/Starloom/releases/latest)**.

## Windows PC

1. Download **[Starloom-Setup.exe](https://github.com/FTSFrosTy/Starloom/releases/latest/download/Starloom-Setup.exe)**.
2. Run it. It installs just for you, so it doesn't ask for an admin password.
   - Windows may say "Windows protected your PC" because the app isn't signed by a big company. Click **More info → Run anyway**.
3. Open Starloom from the Start menu, then **Settings → Add folder** and pick the folder with your music.

**Updates:** Starloom checks GitHub by itself. When a new build is out, an **Update** pill shows up in the corner. Press it: Starloom downloads the new installer from GitHub, closes for a few seconds and reopens on the new version. Your library, playlists, likes and settings stay. You can also go to **Settings → About → Check for updates** to see what changed.

No-install version: [Starloom-Windows-portable.zip](https://github.com/FTSFrosTy/Starloom/releases/latest/download/Starloom-Windows-portable.zip) (unzip and run `Starloom.exe`; it doesn't update itself).

## iPhone

Apple only lets App Store apps install themselves, so on iPhone you install Starloom from a PC with **Sideloadly** (a free tool that signs the app with your own Apple ID and copies it to your phone).

1. On your PC, install [Sideloadly](https://sideloadly.io/) and download **[Starloom.ipa](https://github.com/FTSFrosTy/Starloom/releases/latest/download/Starloom.ipa)**.
2. Plug in your iPhone with a cable and unlock it. Tap **Trust** on the phone if it asks.
3. Drag `Starloom.ipa` into Sideloadly, type your Apple ID, and press **Start**.
4. First time only, on the iPhone:
   - **Settings → Privacy & Security → Developer Mode** → on (the phone restarts).
   - **Settings → General → VPN & Device Management** → tap your Apple ID → **Trust**.
5. Open Starloom, then **Settings → Add folder** and pick a folder with music, or copy songs in from your PC.

**Easier updates, no PC each time:** set up **SideStore** once and it updates and renews Starloom right on the phone. See **[sidestore.md](sidestore.md)**.

**Updates and the 7-day limit (Sideloadly):** with a free Apple ID, apps you install yourself stop opening after 7 days. Starloom tells you when it's close ("Reinstall within 2 days") and when a new build is on GitHub ("Build N is ready", with what changed). To update or renew, do steps 1 to 3 again with the newest `Starloom.ipa`. Reinstalling over the old app **keeps your songs, playlists and likes**. Don't delete the app first, because that removes them.

## Listening parties

One person hosts from their PC (**Devices → Listening party → Start**) and shares the link. Friends with Starloom press **Open in Starloom** on the party page; friends without it can listen right in the browser. Everyone can request songs and YouTube videos (played through YouTube's own player).

## Something's wrong?

- **The Update button says it couldn't update.** Press **Try again**. If it keeps failing, download `Starloom-Setup.exe` from the link above and run it; it updates in place. The installer log is at `%TEMP%\Starloom-update.log`.
- **"GitHub is busy."** GitHub limits how often an app can ask for updates. Wait an hour, or download the newest build from the release page.
- **The iPhone app won't open.** The 7 days have passed. Reinstall it with Sideloadly (your library stays).
