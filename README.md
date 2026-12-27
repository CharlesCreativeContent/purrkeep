# PurrKeep

An iPhone app for people whose camera roll is mostly cats. It finds photos and videos taken seconds apart, copies them to a USB drive or computer, asks which ones to keep, and removes the rest from the phone.

## How it works

1. **Connect.** Plug a drive into the iPhone, or pair a computer by scanning a QR code.
2. **Back up.** Each group of similar shots is copied, then read back and compared with the original. For an edited photo that means both the original and the edited version, and for a Live Photo both the photo and its video. iPhone's internal editing data is left out.
3. **Choose.** Tap the ones to keep. The rest go in the litter box, where they can still be rescued. After the similar shots, PurrKeep goes through everything else.
4. **Empty the litter box.** PurrKeep checks that every backup is still there, then iOS asks for confirmation and removes the items.
5. **Clear Recently Deleted.** iPhone keeps removed items for up to 30 days, and they use space until then. Apps can't clear that album, so PurrKeep shows how to do it in Photos.

**With iCloud Photos on, removing something from the iPhone also removes it from iCloud and every other device.** The PurrKeep backup is then the only copy, so consider keeping a second one.

## Put it on an iPhone

You need a Mac with Xcode 16 or later, and an iPhone on iOS 17 or later.

1. Open `App/PurrKeep.xcodeproj`.
2. Select the PurrKeep target, open **Signing & Capabilities**, and pick your team. A free Apple ID works. If Xcode says the bundle identifier is taken, change it.
3. Connect the iPhone, select it at the top of the window, and press Run. The first time, iOS asks you to turn on Developer Mode and trust your certificate in Settings.

With a free Apple ID the app stops opening after 7 days, until you run it from Xcode again. A paid Apple Developer account lasts a year and allows TestFlight.

## Back up to a USB drive

- iPhone 15 and later take USB-C drives directly. Earlier iPhones need Apple's Lightning to USB 3 Camera Adapter, and most drives also need power through it.
- Format the drive as **exFAT** or APFS. iPhone can't write to NTFS, and FAT32 can't hold files over 4 GB.

## Back up to a computer

iOS doesn't let apps copy files to a computer over the charging cable, so this works over Wi-Fi with a small helper.

### Mac

1. Open the latest successful [CI run](../../actions) on `main` and download **PurrKeep-Helper-for-Mac** from the bottom of the page. You need to be signed in to GitHub.
2. Unzip it and drag **PurrKeep Helper** to Applications.
3. Open it. The app isn't notarized by Apple, so macOS blocks it the first time: go to **System Settings > Privacy & Security** and click **Open Anyway**.
4. Scan the code with PurrKeep on the iPhone, and leave the window open while it backs up.

Click **Change…** in the window to back up somewhere else, such as a drive plugged into the Mac.

To build the app yourself you need Xcode and Go: `mac/build.sh build/mac`. To share it without the security warning, sign and notarize it with `mac/notarize.sh`.

### Windows, Linux, or from the command line

With [Go](https://go.dev/dl/) installed:

```bash
cd helper && go run .
```

This opens a page with the QR code. Ready-made programs are attached to each [CI run](../../actions) as `purrkeep-helper`. They aren't signed, so macOS and Windows will warn before opening them.

Backups go to `Pictures/PurrKeep`. To use another folder, such as a drive plugged into the computer:

```bash
go run . -dir /Volumes/MyDrive/PurrKeep
```

If the phone can't connect, allow the helper through the computer's firewall and check that PurrKeep has Local Network access in iPhone Settings.

The connection is encrypted. The QR code carries the helper's certificate fingerprint and an access token, so the app talks only to that computer and the helper accepts only paired phones. To unpair every phone, delete the helper's `PurrKeep` settings folder (`~/Library/Application Support/PurrKeep` on a Mac, `%AppData%\PurrKeep` on Windows).

## Code

| Folder | What's in it |
| --- | --- |
| `App` | The SwiftUI app and its end-to-end test |
| `Packages/PurrKeepCore` | Grouping, backup writing and checking, and the record of what's backed up. No UI, and tests run on Mac or Linux |
| `helper` | The computer helper, in Go |
| `mac` | The Mac app around the helper |
| `docs` | The help page and privacy policy, served by GitHub Pages |
| `AppStore.md` | Text and answers for the App Store listing |
| `ci` | Runs the app in a simulator against a real helper |

```bash
swift test --package-path Packages/PurrKeepCore
```

```bash
(cd helper && go test ./...)
```

```bash
ci/simulator-e2e.sh build/e2e
```
