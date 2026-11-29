# App Review Notes - Agora Interactive Podcast 1.0.3 (6)

Paste the section below into App Store Connect's App Review notes. No demo
account or review key is needed. Do not put any provider key in App Store
Connect, this file, or GitHub.

---

Agora Interactive Podcast turns podcast episodes into listening sessions with check-in questions and feedback. It is free and made by The Agora LA, a 501(c)(3) nonprofit. There are no in-app purchases, ads, or Agora accounts.

NO SIGN-IN NEEDED: a sample episode is built in. It comes from our own podcast, Inside The Agora LA (all rights reserved by The Agora LA), with its transcript, summary and questions already prepared, so the listening and check-in experience works without any AI account.

1. Launch the app and tap "Try the Sample Episode".
2. Tap Play. The first check-in is at 4:47; you can drag the timeline to about 4:40 to reach it quickly. Playback pauses and the question is read aloud.
3. Type or speak an answer and submit it. Without a connected AI account, the answer is scored on the iPhone and the feedback says it is an offline estimate.
4. Optional: with Complete Hands-Free on, allow microphone and speech recognition and answer aloud. You can say "Repeat the question", "Start over" or "Skip this question".
5. "Edit Episode & Prompts" shows the summary, transcript and questions. "Agora Points" shows progress.

BRING YOUR OWN AI (optional): importing new episodes and AI-written feedback use the listener's own OpenRouter account (openrouter.ai), which gives access to models from several AI companies. In AI Setup (the key button, top right), the listener allows AI processing and then connects OpenRouter automatically or pastes their own OpenRouter API key. OpenRouter bills the listener directly; The Agora sells no credits and receives no payment. Because every listener uses their own provider account, the app has no shared key; the built-in sample shows the full experience. To try an import, connect any funded OpenRouter account, tap "Import a Podcast", paste https://open.spotify.com/episode/6cgOTIoE7u1oMRKxjnUWFR (19 minutes, our own podcast) and choose "Import, Analyze & Save".

DATA: AI processing needs explicit permission and can be turned off in AI Setup. The provider key is stored in the iPhone Keychain. In this version, analysis runs on the iPhone and sends podcast audio, transcripts and answers directly to OpenRouter; nothing is sent to an Agora server. Spoken answers use Apple speech recognition.

Support: https://the-agora-la-app.shareid.chatgpt.site/support
Privacy: https://the-agora-la-app.shareid.chatgpt.site/privacy
