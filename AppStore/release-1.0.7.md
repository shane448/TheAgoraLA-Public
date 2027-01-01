# Agora Pod 1.0.7 (10) — January 1, 2027

## Status

The signed app was successfully uploaded to App Store Connect. Xcode reported
“Upload succeeded” and “EXPORT SUCCEEDED” at 2:31 PM Pacific on January 1, 2027.
This is an upload, not an App Review submission or an App Store release. Apple’s
subsequent build-processing state has not been independently verified.

App Store Connect browser access was unavailable in the session, and the local
Apple key did not authenticate to the App Store Connect API. Creating/updating
the 1.0.7 store listing, selecting build 10, and submitting it for review remain
pending. The intended release option is automatic release after approval.

## Binary

- Bundle identifier: `com.theagora.la`; App Store Connect app ID: `6815117178`.
- Version: `1.0.7`; build: `10`; minimum iOS: `16.0`.
- Organization team: `46YPJ6ZY6P` (The Agora LA INC).
- Functional source: `58520d50950a5847279626810158cacc45205f1d`.
- Archive: `~/Library/Developer/Xcode/Archives/2027-01-01/Agora Pod 1.0.7 (10).xcarchive`.
- Archive signature verification passed. App and dSYM UUIDs match:
  `E6E4CAC0-3A8B-3CBE-9FF6-5E2524681B85` (arm64).
- `ITSAppUsesNonExemptEncryption=false` was retained.
- Xcode’s upload configuration preserves the explicitly selected build number.

## Changes and verification

Complete episode audio downloads are persisted outside the cache and selected
for playback across app launches, retaining position and check-in holds.
Download progress, cancellation, retry, removal, and Ready Offline labels are
included. Permission failures no longer overwrite the saved hands-free choice;
returning from Settings restores the flow. Online question narration has a
bounded wait before an installed voice takes over.

All 40 hosted iOS simulator tests passed, including real local-HTTP transfers,
playback with the server stopped, reopening, cancellation, invalid and partial
responses, source switching, and question/listen/submit/feedback flow. Preference,
storage/timing, narration and replay regression scripts passed. Debug and Release
simulator builds and the full signed iOS archive passed. iPhone simulator visual
checks covered the download button and completed-download state. Physical-device
microphone/Bluetooth/lock-screen behavior was not independently tested.

## Store listing to finish

The 1.0.7 description, promotional text, What’s New, and review instructions are
prepared in `metadata.md` and `review-notes.md`. Select the processed 1.0.7 (10)
build, preserve the existing free price and screenshot set, save these fields,
and submit for review with automatic release after approval.
