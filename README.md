# Shopkeeper

Point of sale and cash book for small shops: Flutter app for Android, the
web and Windows.

- Sell, refund, replace and void with stock kept right, discounts and VAT.
- Receipts on screen, as PDF and on ESC/POS thermal printers (Bluetooth or
  network), all identical.
- Cash book with shifts and end-of-day (Z) reports.
- Multiple tills per store, each optionally protected by a PIN.
- Each shop uses its own Firebase project: sign in with the same Google
  account on every device and they share one store, in sync.
- A demo store that resets every time and saves nothing.

Setup, Firebase, Android signing, building and printers:
[docs/SETUP.md](docs/SETUP.md).

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```
