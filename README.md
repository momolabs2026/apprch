# Apprch

A tap-to-log app for yourself or a group. Create a Task, write its link to an NFC tag, and check it off when you tap — as a private reminder, or as a shared log everyone in the group can see.

---

## The problem

In a shared household, small tasks turn into “did anyone do it yet?” conversations. There’s no lightweight way to log that something happened and instantly let everyone else know.

## The solution

Create a Task — a named event with its own icon, accent color, and history. Use it solo as a visual reminder, or invite a group so everyone sees the same check and heatmap.

---

## iOS MVP (ready for contributors)

This is the slice people can use and build on. It is not the finished product.

**You can already:**

- Sign in with email and password, or email a reset link if you forgot it
- Keep a private **Solo** space and one or more **Groups**
- Create, edit, and move Tasks between spaces
- Check a Task for today (the circle resets each day)
- Write an NFC tag on iOS and tap it to log on iOS or Android
- See a GitHub-style heatmap plus a short history
- Pin a Task heatmap to the Home Screen as a widget
- Invite people by search or share code
- See group members as chips
- Edit your name, password, profile photo, and appearance

**Still open — good work for the repo:**

- Android NFC write
- Push when someone else logs (FCM tokens exist; fan-out is not reliable yet)
- Universal Links (`https://apprch.web.app/t/...`) — needs a paid Apple Developer account
- Leave a group / remove a member
- Calendar, streak, and checklist visualizations
- Tests

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and how PRs land. Contributions are welcome — fork, open a PR into `staging`, and `@momolabs2026` will review.

---

## Architecture

```
apprch/
├── backend/       # Firebase: Cloud Functions, Firestore, Hosting
├── ios/           # Native iOS app — Swift + SwiftUI
└── android/       # Native Android app — Kotlin + Jetpack Compose
```

### Backend (Firebase)

- **Authentication** — email/password sign-in
- **Firestore** — groups (spaces), users, tasks, and events
- **Hosting** — web fallback at `https://apprch.web.app`
- **Cloud Functions** — older create/join/log paths; iOS now writes groups and events from the client

### iOS

SwiftUI: sign in → Solo plus Groups → Task list. Tapping an NFC tag opens `apprch://open?id={triggerId}` and logs that Task. The heatmap widget extension reads a snapshot the app writes to the App Group `group.com.momo-labs.apprch.shared`.

### Android

Jetpack Compose mirrors the iOS spaces and Tasks. A Glance Home Screen widget shows the same heatmap; pin it from a Task’s detail page.

### NFC flow

1. Create a Task
2. Edit it and write the tag (or copy the link)
3. Tap the tag later — the app opens and logs
4. Home shows a filled circle for today; the detail page shows the heatmap
5. Open a Task and add its heatmap widget to keep it on the Home Screen

Tags write `https://apprch.web.app/t/{id}` so a tap can open the app via Universal Links. Older `apprch://` tags still work.

### Data model

People see **Tasks** in the app. Firestore stores them in `tasks` (document IDs stay the same as the old `triggers` docs, so NFC and `apprch://open?id=` links keep working).

```
groups/{groupId}        name, solo, inviteCode?, memberUids[]
users/{uid}             displayName, photoBase64?, groupIds[], personalGroupId, activeGroupId
tasks/{taskId}          groupId, name, icon, notificationMessage, visualizationType, accentColorHex?, eventCount, lastLoggedAt, lastLoggedByUid
events/{eventId}        groupId, taskId, loggedByUid, timestamp
inviteCodes/{code}      groupId
```

Visualization types in v1: **Log** and **Counter**.

Existing data lives in `triggers` until you copy it. From `backend/functions` after `npm install`:

```bash
node ../scripts/migrate-triggers-to-tasks.mjs
```

Then deploy rules and indexes (`firebase deploy --only firestore`) so the apps can read `tasks`.

---

## Roadmap

Already built: Firebase backend, iOS tasks/spaces/heatmap/profile, Android redesign, NFC read/write on iOS, heatmap Home Screen widgets.

- [ ] Phase 0: Tidy up (push local work, 2-member free limit in joinGroup, Firebase budget alert, optional forgiving streak)
- [ ] Phase 1: Task templates and intervals (six templates, interval + tolerance with neutral due states, undo toast, duplicate protection)
- [ ] Phase 2: Visualization library (freshness meter, calendar heatmap, week strip, fill goal, who did it, status card; VoiceOver + Reduce Motion; default view per template; home cards)
- [ ] Phase 3: One-tap logging and widgets (iOS Log Task App Intent + App Shortcut, guided Instant mode setup per tag, Home/Lock Screen widgets with Done, Control Center control, Siri; Android direct tag open)
- [ ] Phase 4: Household and celebrations (who did it on cards and notifications, celebration chime synced to haptic with on/off, lighter Instant-mode confirmation)
- [ ] Phase 5: Apprch Plus (RevenueCat, $3.99/mo, $29.99/yr, paywall on 3rd member or 2nd household, 14-30 day trial)
- [ ] Phase 6: Beta (TestFlight, Google Play internal testing, onboarding, privacy label, screenshots, 5-person usability test)
- [ ] Phase 7: Launch (both stores, in-app feedback link, usage tracking)
- [ ] Phase 8: Figurines, only with traction (go signal, 5-10 clay prototypes, trademark/patent/labeling checks)

---

## Running locally

You’ll need Firebase config files (`GoogleService-Info.plist` and `google-services.json` are gitignored).

iOS: open `ios/Apprch.xcodeproj`, pick an iPhone simulator, press **⌘R**.

Mac: in the same Xcode project, pick **My Mac (Designed for iPad)** and press **⌘R**. That runs this same iOS app in a Mac window. NFC tags and Home Screen widgets stay on iPhone.

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup.

Changes go through a PR into `staging`. `@momolabs2026` reviews and merges in GitHub — agents and collaborators do not merge.

---

## License

MIT

## Apprch Plus (RevenueCat)

Everything is free except group size: Plus (entitlement `plus`) unlocks 3+ people per group and 2+ groups. What needs Plus is listed in one place, `PlusRules.plusFeatures` (iOS) / `PlusRules.plusFeatures` (Android).

- **Keys are never committed.** iOS: copy `ios/Apprch/Plus/RevenueCat.example.plist` to `RevenueCat.plist` (gitignored), fill in the public Apple SDK key, and add it to the Apprch target. Android: copy the lines from `android/local.properties.example` into `android/local.properties`. Without a key the apps run as free.
- **Products:** `apprch_plus_monthly` ($3.99), `apprch_plus_yearly` ($29.99), optional `apprch_plus_lifetime`, with a 14-day free trial set up as an intro offer in App Store Connect / Play Console. Put them in RevenueCat's current offering, attached to the `plus` entitlement.
- The Firebase uid is the RevenueCat app user id.
- **Paywall copy:** `ios/Apprch/Plus/PlusCopy.strings` and `android/app/src/main/res/values/plus_strings.xml`.
- **Server side:** the `revenuecatWebhook` function keeps `users/{uid}.plus` / `plusExpiresAt`, the `plus` custom claim and `plus` on the groups the user owns in sync. Set it up once:
  1. `cd backend && firebase functions:secrets:set REVENUECAT_WEBHOOK_SECRET` (paste a long random string; it's stored in Secret Manager, never in the repo).
  2. Deploy functions, then in RevenueCat → Integrations → Webhooks set the URL to `https://us-central1-<project-id>.cloudfunctions.net/revenuecatWebhook` and the Authorization header to the same string.
  3. Tests: `cd backend/functions && npm test`.
