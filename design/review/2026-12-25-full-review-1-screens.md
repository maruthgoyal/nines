# Full design review, batch 1: every screen, Pro Max, light and dark (2026-12-25)

All 320 pictures in `1-screens` looked at. The app holds together: colour, type, cloth, stitches, the rest day, the new and ten-day quilts, Plan, day pages, meals, Road and hands-free all match the design in both modes. What follows is what still pulls it apart, most important first. Already with the app thread and not repeated: Full body A every day, "oats keeps", the glass menus and question boxes, "60s" workouts, the Target 90% label, "Set 1 of 3." with nothing after it.

## Fix first
1. **The figure tears at the shoulders in the band squat** (`workout-versions` light, bottom of the squat). Seen from the front there are two jagged flaps beside the neck, and the upper arms are cut off from the shoulders. The standing end (dark) is whole. Find the cause in the figure rather than in this one exercise, then look at every exercise seen from the front with the torso leaning.
2. **Clock over content.** Scrolled pages show cloth and blurred headings behind the clock, so neither can be read (`day-workout-2`, `recipe-2`, `groceries-2`, `plan-2`, `quilt-4`, `today-meal-eaten`). On every scrolling page: solid canvas from the top of the screen to the bottom of the status bar, then a 12 pt fade to clear. No blur. Pages whose top is a full-bleed cloth that doesn't scroll (workout, prep) stay as they are.
3. **Two sets of page controls.** Interview, welcome 2 and 3, a finished workout and the exercise list still have the round glass button, and the interview, the workout chat and the exercise list have a small centered system title. Use the plain chevron, bin and X from the other pages, 44 pt touch area, and Gabarito titles aligned left.
4. **Holding a piece moves its words.** In `today-promise-menu` "Walk after lunch" jumps about 17 pt to the right and the menu covers Full body A instead of sitting by the piece. The piece stays exactly where it is, the menu opens beside or above it, and the other pieces dim.
5. **The practice run's quilt shows a different day.** The person has just marked train, protein and bed as missed, and the next step shows train and bed as kept (`practice-4`, `practice-5`). Sew in the day they made. Its squares are also tall with double stitch lines: use the same square grid with single stitch lines as the new person's quilt.

## Then
6. **The top bar jumps between workout screens.** The chevron sits at three heights (set, timer, prep), and the small block is 7 pt from the edge except on `workout-how-far`. One position everywhere: chevron and small block centered on one line, both on the 20 pt margin.
7. **The big time moves when paused** (`workout-count-up`, `-paused`). Keep the height of the "zone 2" row when it says "Paused".
8. **Pause has a dashed edge**, and dashed means missed or given up. Give pause and play a solid 2 pt white edge. "Try again" on a failed animation: solid raised fill. "Erase everything": raised fill with crimson text.
9. **A finished run is an empty green square** (`workout-end-run`, `workout-summary-run`). When a block has one piece, put that exercise's silhouette on it as Today does for a kept workout: white 92%, centered, 45% of the block's height.
10. **The summary block runs under the clock** (`workout-summary`), which is unreadable whenever the outer strip is light. Start the block below the status bar and take the height out of the gap above "That's a block."
11. **The rest screen with a question has a tiny block** (`workout-question-scale`, `-words`) and empty space above and below it. Use the rule from the end of a workout: it takes the height left, 76 to 240 pt.
12. **The workout page is the one plain page** (`workout-page`). Give each exercise its 28 pt swatch in the cloth it has in the workout, as the exercise list does, and replace the globe with the chevron used on every other row. Put the workout's block, 96 pt, open tints, to the right of the title.
13. **Buttons that can't be pressed yet** are grey on grey (`welcome-3`, `settings-4`, `settings-key-change`). Fill raised, text inkSoft, full opacity.
14. **Side margins.** Welcome, the plan reveal and the interview sit further in than the rest, and chat rows and a finished workout's cards further out. 20 pt everywhere.
15. **A finished workout's block** (`quilt-workout`) is small with a blank half beside it. Make it 240 pt.

## Words and numbers
16. Hours read badly: "2 h 1 of 2 h 1", "1 h 2". Two digits after the hour: "2 h 01", "1 h 02".
17. "1:30:00 hours" becomes "1:30" with "hours".
18. Seconds are "40s", "+30 s" and "30s". Use "40 s" everywhere, with a space that can't break.
19. "51 / g protein" splits over two lines in `today-meal-eaten`. Numbers and their units never split.
20. "88%" over the chart next to "87.5%" at the top of the same page. Same number, same rounding.
21. Body fat "Down 0.9% since" should be "Down 0.9 points since".
22. "The arm circles you missed is in there too, stitched in plain cloth." becomes "The one you missed is in there too, in plain cloth." More than one: "The 2 you missed are in there too".
23. "Right on your 90% target. No room for a miss." is a scold. "You're on target. One miss takes you under 90%."
24. "Set 1 of 1." says nothing. Leave it out when there's one set.
25. The first and last Road labels ("Base", "Bend") touch the screen edge. Keep labels 8 pt in, and the race marker too.
26. "Font licence" is "Font license" in US English. "Show me around" goes above "Erase everything", so erasing is last.

## To check
- `plan-suggested-meals` looks the same as `plan-1`. Was a suggested week meant to show?
- `interview-4` shows the answers before the question they answer. If the question appears a moment later that's fine, but the answers should wait for it, and the last message must end above them.
- The plan card in chat shows two pieces for a plan with four promises. Use a day with all of them.
