# MoneyJar

A Mac app for savings jars, income, household expenses and EMIs, with analytics that show where the money goes. It has iPhone and Android apps that sync with it, no account, no server and no API keys, and costs nothing to run.

## Install

Download `MoneyJar.dmg` from the [1.5.0 release](https://github.com/shubham-sri/MoneyJar/releases/tag/v1.5.0), open it and drag MoneyJar into Applications. It needs macOS 14 or later on Apple silicon. To build `dist/MoneyJar.dmg` yourself, run `./scripts/package.sh` (needs only Apple's free Command Line Tools).

The app isn't notarised by Apple, so macOS blocks it the first time you open it. Go to System Settings, Privacy & Security, scroll down and click Open Anyway.

For your phone, see [Android app](#android-app) or [iPhone app](#iphone-app).

## iPhone app

A native app (iOS 17 or later) that works on its own and syncs with the Mac over your Wi-Fi.

**Install it** (needs Xcode, free from the App Store, and a free Apple Account):

1. Open `ios/MoneyJar.xcodeproj` in Xcode. If it asks, let it download iOS support.
2. Select the MoneyJar target, then Signing & Capabilities, and choose your team. If Xcode says the bundle identifier is taken, change it to something of your own.
3. Connect the iPhone, turn on Developer Mode when asked (Settings, Privacy & Security), choose the iPhone at the top of Xcode and press Run.
4. If iOS won't open the app, trust your account in Settings, General, VPN & Device Management.

With a free account, Apple makes you press Run again every 7 days. Your data stays on the iPhone.

**Connect it:** on the Mac, choose Phone in the sidebar, then Connect a phone, and pick a password or a one-time key. On the iPhone, open Settings, tap Connect to your Mac, scan the QR code and type the password or key. This is needed once per iPhone.

**Hidden until you look:** both apps cover amounts with a grey pill after every unlock. Names, dates and charts stay visible. Click the eye at the top of a page and use Face ID, Touch ID or your PIN to show the amounts everywhere; click it again to hide them. They hide themselves after 5 minutes. The iPhone also hides them whenever you leave the app.

**Quick add on iPhone:** press and hold the MoneyJar icon and choose Add expense or Add income. You can also say "Add expense in MoneyJar" to Siri, or pick the action in Shortcuts or for the Action button. MoneyJar asks you to unlock first, then opens the form.

**How syncing works**

- It runs while MoneyJar is open and unlocked on both, on the same network. Changes on the iPhone go over straight away; changes on the Mac arrive within about 15 seconds.
- Changes go both ways, deletions included. If the same record was changed on both, the later change is kept.
- An EMI marked as paid on both keeps both expenses, but only one counts as the EMI payment. Delete the extra one.
- You can choose which EMIs a connected phone shows: on the Mac, choose Phone in the sidebar, then Choose EMIs, and untick the ones to leave out, or turn off Show EMIs to leave out all of them including new ones. From its next sync, that phone keeps those EMIs, their payments and their reminders off its screens. They still sync, so its totals match the Mac's.
- The QR code never contains the password or key. It works once, for five minutes and five tries. After that, each iPhone has its own random key, and all traffic is encrypted (X25519, ChaCha20-Poly1305).
- If macOS asks whether MoneyJar may accept incoming connections or find devices on the local network, allow it. Guest and office Wi-Fi often block devices from reaching each other.

Backups and analytics are only on the Mac.

## Android app

The same app for Android 10 or later, in `android`. It works on its own and syncs with the Mac exactly as the iPhone does, so everything under "How syncing works" applies to it too. A Mac can have several phones connected, iPhones and Android phones together.

**Install it:** on the phone, download `MoneyJar-Android.apk` from the [latest release](https://github.com/shubham-sri/MoneyJar/releases/latest), open it and allow installing from that app.

**Build it yourself:** run `./scripts/package-android.sh`, which builds `dist/MoneyJar-Android.apk`. It needs JDK 17 or later and the Android SDK (`ANDROID_HOME`, or `~/Library/Android/sdk`). Copy the APK to the phone, open it and allow installing from that app. Or turn on USB debugging, connect the phone and run `adb install -r dist/MoneyJar-Android.apk`.

An APK you build is signed with the debug key of the computer that built it (`~/.android/debug.keystore`). Android only installs an update signed with the same key, so build updates on the same computer, or keep that file. For the same reason, your own build can't replace a downloaded one, or the other way round, unless both use the same key.

**Connect it:** on the Mac, choose Phone in the sidebar, then Connect a phone. On the Android phone, open Settings, tap Connect to your Mac, scan the QR code and type the password or key. If Android asks to find nearby devices, allow it.

**What differs from the iPhone:** fingerprint or face unlock uses Android's own, if the phone has a strong one. Press and hold the icon to add an expense or income; there's no Siri or Shortcuts. Reminders can come some minutes after 9.

**Data on the phone** is encrypted with AES-256. The key is locked by your PIN together with a key in the phone's secure hardware, and the data is left out of Google backups and phone-to-phone copies.

## Accounting month

An expense or income normally counts in the month of its date. Under "Counts in" you can choose the month before or after instead, so a salary paid on 31 January can count in February. Monthly totals, lists and charts follow that month; the date stays as it is. Money put in jars always counts in the month of its date.

Both apps need this version to sync. An older one asks you to update.

## Backing up to Google Drive

- **With Google Drive for Desktop (free):** MoneyJar finds your Drive folder. "Back up now" saves an encrypted file there, and Google's app uploads it.
- **Without it:** "Save and open Google Drive" saves the encrypted file and opens Drive in your browser, where you drop it in. To restore, download the file and choose it.

## How your data is protected

- **On this Mac:** data is stored in `~/Library/Application Support/MoneyJar`, encrypted with AES-256. The key is locked by your PIN together with this Mac's Secure Enclave, so a copied file can't be attacked elsewhere. Touch ID uses a second Secure Enclave key that needs your fingerprint.
- **In a backup:** each backup is encrypted to your public key (HPKE, Curve25519). The file carries the public key and the private key, with the private key locked by your backup passphrase. Without the passphrase or your recovery key file, nobody can open it, and altered files are refused.
- **What can't be recovered:** if you lose both the backup passphrase and the recovery key file, your backups can't be opened.

## What's left in each account

Overview and Accounts show what's left in each account: income received in it, less expenses paid from it and money put in jars, plus anything taken back out. To move money between two of your own accounts, add a self transfer; it isn't counted as income or spending. Each jar can have a "To account", where its money is kept. Transfers to the jar show that account, and changing it updates the past ones too. To change where a transfer came from, or its amount, date, reference or note, open it in Transactions or in the jar's history. The jar's money counts in that account, which also shows how much of its amount is in jars.

The amounts cover only what you've recorded. To match your bank, edit an account and enter its opening balance: what was in it before the first thing you recorded. It counts in "Left over", but not as money received. Records without an account are shown as "No account set", so the accounts add up to "Left over" plus the jars kept in an account.

## Recurring payments

Add rent, a cook, a maid or a subscription once, with how often it repeats: every week, month, 3 months, 6 months or year. When it's due, "Mark as paid" adds the expense, and you can change the amount or skip that one. MoneyJar never records or sends a payment by itself. They're under Recurring on the Mac and Payments on the iPhone.

## Reminders

Reminders come at 9 in the morning, even if MoneyJar is closed: three days before an unpaid EMI, and for recurring payments on the day or 1, 3 or 7 days before, as you choose. The Mac and the iPhone each show their own. An iPhone learns about changes made on the Mac when you next open and unlock the app there.

The system holds the reminders, outside the encrypted data file, so they leave out the name and amount unless you turn that on in Settings.

## Development

Run `./scripts/check-android.sh` for the Android app. Its tests use the real screens without an emulator, and on a Mac they also connect to the Mac's own syncing code (`Sources/MacCheck`) and compare what both work out from the same records. They don't cover the camera, fingerprint or secure hardware. A change to the records, merging or sync messages in `Sources/MoneyJarCore` must be made in `android/core` too.

Run `./scripts/check.sh` for the unit tests and the flow checks of both apps. The iPhone app's code is in `Sources/MoneyJarPhone`; the checks run it on the Mac, so they don't cover the camera, Face ID or anything else only an iPhone has. Add a folder path to also keep a picture of every screen.

To release, push a version tag, for example `git tag v1.5.0 && git push origin v1.5.0`. GitHub Actions runs the Android checks (without the ones that need a Mac), builds the APK with that version, and publishes it as a release. The Mac and iPhone apps aren't checked or built there; use `./scripts/check.sh`, `./scripts/package.sh` and `./scripts/package-ios.sh`. To build without publishing, run the Release workflow from the Actions tab.

Releases need your signing key, so that Android accepts them as updates. Save it once as a repository secret: `base64 -i ~/.android/debug.keystore | gh secret set ANDROID_KEYSTORE`.
