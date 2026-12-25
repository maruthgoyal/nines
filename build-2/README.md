# Feature build 2

The app is commit `be23e37` on iOS 27.3 simulators. All data is made up.

Names are `screen-state-phone-mode.png`. `se` is the iPhone SE (the smallest supported), `promax` is the iPhone 18 Pro Max. `largest` is the largest text size, on the SE only.

New:

- `voice-speaking`, `voice-listening`, `voice-unsure`, `voice-logged`, `voice-no-mic`: hands-free, with a scripted stand-in for the microphone
- `lock-mic`: the Lock Screen while the microphone is on
- `sounds-settings`: the Hands-free part of Settings, `plates-settings`: Bar and plates

Taken again after the notes on build 1:

- `exercise-3d`: no pale lines, the hint clear of the foot, and text that fades out above "Check my form"
- `made-bear-hold`, `made-hollow-hold`: corrected poses, in the held position. `made-leg-extension-machine`: no stray line
- `making-set`, `making-steps`, `failed-set`: a dark label for "Making the animation", a white one that can be tapped for "Try again"
- `today-open`, `today-workout-running`, `set-*`, `rest-plates`, `hold` at the largest text, and the figure on Today further left
- `lock-card-rest`: three seconds after the tap. The same test checks that the old words are gone

`made-*` animations come from the test examples, not from the live coach.

Not here: the Dynamic Island, recordings, and every built-in exercise at start, middle and end. Those come with the design review set.
