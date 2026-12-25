# Recheck of the 19 design points

Branch `training` at c1e26ba. Made-up data, simulators only.

- `before-after/`: one picture per point, numbered like the review. Before is 0b3ba3e or c6f1e65, from `training-screens`. A picture whose name starts with `after` and has no `before` beside it is a screen that didn't exist.
- `animations/`: `loop-*` is eight evenly spaced frames of one loop, for the five sports and for every band exercise, plus the chair one. `side` is how the set screen shows them, `around` the 3D viewer. `view-*` is the viewer in the app.
- `screens/`: SE and Pro Max, light at normal and largest text, dark at largest text. `version-chair` is "With a chair" chosen, `felt-answered` an answered question, `end-se-light-largest` and `end-run-se-light-largest` the end with and without a question.
- `lock-and-island/`: Lock Screen and Dynamic Island on a Pro Max. The old "Rest's up" alert under the card is left from an earlier test.

The Pro Max pictures of the screens and the viewer were taken one commit earlier, at 2d8ab57. Only the thickness of bands held in the hands changed after that, and none of them show one. "Largest" is the largest text iOS has. A workout stops growing at accessibility 3, as before.

Not here: 6 is shown on the workout screens only, though every pinned button now uses the same fade. Dark at normal text, landscape, and anything from a real iPhone.
