# Starloom on your Apple Watch

The watch app is a small player of its own. Your iPhone copies playlists
onto the watch, and after that the watch plays them through AirPods with
the phone left at home. Bass and EQ work on the watch too.

## Why there's a separate installer

Sideloadly installs the iPhone app fine, but with a free Apple ID it leaves
the watch part out. **Starloom Watch Installer** is a Windows app that
installs the same `Starloom.ipa` and puts the watch part on the watch too.

## What the installer is, in plain words

- It's **iloader**, an open-source sideloading app (like Sideloadly), using a
  fork that adds Apple Watch support:
  [AndreySemjonov/iloader](https://github.com/AndreySemjonov/iloader),
  based on [nab138/iloader](https://github.com/nab138/iloader).
- We don't download someone else's .exe. GitHub builds it from that
  project's source code, pinned to one exact version we looked at, in this
  repo's **Build watch installer** workflow. The build log is public.
- It asks for your **Apple ID and password**, the same as Sideloadly does.
  It uses them to sign in to Apple's free developer service, which signs the
  app so your iPhone and watch will run it.
- Like Sideloadly and every free sideloader, it gets help signing in from an
  "anisette" service: a small server that makes the login look like it comes
  from a Mac. It sends that server device info for the login, **not** your
  password. The project doesn't say which anisette server it uses, so if you
  want to be extra careful, use a spare Apple ID (it costs nothing).
- It saves your login on this PC so it can renew the app before the 7 days
  run out. You can sign out in the app.

## Install (once, about 5 minutes)

1. On the PC, install **iTunes** (from Apple's website or the Microsoft
   Store). The installer needs Apple's phone drivers that come with it.
2. Download both files:
   - `Starloom.ipa` from the [newest Starloom build](https://github.com/FTSFrosTy/Starloom/releases/latest)
   - `Starloom-Watch-Installer.exe` from the [watch installer release](https://github.com/FTSFrosTy/Starloom/releases/tag/watch-installer)
3. Plug in the iPhone with a cable and unlock it. Tap **Trust** if it asks.
   Keep the watch on your wrist (or on its charger), unlocked, and near the phone.
4. Open `Starloom-Watch-Installer.exe`. Windows may say "Windows protected
   your PC" because the .exe isn't signed by a company: click
   **More info › Run anyway**.
5. Sign in with your Apple ID.
6. Choose to install your own IPA ("Import IPA") and pick `Starloom.ipa`.
   It installs on the iPhone, then on the watch.
7. On the iPhone: **Settings › General › VPN & Device Management**, tap your
   Apple ID and **Trust**. If iOS asks for **Developer Mode**
   (Settings › Privacy & Security), turn it on and restart; the watch may ask
   for the same in its Settings.
8. If Starloom isn't on the watch yet: open the **Watch** app on the iPhone ›
   My Watch › scroll to **Available Apps** › Starloom › **Install**.

## Put music on it

1. iPhone: Starloom › **Settings › Apple Watch**.
2. Turn on the playlists you want (or "Everything").
3. Leave the watch on its charger near the phone; copying is much faster
   that way. New songs in those playlists follow along by themselves.
4. On the watch: open Starloom, connect AirPods, play.

## Using it on the watch

- **Swipe up and down** between Now Playing, Library and EQ.
- **Digital Crown** = volume (the ring around the play button).
- The list button under the controls opens the **queue**. Tap a song to jump
  to it, swipe it left to remove it.
- In any song list, **swipe a song left** for *Play next* or *Add to queue*.
- **Repeat** cycles off → all → one.
- It remembers the queue and where you were, even after the watch restarts.
- **Complication:** long-press the watch face › Edit › Complications ›
  Starloom. It's a moon that opens the app.

## Every 7 days

A free Apple ID signs apps for 7 days. Before they run out, plug in the
phone and install again. The installer can also renew the iPhone app by
itself while it runs in the tray; it doesn't say whether that covers the
watch part, so if the watch app stops opening, install again. Your songs and
playlists stay put.
