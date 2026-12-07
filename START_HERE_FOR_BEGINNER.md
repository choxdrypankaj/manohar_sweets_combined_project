# Manohar Sweets Notebook — combined project

This folder is based on the backup ZIP because it already contains every file from the original ZIP plus the backup additions.

## What is included
- The original Flutter application source.
- The additional `functions/` Cloud Functions source.
- The additional `docs/BACKUP_AND_RECOVERY.md`.
- The additional `lib/backup_status.dart`.

No manual merging of the two ZIP files is needed.

## Important safety warning
This project is NOT production-secure yet.
- `lib/main.dart` still uses anonymous Firebase sign-in.
- `firestore.rules` allows any authenticated user (including anonymous users) to access `SHOP_001`.
- Do not use this APK with real customer/financial data until authentication and Firestore rules have been secured and tested.
- Do not upload `google-services.json`, service-account keys, Android signing keys, passwords, or other secrets to a public GitHub repository.
- The existing README suggests putting `google-services.json` in the GitHub repository. Do not follow that instruction for a public repository.

## Basic APK build path (after Firebase configuration and security review)
1. Install Flutter, Android Studio (Android SDK), Git, and Python on the development computer.
2. Extract this project folder.
3. Open the extracted project folder in VS Code.
4. Configure Firebase for your Android app. The included `tools/setup_android.py` expects `google-services.json` in the project root or `android/app/` and generates `lib/firebase_options.dart`.
5. Run `flutter pub get`.
6. Run `flutter analyze`.
7. Generate Android platform files with `flutter create --platforms=android --project-name smart_khata --org com.smartkhata .`
8. Run `python tools/setup_android.py`.
9. Run `flutter build apk --debug` for a test build.
10. The debug APK, if the build succeeds, is at `build/app/outputs/flutter-apk/app-debug.apk`.

For a distributable production APK, configure a private Android upload/release signing key and use a proper release signing workflow. Do not distribute a debug-signed APK as a production release.

## Cloud Functions
The backup function is separate from building the Android APK. It requires Firebase/Google Cloud setup, billing configuration, IAM permissions, and deployment. Follow `docs/BACKUP_AND_RECOVERY.md` only after the security review; its current instructions and the app's current anonymous-auth model are not a secure multi-user design.
