# Updating Starloom on iPhone with SideStore (no PC each time)

With Sideloadly you need the PC every update and every 7 days. **SideStore** is an app on the iPhone that does the same job by itself: it re-signs Starloom with your Apple ID every few days so it never runs out, and it installs new Starloom builds from GitHub with an **Update** button. You set it up once with the PC, then the PC isn't needed.

## What each tool is (plainly)

- **SideStore**: free, open-source app store for apps you sign with your own Apple ID ([github.com/SideStore/SideStore](https://github.com/SideStore/SideStore)). It signs apps with your free developer certificate from Apple, the same thing Sideloadly does on the PC. It only installs apps from sources you add.
- **LocalDevVPN**: a free app from the App Store. SideStore needs it to talk to the iPhone's own install service. It is a "VPN" that only loops back to your own phone: it doesn't send your internet traffic anywhere. Turn it on when SideStore installs or refreshes.
- **iloader**: free, open-source PC app ([github.com/nab138/iloader](https://github.com/nab138/iloader)) that installs SideStore onto the phone and copies over the "pairing file" (the file that lets SideStore talk to your phone without the PC, like pressing "Trust This Computer").
- **iTunes** (from Apple's website, not the Microsoft Store): gives Windows the driver it needs to see the iPhone over the cable.
- **Starloom's source**: `https://github.com/FTSFrosTy/Starloom/releases/latest/download/starloom-source.json`. A small file on the GitHub release that tells SideStore which Starloom build is newest and where its download is. Nothing else.

SideStore, iloader and LocalDevVPN all sign in with your Apple ID only to get the free signing certificate from Apple. Using a spare Apple ID is fine too.

## One-time setup

1. **On the iPhone:** install **LocalDevVPN** from the App Store.
2. **On the PC:** install [iTunes](https://www.apple.com/itunes/) and [iloader](https://github.com/nab138/iloader/releases) (the Windows installer).
3. Plug in and unlock the iPhone. Tap **Trust** if it asks.
4. Open iloader, sign in with your Apple ID (approve the code on the phone), and choose **Install SideStore (Stable)**. Let it place the pairing file when it offers.
5. **On the iPhone:** Settings → General → VPN & Device Management → tap your Apple ID → **Trust**. (Developer Mode should already be on from Sideloadly.)
6. Open **LocalDevVPN** and tap Connect. Then open **SideStore**, allow local network and notifications, and sign in with the same Apple ID.
7. Add Starloom: in Starloom tap **Build N is ready → How → Add Starloom to SideStore**, or in SideStore go to **Sources → +** and paste the source link above.
8. In SideStore, open the Starloom source and tap **Get** (or **Update**).

## Each update after that

When Starloom says **Build N is ready**, tap **How → Open SideStore**, turn on LocalDevVPN if it's off, and tap **Update** next to Starloom in **My Apps**. No PC.

SideStore also refreshes Starloom (and itself) in the background before the 7 days run out, as long as LocalDevVPN can connect. If you see "Reinstall within 2 days" in Starloom, open SideStore and tap **Refresh All**.

## Good to know

- **Your library on the first switch:** SideStore may install Starloom as a separate app next to the Sideloadly one (it adds your team ID to the app's ID). If so, the new copy starts empty. Use **Settings → Sync with your PC** (with Starloom open on the PC) to bring playlists, likes and songs over, then delete the old copy. After that, SideStore updates keep your library.
- **Free Apple ID limits:** 3 sideloaded apps at once (SideStore itself counts as one) and 10 new app IDs a week.
- **Apple Watch:** SideStore can't sign the watch app inside Starloom, so its copy (`Starloom-SideStore.ipa`) leaves the watch app out. Install the watch app with the Starloom Watch Installer ([apple-watch.md](apple-watch.md)).
- **Sideloadly still works.** `Starloom.ipa` on the same release is unchanged.
- If SideStore says it can't connect, make sure LocalDevVPN is connected and you're on Wi-Fi or cellular (not Airplane mode). If the pairing file stops working (after an iOS update or "Reset Location & Privacy"), plug into the PC and run iloader again.
