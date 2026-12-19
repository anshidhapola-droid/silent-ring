# Silent Ring — App Screen Design Options

> **Decision (2026-10-02): Option 2 "Calm Care" was chosen.**
> The final spec is in [design.md §5.9](design.md#59-visual-design-calm-care-chosen-2026-10-02). It deepens the alert gradient to `#D84315` ↔ `#BF360C` so the white text has enough contrast.
> The other options are kept below for reference.

Five complete visual directions for the four screens in [design.md §5.7](design.md): **Alert, Home, Onboarding, Settings**.

## Rules every option follows

These come from the requirements, so every option keeps them:
- Alert text uses `fontSize: 48` inside a `FittedBox`, so it fits at any system font size (NFR-10).
- The main button on the alert screen is full width and at least 72 dp tall (NFR-10).
- Any flashing changes at most **once per 500 ms** (1 flash/s). That's well under the 3 flashes/s seizure-safety limit (WCAG 2.3.1).
- Body text contrast is at least 7:1 (WCAG AAA). It stays readable with the brightness turned down.
- Every screen works in portrait, with one-handed reach.

---

## Option 1 — "Beacon" (maximum contrast)

**Idea:** a hazard-sign look that's impossible to miss. Yellow and black is the most visible colour pair, and the screen is mostly words.

| Token | Value |
|-------|-------|
| Primary | Signal yellow `#FFD600` |
| On-primary | Black `#000000`, about 15:1 contrast |
| Surface | White `#FFFFFF` |
| Accent / OK | Green `#1B5E20` |
| Font | Roboto Black (headings), Roboto Medium (body) |
| Alert motion | Background swaps between yellow-on-black and black-on-yellow every 500 ms |

**Alert**
```
┌──────────────────────────────┐
│██████████████████████████████│  ← black / yellow swap
│██                          ██│
│██      🔔  🔔  🔔          ██│
│██                          ██│
│██   SOMEONE IS AT          ██│
│██   THE DOOR               ██│  48, Black weight
│██                          ██│
│██   Rang at 10:15 AM       ██│  24
│██                          ██│
│██┌────────────────────────┐██│
│██│                        │██│
│██│     I'VE SEEN IT       │██│  96 dp tall, white button,
│██│                        │██│  black 32 text
│██└────────────────────────┘██│
│██████████████████████████████│
└──────────────────────────────┘
```

**Home**
```
┌──────────────────────────────┐
│ Silent Ring              ⚙   │
├──────────────────────────────┤
│ ┌──────────────────────────┐ │
│ │ ✔ READY                  │ │  green band, 28
│ │ Doorbell alerts are ON   │ │
│ └──────────────────────────┘ │
│                              │
│ LAST RING                    │
│ Today 10:15 AM               │  32 bold
│ Seen by Grandma ✔            │
│                              │
│ HISTORY ─────────────────────│
│ Today  10:15  ✔ Grandma      │  22, one per row,
│ Today  08:02  ✔ Ravi         │  64 dp rows
│ Yest.  17:40  ✖ Not seen     │  ← red text
│ Yest.  12:11  ✔ Grandma      │
└──────────────────────────────┘
```

**Onboarding:** three full-screen steps, one big question each. "What is your name?" (giant text field) → "How loud should alerts be?" (two huge yellow and white cards) → the checklist, as big rows with ✔ or a yellow "FIX" button.

**Settings:** a plain list of 64 dp rows with large labels. A yellow "SEND TEST ALERT" button at the top.

**Strengths:** the most visible option, works on any phone, easy to build.
**Watch out:** can feel harsh, and the yellow flash is very bright at night.

---

## Option 2 — "Calm Care" (friendly Material 3)

**Idea:** warm and reassuring rather than alarming. Soft colours and a pulsing ring animation instead of hard flashing. It looks like a modern, polished app.

| Token | Value |
|-------|-------|
| Primary | Deep blue `#0D47A1` |
| On-primary | White, about 9:1 contrast |
| Surface | Warm white `#FFF8F0` |
| Alert background | Coral `#FF7043` → deep orange `#D84315` gradient |
| OK | Teal `#00695C` |
| Font | Nunito (rounded, friendly), ExtraBold for headings |
| Alert motion | Concentric rings ripple out from a bell icon (scaling animation). The background *breathes* between the two oranges every 1 s. |

**Alert**
```
┌──────────────────────────────┐
│░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░│  ← orange gradient, breathing
│░░░░░    (  (  🔔  )  )  ░░░░░│  ← ripple rings
│░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░│
│░░  Someone is at             │
│░░  the door                  │  48, white, ExtraBold
│░░                            │
│░░  10:15 AM · just now       │  22, white 80%
│░░                            │
│░░ ╭────────────────────────╮ │
│░░ │  ✓  I've seen it       │ │  rounded 32 dp corners,
│░░ ╰────────────────────────╯ │  white button, blue text
│░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░│
└──────────────────────────────┘
```

**Home**
```
┌──────────────────────────────┐
│ Good morning, Grandma  ☀  ⚙ │
│                              │
│ ╭──────────────────────────╮ │
│ │  🛡  All set              │ │  teal card, rounded
│ │  You'll be alerted when  │ │
│ │  the doorbell rings.     │ │
│ ╰──────────────────────────╯ │
│                              │
│ Recent visitors              │
│ ╭──────────────────────────╮ │
│ │ 🔔 10:15 AM     ✓ Grandma │ │  card per ring
│ ╰──────────────────────────╯ │
│ ╭──────────────────────────╮ │
│ │ 🔔 8:02 AM      ✓ Ravi    │ │
│ ╰──────────────────────────╯ │
│ ╭──────────────────────────╮ │
│ │ 🔔 Yesterday 5:40 PM  ·  │ │
│ │    Not seen               │ │
│ ╰──────────────────────────╯ │
└──────────────────────────────┘
```

**Onboarding:** illustrated welcome card → name → mode, with friendly illustrations ("Loud alarm" shows a phone shaking, "Gentle" shows a small bell) → the checklist as a progress ring ("3 of 5 done").

**Settings:** grouped Material 3 cards: "You", "Alerts", "Phone setup", "About".

**Strengths:** pleasant to live with, looks modern, and family members will like it.
**Watch out:** less stark than Option 1. Coral with white text needs the deep-orange end of the gradient to keep about 4.5:1 contrast, so keep text bold and large.

---

## Option 3 — "Picture Talk" (icon-first, almost no reading)

**Idea:** understandable without reading, for low vision, low literacy or cognitive decline. One giant picture explains each state. Colour means the same thing everywhere: **orange = someone is at the door, green = seen / all good, grey = waiting**.

| Token | Value |
|-------|-------|
| Ringing | Orange `#E65100` |
| Seen / OK | Green `#2E7D32` |
| Idle | Grey `#455A64` |
| Text | White on colour, about 5–7:1 contrast |
| Font | Atkinson Hyperlegible, designed for low vision |
| Imagery | Large flat illustrations: a door with a person, a bell, a thumbs-up |
| Alert motion | The door illustration "knocks" (shakes) every 1 s, and the screen edges pulse |

**Alert**
```
┌──────────────────────────────┐
│▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓│  orange
│▓▓      ┌──────────┐      ▓▓▓▓│
│▓▓      │  🚪 🧍    │  ← big  ▓▓│  door + person
│▓▓      │          │  illus. ▓│  (about 40% of screen)
│▓▓      └──────────┘      ▓▓▓▓│
│▓▓                        ▓▓▓▓│
│▓▓     DOOR!              ▓▓▓▓│  one word, 72
│▓▓                        ▓▓▓▓│
│▓▓┌────────────────────────┐▓▓│
│▓▓│        👍   OK          │▓▓│  green button,
│▓▓└────────────────────────┘▓▓│  icon + 1 word
│▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓│
└──────────────────────────────┘
```

**Home (elder view)**
```
┌──────────────────────────────┐
│                          ⚙   │
│                              │
│         ┌──────────┐         │
│         │   🔔 ✔    │         │  giant green tick
│         └──────────┘         │  = system working
│                              │
│      Bell is working         │  28
│                              │
│ ─────────────────────────────│
│   🚪 10:15   👍               │  icon rows,
│   🚪 08:02   👍               │  👍 = seen
│   🚪 Yest.   ❔               │  ❔ = not seen
└──────────────────────────────┘
```

**Onboarding:** a family member does the setup. Each step has a picture and a single choice: "Who uses this phone?" (photo avatar plus name) → "Loud or quiet?" (a 📢 card and a 🔔 card) → the checklist, with a ✔/✖ picture per item.

**Settings:** hidden behind a long-press on ⚙ (hold for 2 s), so the elder can't change anything by accident.

**Strengths:** the most accessible option, and works well for dementia or very low vision.
**Watch out:** more illustration work up front. Family members may want more detail, which they get from a "detailed list" toggle in settings.

---

## Option 4 — "Night Watch" (dark / OLED)

**Idea:** dark by default, so the screen isn't blinding at night and the battery lasts longer on an AMOLED Samsung screen. The alert uses a **white strobe**, which is very bright against black and wakes someone up even when the phone is face-up on a bedside table.

| Token | Value |
|-------|-------|
| Background | True black `#000000` |
| Surface | `#121212` / `#1E1E1E` |
| Primary | Amber `#FFB300`, about 11:1 on black |
| Alert strobe | White `#FFFFFF` ↔ black, every 500 ms |
| OK | Green `#69F0AE` |
| Danger / not seen | `#FF5252` |
| Font | Roboto, with large medium-weight text (thin text blurs on dark backgrounds) |
| Alert motion | A full-screen white strobe, and the camera **flashlight blinks** at the same time (optional, `torch_light` package) |

**Alert**
```
┌──────────────────────────────┐
│                              │  ← whole screen strobes
│          🔔                   │    white ↔ black
│                              │
│   SOMEONE IS                 │  48, inverts with
│   AT THE DOOR                │  background
│                              │
│   10:15 PM                   │
│                              │
│ ┌──────────────────────────┐ │
│ │ ▶▶▶  I'VE SEEN IT        │ │  amber button,
│ └──────────────────────────┘ │  black text
│                              │
│   💡 Flashlight blinking      │  14, info
└──────────────────────────────┘
```

**Home**
```
┌──────────────────────────────┐
│ ● Silent Ring           ⚙    │  black
│                              │
│  ┌────────────────────────┐  │
│  │ ● LISTENING            │  │  green dot pulses
│  │   Last check: now      │  │  slowly (heartbeat)
│  └────────────────────────┘  │
│                              │
│  10:15 PM  ─────  ✔ Grandma  │  amber times,
│  08:02 PM  ─────  ✔ Ravi     │  dark rows
│  Yest 5:40 ─────  ✖ missed   │  red
│                              │
│  [ Night mode: flashlight ✔ ]│
└──────────────────────────────┘
```

**Onboarding:** dark cards with amber highlights. An extra step: "Use the flashlight as an alert light?" Yes / No.

**Settings:** adds **Flashlight blink** on/off and **Strobe brightness** (normal / max, which forces max screen brightness during an alert).

**Strengths:** best at night, easy on the eyes, flashlight backup, good battery life.
**Watch out:** the white strobe is intense, so offer a "soft" level. Dark UIs can be harder to read for some older users, so add a "light theme" toggle.

---

## Option 5 — "Family Hub" (shared household dashboard)

**Idea:** the elder gets a simple, strong alert, and the home screen is a shared **household view**: who is registered, who saw each ring, and how quickly. Family members away from home always know whether the elder answered the door.

| Token | Value |
|-------|-------|
| Primary | Indigo `#283593` |
| Alert background | Red `#C62828`, white text about 5.6:1 |
| Seen | Green `#2E7D32` |
| Pending | Amber `#F9A825` |
| Avatars | One colour per registered phone |
| Font | Inter / Roboto |
| Alert motion | Red ↔ dark red pulse every 500 ms. Phones that have seen the ring light up as avatars at the bottom. |

**Alert (elder's phone, full alarm)**
```
┌──────────────────────────────┐
│██████████████████████████████│  red pulse
│██                          ██│
│██   🔔 SOMEONE IS          ██│
│██      AT THE DOOR         ██│  48
│██                          ██│
│██   10:15 AM               ██│
│██                          ██│
│██┌────────────────────────┐██│
│██│      I'VE SEEN IT      │██│  white, 96 dp
│██└────────────────────────┘██│
│██                          ██│
│██  Also alerted:           ██│  18
│██  (R) Ravi  (P) Priya     ██│  avatars, grey → green
│██████████████████████████████│  when they see it
└──────────────────────────────┘
```

**Alert (family phone, normal mode): the notification card when expanded**
```
┌──────────────────────────────┐
│ 🔔 Silent Ring · now         │
│ Doorbell rang at 10:15 AM    │
│ ⏳ Waiting for Grandma…       │  → updates to
│                              │    "✔ Seen by Grandma (6 s)"
│ [ I'VE SEEN IT ]  [ OPEN ]   │
└──────────────────────────────┘
```

**Home**
```
┌──────────────────────────────┐
│ Our Home                 ⚙   │
│                              │
│ Household (3 phones)         │
│  (G)Grandma  (R)Ravi (P)Priya│  avatar row, alarm icon
│   📢          🔔       🔔     │  on full-alarm phones
│                              │
│ Today                        │
│ ┌──────────────────────────┐ │
│ │ 10:15 AM                 │ │
│ │ ✔ Seen by Grandma · 6 s  │ │  response time
│ └──────────────────────────┘ │
│ ┌──────────────────────────┐ │
│ │ 08:02 AM                 │ │
│ │ ✔ Seen by Ravi · 12 s    │ │
│ └──────────────────────────┘ │
│ Yesterday                    │
│ ┌──────────────────────────┐ │
│ │ 5:40 PM  ⚠ Not seen       │ │  amber
│ └──────────────────────────┘ │
│                              │
│ This week: 9 rings · 8 seen  │  summary
└──────────────────────────────┘
```

**Onboarding:** name plus avatar colour → role card ("I'm the person who can't hear the bell" sets Full alarm; "I'm family" sets Normal) → the checklist.

**Settings:** You (name, avatar, mode), Household (list of registered phones and when each was last seen), Test alert, Unregister.

**Strengths:** gives family peace of mind, shows response times, and makes good use of the acknowledge and history features.
**Watch out:** the home screen is denser. Showing the household list needs a new endpoint, `GET /devices`, which returns names and modes only, never tokens. There's a small design change.

---

## Comparison

| | 1 Beacon | 2 Calm Care | 3 Picture Talk | 4 Night Watch | 5 Family Hub |
|---|---|---|---|---|---|
| Hard to miss | ★★★★★ | ★★★☆☆ | ★★★★☆ | ★★★★★ (night) | ★★★★☆ |
| Easy for the elder | ★★★★☆ | ★★★★☆ | ★★★★★ | ★★★☆☆ | ★★★★☆ |
| Useful for family | ★★☆☆☆ | ★★★☆☆ | ★★☆☆☆ | ★★★☆☆ | ★★★★★ |
| Night comfort | ★★☆☆☆ | ★★★☆☆ | ★★★☆☆ | ★★★★★ | ★★★☆☆ |
| Build effort | Low | Medium | High (artwork) | Medium (+torch) | Medium (+1 API) |
| Backend change | None | None | None | None | `GET /devices` |

## Recommendation

Combine options instead of picking just one:
- the **Beacon** alert screen (Option 1), the most visible
- the **flashlight blink** from Night Watch (Option 4)
- the **Family Hub** home and history (Option 5)

Add a light/dark theme toggle as well. The elder gets the most visible alert, and the family gets the shared "who saw it" view.
