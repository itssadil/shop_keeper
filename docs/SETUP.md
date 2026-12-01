# Shopkeeper – setup guide

This covers everything outside the Dart code: Firebase, Android signing,
building for each platform, and printers.

---

## 1. Get the code running

```powershell
flutter pub get
flutter run
```

The app has **no built-in Firebase project**. Every shop connects its own
project on each device (welcome screen → *Connect my Firebase project*, or
during store setup). The values are saved on that device only.

Optional build setting: `APP_CHECK_WEB_SITE_KEY` (reCAPTCHA v3 site key for
App Check on the web, see §5) can be passed with
`--dart-define=APP_CHECK_WEB_SITE_KEY=...`.

---

## 2. Each shop's Firebase project

The app shows these steps under **Firebase settings → First time? Create
your Firebase project**, with copy buttons:

1. Create a project at https://console.firebase.google.com (Spark plan).
2. **Authentication → Sign-in method → Google**: enable. Note the **Web
   client ID** (Web SDK configuration).
3. **Firestore Database → Create database** (production mode), then
   **Rules**: paste `firestore.rules` (in-app: *Copy security rules*) → Publish.
4. **Project settings → Your apps**: add a **Web app** (for browsers) and/or
   an **Android app** with package `shop.shopkeeper.shopkeeper` and the
   release SHA-1 / SHA-256 below (plus the debug ones for debug builds).
5. On each device: copy that app's `firebaseConfig` snippet → *Paste config
   snippet* → add the Web client ID (required on Android) → **Save and
   connect**.

Use the **same project and the same Google account on every device** of the
shop (web, Android): they then open the same store and stay in sync.

These values identify the project; they are not passwords. Access is
protected by the Firestore rules (and App Check once enforced).

The development project `shopkeeper-pos-8cf87` (europe-west2) is now just
one such shop project. Its `google-services.json` stays in the Android build
for crash reporting only (Crashlytics); no shop data goes there unless a
device is connected to that project.

### Firestore security rules

The rules are in `firestore.rules` (bundled into the app so the owner can
copy them). Paste them into Firestore → Rules → Publish, or deploy with the
Firebase CLI: `firebase deploy --only firestore:rules`.

What they enforce:

- each shop's data lives under `users/{uid}` and only that signed-in user can
  read or write it;
- `sales`, `saleRevisions` and `cashEntries` can be **created but never
  changed or deleted** (append-only history);
- everything else is denied.

### Data layout (multi-device sync)

```
users/{uid}                    store profile
users/{uid}/products/{id}      one per product; `stock` is an atomic counter
users/{uid}/discounts/{id}     one per discount; `remainingUses` counter
users/{uid}/sales/{saleId}     the sale as first synced (never updated)
users/{uid}/saleRevisions/{id} each later version (refund, exchange, void)
users/{uid}/cashEntries/{id}   cash book entries (never updated)
users/{uid}/data/catalog       old single-document catalogue (migrated once)
```

Every document has `serverUpdatedAt`; devices download only documents newer
than the last one they saw, then keep a live listener open.

**Editing data by hand in the Firebase console:** devices only pick up
documents whose `serverUpdatedAt` changed. If you edit a document manually,
also set `serverUpdatedAt` to the current time (type *timestamp*), or the
change won't reach devices that have already synced.

---

## 3. Android

### Signing keys — BACK THESE UP

| File | What it is |
|---|---|
| `android/app/upload-keystore.jks` | Release (upload) key. Alias `upload`. |
| `android/key.properties` | Passwords and path for the keystore. |

Both are git-ignored. **Copy them to a safe place outside this PC** (password
manager attachment, encrypted USB drive, private cloud folder). Without them
you cannot publish updates to the same Google Play listing.

`android/app/build.gradle.kts` signs release builds with this key when
`android/key.properties` exists, and falls back to the debug key otherwise.

### SHA fingerprints

All four are registered on the Android app in Firebase (needed for Google
Sign-In):

| Key | SHA-1 | SHA-256 |
|---|---|---|
| Debug (this PC's `~/.android/debug.keystore`) | `90:6D:41:BC:49:72:41:B4:DE:4A:4D:39:01:7D:0E:E2:A1:0F:64:B8` | `40:F9:8C:9C:76:FE:92:36:B1:81:E3:8B:89:AF:FD:73:7C:AE:7E:85:AF:1F:22:08:33:EF:0A:5D:E9:4B:EE:87` |
| Release (upload key) | `0F:2C:F8:6A:DC:2B:E9:DE:C2:C2:F6:8C:34:A7:D4:53:5A:68:4B:8E` | `2D:85:FA:51:9C:60:BA:8D:14:E5:18:8C:08:73:4A:0F:3D:77:9B:C7:9C:8C:99:3A:32:A7:CA:71:8D:CE:E5:32` |

To print them again:

```powershell
cd android; .\gradlew signingReport
```

**Other PCs** have a different debug key: add that PC's debug SHA-1 and
SHA-256 in Firebase → Project settings → Shopkeeper Android → Add fingerprint.

**Google Play:** after the first upload, copy the *App signing key*
SHA-1/SHA-256 from Play Console → Setup → App signing and add them in
Firebase too, otherwise Google Sign-In fails for store installs.

### Google sign-in on Android: "No Google account" / "No credentials available"

Android signs in through Credential Manager. The app first shows the
"Sign in with Google" sheet and, if Android reports no credentials, falls back
to the standard account chooser. If it still fails:

1. **Phone has a Google account**: Settings → Passwords & accounts (or
   Accounts) → Add account → Google.
2. **Google Play services is up to date**: Play Store → search "Google Play
   services" → Update.
3. **The APK's signing key is registered**: the SHA-1 of the key that signed
   the installed APK must be in Firebase → Project settings → Shopkeeper
   Android (both keys above already are). An APK built on another PC uses
   that PC's debug key; add its SHA-1/SHA-256 first.
4. **The device has the Web client ID**: Firebase settings on the phone
   must include the Web client ID of the shop's project (Credential
   Manager needs it), and the shop's project must have the Android app with
   the SHA-1 of the key that signed the APK.
5. Check **Profile → Error log**: failed sign-ins are recorded with the
   technical cause (e.g. `GoogleSignInException(unknownError): …`).

### Building

```powershell
flutter build apk --release
flutter build appbundle --release
```

**Gradle "Unable to establish loopback connection"**: on this PC Gradle's
Java process can't open its local socket because the user folder path has a
space. Run the build with:

```powershell
$env:JAVA_TOOL_OPTIONS = "-Djdk.net.unixdomain.tmpdir=C:/Temp/jdk-uds"; flutter build apk --debug
```

(create `C:\Temp\jdk-uds` first). To make it permanent, set
`JAVA_TOOL_OPTIONS` as a user environment variable in Windows settings.

---

## 4. Windows desktop

1. Install **Visual Studio 2022 (or newer) Community** with the workload
   **Desktop development with C++** (the Visual Studio *Installer* alone is
   not enough).
2. Check: `flutter doctor` should show a green tick for Visual Studio.
3. Build:

```powershell
flutter build windows --release
```

The first build downloads the Firebase C++ SDK and SQLite, so it takes a
while. Google Sign-In is not available on Windows, so a new store can't be
set up there (setup ends with Google sign-in); the demo works.

---

## 5. App Check and crash reporting

**App Check** is switched on in the app but **not enforced** in the console
yet. To finish setting it up:

1. Firebase console → App Check → Apps:
   - Android: register with **Play Integrity** (needs the app on Google Play,
     at least in internal testing, and the SHA-256 of the app signing key).
   - Web: create a reCAPTCHA v3 key at https://www.google.com/recaptcha/admin,
     register it for Shopkeeper Web, and build with
     `--dart-define=APP_CHECK_WEB_SITE_KEY=<site key>`.
2. Debug builds use the **debug provider**: the first run prints a debug
   token in the log (`Enter this debug secret into the allow list…`). Add it
   under App Check → Apps → ⋮ → Manage debug tokens.
3. Watch App Check → APIs → Cloud Firestore metrics for a few days. When
   nearly all requests are verified, click **Enforce**.

**Crash reporting**: on Android, errors and crashes go to Firebase
Crashlytics (Crashlytics dashboard). On every platform the last 50 errors are
also kept on the device: Profile → Error log.

---

## 6. Printing receipts

Profile → **Receipt printer**:

| Mode | Use for | Notes |
|---|---|---|
| System printer / PDF | Any installed printer, USB receipt printers on Windows (install the printer's Windows driver), Save as PDF | Opens the print dialog |
| Bluetooth thermal | ESC/POS Bluetooth printers on Android | Pair the printer in Android Bluetooth settings first; allow "Nearby devices" |
| Network thermal | ESC/POS printers with an IP address | Port 9100; not available in the web app |

Choose 58 mm or 80 mm paper, optionally **Print automatically after a sale**,
and use **Test print** to check. The end-of-day (Z) report prints the same way
from the Cash tab.

---

## 7. Welcome screen, new stores and demo mode

The welcome screen offers:

| Option | What happens |
|---|---|
| **Sign in with Google** | If this device has no Firebase settings yet, they are asked for first (the shop's own project). Then Google sign-in: an account with a store opens it (/home); an account without one goes through the same three setup steps (Firebase and sign-in already ticked). |
| **Set up a new store** | Three steps, in this order: **1 Store details** → **2 Your own Firebase project** → **3 Sign in with Google**. The store then lives in that account and syncs to every device signed in to it (web and Android). Not offered on Windows, where Google sign-in isn't available. |
| **Try the demo** | A sample store with products, discounts and three sales. Nothing is saved anywhere: restarting the app or tapping **Exit demo** resets it to the original demo, and nothing from the demo reaches a real store. |

**Setup guardrails**

- The store is only marked as set up after step 3: a Google sign-in that
  succeeded, with the account's cloud data checked. Saving the details in
  step 1 keeps them as a draft.
- Step 2 can't be continued until Firebase is connected; step 3 can't be
  used until steps 1 and 2 are done.
- If the Google account already has a store, that store opens and the
  draft is not uploaded (nothing in the cloud is overwritten).
- If sign-in is cancelled or the cloud can't be reached, the user is signed
  out again and stays on step 3 with the details kept.
- Closing the app mid-setup resumes at the same step.
- The main app opens only for the demo or a signed-in, set-up store; any
  other way in goes back through the splash to the right step.

## 7a. Tills

Profile → **Tills** lists the store's tills (shared by every device; at least
one). Each device picks the till it works as; sales, receipts and cash-book
reports show it.

- **Add till**: name plus a 4–8 digit PIN entered twice, or tick **No PIN
  required**.
- A till with a PIN asks for it when a device starts using it (only a
  salted hash is stored).
- Rename, set/change/remove the PIN, or remove a till (never the last one).
  A device whose till was removed is asked to choose again.
- A new store starts with "Till 1"; a device without a till is asked to pick
  one when it opens the main screen.

## 8. Where data is stored on the device

| Platform | Storage |
|---|---|
| Android | SQLite database `shopkeeper.db` in the app's private folder |
| Windows | SQLite `shopkeeper.db` in the app support folder under `%APPDATA%` |
| Web | Browser storage, one entry per record (about 5 MB limit per site) |

Each product, discount, sale and cash book entry is one row; a save writes
only the rows that changed. Settings, the open cart, the printer choice and
the sync bookkeeping stay in SharedPreferences. Data from versions that used a
single JSON blob is moved into the database automatically on first launch.

## 9. Tests

```powershell
flutter analyze
flutter test
```

Sync tests run the real sync code against an in-memory Firestore
(`fake_cloud_firestore`); database tests use SQLite through
`sqflite_common_ffi`.
