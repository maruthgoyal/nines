# Pictures for the design review

Branch `review-fixes`, shot at 42056c9 plus the small fixes listed below. Made-up data. Simulators only, iOS 27.3: iPhone 18 Pro Max (`promax`) and iPhone SE (`se`).

Names are `screen-device-light` or `-dark`. `-largest` is the largest text iOS has. A number at the end of a screen's name is the next page down.

## Batch 1, `1-screens`: every screen on the Pro Max, light and dark
- **Today**: `today-due`, `-partly`, `-done`, `-missed`, `-cooked` (the whole day given up), `-rest`, `-rest-coach-text`, `-rest-new`, `-promise-menu`, `-workout-running`, `-meal` and its other states, `-food`, `-practice-card`. Every one but the plain rest day has the coach's text under the day.
- **Starting out**: `welcome-1` to `3`, `interview`, `plan-reveal`, `cloth-picker`, `practice-1` to `6`, `first-day`.
- **Chat**: `chat-new`, `chat`, `chat-thinking` (the coach at work), `chat-plan-card`, `chat-meal-card`, `chat-meals-accepted`, `chat-exercise-card`, `chat-attachments`, `chat-bad-day`, `chat-error-offline`, `chat-error-no-credit`.
- **Plan**: `plan`, `plan-weekly`, `plan-changed-day`, `plan-rest-tomorrow`, `plan-with-meals`, `plan-road-…`, `day-…`, `workout-page`, `promise-page`, `food-page`, `road-marathon`, `-tri`, `-rehab`, `-between`.
- **Quilt**: `quilt-new` (first day), `quilt-new-rest` (nothing has come due yet), `quilt-ten-days`, `quilt`, `quilt-day-open`, `quilt-workout`. `quilt-promise` is the chat that opens from the weak-spot card.
- **Food**: `add-food`, `meals`, `meals-look-first`, `meals-swap`, `meals-something-else`, `recipe`, `prep`, `prep-steps` (the menu), `prep-timer`, `prep-timer-done`, `groceries`.
- **Workout**: `workout-set`, `-set-plates`, `-hold-ready`, `-hold`, `-rest`, `-rest-plates`, `-distance`, `-count-up`, `-how-far`, `-timed-ride`, `-repeats…`, `-versions…`, `-question-scale`, `-question-words`, `-list`, `-menu`, `-chat`, `-end…`, `-summary…`.
- **Exercise pages**: `exercise-page`, `animation-making…`, `animation-made…`, `animation-failed…`, `form-check`, `form-check-result`.
- **Settings**: `settings` (own key), `settings-demo`, `settings-cloth`, `settings-key-change`, `settings-mac-connected`, `settings-mac-change`, `settings-erase`.
- **Hands-free**: `handsfree-set-…`, `handsfree-prep-…`, `handsfree-today`. Leaving the workout pauses hands-free, so Today shows only the workout's bar.

## Batch 2, `2-outside`: Lock Screen and Dynamic Island (pushed)
`lock-…`, `island-…` and `island-…-open` for a set, a hold, a rest, a run, a repeat, prep, and a prep timer that's done. Lock Screen pictures are of the pulled-down Lock Screen. The "Rest's up" alert under the card is left over from an earlier test, not part of these screens. The blank icon on the Home Screen is the test runner.

## Batch 3, `3-small-and-large`: the small phone, largest text, long texts (pushed)
Main screens on the SE at normal and largest text. `long-limits` is every coach text at its longest allowed. `long-old` is text saved before there were limits. `workout-repeats-scrolled` and `workout-versions-scrolled` show Coach and the headphones at the largest text.

## Batch 4, `4-exercises`: every exercise at both ends of its movement (pushed)
One strip each: both ends in the app's own view, then both turned. All 76 built in, and 10 in the coach's format from the test data, named `made-`. Drawn at 1000 px a frame by the app's own figure code on the Mac, not photographed from the app. In exercises that change sides, the two ends are the two sides. Drawn from commit 55813c6. Five recordings from the app, ten seconds each: `recording-goblet-squat`, `-bench-press`, `-running`, `-band-pull-apart` and `-sit-to-stand`.

## The older faults, looked at again
1. Days on Plan at the largest text: about 20 pt between them, and each cloth as tall as its row. `plan-3-se-light-largest`.
2. New chat with the keyboard up on the SE: no sliver of a suggestion. `chat-new-keyboard-se-light` and `-largest`.
3. Meals before accepting: the list fades above "Use it". `meals-look-first-promax-light`.
4. "In today's prep" under another day. `meals-look-first-promax-light`.
5. No break between a number and its unit: held everywhere. "3 promises" on Plan is fixed, and the `-largest` Plan pictures were retaken from commit 55813c6.
6. Settings button beside "Coach" at the largest text. `chat-se-light-largest`.
7. "Food" and "Meals" share a baseline. `today-food-se-light-largest`.
8. Titles from old notes have no full stop. `long-old-…`.

## Fixed along the way
- Workouts in the sample data took "60s". They now take 34 to 46 minutes.
- The "Target 90%" label sat on the chart's line. It's now in the line under the number.
- "Set 1 of 3." had a full stop when nothing followed it.
- At the largest text, Plan broke "3 promises" after the number and split "Wednesday".
- Shoulders now rise when the arms go overhead. 22 exercises were redrawn.

## Couldn't be captured
- The app has no Home Screen widgets, only the two Live Activities in batch 2.
- The simulator has no camera, so taking a photo or filming a set isn't shown. The form check uses a made-up film, with the joints found on the Mac.
- The system's own sheets for Health, Calendar, photos and sharing aren't included.
- `-rest-new` keeps results and workouts from the sample data, which a new person wouldn't have.
