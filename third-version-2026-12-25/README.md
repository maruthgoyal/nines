# Third version, 25 December 2026

Screens that commit e39bfea of `public-fixes` changed, all with made-up data and the scripted coach. Every name ends in `light` or `dark`.

- `large-phone/` and `small-phone/`: the app at the normal text size.
- `small-phone-largest-text/`: the same on the small phone with iOS's largest text. `today-*` is the retake the design review asked for.
- `lock-screen/`: Lock Screen (`lock-…`, large and small phone) and Dynamic Island (`island-…`, large phone only).
  - `lock-prep-long-small-*`: timers with long names on the small phone.
  - `closed-app-timer-alerts-small-light`: both kitchen timers reached zero while the app was closed. iOS takes a minute or so to turn the card over, so until then it says when they ended.
  - `closed-app-timer-turned-small-light`: the same card a minute later, turned over by itself.

`long-limits-*` and `long-old-*` use the longest words the app allows, on purpose.
A set waiting on the large phone's Lock Screen is missing here: the card didn't come up in this take. It did on the small phone.
