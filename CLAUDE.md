# The Agora LA Development Guide

## Project Map

- `TheAgoraLAPod.xcodeproj`: open this project for the iOS app.
- `Sources/`: active SwiftUI application code.
- `TheAgoraLA/`: app resources, `Info.plist`, privacy manifest, and assets.
- `Backend/`: Node.js cloud analysis API and worker deployed to Railway.
- `Website/`: public support, privacy, terms, and OpenRouter return pages.
- `AppStore/`: release metadata, review notes, and submission checklists.

The old standalone podcast prototype and third-party sample recording are intentionally excluded from this public repository. They are not dependencies of the current app.

## Canonical Workspace And Publishing

Always work from this repository folder:

    /Users/shanereid/Documents/Codex/TheAgoraLA-release

This is the Xcode project the team uses. Do not create or edit a second copy of
the app elsewhere.

The shared GitHub destination is the `claude` remote's `main` branch:

    https://github.com/shane448/TheAgoraLA-Public.git

After a requested change is implemented and the relevant checks pass, commit
only the task's files and publish the result with:

    git push claude HEAD:main

Do this as the normal completion step unless the user explicitly asks not to
publish. Do not push Xcode user settings, breakpoints, build products, secrets,
or unrelated uncommitted work. The `origin` remote is only a local backup clone,
not the shared release destination.

## Product Behavior

`Import, Analyze & Save` is the single episode workflow. It resolves a supported podcast URL, obtains or creates the transcript, prepares the summary, selects high-quality transcript-grounded questions, generates expected answers from podcast evidence, schedules prompts after the relevant passages, and saves the complete episode.

New listeners start on free AI credits paid by The Agora: the `FreeCredits/` Cloudflare Worker issues each device one OpenRouter key with a spending cap (`FREE_ALLOWANCE_USD`). When it is spent, the app says the free credits from The Agora are used up and sends the listener to AI Setup to connect their own OpenRouter account. Never add an Agora-owned AI key, including the OpenRouter management key, to the app or repository; it lives only in the Worker's secrets. Provider credentials must remain encrypted and short-lived in cloud jobs, and must never be logged.

AI models are named once, in `AIModel` (`Sources/AIAccountStore.swift`). They use OpenRouter's `~…-latest` names, so listeners get each new version in a family without an app update. Questions use the strongest model by default on a listener's own account and the strong one, a step down, on free credits; scanning and grading use the small one. Don't replace these with fixed version names.

### Home, setup and the Backlog

There is one layout, with no mode switch:

- `EasyHomeView.swift`: the first-launch card, the My Podcasts list (`EasyLibraryCard`) and the Backlog (`EasyBacklogView`).
- `EasySetupView`: a three-step setup. Pick up to three podcasts (search, Apple's Top Shows, or a pasted link), check the suggested episodes, then wait while questions are added.
- `EasySetupPlanner`: the choices setup makes for the listener, tested by `Scripts/test-easy-setup.sh`.

The Backlog holds podcasts the listener set aside. Swiping left on a podcast offers Archive (yellow) and Delete (red), and the yellow Backlog button stays in the home header in every state. `EpisodeStore.archivedIDs` is the only record of what's archived; questions, answers and position are kept. The episode in the player is never archived: playing one moves it back to My Podcasts. An archived podcast must never use AI credits in the background.

`PodcastBacklogStore` is something else, despite its name: the queue that prepares episodes. Setup and the home screen share it and its AI pipeline, so analysis changes belong there, not in the screens. Keep each setup step to one question and one main button.

The earlier multi-link screen (`PodcastBacklogView`) and the import half of `PromptEditorView` (`showsImport`) are no longer reachable. Don't add to them.

### New versions

`AppUpdates` (`Sources/AppUpdates.swift`) looks up the app on the App Store at most every six hours: when it opens, and when iOS wakes it in the background. A newer version shows a card on the home screen and sends one notification, which opens the App Store. The rules are in `AppUpdateCheck`, tested by `Scripts/test-app-update.sh`. Notifications start as quiet ones that need no permission question; the switch in Settings asks for ordinary ones. To try it, launch a debug build with `-AppUpdateTest 99.0`. The same two files are in The Agora LA's other iPhone apps, so change them together.

## Verification

Run backend checks:

```bash
cd Backend
npm ci
npm run check
```

Run free-credits service checks:

```bash
cd FreeCredits
npm test
```

Run website checks:

```bash
cd Website
npm ci
npm test
```

Build the iOS app:

```bash
xcodebuild -project TheAgoraLAPod.xcodeproj \
  -scheme TheAgoraLA \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  build
```

## Engineering Guardrails

- Preserve the one-button import, analysis, prompt generation, and save flow.
- Questions and expected answers must be grounded in the complete transcript, not stock templates.
- Prompt playback times must occur after the listener has heard all supporting evidence.
- Keep long podcast analysis resumable through the cloud job system.
- Do not commit `.env` files, provider keys, signing keys, provisioning profiles, Xcode user state, build products, or `node_modules`.
- Maintain iOS 16 compatibility unless the deployment target is intentionally changed.
- Run the relevant checks before committing changes.
