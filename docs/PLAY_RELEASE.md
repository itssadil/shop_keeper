# Google Play: privacy policy and Data safety

## Privacy policy

The policy is `web/privacy.html`. It is built into the web app, so it is
served with the hosted web build at `/privacy.html`. Use that URL in Play
Console → App content → Privacy policy, and in the store listing.

Privacy and account deletion requests go to **adilbhaia13@gmail.com** (set in the policy's
section 6 and contact section). Change it there if that address changes.

The web app and the policy are hosted on the **Shopkeeper project**
(`shopkeeper-pos-8cf87`, owned by adilbhaia13@gmail.com), never on a
shop's store project. Web sign-in runs against that project's Firebase Auth,
and its own `.web.app` / `.firebaseapp.com` domains are authorized for
sign-in by default:

- App: https://shopkeeper-pos-8cf87.web.app/
- Policy: https://shopkeeper-pos-8cf87.web.app/privacy.html
- Deletion URL for Play: https://shopkeeper-pos-8cf87.web.app/privacy.html#delete

Deploy a new build (signed in to the Firebase CLI as adilbhaia13@gmail.com;
`shopkeeper` is the alias in `.firebaserc`):

```
flutter build web --release --dart-define-from-file=firebase_config.json
firebase deploy --only hosting --project shopkeeper --account adilbhaia13@gmail.com
```

See `docs/SETUP.md` → *Accounts and projects* for which account owns
what.

## Data safety form (Play Console → App content → Data safety)

Answers that match what the app does today.

### Data collection and security

| Question | Answer |
|---|---|
| Does your app collect or share any of the required user data types? | **Yes** |
| Is all of the user data collected by your app encrypted in transit? | **Yes** (Firebase uses HTTPS / TLS) |
| Do you provide a way for users to request that their data is deleted? | **Yes**: in the app (Profile → Account → Delete account) and by email to adilbhaia13@gmail.com. Play also asks for a deletion URL: use `https://shopkeeper-pos-8cf87.web.app/privacy.html#delete`. |

### Data types

Declare these as **Collected**, **not Shared** (Firebase is a service
provider processing data for you, which Play does not count as sharing),
**processed ephemerally: No**.

| Category → type | Required or optional | Purposes |
|---|---|---|
| Personal info → **Name** | Required (owner's Google account); members: optional for the shop | App functionality, Account management |
| Personal info → **Email address** | Required (Google Sign-In); members: optional | App functionality, Account management |
| Personal info → **Phone number** | Optional (members) | App functionality |
| Financial info → **Purchase history** | Required (sales records; members' purchases) | App functionality |
| Photos and videos → **Photos** | Optional (product photos, saved to the shop's own Google Drive, viewable by anyone with the link) | App functionality |
| App info and performance → **Crash logs** | Required (Android) | Analytics (app stability) |
| App info and performance → **Diagnostics** | Required (Android) | Analytics (app stability) |
| Device or other IDs → **Device or other IDs** | Required (Crashlytics installation ID, till ID) | App functionality, Analytics |

Backup files (Profile → Backup & restore, Android and Windows) are saved
on the device or wherever the user picks and are never sent to us, so they
are not "collected" for Play.

Not collected: location, contacts, videos (the camera only scans
barcodes, nothing is saved), audio, files, calendar, messages, web
browsing, health, other financial info (no card numbers are entered: card
payments are just a label on the sale).

### Other App content sections

- **Ads:** No ads.
- **Target audience:** 18+ (a business tool).
- **Account deletion:** in the app (Profile → Account → Delete account)
  and on the web (`privacy.html#delete`, by email to adilbhaia13@gmail.com). Play Console → App
  content → Data deletion: answer that users can request deletion of their
  account and data, and give the `#delete` URL.
- **Permissions:** Camera (barcode scanning), Nearby devices (Bluetooth
  receipt printers; declared `neverForLocation`), Internet. No location.
- **App access:** give reviewers a ready-made test account, and mention
  **Try the demo** on the welcome screen.

## Backups

- **Cloud:** every till syncs the store to the shop's store database in
  Cloud Firestore (for Sonia Store: `myshop-fc424`, owned by
  tapader17@gmail.com, Spark plan). A reinstalled or new device gets the
  whole store back by signing in. That database has **delete protection**
  on. Firestore scheduled backups and point-in-time recovery need the Blaze
  plan, so they are **not** set up; the project stays on Spark.
- **Local (Android and Windows):** Profile → **Backup & restore** →
  *Save backup* writes the whole store (products, discounts, members,
  sales, cash book, currency; no till PINs) to a `.json` file the user
  places with the system Save dialog (Downloads, Documents, a USB stick…).
  *Restore from file* checks the file, shows what's in it and asks for
  confirmation; it replaces this device's data and keeps store details,
  tills and PINs. If the store syncs, the restore is then merged with the
  cloud (the restored data is uploaded; sales and cash book entries already
  in the cloud are kept). Not available in the demo or on the web.
- Suggest to shops that they save a backup regularly and keep a copy off
  the device.

## Handling a deletion request

An in-app request sets `deletionRequestedAt` (and `deletionRequestEmail`)
on the account document `users/{uid}` in the Shopkeeper database
(`shopkeeper-pos-8cf87`, Firebase console as adilbhaia13@gmail.com). Email
requests come to the policy's contact address. Delete within 30 days:

1. **Find requests:** Firebase console → Firestore → `users`, filter
   `deletionRequestedAt` is not null (or check the inbox for emails).
2. **Delete the store data** (sales and cash book can't be deleted by the
   app, so this is done with admin rights, which bypass the rules):

   ```
   firebase firestore:delete "users/<uid>" --recursive --project <store-project-id>
   ```

   If the store database is a different project from the Shopkeeper
   database, run it for both projects. A shop that uses its own Firebase
   project deletes its store data there itself.
3. **Delete the sign-in:** Firebase console → Authentication → Users →
   find the email → Delete account.
4. **Confirm** to the requester's email that it's done.

## Icon

`docs/store/play-icon-512.png` is the 512×512 icon for the store listing. It
matches the launcher icon in `android/app/src/main/res/mipmap-*`.

`docs/store/feature-graphic-1024x500.png` is the feature graphic for the store
listing, made from demo store screens.
