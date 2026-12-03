# Google Play: privacy policy and Data safety

## Privacy policy

The policy is `web/privacy.html`. It is built into the web app, so once the
web build is hosted (e.g. Firebase Hosting) it is at
`https://<your-domain>/privacy.html`. Use that URL in Play Console →
App content → Privacy policy, and in the store listing.

Before publishing, replace both `[CONTACT EMAIL]` placeholders with the
address that should receive privacy and account deletion requests.

## Data safety form (Play Console → App content → Data safety)

Answers that match what the app does today.

### Data collection and security

| Question | Answer |
|---|---|
| Does your app collect or share any of the required user data types? | **Yes** |
| Is all of the user data collected by your app encrypted in transit? | **Yes** (Firebase uses HTTPS / TLS) |
| Do you provide a way for users to request that their data is deleted? | **Yes**, by email (see the policy, section 6). Play also asks for a deletion URL: use `https://<your-domain>/privacy.html#delete` or the policy URL. |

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
| App info and performance → **Crash logs** | Required (Android) | Analytics (app stability) |
| App info and performance → **Diagnostics** | Required (Android) | Analytics (app stability) |
| Device or other IDs → **Device or other IDs** | Required (Crashlytics installation ID, till ID) | App functionality, Analytics |

Not collected: location, contacts, photos/videos (the camera only scans
barcodes, nothing is saved), audio, files, calendar, messages, web
browsing, health, other financial info (no card numbers are entered: card
payments are just a label on the sale).

### Other App content sections

- **Ads:** No ads.
- **Target audience:** 18+ (a business tool).
- **Account deletion:** Play requires apps where users create an account
  to let them request deletion inside the app *and* from a web link. The
  web/email route is in the policy. There is no in-app "Delete account"
  button yet, and the Firestore rules don't let the app delete sales or
  cash book records (they are append-only). Deleting an account today is
  done by the developer in the Firebase console. An in-app request button
  should be added before publishing on Play.
- **Permissions:** Camera (barcode scanning), Internet.
