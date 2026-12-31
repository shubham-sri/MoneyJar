# MoneyJar

A Mac app for savings jars, income, household expenses and EMIs, with analytics that show where the money goes. It has an iPhone app that syncs with it, no account, no server and no API keys, and costs nothing to run.

## Install

Download `MoneyJar.dmg` from the [1.4.0 release](https://github.com/shubham-sri/MoneyJar/releases/tag/v1.4.0), open it and drag MoneyJar into Applications. It needs macOS 14 or later on Apple silicon. To build `dist/MoneyJar.dmg` yourself, run `./scripts/package.sh` (needs only Apple's free Command Line Tools).

The app is signed locally, not notarised by Apple. If you copy the DMG to another Mac, macOS will block the first launch; allow it in System Settings, Privacy & Security.

## iPhone app

A native app (iOS 17 or later) that works on its own and syncs with the Mac over your Wi-Fi.

**Install it** (needs Xcode, free from the App Store, and a free Apple Account):

1. Open `ios/MoneyJar.xcodeproj` in Xcode. If it asks, let it download iOS support.
2. Select the MoneyJar target, then Signing & Capabilities, and choose your team. If Xcode says the bundle identifier is taken, change it to something of your own.
3. Connect the iPhone, turn on Developer Mode when asked (Settings, Privacy & Security), choose the iPhone at the top of Xcode and press Run.
4. If iOS won't open the app, trust your account in Settings, General, VPN & Device Management.

With a free account, Apple makes you press Run again every 7 days. Your data stays on the iPhone.

**Connect it:** on the Mac, choose iPhone in the sidebar, then Connect an iPhone, and pick a password or a one-time key. On the iPhone, open Settings, tap Connect to your Mac, scan the QR code and type the password or key. This is needed once per iPhone.

**How syncing works**

- It runs while MoneyJar is open and unlocked on both, on the same network. Changes on the iPhone go over straight away; changes on the Mac arrive within about 15 seconds.
- Changes go both ways, deletions included. If the same record was changed on both, the later change is kept.
- An EMI marked as paid on both keeps both expenses, but only one counts as the EMI payment. Delete the extra one.
- The QR code never contains the password or key. It works once, for five minutes and five tries. After that, each iPhone has its own random key, and all traffic is encrypted (X25519, ChaCha20-Poly1305).
- If macOS asks whether MoneyJar may accept incoming connections or find devices on the local network, allow it. Guest and office Wi-Fi often block devices from reaching each other.

Backups, analytics and EMI reminders are only on the Mac.

## Backing up to Google Drive

- **With Google Drive for Desktop (free):** MoneyJar finds your Drive folder. "Back up now" saves an encrypted file there, and Google's app uploads it.
- **Without it:** "Save and open Google Drive" saves the encrypted file and opens Drive in your browser, where you drop it in. To restore, download the file and choose it.

## How your data is protected

- **On this Mac:** data is stored in `~/Library/Application Support/MoneyJar`, encrypted with AES-256. The key is locked by your PIN together with this Mac's Secure Enclave, so a copied file can't be attacked elsewhere. Touch ID uses a second Secure Enclave key that needs your fingerprint.
- **In a backup:** each backup is encrypted to your public key (HPKE, Curve25519). The file carries the public key and the private key, with the private key locked by your backup passphrase. Without the passphrase or your recovery key file, nobody can open it, and altered files are refused.
- **What can't be recovered:** if you lose both the backup passphrase and the recovery key file, your backups can't be opened.

## EMI reminders

Three days before an unpaid EMI is due, at 9 in the morning, macOS shows a reminder, even if MoneyJar is closed. macOS holds the reminders, outside the encrypted data file, so they leave out the loan's name and amount unless you turn that on in Settings.

## Development

Run `./scripts/check.sh` for the unit tests and the flow checks of both apps. The iPhone app's code is in `Sources/MoneyJarPhone`; the checks run it on the Mac, so they don't cover the camera, Face ID or anything else only an iPhone has. Add a folder path to also keep a picture of every screen.

To release, push a version tag, for example `git tag v1.5.0 && git push origin v1.5.0`. GitHub Actions runs the checks, builds an unsigned iPhone `.ipa` with that version, and publishes it as a release. The Mac DMG isn't built there; use `./scripts/package.sh`. To build without publishing, run the Release workflow from the Actions tab.
