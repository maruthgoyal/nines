# Feature build 3

The app is commit `1fedcb2` on iOS 27.3 simulators. All data is made up, and the coach is scripted.

Names are `screen-state-phone-mode.png`. `se` is the iPhone SE (the smallest supported), `promax` is the iPhone 18 Pro Max. `xxxl` is the largest text size.

Meals, in the order you'd meet them:

- `meals-ask`, `meals-plan-card`, `meals-look`: asking in the chat, the card, looking before using it
- `meals-week`, `meals-screen`: the week, new and half way through
- `today-meal`, `today-meal-logged`, `today-something-else`: the next meal on Today
- `meals-frozen`, `meals-missed`: still frozen the evening before, and a prep day that didn't happen
- `recipe`, `recipe-more`, `swap`: a recipe, one portion more, and having something else
- `groceries`, `groceries-ticked`, `groceries-after`, `groceries-end`
- `prep`, `prep-more`, `prep-timer`, `prep-ringing`: cooking a step at a time
- `prep-voice-speaking`, `prep-voice-listening`: hands-free cooking
- `lock-prep`, `lock-prep-ringing`: the Lock Screen card. `lock-prep-alerts`: two timers that rang with the app closed

The figure:

- `figure-1` to `figure-5`: every built-in exercise at four moments, drawn on the Mac by the app's own code
- `exercise-*`: in the app, from the default camera

Not here: the Dynamic Island, recordings, and full-resolution pictures of every exercise. Those come with the design review set.
