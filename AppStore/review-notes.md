# App Review Notes - Agora Interactive Podcast 1.0.6 (9)

Paste the section below into App Store Connect's App Review notes. No demo
account or review key is needed. Do not put any provider key in App Store
Connect, this file, or GitHub.

---

Agora Interactive Podcast turns podcast episodes into listening sessions with check-in questions and feedback. It is free and made by The Agora LA, a 501(c)(3) nonprofit. There are no in-app purchases, ads, or Agora accounts.

NO SIGN-IN NEEDED: a sample episode is built in. It comes from our own podcast, Inside The Agora LA (all rights reserved by The Agora LA), with its transcript, summary and questions already prepared, so the listening and check-in experience works without any AI account.

1. Launch the app and tap "Try a Sample First".
2. Tap Play. The first check-in is at 4:47; you can drag the timeline to about 4:40 to reach it quickly. Playback pauses and the question is read aloud.
3. Type or speak an answer and submit it. Without a connected AI account, the answer is scored on the iPhone and the feedback says it is an offline estimate.
4. Optional: with Complete Hands-Free on, allow microphone and speech recognition and answer aloud. You can say "Repeat the question", "Start over" or "Skip this question".
5. "Edit Questions" shows the questions, and its Episode Details section shows the summary and transcript. "Agora Points" shows progress.

NEW IN THIS VERSION: a simpler home screen. Under My Podcasts, swipe left on a podcast and tap the yellow Archive button to move it to the Backlog. The yellow Backlog button at the top of the home screen opens it; tap a podcast there to play it and move it back.

FREE AI CREDITS, NO SETUP: The Agora pays for each new listener's first AI usage. To try it, tap "Get Started" (or "Add" next to My Podcasts), paste https://open.spotify.com/episode/6cgOTIoE7u1oMRKxjnUWFR (19 minutes, our own podcast) into the search field, tap "Use this link", then "Next", then "Add My Questions", and allow AI processing. Once allowed, the app gets a free, spending-capped OpenRouter key from The Agora's free-credits service (one per device, checked with Apple DeviceCheck) and analyzes the episode. This takes a few minutes; keep the app open. No account is needed. When a listener's free credits are used up, the app says so and opens AI Setup to connect their own OpenRouter account (openrouter.ai) automatically or with a pasted API key; OpenRouter then bills the listener directly. The Agora sells no credits, has no in-app purchases and receives no payment.

DATA: AI processing needs explicit permission and can be turned off in AI Setup. The provider key is stored in the iPhone Keychain. Analysis runs on the iPhone and sends podcast audio, transcripts and answers directly to OpenRouter. The only data sent to an Agora server is the free-credits request: a random install ID and an Apple DeviceCheck token, stored only as hashes. Spoken answers use Apple speech recognition.

Support: https://the-agora-la-app.shareid.chatgpt.site/support
Privacy: https://the-agora-la-app.shareid.chatgpt.site/privacy
