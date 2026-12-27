# Beacon

A macOS menu bar app that detects when you're on a Zoom, Slack or Google Meet
call and reports it to Home Assistant, so you can drive an "on air" light, a desk
display, or anything else off your call state.

The round desk display that goes with it lives in [`firmware/`](firmware/README.md).

## How detection works

Core Audio publishes an object for every process that uses audio, with a flag for
"is using the microphone". Beacon watches those flags to see *which* app has the
mic open. It never listens to audio, so there's no microphone permission prompt.

| Call | Counts when |
|---|---|
| Zoom | The Zoom app is using the mic, or a browser is and has a Zoom web client tab open |
| Slack | The Slack app is using the mic, or a browser is and has a Slack tab open |
| Google Meet | A browser is using the mic and has a meeting tab open (not just the Meet home page) |

Anything else, like dictation or Voice Memos, is ignored.

- **Browsers need permission.** A browser only says that it's using the mic, not
  which tab, so Beacon reads the addresses of open tabs. macOS asks once per
  browser; allow it under *Settings → Browser access*. Addresses are only read
  while that browser is using the mic, and are never saved or sent.
- **Supported browsers:** Safari (and Safari web apps), Chrome, Arc, Brave, Edge
  and Vivaldi. Firefox has no way to read its tabs.
- **One blind spot:** if a browser uses the mic for something else while a meeting
  or Slack tab is open, that counts as a call. Turn Slack off in Beacon if you
  keep it open in a tab but never take calls there.
- **Changes are smoothed:** 0.75 s before reporting "on" and 3 s before "off", so
  Home Assistant sees one clean change.

## The app

- Menu bar only, no Dock icon (`LSUIElement`). Click the icon for the panel.
- The icon turns red during a call and dims while paused.
- The Zoom, Slack and Meet tiles turn each one on or off.
- Pausing sends a final `off`, and so does quitting during a call, so Home
  Assistant isn't left stuck on.
- **Settings** has the webhook URL, test events, browser access, open at login
  and updates. A test event really changes your display, then your actual status
  is sent again after 10 seconds.

Beacon POSTs this to your webhook on every settled change. Test events also carry
`"test": true`.

```json
{ "state": "on", "timestamp": "2026-09-03T00:38:30Z" }
```

## Home Assistant setup

1. **Create the helper.** Either add the `input_boolean` block from
   [`homeassistant/configuration.yaml`](homeassistant/configuration.yaml) and
   restart HA, or make it in the UI: *Settings → Devices & Services → Helpers →
   Create Helper → Toggle*, named **On a call**.

2. **Create the automation.** Copy the first automation from
   [`homeassistant/automations.yaml`](homeassistant/automations.yaml). **Change
   `webhook_id` from `beacon_on_air_CHANGE_ME` to something only you know** — the
   webhook ID is the only secret protecting the endpoint.

3. **Point Beacon at it.** Paste this into the webhook URL field in Beacon's
   Settings, substituting your webhook ID, and click **Save**:

   ```
   http://homeassistant.local:8123/api/webhook/your_webhook_id
   ```

   The line under the field turns into "Delivered at …" on success.
   The automation ships with `local_only: true`, so the Mac must be on the same
   network as HA — set it to `false` if you're going over Nabu Casa or a
   reverse proxy.

4. **Use `input_boolean.on_a_call`** in whatever automations you like. There's a
   worked example (an on-air light) as the second automation in that file.

## Building

Open `Beacon.xcodeproj` and run. Requires macOS 14.2+. Sparkle is pulled in via
Swift Package Manager and resolves automatically.

> **iCloud gotcha.** This repo lives in `~/Documents`, which iCloud Drive syncs.
> The file provider stamps `com.apple.FinderInfo` on every bundle it touches, and
> `codesign` rejects that with *"resource fork, Finder information, or similar
> detritus not allowed"* — and `xattr -c` can't strip it, because iCloud puts it
> straight back. `release.sh` therefore builds into `$TMPDIR`, outside the synced
> folder. If you ever build a signed Release by hand, pass a `-derivedDataPath`
> outside `~/Documents` too.

## Cutting a release

`release.sh` does the whole thing: builds (ad-hoc signed by Xcode, inside-out, so
Sparkle's XPC services stay valid), zips, signs the update with your Sparkle EdDSA
key, and inserts the `<item>` into `appcast.xml`.

```bash
./release.sh 1.1 3            # build + sign + update appcast.xml
./release.sh 1.1 3 --publish  # ...and create the GitHub release and push
```

The **build number** (second argument) is what Sparkle compares — it must
increase on every release, even if the marketing version doesn't.

### First release

Sparkle can only *update* an installed app, so v1.0 has to be handed out by hand:

```bash
gh repo create Beacon --public --source=. --remote=origin --push
./release.sh 1.0 1 --publish
```

Then send people the `Beacon-1.0.zip` URL from the GitHub release. From v1.1 on,
`./release.sh 1.1 2 --publish` is the entire process — installed copies pick it up
on their next daily check, or immediately via **Check for Updates…**.

Note the feed is `raw.githubusercontent.com`, so the repo must be **public** for
Sparkle to read `appcast.xml` (a private repo's raw URLs need an auth token).

The script needs Sparkle's CLI tools in `Tools/bin/`. They're gitignored (~12 MB
of binaries); re-download them with:

```bash
curl -sSL -o /tmp/sparkle.tar.xz \
  https://github.com/sparkle-project/Sparkle/releases/download/2.9.6/Sparkle-2.9.6.tar.xz
tar -xJf /tmp/sparkle.tar.xz -C . bin && mv bin Tools/bin
```

### Auto-update wiring

Already configured in the project:

| Key | Value |
|---|---|
| `SUFeedURL` | `https://raw.githubusercontent.com/HarrisCarney/Beacon/main/appcast.xml` |
| `SUPublicEDKey` | `HkC/XgCYONyQR6ni/kILKqX81qptTqRg0BTjp+8Ne6M=` |
| `SUEnableAutomaticChecks` | `YES` |
| `SUScheduledCheckInterval` | `86400` (daily) |

The matching **private key lives in your login Keychain** (item: "Private key for
signing Sparkle updates"). It is not in this repo and cannot be regenerated — if
you lose it, existing installs can never be updated again. Back it up:

```bash
./Tools/bin/generate_keys -x beacon-sparkle-private-key.txt   # then store it somewhere safe
```

### Gatekeeper, honestly

Sparkle's EdDSA signature proves an update is authentic and untampered, and that
works regardless of Apple code signing. But macOS *separately* quarantines
anything downloaded from the internet. Without a paid Apple Developer ID ($99/yr)
for signing and notarization, each install needs one manual approval —
right-click → Open, or *System Settings → Privacy & Security → Open Anyway*.
Releases here are ad-hoc signed, which is why that prompt appears.

If you get a Developer ID later, edit `release.sh` to swap `CODE_SIGN_IDENTITY="-"`
for your identity, then notarize before zipping:

```bash
codesign --force --deep --options runtime \
  --sign "Developer ID Application: Your Name (TEAMID)" Beacon.app
xcrun notarytool submit Beacon-1.1.zip --keychain-profile "notary" --wait
xcrun stapler staple Beacon.app
```

Updates then install with no prompts at all.
