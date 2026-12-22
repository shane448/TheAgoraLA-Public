# Agora Pod Free Credits

New listeners use the app's AI features without any setup, paid from The Agora's
OpenRouter balance. When a listener's allowance is spent, the app tells them the
free credits from The Agora are used up and opens AI Setup so they can connect
their own OpenRouter account.

## How it works

1. The first time a listener analyzes an episode (after allowing AI processing),
   the app calls `POST /v1/claim` on this Cloudflare Worker with a random install
   ID and an Apple DeviceCheck token.
2. The Worker checks that the device has not claimed before, that daily limits
   are not reached, and that The Agora's OpenRouter balance can cover another
   allowance. It then uses The Agora's OpenRouter **management key** to create a
   new OpenRouter key with a spending `limit` of `FREE_ALLOWANCE_USD`.
3. The app stores that capped key in the Keychain and uses it exactly like a
   listener's own key. All AI traffic goes from the phone straight to OpenRouter.
4. When the cap is spent, OpenRouter refuses the key. The app shows "Free Credits
   Used" and sends the listener to connect their own AI.

The Agora can never be charged more than its OpenRouter balance. Keep
auto top-up **off** in OpenRouter so the balance is the hard ceiling.

If a listener disconnects or loses the saved key, claiming again from the same
install returns a replacement key that has only the old key's remaining balance,
plus any raise in `FREE_ALLOWANCE_USD` since that key was issued.

OpenRouter refuses a request whose highest possible cost is more than what is
left, even when the real cost would fit. The app then checks the actual balance and
continues with a less costly model instead of treating the credits as used up.

## Settings (`wrangler.toml` `[vars]`)

| Setting | Default | Meaning |
| --- | --- | --- |
| `FREE_ALLOWANCE_USD` | `5.00` | Dollars of AI usage per listener (an estimated 8 to 25 hour-long lessons with the strong AI; $60 covers 12 listeners). Raising it also tops up existing listeners by the difference, once each |
| `MAX_NEW_LISTENERS_PER_DAY` | `50` | New listeners accepted per UTC day |
| `MAX_NEW_LISTENERS_PER_NETWORK_PER_DAY` | `25` | New listeners per network per day (events share Wi-Fi) |
| `REQUIRE_DEVICE_CHECK` | `true` | Refuse claims until DeviceCheck is configured |
| `ALLOW_DEVELOPMENT_DEVICES` | `false` | Accept Xcode debug builds (testing only) |

Change a value, then run `wrangler deploy`. No app update is needed.

## Secrets

Set with `sh scripts/set-secrets.sh` (run it yourself; values are never shown):

- `OPENROUTER_MANAGEMENT_KEY`: from openrouter.ai → Settings → Management Keys,
  on The Agora's account.
- `IP_HASH_SALT`: random, created by the script.
- `DEVICECHECK_KEY_ID`, `DEVICECHECK_PRIVATE_KEY`: from developer.apple.com →
  Certificates, IDs & Profiles → Keys → new key with **DeviceCheck** enabled.

## First deploy

```bash
cd FreeCredits
wrangler login
wrangler d1 create agora-pod-free-credits      # copy database_id into wrangler.toml
wrangler d1 migrations apply agora-pod-free-credits --remote
wrangler deploy                                # prints the https://...workers.dev URL
sh scripts/set-secrets.sh openrouter
sh scripts/set-secrets.sh devicecheck ~/Downloads/AuthKey_<id>.p8
```

Then set the iOS build setting `AGORA_FREE_CREDITS_URL` to the Worker URL and
ship a new app build. With the setting empty, the app offers no free credits.

## Watching and stopping

- Spending per listener: openrouter.ai → Settings → API Keys (keys named
  "Agora Pod free listener …"), and the account's Activity page.
- Listener count:
  `wrangler d1 execute agora-pod-free-credits --remote --command "SELECT COUNT(*) FROM claims"`
- Pause new listeners: set `MAX_NEW_LISTENERS_PER_DAY = "0"` and deploy.
- Stop everything at once: delete the management key in OpenRouter, or let the
  balance run out. Listeners then see the used-up message and connect their own AI.

## Checks

```bash
npm test
```
