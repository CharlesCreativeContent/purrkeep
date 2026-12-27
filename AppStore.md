# App Store listing

Copy these into App Store Connect.

| Field | Text |
| --- | --- |
| Name | PurrKeep |
| Subtitle | Back up, sort, free up space |
| Category | Photo & Video (secondary: Utilities) |
| Keywords | `duplicate,cleaner,storage,backup,similar,cleanup,camera roll,usb drive,burst,video,delete,cat` |
| Promotional text | Too many cat photos? Copy them all somewhere safe, then keep only the best on your iPhone. |
| Support URL | https://charlescreativecontent.github.io/purrkeep/ |
| Privacy policy URL | https://charlescreativecontent.github.io/purrkeep/privacy.html |

## Description

```
PurrKeep helps you make room on your iPhone without losing a memory.

It finds photos and videos taken seconds apart, copies them to your own drive or computer, and asks which ones you want to keep on your phone. After the lookalikes, it goes through everything else.

HOW IT WORKS
• Plug in a USB drive, or pair your Mac over Wi-Fi
• PurrKeep copies each group and checks every copy against the original
• Tap the shots you want to keep
• The rest wait in the litter box until you empty it, so you can change your mind

MADE TO BE CAREFUL
• Nothing is removed until its backup has been checked
• iPhone always asks you to confirm before anything is removed
• Original quality, including Live Photos and edited versions
• Backups are ordinary files in folders by year and month

PRIVATE
• No account, no ads, no tracking
• Your photos go only to the drive or computer you choose

GOOD TO KNOW
• Backing up to a Mac needs the free PurrKeep Helper app, from the support page
• USB drives need to be formatted as exFAT or APFS
• With iCloud Photos on, items you remove also leave iCloud and your other devices
• iPhone keeps removed items in Recently Deleted for up to 30 days. PurrKeep shows you how to clear them and get the space back right away
```

## Privacy questions

**Do you or your third-party partners collect data from this app?** No. Photos only go to the user's own drive or computer.

## Notes for App Review

Replace the video link before submitting.

```
PurrKeep needs somewhere to copy photos before it lets the user remove any. There is no account or sign-in.

DEMO VIDEO (real iPhone, full flow): <VIDEO LINK>

TO TEST WITH A USB DRIVE (nothing else to install)
1. Connect a USB drive formatted as exFAT or APFS to the iPhone.
2. Choose "USB drive" and pick the drive under Locations.
3. Allow full photo access, then tap "Start sorting".

TO TEST WITH A MAC
1. Download PurrKeep Helper from https://charlescreativecontent.github.io/purrkeep/ and open it.
2. With both devices on the same Wi-Fi, choose "Computer" in the app and scan the code shown on the Mac.

TO SEE SIMILAR SHOTS: take three photos in a row first.

Removing: chosen items go to the in-app "Litter box". Emptying it checks each backup again and then uses the standard iOS delete confirmation.

Local network and NSAllowsLocalNetworking: the app connects only to the Mac or PC the user paired, on their own network. The connection uses TLS, and the app accepts only the certificate fingerprint contained in the QR code.
```

## Screenshots

CI takes them in the 6.9-inch size App Store Connect asks for. Download `screenshots-macos-26` from the latest [CI run](https://github.com/CharlesCreativeContent/purrkeep/actions) and use the `.jpg` files. Good ones, in order: `4-review`, `3-home`, `5-viewer`, `8-litter-box`, `1-connect`.
