---
name: Unify Phase Branding
overview: Unify Phase 1 Setup with Phase 2’s light paper product UI so Auth → Setup → Home feel like one brand. Keep Splash as the only full-blue immersion moment; restyle Setup onto soft paper and share one component kit across Setup and Home.
todos:
  - id: restyle-setup
    content: "Restyle Setup Choose / Create group / Join onto #F4F6F9 with white cards, gold CTAs, dark type, soft blue washes; keep Lotties"
    status: completed
  - id: lock-kit
    content: "Normalize shared kit: CTA radii/heights, ghost button, card stroke/radius across Setup + Home/Task/Group"
    status: completed
  - id: phase2-accents
    content: Add soft blue brand washes to Home empty states; verify Widgets/toggle/CTAs match kit
    status: completed
  - id: qa-side-by-side
    content: Screenshot Splash vs Setup vs Home; confirm only Splash is full blue and Setup/Home feel like one product
    status: completed
isProject: false
---

# Unify Phase 1 + Phase 2 branding

## What’s mismatched today

| | Phase 1 (Splash / Setup) | Phase 2 (Home / Task / Group) |
|---|---|---|
| Ground | Blue gradient immersion | Soft paper `#F4F6F9` |
| Type | White on blue | Near-black on paper |
| Surfaces | Frosted white glass | White cards + gray borders |
| Brand heat | Strong (blue + gold + Lottie) | Weak (utility iOS light) |
| Shared | Gold primary CTA only | Gold primary CTA only |

Auth is already light — so the path Splash (blue) → Auth (light) → Setup (blue) → Home (light) flips twice. That’s the brand break.

## Recommended brand arc

```mermaid
flowchart LR
  Splash["Splash: full blue"] --> Auth["Auth: light paper"]
  Auth --> Setup["Setup: light paper + brand accents"]
  Setup --> Home["Home: same paper + same kit"]
```

- **Splash stays blue** — one cinematic brand beat (logo, gradient, gold CTA).
- **Setup moves to light paper** — same ground as Home; keep Lottie / illustrations, soft blue washes (not full-bleed blue), gold primary CTAs.
- **Home / Task / Group keep paper** — pull in Setup’s component recipes so they feel related, not “generic light app.”

## Shared UI kit (apply to Setup + Phase 2)

1. **Ground:** `#F4F6F9` paper everywhere after Splash.
2. **Primary CTA:** gold `#FBF3A4` pill, dark label (already shared — lock radii / height).
3. **Secondary CTA:** white fill + Primary `#3C74DC` stroke + blue label (ghost).
4. **Cards / choice tiles:** white fill, 1px `#E0E0E0`, large radius (~20–24), optional soft shadow — replace frosted glass on Setup.
5. **Type:** dark `#1A1A1A` titles, `#757575` body; blue only for links / selected chips.
6. **Brand accent (not immersion):** faint blue orb / wash behind Setup illustrations and Home empty states — same language as Splash without painting the whole screen.
7. **Chrome:** same avatar, plus button, status bar treatment on Home; Setup back/close matches Task chrome.

## Figma work (Apprch Public Brainstorm)

Restyle these Setup frames onto paper + shared kit:
- `Setup / Choose` (`2255:508`)
- `Setup / Create group` (`2255:526`)
- `Setup / Join with code` (`2255:543`)

Then light Phase 2 polish so the kit matches (not a second redesign):
- Align button radii / heights with Setup
- Soft blue wash on empty Solo / Groups states
- Confirm Widgets cards, Solo|Groups toggle, and Task CTAs use the same stroke / gold / blue link rules

Leave Splash (`2251:4349`) on the blue gradient.

## Out of scope

- iOS code changes (`HomeView.swift`, etc.)
- Token file commit/push unless you ask after Figma looks right

## Success check

Side-by-side: Setup Choose next to Home Solo Empty should share paper, gold CTA, card recipe, and type — only density / content differ. Splash remains the odd-one-out on purpose.