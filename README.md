# GDriveFed

GDriveFed is an Android application that pools multiple Google Drive accounts into a single unified storage space. Instead of juggling several 15 GB Drive accounts separately, GDriveFed treats them as one combined pool — automatically routing uploads to whichever connected account has the most free space, while letting you browse, search, and manage every photo and video across all accounts from one interface.

This project was built as a personal utility and as a deep dive into OAuth2 authentication flows, background processing on Android, and the Google Drive API.

## Why this exists

Google accounts each come with 15 GB of free storage, and it's common to end up with several accounts over time — but there's no native way to use them as combined storage. GDriveFed solves this by introducing a federation layer: one "master" account manages identity, and any number of "storage" accounts hold the actual files, with the app handling routing, indexing, and access transparently.

## Features

- Connects any number of Google Drive accounts and manages them as one pooled storage space
- Smart upload routing — automatically selects the storage account with the most free space
- Background uploads that continue even if the app is closed, with live progress shown in a persistent notification
- Unified Browse view showing every photo and video across all connected Drive accounts, including files uploaded by other apps
- Thumbnail previews, full-screen viewing with pinch-to-zoom, and direct save-to-gallery downloads
- Single and multi-select delete that removes files from the actual Google Drive, not just from the app's view
- Search across all connected accounts by file name
- Sorting by date uploaded or by the photo's actual capture date (EXIF metadata), newest or oldest first
- Optional auto-backup that watches the device camera roll and silently uploads new photos and videos on a recurring schedule
- Live storage usage tracking per account, pulled directly from each account's real Google Drive quota
- No backend server — every account token and piece of app data lives only on the device, encrypted at rest

## Architecture

GDriveFed uses a master/storage account model:

- **Master account** — the user's primary identity. Used for sign-in and, historically, for storing a lightweight file index in Drive's hidden app-data space. Current versions of the app query each storage account's Drive directly for Browse, rather than relying solely on this index.
- **Storage accounts** — any number of additional Google accounts whose Drive storage is pooled together. The app reads and writes files to these accounts based on available space.

All authentication is handled through a custom OAuth2 PKCE (Proof Key for Code Exchange) flow rather than Google's standard mobile Sign-In SDK. This was a deliberate choice: the native Android Sign-In flow has no reliable way to silently refresh credentials for several accounts in the background without repeatedly prompting the account picker. The PKCE flow instead issues a long-lived refresh token per account, stored in Android's encrypted secure storage, allowing the app to silently obtain new access tokens indefinitely without further user interaction.

Uploads run inside an Android foreground service (via flutter_background_service), with their state persisted to disk, so an upload in progress survives the app being closed or the device being restarted mid-transfer.

## Tech stack

- Flutter / Dart
- Google Drive API v3
- OAuth 2.0 with PKCE (flutter_web_auth_2)
- flutter_secure_storage for encrypted local token and metadata storage
- flutter_background_service for persistent background uploads
- photo_manager for camera roll access during auto-backup
- image_picker for manual file selection
- gal for saving downloaded media directly to the device gallery
- path_provider

## Setup

This app requires its own Google Cloud project and OAuth client, since it authenticates directly against Google's APIs with no backend server in between.

1. Create a project in the Google Cloud Console and enable the Google Drive API.
2. Configure an OAuth consent screen, adding the following scopes:
   - `drive.file`
   - `drive.appdata`
   - `drive.readonly`
3. Create an OAuth client of type **iOS** (this is intentional — it is the client type that supports a custom URL scheme redirect for PKCE without requiring a client secret, which is what a public mobile app needs).
4. Note the client's generated "iOS URL scheme" value — this becomes both the client ID and the custom redirect scheme the app listens for.
5. Fill in `lib/services/oauth_service.dart` with the resulting client ID and custom scheme.
6. Add the matching intent filter for the custom scheme inside `android/app/src/main/AndroidManifest.xml`.

Clone the repository, then run:

```
flutter pub get
flutter run
```

## Known limitations

- Uploads that have already started cannot be cancelled mid-transfer; only queued (not-yet-started) uploads can be cancelled.
- While the OAuth consent screen remains in "Testing" publishing status, refresh tokens expire after seven days of inactivity. Switching the consent screen to "In production" resolves this.
- Background scanning for auto-backup depends on the Android OS allowing the foreground service to keep running; some manufacturers' battery optimization settings can interrupt this unless the app is explicitly excluded from battery restrictions.
- The app currently supports Android only.

## License

This project is licensed under the MIT License. See the LICENSE file for details.
