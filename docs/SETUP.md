# Shopkeeper – setup guide

This covers everything outside the Dart code: Firebase, Android signing,
building for each platform, and printers.

---

## 1. Get the code running

```powershell
flutter pub get
flutter run --dart-define-from-file=firebase_config.json
```

`firebase_config.json` (project root, **git-ignored**) holds the settings of
the **Shopkeeper database**: the app's own Firebase project
(`shopkeeper-pos-8cf87`). Keys: `FIREBASE_PROJECT_ID`,
`FIREBASE_MESSAGING_SENDER_ID`, `FIREBASE_AUTH_DOMAIN`,
`FIREBASE_STORAGE_BUCKET`, `FIREBASE_WEB_API_KEY`, `FIREBASE_WEB_APP_ID`,
`FIREBASE_ANDROID_API_KEY`, `FIREBASE_ANDROID_APP_ID`, `GOOGLE_WEB_CLIENT_ID`
(Authentication → Sign-in method → Google → Web SDK configuration). Windows
/ macOS / Linux builds also need `GOOGLE_DESKTOP_CLIENT_ID` and
`GOOGLE_DESKTOP_CLIENT_SECRET` (§4). A template without secrets is in
`firebase_config.example.json`. On
Android the same project also comes from `google-services.json`. Without the
file, sign-in isn't available (the demo still works).

Optional: `APP_CHECK_WEB_SITE_KEY` (reCAPTCHA v3 site key, see §5).

### Accounts and projects

| | Shopkeeper (the app) | A shop's store (e.g. Sonia Store) |
|---|---|---|
| Firebase project | `shopkeeper-pos-8cf87` | `myshop-fc424` |
| Owner (Google account) | adilbhaia13@gmail.com (developer) | tapader17@gmail.com (the shop) |
| `.firebaserc` alias | `shopkeeper` | `store-myshop` |
| Used for | Google sign-in for every user, account documents (`users/{uid}`), the built-in config in `firebase_config.json`, **web hosting and the privacy policy** | that shop's products, sales, cash book… (its Firestore) |
| Rules file | `firestore.rules` today (the project doubles as a store database, see below) | `firestore.rules` |

- tapader17@gmail.com is an ordinary Shopkeeper **user**: it signs in to the
  app through the Shopkeeper project like any shop, and owns its own store
  project. Nothing in the app is tied to that address.
- `.firebaserc` has no default project on purpose: every `firebase`
  command names its project (and account), so a store project is never
  changed by accident. Examples:
  - web app + policy: `firebase deploy --only hosting --project shopkeeper --account adilbhaia13@gmail.com`
  - store rules: `firebase deploy --only firestore:rules --project store-myshop --account tapader17@gmail.com`
- **Authorized sign-in domains** live in the *Shopkeeper* project
  (Authentication → Settings → Authorized domains), because web sign-in
  uses its Auth. `localhost`, `shopkeeper-pos-8cf87.firebaseapp.com` and
  `shopkeeper-pos-8cf87.web.app` are there by default. Add a domain only if
  the web app is served somewhere else (a custom domain). A store project
  needs no authorized domains for Shopkeeper: the app reuses the Google
  credential there, which needs the Shopkeeper Web client ID safelisted
  (§2).

---

## 2. Two databases

| | Shopkeeper database | Store database |
|---|---|---|
| Firebase project | the app's own (`shopkeeper-pos-8cf87`) | each shop's own project |
| Holds | Shopkeeper accounts: email, **store profile and tills**, each platform's store database settings | **products, discounts, sales, sale revisions, cash book, payment methods** |
| Written when | store setup finishes; store details or tills change | products, discounts, sales, refunds, cash entries or payment methods change |
| Path | `users/{uid}` (one document per account) | `users/{storeUid}/…` collections |
| Rules | `firestore.shopkeeper.rules` | `firestore.rules` |

**One Google sign-in opens both.** The app signs in to the Shopkeeper
project with Google and reuses the same Google credential for the shop's
project. For that, every store project must **safelist Shopkeeper's Web
client ID** (Authentication → Sign-in method → Google → *Safelist client IDs
from external projects*). Without it the store database refuses the sign-in
and setup stops with that instruction (nothing is registered).

### Sign-in and setup

- **Sign in with Google** → is the Google account registered in the
  Shopkeeper database?
  - **yes** → its store profile and tills load from the
    account; this device connects to the account's store database (the
    settings saved with the account for this platform) → **home**. If the
    account has no settings for this platform yet, the store database step
    asks for them once and saves them with the account.
  - **no** → signed out again and sent to **Set up a new store** with a note.
- **Set up a new store** → 1 store details → 2 store database → 3 Sign in
  with Google. Step 3 checks the Shopkeeper database first: an account that
  already has a store is **not registered again**. A warning explains this
  and offers *Sign in to "<store>"* (opens that store without a second Google
  prompt) or *Use another account*. Otherwise the account is registered and
  the store opens.
- Switching account or signing out clears the previous account's data from
  memory, stops its syncing, and on sign-in the device switches to the new
  account's store database, so nothing carries over between accounts.

### Each shop's store project

The app shows these steps under **Store database → First time? Create your
Firebase project**, with copy buttons:

1. Create a project at https://console.firebase.google.com (Spark plan).
2. **Authentication → Sign-in method → Google**: enable, and add the
   **Shopkeeper client ID** under *Safelist client IDs from external
   projects*.
3. **Firestore Database → Create database** (production mode), then
   **Rules**: paste `firestore.rules` (*Copy security rules*) → Publish.
4. **Project settings → Your apps**: add a **Web app** and/or an **Android
   app** with package `shop.shopkeeper.shopkeeper` (no SHA fingerprints
   needed: Google sign-in goes through the Shopkeeper project).
5. Copy that app's `firebaseConfig` snippet → *Paste config snippet* →
   **Save and connect**. The settings are saved with the account, so the
   shop's other devices of the same platform connect on their own.
   Android and the desktop apps use the **Web app** settings when no
   settings of their own were saved, so one Web app is enough for every
   device. To use a separate Android app, open **Store database** on the
   phone and save its own snippet: it then overrides the web settings for
   Android (the screen says when the web settings are in use).

These values identify the project; they are not passwords. Access is
protected by the Firestore rules (and App Check once enforced).

### Firestore security rules

- **Store database** – `firestore.rules`: each shop's data lives under
  `users/{uid}`, only that signed-in user can read or write it; `sales`,
  `saleRevisions` and `cashEntries` are append-only (never updated) and
  can only be deleted once more than 30 days old (`completedAt` / `at`),
  which the owner's cleanup in Profile → Storage uses; everything else
  denied.

### Storage and cleanup (Profile → Storage)

The Storage card estimates how much of the Spark plan's free 1 GiB the
store's Firestore documents and their automatic indexes take (Firestore's
storage size rules, from the data on the device). Tapping it opens **Store
data & storage**: per category (sales, cash book, products, discounts,
members) the count, size and share, a searchable list with single deletes,
and **Clean up** (sales / cash book older than 3, 6, 12 or 24 months;
out-of-stock products never sold; ended discounts; frozen members).

- Products, discounts and members sync deletions as `deleted` markers.
- Sales and cash book entries are deleted from the store database, and the
  cleanup is recorded in `settings/dataCleanup` (date cut-offs and ids), so
  every till removes the same records and none uploads them again. A device
  that was offline finishes on its next sync.
- Records from the last 30 days, the cash entries of an open shift and half
  a shift are never deleted. Nothing can be deleted in the demo.
- After changing `firestore.rules`, deploy them to every store project.
- **Shopkeeper database** – `firestore.shopkeeper.rules`: only the account
  document `users/{uid}`, owner only. The development project currently
  doubles as a store database, so it keeps `firestore.rules` (which also
  allows the account document).

Deploy the store rules from the repo folder, signed in to the Firebase CLI
as the store project's owner (the repo's `firebase.json` points at
`firestore.rules`):
`firebase deploy --only firestore:rules --project <store-project-id>`
(e.g. `myshop-fc424`), or paste `firestore.rules` in Firebase console →
Firestore → Rules → Publish.

### Data layout (store database)

```
users/{uid}/products/{id}      one per product; `stock` is an atomic counter
users/{uid}/discounts/{id}     one per discount; `remainingUses` counter
users/{uid}/members/{id}       one per membership card (m-… barcode)
users/{uid}/sales/{saleId}     the sale as first synced (never updated)
users/{uid}/saleRevisions/{id} each later version (refund, exchange, void)
users/{uid}/cashEntries/{id}   cash book entries (never updated)
users/{uid}/settings/paymentMethods  payment methods (whole list; newest change wins)
users/{uid}/settings/membershipPolicy  minimum spend / period (newest change wins)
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
4. **The build has the Shopkeeper settings**: build with
   `--dart-define-from-file=firebase_config.json` (its `GOOGLE_WEB_CLIENT_ID`
   is what Credential Manager uses). If Google sign-in works but the store
   database refuses it, the shop's project hasn't safelisted that client ID
   (§2).
5. Check **Profile → Error log**: failed sign-ins are recorded with the
   technical cause (e.g. `GoogleSignInException(unknownError): …`).

### Building

```powershell
flutter build apk --release --dart-define-from-file=firebase_config.json
flutter build appbundle --release --dart-define-from-file=firebase_config.json
```

**Gradle "Unable to establish loopback connection"**: on this PC Gradle's
Java process can't open its local socket because the user folder path has a
space. Run the build with:

```powershell
$env:JAVA_TOOL_OPTIONS = "-Djdk.net.unixdomain.tmpdir=C:/Temp/jdk-uds"; flutter build apk --debug --dart-define-from-file=firebase_config.json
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
flutter build windows --release --dart-define-from-file=firebase_config.json
```

The first build downloads the Firebase C++ SDK and SQLite, so it takes a
while.

### Google sign-in on Windows (and macOS / Linux)

`google_sign_in` has no Windows support, so desktop builds sign in through
the browser: the app opens Google's sign-in page, Google sends the result
back to `http://127.0.0.1:<random port>` on the same computer (loopback,
with PKCE), and the returned Google tokens sign in to the Shopkeeper
database and the store database, like on the other platforms. While it
waits, the app says "Finish signing in with Google in your browser" and
offers **Cancel sign-in**; it gives up after 5 minutes.

One-time setup (Shopkeeper project, Google Cloud console):

1. **APIs & Services → Credentials → Create credentials → OAuth client ID
   → Application type: Desktop app** (name e.g. "Shopkeeper Desktop").
   Desktop clients accept any `http://127.0.0.1:<port>` redirect, so no
   redirect URI needs to be entered.
2. Add its values to `firebase_config.json`:
   `GOOGLE_DESKTOP_CLIENT_ID` and `GOOGLE_DESKTOP_CLIENT_SECRET` (Google
   doesn't treat a desktop client's secret as confidential, but the file
   stays git-ignored). See `firebase_config.example.json`. Android and web
   builds leave both values out, even when they are in the file.
3. In each **store** project, safelist this desktop client ID too (same
   place as the Web client ID: Authentication → Google → *Safelist client
   IDs from external projects*), so the same sign-in opens the store
   database.

Without `GOOGLE_DESKTOP_CLIENT_ID`, "Sign in with Google" and "Set up a new
store" are disabled on Windows with that explanation; the demo works.

The store database on Windows uses the store project's **Web app**
settings. An account that has saved web settings connects on Windows
without asking; Windows then saves its own entry with the account.

### Barcode scanners

The camera scanner (`mobile_scanner`) doesn't run on Windows, so
**Profile → Camera barcode scanner** is off and locked there and no camera
is ever started. USB / Bluetooth POS scanners (keyboard-wedge) always work:
on the Sell screen a scan adds the item (quantity 1), each repeat scan
adds 1 up to the stock, and unknown, out-of-stock and stock-limit scans show
a warning. On phones and in the browser the camera scanner is on by default
and can be turned off per device.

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
| **Sign in with Google** | Checks the Shopkeeper database: a registered account opens its store (home); an account without a store is sent to **Set up a new store** (see §2). |
| **Set up a new store** | Three steps, in this order: **1 Store details** → **2 Store database (your own Firebase project)** → **3 Sign in with Google**. The store then lives in that account and syncs to every device signed in to it (web and Android). Not offered on Windows, where Google sign-in isn't available. |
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

## 7b. Payment methods

Profile → **Payment methods**: *Add new method* (pick Cash, Card,
Contactless, Bank Transfer, Mobile Wallet, … or type a name), switch methods
on/off for checkout, rename or delete them. At least one stays on. A new
store starts with **Cash** and **Card**; a store from an older version starts
with those plus every method its past sales used. Methods an older version
kept in the Shopkeeper account move to the store database the next time the
account opens.

They are saved with the store and synced through the store database
(`settings/paymentMethods`), so every device of the shop shows the same
methods; if two devices change them at once, the newest change wins.
Checkout offers only the methods that are on; the method used is recorded on
the sale and printed on the receipt (screen, PDF and thermal printer).

## 7c. Barcodes, labels and memberships

**Barcode numbers.** Products and receipts keep plain numbers. Discounts
get `d-` + 12 digits (e.g. `d-672903877892`) and membership cards `m-` + 12
digits (e.g. `m-027828398290`). A new number is checked against every
product, discount and membership card and redrawn on a clash. A product
can't use a `d-`/`m-` barcode; a typed discount barcode must start with
`d-`. Discounts made before this change keep their old barcodes.

**Print barcode.** Edit Product / Edit Discount (and each member in See
members) has **Print barcode**: a preview, the number of labels (1 by
default) and **Print** with this device's receipt printer (system dialog /
PDF, Bluetooth or network thermal printer), or **Save PDF**.

**Members-only discounts.** Add/Edit Product has a **Members-only
discount** switch (off by default). When on, the product's discount only
applies once a member's card is verified for the sale; the sale records the
member, and each line keeps whether the member price applied.

**Enable Membership** (Profile → Membership, off by default) is the master
switch, saved with the policy (`settings/membershipPolicy`). Off: no member
registration, member cards are refused at the till, the Members-only switch
is hidden and members-only discounts apply to everyone like a normal
discount.

**Tiers** (Membership policy):

| Tier | How a member gets it | Discount on members-only products |
|---|---|---|
| Blue | Free, every new member | the product's member discount |
| Bronze | Bought at the till (card price set by the owner) | Blue + Bronze extra % |
| Gold | Bought at the till; needs Bronze on | Blue + Bronze extra % + Gold extra % |

Bronze and Gold each need a card price and a positive extra percent; Gold
can only be on while Bronze is (turning Bronze off turns Gold off). When on,
**Bronze card / Gold card** chips appear on the Sell screen. Selling one
needs a member on the sale: if none is attached, checkout asks to link an
existing member (card number + confirmation code) or register a new one,
and the member is upgraded once the sale completes (never downgraded).
Checkout, receipts (screen, PDF, thermal) and history label member prices
**Blue / Bronze / Gold Discount (-X%)**; each sale line keeps the tier and
extra percent it was sold with.

**Profile → Membership:**

- **See members**: search by name, `m-` card number, phone or email;
  freeze/unfreeze, delete, open the member's card.
- **Membership policy**: minimum spend (default 0 = off) over 3 or 6
  months. A card spending less over that period is shown as
  *Auto-frozen*. New and just-unfrozen cards get a full period first. Spend
  is summed from the sales carrying the member (voids/refunds excluded).
- **Add membership user**: name plus a phone number, an email address or
  both (each can belong to one member only), and a new `m-…` card number.
  A confirmation code goes to the phone or email (the member chooses when
  both are given); the card is created once the code is typed in.

The card shows the masked phone (`+880********67`), or the masked email for
a member without a phone. On screen it is always credit-card shaped
(85.6 × 54 mm, at most 380 px wide, centred) on phones and laptops, with a
metallic Blue / Bronze / Gold gradient, soft rings and a sheen, and no
divider lines; the PDF card matches it.

**Brand name and font:** the name in the centre of every card comes from
one place, `Brand.defaultName` in `lib/branding/brand.dart`
("Shopkeeper"). To change it without an app update, create the document
`config/brand` with a `name` field in the Shopkeeper database (signed-in
users can read it; see `firestore.shopkeeper.rules`). It is written in
**Pacifico** (bundled, `assets/fonts/`, SIL Open Font License), also
embedded in card PDFs.

**How codes are sent:** with this device's own apps, through
`url_launcher`: **Send via SMS** opens a text (`sms:`), **Send via Email**
an email (`mailto:`), with the 6-digit code filled in; staff tap Send. When
the member has both, staff pick one and can switch or resend at any time in
the code dialog. The app calls `launchUrl` directly (never blocked by
`canLaunchUrl`, which can wrongly answer "no" on Android 11+, Windows and
the web); Android declares the `sms` / `mailto` intents in
`AndroidManifest.xml` `<queries>`, so the system shows its app chooser.

The code dialog always shows the **link** (tap it to open it again, or
**Copy Link**) and the **full message with the code** (**Copy Message**), so
on a device without a messaging or email app (e.g. a Windows till or an
emulator) staff can paste it into WhatsApp, another phone or webmail, or
read the code out. No SMS or email service, Firebase extension or extra
security rule is needed. Codes are valid 10 minutes, 5 tries.

**At the till:** scan an `m-…` card or type it in the Sell search bar and
press Enter. A frozen or unknown card is refused with a warning. Otherwise
the customer chooses phone or email (when the card has both), the code is
confirmed, and a green banner shows the member; members-only discounts are
unlocked for that sale.

## 8. Where data is stored on the device

| Platform | Storage |
|---|---|
| Android | SQLite database `shopkeeper.db` in the app's private folder |
| Windows | SQLite `shopkeeper.db` in the app support folder under `%APPDATA%` |
| Web | Browser storage, one entry per record (about 5 MB limit per site) |

**Backup files (Android and Windows):** Profile → Backup & restore saves
the whole store as a `.json` file wherever the user chooses (Android's
system file picker, the Windows Save dialog) and restores it after a preview.
Till PINs are never in the file. The demo store can't be backed up or
restored. There are no Firestore scheduled backups (the project is on the
Spark plan; delete protection is on). See `docs/PLAY_RELEASE.md` → Backups.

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
