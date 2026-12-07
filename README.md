# Manhor Sweets Note Book

Sweets-shop billing, Khata (Udhar), PDF invoices, workers and totals (Hisab). Flutter + Firebase.
Single-owner app: it opens straight to the shop screens, with no login or signup.

## Get the APK (no software needed on your computer)

### 1. Firebase (once)
1. console.firebase.google.com -> **Add project** (e.g. `smart-khata`).
2. **Build -> Authentication -> Get started -> Sign-in method -> Anonymous -> Enable.**
   (The app signs in silently so the database can reject outsiders. Nobody types a password.)
3. **Build -> Firestore Database -> Create database** (production mode, a nearby region such as Mumbai).
4. Firestore -> **Rules** tab -> paste the contents of `firestore.rules` -> **Publish**.
5. **Project settings (gear) -> Your apps -> Android icon.** Package name: `com.smartkhata.app`. Register app.
6. **Download `google-services.json`.** (Skip the remaining Firebase wizard steps.)

### 2. GitHub
1. Create a **private** repository.
2. Upload everything in this folder (keep the folder structure), **plus `google-services.json` in the root**,
   next to `pubspec.yaml`.

### 3. Codemagic
1. codemagic.io -> sign in with GitHub -> **Add application** -> pick the repository -> type **Flutter**.
2. Choose the workflow **android-release** (or **android-debug**) -> **Start new build**.
3. When it finishes: open the build -> **Artifacts** -> download the `.apk` -> install on the phone.

The build creates the Android files, reads `google-services.json`, and sets the package name, permissions and
Firebase settings automatically (`tools/setup_android.py`).

## First use
1. Open the app. **Shop Settings**: enter shop name, phone and address (shown on invoices).
2. **Items & Prices**: add your sweets with price per kg / piece.
3. **Customers & Khata -> Add customer** for regulars, then **New Bill**.

## Keep in mind
* There is no password. Anyone who has the APK file can open the app and see the shop's data, so share it only
  with people you trust (you, family, staff).
* All data lives in Firebase. Back it up from Firebase Console if it matters.
* Data is stored per Firebase project, so every phone with this APK shows the same shop.

## App lock
The app asks for a password every time it is opened, when it returns from the background (home button,
another app, screen off), and after 2 minutes without touching the screen. Five wrong tries cause a
30-second wait. Only a salted hash of the password is stored in `lib/app_lock.dart`.
To change the password: `python3 tools/make_lock_hash.py`, then paste the three printed lines into
`lib/app_lock.dart`. To change the timings, edit `kInactivityTimeout`, `kMaxAttempts` and `kCooldown` at the top
of that file. This lock keeps casual users out of the app. It is not a replacement for Firestore rules.

## Cloud backup (optional, needs Blaze plan)
Nightly independent backup with integrity check, status shown in Shop Settings. See `docs/BACKUP_AND_RECOVERY.md`. Code is in `functions/`.
