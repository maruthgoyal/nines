# Full design review, batches 2 and 3: Lock Screen, Dynamic Island, smallest phone, largest text, long texts (2026-12-25)

All 42 pictures in `2-outside` and all 222 in `3-small-and-large` looked at, light and dark. Shot before any batch 1 fix, so nothing from batch 1 is repeated.

**What holds:** the Lock Screen and island look like the app. On the SE at normal size every main screen fits. The coach's longest texts wrap without cutting. The day page and "Start workout" at the largest text are right, and Coach and the headphones can be reached by scrolling.

## Fix first
1. **Buttons cut the controls at the largest text** (`long-limits-set`, `-distance`, `-versions`, `workout-how-far`). Missed and Done lie straight on top of the plus and minus, the target and "Red band", with no edge. Two parts. Give way as the spec says: figure to 120 pt, then gone, then the cue goes below the buttons, then the name to one line, until the numbers and their plus and minus are whole. When it still doesn't fit, the button row stands on solid canvas with a 12 pt fade above it.
2. **The swatch column eats the words at the largest text** (`long-limits-food-3`, `long-limits-meals`, `meals-suggested`, `today`, `today-2`). It takes about 50 pt off every line, and "evenings" breaks into "evenin / gs". Do what the day page does: swatch above the title, words at full card width. Every list with swatches. No word may ever break without a hyphen.
3. **Meals at the largest text opens on Wednesday when today is Friday** (`long-limits-meals`). Open at today, with the earlier days above it.
4. **The prep timer in the island belongs to nothing** (`island-prep`, `-open`). It says "Fill 4 oat jars" and 9:23, but 9:23 is the chicken's. Open: put "Chicken, oven" in small text beside or under the time. Compact is fine. The time also stops 12 pt short of the right edge in both sizes: align it right.
5. **Old rest alerts stay on the Lock Screen** (every `lock-` picture: "Rest's up", 2 h ago). Take the alert away when the next set starts, when rest is skipped and when the workout ends. Same for a finished prep timer once it's answered.

## Then
6. **"Rest" doesn't say what's next** (`lock-rest`, `island-rest-open`, `long-limits-rest`: "Next: set 1, 40 s"). Name the exercise: "Next: Goblet squat, 8 × 20 kg". The set number can go.
7. **The rest alert repeats itself**: "800 m repeats, 800 m, 3:28, 4:20 /km" becomes "800 m repeats, 4:20 /km". If the amount is in the name, leave it out.
8. **Open island with a set** has an empty right corner. Put "8 × 20 kg" there at the size of the time, and "Set 2 of 3" under it.
9. **"Set 1 of 1, hold"** becomes "Hold for 40 s", on the Lock Screen and in the island.
10. **"Cat-cow" is smaller than every other name** in the open island. One size, 17 pt.
11. **A run is an empty green square** on the Lock Screen and in the island. Silhouette, as on every one-piece block. In the compact island too.
12. **Recipe at the largest text**: two pinned buttons take 40% of the screen. Pin only the main one, on one line. "Cook again" goes at the end of the page.
13. **"Ate Saturday's" on a Friday** offers to tick off tomorrow's breakfast. Once today's is eaten, the main button is "Cook again" and there's no blue one.
14. **Chat is cut hard under the title** (`chat` at largest, `meals-suggested`). Same 12 pt fade as under the status bar. The message box needs it above too (`chat-new` at largest, "I'm wiped out").
15. **Bubbles are narrow at the largest text** (`chat`): one or two words a line. Let them run to the right margin, with the coach's block above the bubble instead of beside it.
16. **"Step 7 of 12" breaks into three lines** at the largest text. "7 of 12" on one line, 28 pt at most.
17. **Plan rows touch** when a row has four lines (`long-limits-plan-road`: "told me that even" sits on the next title). At least 12 pt between rows, and the day's cloth grows with its row.
18. **Figure stands on the title** in Today with a two-line name (`long-limits-today`). Keep 8 pt under the feet by making the figure smaller.
19. **A long food note is 20 lines or more** (`long-old-food-1`). Four lines, then "Read all of it", as everywhere else. Underline "Read all of it" like "Already did it", so it looks pressable.
20. **"Open, Ten minutes, phone away"** (`today-2` at largest): small letter after the comma, "Open, ten minutes, phone away".
21. **A full stop before the added line**: "whatever t It's ready when the middle reads 165°F." In prep there are two spaces instead. If the coach's text doesn't end in a full stop, add one.
22. **Numbers that start a line sit a little to the right** at the largest text ("130 g", "1 missed"). Same-width digits only where a number changes in place, such as timers.
23. **On and off look nearly the same in dark** (settings). My earlier color was too close. On: track in the text color with an ink knob. Off: as it is now.
24. "Full body / A" leaves the A alone on a line in Plan at largest. Join the last two words when the last is a single letter.

## Pictures to take again
- `long-limits-today` and `long-limits-today-meal` at largest, light, show the welcome page, so Today at its longest and largest hasn't been seen. The welcome page itself doesn't grow with the text setting there. If that was really at the largest size, it's a fault: title and words must grow and the page scroll.
- `meals-suggested-recipes-se` at normal size is the chat card again, not the list.
- Lock Screen on the SE: prep with two timers with long names, and a timer that reached zero with the app closed. Both were faults before.
