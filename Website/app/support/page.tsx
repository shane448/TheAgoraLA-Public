import type { Metadata } from "next";
import { LegalPage } from "../site-chrome";

export const metadata: Metadata = {
  title: "Listener Support",
  description: "Help importing podcasts and using AI features in The Agora LA.",
};

export default function SupportPage() {
  return (
    <LegalPage
      eyebrow="We are here to help"
      title="Listener Support"
      updated="Guidance for The Agora LA on iPhone"
      asideTitle="Need direct help?"
      asideText="Include the podcast URL, device model, iOS version, and exact error message so the issue can be reproduced quickly."
    >
      <div className="callout">
        <strong>Contact support</strong>
        <br />
        Email{" "}
        <a href="mailto:support@theagorala.com">support@theagorala.com</a>{" "}
        with a short description of what happened.
      </div>

      <h2>Add a podcast</h2>
      <p>
        Tap <strong>Get Started</strong>, or <strong>Add</strong> next to My
        Podcasts. Search for a show, choose a popular one, or paste a link from
        Apple Podcasts, Spotify, another major podcast app, a public RSS feed,
        or a direct HTTPS audio link. Check the episode, then choose{" "}
        <strong>Add My Questions</strong>.
      </p>
      <p>
        An Apple Podcasts episode link opens that episode when Apple includes
        its episode identifier. A show opens on a recent episode, and{" "}
        <strong>Change Episode</strong> lets you pick another.
      </p>

      <h2>The transcript and questions</h2>
      <p>
        Agora prefers a complete publisher-provided transcript with audio
        timestamps. When verified timing is unavailable, accessible episode
        audio is transcribed with your free credits or your own AI provider.
        Keep the app open while questions are added.
      </p>
      <p>
        The complete transcript is analyzed before questions are selected. To
        read it, open <strong>Edit Questions</strong>, then Episode Details, and
        choose <strong>Read Full Transcript</strong>.
      </p>

      <h2>Save a podcast for later</h2>
      <p>
        Swipe left on a podcast in My Podcasts and tap <strong>Archive</strong>.
        It moves to your Backlog with its questions, answers and place saved.
        Open the Backlog from the yellow button at the top of the home screen,
        and tap a podcast to play it and move it back.
      </p>

      <h2>AI access and provider costs</h2>
      <p>
        The Agora is free and does not sell credits. New listeners start with
        free AI credits from The Agora. When those are used up, open{" "}
        <strong>AI Setup</strong> and follow the guided steps:
      </p>
      <ol>
        <li>Read the AI-sharing explanation and enable <strong>Allow AI processing</strong>.</li>
        <li>
          Choose <strong>Connect Automatically</strong>, then sign in or create
          an OpenRouter account and approve The Agora. The secure confirmation
          page returns to the app automatically.
        </li>
        <li>
          Return automatically and choose an analysis quality. Maximum quality
          is recommended.
        </li>
        <li>
          Review the readiness checklist and choose <strong>Return to The Agora</strong>.
        </li>
      </ol>
      <p>
        Already created a key? Return to AI Setup, choose
        <strong> I Already Have an API Key</strong>, select
        <strong> Paste Key from Clipboard</strong>, and then choose
        <strong> Verify &amp; Connect</strong>. The app checks the key before
        saving it in the iPhone Keychain.
      </p>
      <p>
        If the provider reports insufficient credits, choose
        <strong> Open Provider Credits</strong> in the app, manage the provider
        account directly, and retry. The Agora does not receive any payment.
      </p>

      <h2>Disconnect AI</h2>
      <p>
        Open AI Setup and choose <strong>Disconnect AI Account</strong>. This
        removes the provider credential from the iPhone Keychain. The Agora does
        not maintain a separate listener account.
      </p>

      <h2>Manage your data</h2>
      <p>
        AI Setup includes <strong>Delete My Cloud Data</strong> to cancel
        unfinished jobs and remove cloud records. Saved episodes on your phone
        are unchanged. Disable <strong>Allow AI processing</strong> to stop new
        AI requests. Previously prepared episodes can still be played without
        processing a new episode.
      </p>

      <h2>Before contacting support</h2>
      <ul>
        <li>Confirm the podcast page and episode audio are publicly accessible.</li>
        <li>Keep the app open while questions are being added.</li>
        <li>Try the same episode again after a temporary provider or network error.</li>
        <li>
          Include the podcast URL, device model, iOS version, and exact error
          message when reporting a repeatable issue.
        </li>
      </ul>
    </LegalPage>
  );
}
