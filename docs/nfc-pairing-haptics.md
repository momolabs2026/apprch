# NFC pairing haptics

Handoff for the next pass. Erika cannot feel the pairing haptic on her iPhone. The scan still works. The vibration does not.

## What it should feel like

Linking a tag is the only flow this applies to. Logging a tag that is already written stays as it is. Clearing a tag should still feel like a disconnect, not this pattern.

1. The haptic starts the instant she taps **Link another tag** (task screen) or **Link a tag** (after creating a task). That first buzz is the cue to touch the sticker. It should be obvious before she has to study the Ready to Scan card.
2. While the card says **Ready to Scan**, the buzz keeps going so she knows the phone is waiting for the sticker.
3. The moment the sticker is detected, it becomes a long-press charge: intensity climbs and holds.
4. When the card says to move the iPhone away, that strong vibration fades out.
5. After the fade, one ping. Not another buzz.

She does not want the Ready to Scan card to open by itself. It only opens from those link buttons, **Read a tag**, or the empty-state approach graphic.

## What she actually feels

Nothing. Not the charge, not the fade, not the ping, and not the buzz that was supposed to start on the button tap.

Confirmed on her iPhone 17 Pro, iOS 27.2.1, with System Haptics worth checking under Settings → Sounds & Haptics if a new attempt is also silent.

## Where it lives

All of the pairing haptic is in `ios/Apprch/ViewModels/NFCTagController.swift`.

- `write(url:)` is the entry for both link buttons. It opens the scan session, then calls `startWaitingPulse()`.
- `startWaitingPulse()` / `playWaiting(_:)` repeat `kSystemSoundID_Vibrate` with a short gap. This is the “you tapped Link, now touch the sticker” phase.
- `startPairingCharge()` runs from `readerSession(_:didDetect:)`. It chains the same vibrate with no gap. This was meant to be the intense phase.
- `releasePairingCharge()` runs when the NDEF write succeeds, at the same time as the alert `Tag linked. Move your iPhone away.` It waits, then `finishWithPing()` plays system sound `1520` plus `UINotificationFeedbackGenerator.success`.
- `clear` uses `playDisconnect()` instead. Leave that as a break, not a ping.
- `beginSession` calls `allowHapticsDuringScan()`, which sets the audio session to `.playback` with `.mixWithOthers` and `setAllowHapticsAndSystemSoundsDuringRecording(true)`.

Buttons:

- Task screen: `ios/Apprch/Views/TriggerDetailView.swift`, **Link another tag**
- After create, and the edit form: `ios/Apprch/Views/NFCActionsView.swift` label **Link a tag**, used by `ios/Apprch/Views/CreateTriggerView.swift`

## What already failed

These all shipped to the phone. She felt none of them while the Ready to Scan card was up.

| Attempt | Result |
| --- | --- |
| Core Haptics swell, intensity curve from almost silent to strong | Silent. The scan card takes the haptic engine. |
| `UIImpactFeedbackGenerator` taps, including a fast heavy ramp meant to fake a long press | Silent during the card. |
| `AudioServicesPlaySystemSound(1519)` ticks | Not reported as felt. |
| Current build: `kSystemSoundID_Vibrate` on the link tap, then again on detect, then sound `1520` as the ping | She still feels nothing. |

`UINotificationFeedbackGenerator` does fire for a normal in-app log, because that haptic is played as the session is ending, not while the card is on screen.

## Likely bug in the current loop

`playWaiting` only schedules the next vibrate from the completion handler of the previous one. If iOS swallows `kSystemSoundID_Vibrate` while the NFC session is active and never calls the completion, the loop dies after a single silent attempt. The first call also happens immediately after `session.begin()`, so the card may already own the audio session.

`stopMetalDetector()` bumps `pulseGeneration` and sets the phase to `.off`. Session invalidation calls it. If that runs before the 900ms ping delay, the ping is cancelled too.

## Constraints

- Do not open the Ready to Scan card when Home appears, when the app becomes active, or after a celebration. That was tried and rejected as more disruptive than the banner.
- While the card is up, iOS will not also show the “Open in Apprch” banner. If the card is dismissed and she taps a sticker anyway, iOS shows that banner. There is no API to restyle or skip it.
- Do not change tag URLs. They stay `https://apprch.web.app/t/{taskId}`. Several stickers can carry the same task. Clearing a sticker asks whether to keep or delete the task. The regression check is `ios/ApprchTests/TagLinkContract.swift`. Run it with:

```bash
cd /Users/erikadelfino/Claude/Fresh_Scoop
swiftc -parse-as-library -o /tmp/tag-link-contract \
  ios/Apprch/Models/AppLinks.swift \
  ios/Apprch/Models/TagLinkPolicy.swift \
  ios/ApprchTests/TagLinkContract.swift
/tmp/tag-link-contract
```

- Phone, update install only. Do not uninstall. Uninstall signs her out.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd /Users/erikadelfino/Claude/Fresh_Scoop/ios
xcodebuild -project Apprch.xcodeproj -scheme Apprch \
  -destination 'id=00008150-0004045C0CE9401C' \
  -derivedDataPath build/DerivedData -allowProvisioningUpdates build
xcrun devicectl device install app --device 836A3605-D5D3-5C22-BD49-E25901A05710 \
  build/DerivedData/Build/Products/Debug-iphoneos/Apprch.app
xcrun devicectl device process launch --terminate-existing \
  --device 836A3605-D5D3-5C22-BD49-E25901A05710 com.momo-labs.Apprch
```

Device `836A3605-D5D3-5C22-BD49-E25901A05710`. Build destination UDID `00008150-0004045C0CE9401C`. Bundle id `com.momo-labs.Apprch`.

## Ask for the next pass

Make the link-button haptic actually perceptible on this phone, with the five-step feel above. Prove the first vibration plays on the button tap even if the scan card mutes everything after that. If iOS will not play any app haptic under `NFCNDEFReaderSession`, say so and keep the buzz for the moments the card is not covering the app: the tap, and the ping after the card lets go.
