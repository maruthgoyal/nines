# Early notes on build 1 (2026-12-24)

From the pictures in `build-screenshots/2026-12-24-build-1/`. Contact sheets of about two thirds of them were viewed, with a few enlarged. This is not the full design review.

## Your three questions

1. **Largest text during a set.** Reps, weight, Missed and Done must all be on screen without scrolling. Give way in this order, stopping as soon as it fits:
   1. The figure goes when plates are shown. The two corner buttons then sit on the plate band. Without plates, the figure shrinks to 120 pt.
   2. The cue ("Hips back, not down.") and "Last time" move below the buttons and scroll. "Set 1 of 3" stays.
   3. The exercise name shrinks to fit one line, no smaller than 28 pt, then wraps.
   4. The bar drawing goes. The words "15 each side" always stay.
   Tapping the exercise name still opens the animation, so nothing is lost.
2. **Figure between the corner buttons on the SE.** Fine. Keep at least 12 pt clear of both buttons through the whole movement, not only in the first frame.
3. **Half height while an animation is being made.** Fine. Better than the 420 pt in the spec.

## Fix now

1. **Stray pale line, also on a built-in exercise.** `exercise-3d` (back squat) shows a pale straight line from above the head down to the knee, which matches no part of the body. It looks like the fault you know from the leg extension, so check every exercise that draws a trace.
2. **Bear hold is the wrong shape.** The elbows are clearly bent and the knees look like they rest on the mat, while the steps say to lift them. Arms should be straight with hands under shoulders, and the knees visibly off the mat. If this frame is a moment of getting into position, send the held position.
3. **Hollow hold is the wrong shape.** The steps say to press the lower back into the floor, but there is a gap under it, and the body balances on the hips. The lower back should touch the mat, with shoulders and legs only just off it.
4. **No Start at the largest text on Today.** The workout row shows only "Can't" (`today-open-se-light-largest`). Put Start first and "Can't" after it.
5. **"Making the animation" looks like a button.** It is a white capsule, the same as "No animation yet. Try again", which is a button. Make the first one ink with white text, as in the spec, and keep white for the one that can be tapped.

2 and 3 came from the test examples, so the coach may make the same mistakes. Worth a check that hands, knees or back touch the floor when the steps say so.

## Smaller

- The text above "Check my form" is sliced through mid-letter (`exercise-3d`, `made-*`). Fade it out over 24 pt, as Today does above the tab bar.
- On the SE, "Drag to turn, pinch to zoom" runs over the foot in the back squat. Move the figure up or hide the hint after the first drag.
- On Today on the SE, the figure's head almost touches "Can't". Move the figure 12 pt left.
- Largest text with a workout running: the three dots sit left of the text column, and the bar at the bottom cuts the name to "Cat-...". Line the dots up with the text, and put "0 of 18" under the name.
- The check mark on the Lock Screen's Done is thinner than the one in the app.

## Matches the design

Plates in light and dark, "Can't" and Undo, "Today's cooked" and "Rest is cooked", all five walkthrough steps, rest, hold, chat, and the top of Settings.
