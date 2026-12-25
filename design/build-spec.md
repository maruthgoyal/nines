# Quilt direction: build spec

Canvas with every screen, the mood board and a tappable version: https://claude.ai/artifact/Wx78yEv6FGEMDU6TzXVXA9
Screens at 2x are in `design/screens/`. The font and its licence are beside this file.

**Approval status: Maruth approved the quilt direction ("looks good, ship it", 2026-12-23) after seeing the mood board and first screens.** The chat tab and settings were designed after that and haven't been shown to Maruth yet. The app's name is still unconfirmed.

## The idea in five rules

1. A day is a patchwork block. Each promise due that day is one piece of it.
2. A workout is a log cabin block. The warmup is the centre, and each set adds one strip outward. The cooldown is the last strip.
3. Cloth colour means *which promise*, *which exercise* or, on meal screens only, *which recipe*. It never means good or bad, and there is no red-for-bad or green-for-good. Weight plates are the one exception: they have their own colors, set by weight.
4. A logged miss is sewn in as plain cloth with visible stitches. Silence is a hole. The two must never look alike.
5. Nothing assumes a structure. Any number of promises and any number of sets makes a valid block.

## Colour roles

| Role in Theme.swift | Light | Dark |
|---|---|---|
| canvas | #F3F0F2 | #140E12 |
| surface | #FFFFFF | #231A20 |
| raised | #E7E1E5 | #33272E |
| hairline | #DDD5DA | #3A2D35 |
| ink | #1D1519 | #F7F1F4 |
| inkSoft | #6B5E66 | #B3A4AD |
| plainCloth (a miss) | #FFFFFF | #4A3B44 |
| missStitch | #1D1519 | #E9DDE3 |
| restCloth (doesn't count) | #D3C9CF | #33272E |
| batting (behind the 28-day quilt, both modes dark) | #1D1519 | #140E12 |

There is no single accent any more. `accent` becomes the cloth of the thing being acted on. Actions with no cloth (Skip rest, Send) use ink with canvas-coloured text.

| Cloth | Light | Dark | Text on it | Print |
|---|---|---|---|---|
| teal | #17584F | #1D6B5F | white | none |
| crimson | #B3173A | #C41F44 | white | none |
| plum | #4E2440 | #6B3459 | white | none |
| navy | #24398A | #2F49B0 | white | none |
| sky | #6E9FD6 | same | #1D1519 | vertical stripe 1.4 pt every 9 pt, white 42% |
| pink | #F3A9BA | same | #1D1519 | dots 3.4 pt, 12 by 11 pt, rows offset, white 75% |
| mustard | #E9B324 | same | #1D1519 | 45 degree stripe 1.6 pt every 13 pt, white 42% |
| lilac | #C3ADDD | same | #1D1519 | gingham, 5 pt bands every 14 pt, white 30% |

An **open** piece is its cloth mixed over surface: 30% in light, 45% in dark, no print, no stitches. Drop prints below 40 pt.
**Exception: open plum** is #DDBFD3 in light and #56294A in dark. The plain mix (#CABDC6) looks almost the same as restCloth (#D3C9CF), so an open promise could read as excused.
Exercise cloths: give each exercise in a session its own, in order teal, mustard, sky, pink, navy, lilac, and cycle. Warmup is always crimson and cooldown always plum.

## Type

Bundle `Gabarito-Variable.ttf` (SIL Open Font License, keep the licence text in the app). It is for names and numbers. San Francisco is for everything that is read.

| Style | Font | Size, weight |
|---|---|---|
| reliability hero | Gabarito | 78, 900, tracking -2% |
| timer | Gabarito | 132 hold, 76 rest, 900, tracking 0 |
| reps and weight | Gabarito | 58, 900 |
| screen title | Gabarito | 34 to 36, 800 |
| card title, piece name | Gabarito | 20 to 32, 700 to 800 |
| button | Gabarito | 18 to 22, 700 |
| body, chat | SF | 16 to 17 |
| detail | SF | 13 to 15, inkSoft |

Scale all of it with Dynamic Type using `Font.custom(_:size:relativeTo:)`, and use tabular digits in timers.
**Leading nines are cut from cloth**: fill each leading 9 with three hard-edged cloth bands (first nine: teal, crimson, mustard at 100 degrees; second: navy, sky, pink at 74 degrees; keep alternating). In dark, use brighter bands inside the digits: #2F9C8B, #F0567A, #7C93F0. The existing "only leading nines count" rule stays.

## Shape, stitch and depth

- Cloth has square corners. Buttons 8 pt radius. Chat bubbles 18. White cards 14. Tab bar and coach chip are capsules.
- Piece labels start 16 pt from the piece's left edge (20 pt in the largest piece), measured at the label's own height, not from the piece's widest slant.
- Seam between pieces: 3 pt of the background showing (1.4 pt in the small quilt).
- Stitch: inset 7.5 pt from the piece edge, 1.6 pt line, dash 5, gap 4, round caps. White 42% on dark cloths, ink 38% on light cloths.
- Miss stitch: inset 7.5 pt, 1.7 pt line, dash 6, gap 5, in missStitch.
- Secondary actions that admit something (Missed) are a 2 pt dashed outline, not a filled button.
- No shadows except under the floating tab bar.
- Content fades out behind the tab bar: a canvas gradient from clear, 16 pt above the bar, to solid at the bar's top edge and down to the screen edge. It covers scrolling content only. Fixed controls, such as the message box on Coach, sit in front of it.
- Placeholder text in fields is inkSoft, not the system placeholder colour.
- A kept piece says what happened: the measured amount if it met the promise, otherwise "Kept". It never repeats the promise's instructions.

## Pieces: six states

| Outcome | Looks like |
|---|---|
| kept | solid cloth, print, stitches, tick top right |
| kept, partial | diagonal half square: cloth top left, plain cloth bottom right |
| pending | open tint |
| honestMiss | plain cloth, miss stitch. In the 28-day quilt and every other small block, always one dashed diagonal, whatever the piece's size. A miss is never blank cloth |
| unlogged | nothing drawn, so the batting shows |
| excused | restCloth with a small X knot in the middle |

## Motion and haptics

| Moment | Motion | Haptic |
|---|---|---|
| sew a piece in | from 14 pt up, -2 degrees, 1.06 scale to flat in 0.18 s with a slight overshoot, then stitches trim in clockwise over 0.45 s. Scale and rotate from the piece's top edge, so a lifted piece never covers the reliability number (1 degree if the piece is full width). The label moves with the piece and takes its new text and colour at once, with no crossfade | rigid tap on landing, then 4 light ticks, one per side |
| undo | stitches trim out 0.2 s, cloth fades to open tint. The label keeps the kept colour until the cloth is halfway faded, so dark text never sits on dark cloth | one soft tap |
| miss | plain cloth drops in, same timing, no overshoot | one soft tap |
| set done to rest | the strip is sewn into the log cabin, which is the rest screen | as above |
| hold timer | one stitch goes dark each second round the square | light tick on the last 5 |
| workout into the day | log cabin shrinks into the Training piece, 0.5 s | success |
| full block | stitches run once round the whole block, 0.8 s, then fade. The pieces' own stitches fade out while it runs. It fires when nothing is left open, misses included | success |

With Reduce Motion, crossfade in 0.2 s and draw stitches at once.

## Screens whose structure changes

- **Today.** The promise list and workout card are replaced by the day block, full width, edge to edge, 430 pt tall. Tapping an open piece keeps it, and tapping again undoes it. Long press opens the existing LogMenu. The training piece is always the largest and its button starts the workout. Below the block, 16 pt apart: the "Today's cooked" button (see "Saying what isn't happening"), the latest coach bubbles, then food. A single miss is logged with one tap on "Can't" in the corner of its piece, by holding the piece, or by telling the coach. Tapping a missed piece undoes it. Yesterday's blanks stay, shown as yesterday's block with its holes tappable.
- **Rough day is gone (2026-12-24).** Maruth: "makes no sense out of context. I don't know what I'm marking when I see it." It is replaced by the last section of this file, "Saying what isn't happening".
- **Food.** There is no separate result screen. "Log it" sends the food to the coach, and the result comes back as a card in chat. The Food screen on the canvas and `screens/Food.png` show an earlier idea, so follow this line instead.
- **Set screen.** The top 452 pt is a stage in the exercise's cloth with the figure moving on it. Below: name, one cue, reps and weight, then Missed and Done. Reps is always one number, the one Done will log. When the plan has a range, start at last time's reps for that set if they fall inside it, otherwise at the low end, and put the range in the line above ("Set 3 of 3, aim for 8 to 10."). Only the joint that travels farthest gets a dashed trail here, at 55% white so it stays quieter than the joint lines. No faint earlier poses here: behind the solid body only stray ends show. The 3D view keeps all three trails and the poses. The log cabin sits top right at 60 pt and opens the exercise list. It replaces SetBar.
- **Rest.** The log cabin takes the stage, with the countdown under it as a row of stitches. It replaces RestDial.
- **Hold.** Full-bleed exercise cloth, one stitch per second round a square, seconds left at 132 pt. It replaces HoldDial. Use at most 60 stitches; for longer holds each stitch is length / 60.
- **Progress becomes Quilt.** Order: reliability number, 28 day blocks (7 across, 62 pt tall, on batting), one coach insight, reliability per promise with the lowest first, then the "keep the next N" line. Honesty, bounce back, trend and results stay below that.
- **Plan.** The Meals card first (see Meals, Screens), then one row per day: a 74 by 72 pt thumbnail of that day's block, its name, and what the coach changed.
- **Onboarding.** Keep the flow. Welcome becomes the full-bleed quilt. Add one step after the plan is agreed: pick a cloth for each promise, with the coach's picks already filled in, so it can be skipped.
- **Mid-workout change.** The coach shows a swap card: old piece in plain cloth, arrow, new piece in cloth, then Keep or Swap.
- **3D viewer and form check.** Dark matte body (#120B0F), white lines through the joints 1.8 pt, white joint dots, dashed white trail for shoulder, hip and knee, floor in the cloth darkened 22%. In form check, the limb that is off turns pink with a dashed mustard line where it should be.
- **Live Activity.** Log cabin at 54 pt, name, set and target, then Missed (dashed) and Done (teal dark). Rest shows the countdown and Skip rest. A hold shows a stitch row. Compact island: log cabin leading, time trailing.
- **App icon and coach avatar.** A nine-piece log cabin with a crimson centre, then mustard, navy, pink and teal in pairs.

## Data and coach tools

- `Commitment` gains an optional `cloth`. Let the coach set it through the same tool that creates or edits a promise, and let the user change it. If it is missing, use the least used cloth, in table order.
- Piece order within a day: training first, then plan order. Freeze the order once the day has started so pieces don't move.

## Text the coach writes (2026-12-25)

Maruth on the Food card in Plan: "EXTREMELY verbose and long it's insane". Screens show labels and numbers. Explaining happens in chat.

1. **Every field has a limit, set in the tool.** The tool refuses text that is too long and tells the coach the limit, so it rewrites. The app never cuts the coach's sentence for it. The limits are only for what the coach writes. They never apply to what the person types, such as goals and foods to avoid, which is kept and shown in full.

   | Field | Limit | Lines at the normal size |
   |---|---|---|
   | Name of a promise, workout, meal or target | 28 characters | 1, or 2 inside a quilt piece |
   | Name of an exercise | 40 characters | up to 2, never shortened |
   | Line under a name, exercise cue | 60 characters | 1, 2 on the SE |
   | One-line summary on a card | 90 characters | 2 |
   | Target value, such as "130 g" or "2,100 to 2,500" | 16 characters | 1, never shortened |
   | Step in a recipe, prep or exercise | 120 characters | 3 |
   | Guideline on a Details screen | heading 40, text 240 characters | heading always shown, text folded |

2. **A card is a glance.** At most one summary and four rows, and never taller than about a third of the screen at the normal text size. The rest sits behind one "Details" row with a chevron.
3. **Old or imported text that is too long** shows its first sentence if that fits, otherwise only the heading, with the full text on Details. No "..." in the middle of a thought, no small scrolling areas inside a card, no shrinking the type.
4. **Safety text is never folded or shortened:** allergies, "Check the label", cooking temperatures, pain and injury limits.
5. **Say it once.** Leave out what the screen already shows: targets that are in the summary, example meals while a meal plan is in use, promises that are on Today.
6. At larger text sizes lines wrap and the card may grow. The limits on characters and rows stay.
7. Chat is the exception: bubbles show in full, and the coach's voice rules keep them short.
8. Test every screen that shows coach text with each field at its limit, and with old text of 2,000 characters.

### The seven days in Plan

- **No coach bubble on Plan** (Maruth, 2026-12-25: "The lateral raise thing is so out of place"). Reasons for changes stay under "What changed", and a changed day says "changed by coach". A reason that matters while training goes in that exercise's cue, worded to the person ("your gym", never "his gym").
- A day's title is the workout set for that day. A promise such as "4 times a week" belongs to the week, so it is never the title of a day, never a piece in a day's cloth and never in a day's count of promises, unless a workout is set for that day.
- Such a promise gets one quiet line above the first day of the week it counts for: "Train 4 times, any days". Once some are done or set: "Train 2 more times, any days". Once all are, no line. SF 15 inkSoft, 20 pt from the left, 44 pt tall, with a 20 pt swatch of its cloth. A tap opens the chat with "pick days for my workouts: " typed in.
- A day with no workout set: title "No workout set", then "3 promises". A day that is meant to be rest says "Rest day".
- A day's cloth and count hold every promise due that day, also when the coach has changed its workout. A set workout is drawn in its full cloth, as in Plan.png, and the other promises are open tints.
- Today is unchanged: the promise still shows there while some of the week's times are left.

### Nothing due today (2026-12-25)

Maruth: "The nothing due today screen looks cold." Pictures: `TodayRest`, `RestSmall`, `RestLarge`, `RestStates` in `screens/`, each with a Night version except RestLarge. The exact geometry is in `rest-day/rest.js` (`top`, `hem`, `edge`, `at`, `bend`, `quilt`, `sleeper`); `rest-day/lib.js` has `polys` and the colours.

- **The drawing** replaces the grey box: someone asleep under the person's own quilt. Edge to edge, directly on canvas with no box, 390 by 272 scaled to the screen's width, never cropped, 10 pt under the header.
- **The quilt** is 6 by 4 day blocks, bent over the body. Each block takes the cloths of one real day: the pieces kept on the last 28 days, newest first, repeated to fill it. Misses, blanks and excused pieces are left out. With nothing kept yet, use the cloths of the plan's promises. Full cloth, no prints, no stitches, 1.5 pt seams in canvas.
- **Colours that aren't cloth**, light then dark: mattress #E2D8DE, #33272E. Pillow #FFFFFF, #5B4A54. Turned-down sheet #FFFFFF, #4A3B44. Head ink. Stitches and the three z's inkSoft.
- **Words**, on canvas under the drawing, 14 pt gap, 20 pt from the left: "Nothing due today" Gabarito 26 bold, then SF 16 inkSoft: "Rest up. Lower A is next, tomorrow." with the next workout set in the coming seven days. For later days use the weekday: "Rest up. Lower A is next, on Sunday." With none: "Rest is part of it." This replaces the day line, so the same thing isn't said twice. A coach text for the day still shows below.
- Then the meal card and Food as on any day, 20 pt below.
- **Motion:** the chest rises and falls 6 pt over 5 s (was 2.5 pt over 4 s, too slight to notice on screen), ease in and out (`b` in `top`). The head and z's stay still. Stops when off screen, and with Reduce Motion or Low Power Mode it is still.
- **Largest text:** at accessibility sizes leave out the z's and the empty space above the quilt, and keep "Nothing due today" at 40 pt or less. On the SE the whole title must show above the tab bar without scrolling. (Changed 2026-12-25 after seeing it built; it used to say the drawing keeps its size.)
- **VoiceOver:** the drawing is hidden. The two lines are read as one.
- **Plan, a day with nothing due:** the 74 by 72 thumbnail is a crop of the same drawing (x 208 to 319, y 84 to 192), still, in place of the grey square. "Rest day", "Nothing due".
- **28-day quilt, a day with nothing due:** plain restCloth, no knot. Today it draws nothing, which reads as not logged.

### Food in Plan

- It sits below the seven days. Order on Plan: title, Meals, Road if any, the seven days, Food.
- White card, title "Food" in Gabarito 20. Summary in SF 15 inkSoft. Then up to four rows of 44 pt with hairlines: name in SF 16 on the left, value in Gabarito 700, 17 pt, on the right. Protein first unless a promise is about something else. Last row "Details" with a chevron. No cloth, no icons, no bars: progress belongs on Today.
- With no summary the rows start right under the title. With no targets and no summary the card isn't shown.

### Details

- Same header as a recipe: back chevron, "Food" in Gabarito 32. The summary, then all targets in one card, then "Avoid" with allergies and hated foods, always open.
- "How your coach is thinking": one row per guideline, heading in SF 16, chevron, folded. A tap opens it in place. More than one can be open.
- One quiet button at the bottom, "Change it", opens the chat with "change my food plan: " typed in.

## Accessibility

- Every piece is a button with the promise as its label, the outcome as its value and LogMenu items as custom actions.
- At accessibility text sizes the day block becomes a list of rows, each with a 44 pt cloth swatch in the same state.
- Prints, stitches, knots and holes carry the state without colour. Text on every cloth is at least 4.5:1.

## Geometry (reference Swift, not compiled)

```swift
/// Stable across launches. Swift's Hasher is not.
struct SeededRandom {
    private var a: UInt32
    init(_ s: String) { a = s.utf8.reduce(0) { $0 &* 31 &+ UInt32($1) } &+ 0x6D2B79F5 }
    mutating func next() -> CGFloat {   // 0..<1
        a = a &+ 0x6D2B79F5
        var t = (a ^ (a >> 15)) &* (1 | a)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return CGFloat(t ^ (t >> 14)) / 4_294_967_296
    }
}

enum DayBlock {
    /// x, y, w, h on a 3 by 3 grid. The first piece is the largest.
    static let layouts: [Int: [(Int, Int, Int, Int)]] = [
        1: [(0,0,3,3)],
        2: [(0,0,3,2),(0,2,3,1)],
        3: [(0,0,2,2),(2,0,1,2),(0,2,3,1)],
        4: [(0,0,2,2),(2,0,1,2),(0,2,1,1),(1,2,2,1)],
        5: [(0,0,2,2),(2,0,1,1),(2,1,1,1),(0,2,2,1),(2,2,1,1)],
        6: [(0,0,2,2),(2,0,1,1),(2,1,1,1),(0,2,1,1),(1,2,1,1),(2,2,1,1)],
        7: [(0,0,2,1),(2,0,1,1),(0,1,1,1),(1,1,1,1),(2,1,1,1),(0,2,2,1),(2,2,1,1)],
        8: [(0,0,2,1),(2,0,1,1),(0,1,1,1),(1,1,1,1),(2,1,1,1),(0,2,1,1),(1,2,1,1),(2,2,1,1)],
        9: (0..<9).map { ($0 % 3, $0 / 3, 1, 1) },
    ]
    /// Corner points of each piece, before the seam is inset. Seed with the day key.
    static func polygons(count n: Int, seed: String, size: CGSize, jitter: CGFloat = 0.03) -> [[CGPoint]] {
        var r = SeededRandom(seed)
        var node = [[CGPoint]](repeating: [], count: 4)
        for y in 0..<4 { for x in 0..<4 {
            let dx = (r.next() * 2 - 1) * jitter * size.width, dy = (r.next() * 2 - 1) * jitter * size.height
            node[y].append(CGPoint(x: CGFloat(x) * size.width / 3 + (x % 3 == 0 ? 0 : dx),
                                   y: CGFloat(y) * size.height / 3 + (y % 3 == 0 ? 0 : dy)))
        } }
        return (layouts[n] ?? []).map { x, y, w, h in
            (0..<w).map { node[y][x + $0] } + (0..<h).map { node[y + $0][x + w] }
            + (0..<w).map { node[y + h][x + w - $0] } + (0..<h).map { node[y + h - $0][x] }
        }
    }
}
```

For ten or more promises, use `ceil(sqrt(n))` rows, share the pieces across the rows with the extra ones at the bottom, and jitter the shared corners the same way.

```swift
/// Rects for the centre plus one strip per set, filling `size`. Index 0 is the warmup.
func logCabin(strips: Int, size: CGSize) -> [CGRect] {
    var x0: CGFloat = 0, y0: CGFloat = 0, x1: CGFloat = 1.7, y1: CGFloat = 1.7
    var r = [CGRect(x: 0, y: 0, width: 1.7, height: 1.7)]
    for i in 0..<strips {
        switch i % 4 {
        case 0: r.append(CGRect(x: x0, y: y0 - 1, width: x1 - x0, height: 1)); y0 -= 1
        case 1: r.append(CGRect(x: x1, y: y0, width: 1, height: y1 - y0)); x1 += 1
        case 2: r.append(CGRect(x: x0, y: y1, width: x1 - x0, height: 1)); y1 += 1
        default: r.append(CGRect(x: x0 - 1, y: y0, width: 1, height: y1 - y0)); x0 -= 1
        }
    }
    let sx = size.width / (x1 - x0), sy = size.height / (y1 - y0)
    return r.map { CGRect(x: ($0.minX - x0) * sx, y: ($0.minY - y0) * sy, width: $0.width * sx, height: $0.height * sy) }
}
```

Several warmup moves share the centre: split it into equal bands. Past about 30 strips, group each exercise's sets into one strip divided along its length. If the coach adds or removes sets mid-workout, recompute the rects and animate finished strips to their new place over 0.35 s.

## Coach tab (screens/Chat.png, screens/ChatNight.png)

Keep the behaviour of `ChatView`, including `limit`, `openQuestion`, retry and voice. The look changes:

- **Header.** "Coach" at 34 pt Gabarito, with a sliders button that opens settings.
- **Day seam.** The first message of each calendar day gets a strip of that day's pieces, full content width, 14 pt tall, no stitches or prints, in their current states. The date and time sit under it at 13 pt semibold, inkSoft. Today's strip updates live as pieces are sewn. Later gaps of over an hour the same day show only the time, with no strip. A day with nothing due shows only the date. Tapping the strip opens that day in the Quilt.
- **Bubbles.** Coach on surface, user on ink with canvas text, radius 18, max width 280, 4 pt between bubbles in a run and 8 pt between runs. The 34 pt coach mark sits beside the last bubble of each coach run.
- **What the coach did** (`.activity`). A 20 pt mark, then 14 pt medium text in inkSoft, aligned with the bubbles. If the action touched a promise, the mark is a swatch of its cloth. Otherwise it is an ink tick. Never use a cloth for something that isn't a promise or exercise. This needs an optional commitment id on the activity message.
- **Workout card.** White card, radius 14: 56 pt log cabin with open strips, name, length and sets, then Start in the training cloth.
- **Movement card.** The figure stage in the exercise cloth, 300 by 212, with the name and "Turn it around" under it. The whole card opens the 3D view.
- **Plan and connect cards.** The workout card layout. Plan uses the next day's block as its thumbnail. Connect uses a plain symbol in ink and an ink button.
- **Files and photos.** Photo 180 pt, radius 18. File: 48 pt tall, radius 14, on raised.
- **Sources.** Small raised capsules under the bubble, as now.
- **Answers.** Surface buttons, radius 8, 46 pt tall, 16 pt semibold, wrapping. Selected is ink. Multiple choice adds an ink Send button.
- **Thinking.** The coach mark at 34 pt sews itself one strip at a time, 0.18 s each, and starts again when full, with `coach.status` beside it. With Reduce Motion the mark is still and only the text changes.
- **Failure.** A raised bubble with a 2 pt dashed outline, the reason, and "Try again" as an ink button.
- **Empty.** The coach mark at 96 pt, "What's on your mind?" at 28 pt Gabarito, and the three existing prompts as answer buttons.
- **Composer.** One capsule, 52 pt: plus, field, and a 44 pt ink circle that is mic, stop or send. The same composer is used in a workout, with the quick phrases above it as answer buttons.

## Settings (screens/Settings.png shows the whole scroll)

Replace the grouped `Form` with a scroll view on canvas, same bindings and confirmations. Section titles are 22 pt Gabarito, rows are at least 54 pt on white cards of radius 14 with hairline dividers.

1. **Reliability target.** The number at 78 pt with cloth nines, six buttons (70, 80, 85, 90, 95, 99), and the room it leaves: `round(promises due in the next 7 days * (1 - target))`. If that is 0, say "Room for less than one miss a week". Show a custom target the coach set as a seventh button.
2. **Your cloths.** A three-column grid of the active promises, 92 pt pieces. Tapping one opens the onboarding cloth picker as a sheet. With eight or fewer active promises, a taken cloth swaps the two promises. With more than eight, cloths have to repeat, so nothing swaps: the promise simply takes the chosen cloth, and the picker names who already uses it ("Also Walk"). When the app assigns a cloth itself, it uses the least used one, with ties going to the order in the cloth table.
3. **Coach.** Texts you first, Thinks (Quick, Balanced, Deep with "costs more"), Timer sounds, Weights.
4. **Connected.** Apple Health, Save workouts to Health, Calendar, Notifications. "Connect" is a raised button, "On" is plain inkSoft text. Errors appear under the card.
5. **What your coach remembers.** One row per fact with a remove button, plus swipe to delete. Hide the section when empty. Removing shows Undo for 5 seconds.
6. **Claude key.** Never show any part of the key. Change opens the existing secure field with Save and Remove. Keep the Anthropic note word for word.
7. **Erase everything.** Dashed outline button, with the existing confirmation.

In the demo, a white card at the top says it is sample data with "Leave the demo", and sections 6 and 7 are hidden. Toggles: ink track with a white knob in light. In dark, on is a track in the text color with an ink knob, off is the native grey (changed 2026-12-25, on and off looked the same).

The selected tab in dark mode is #4A3B44, since raised was too faint on the bar.

## Not designed yet

Promise detail, past session and food history. Use the roles above.

## Workout additions (2026-12-24): plates, hands-free, animations made on the spot

Screens are in `design/screens/`, each with a dark version ending in `Night`: SetPlates, PlateStates, PlateColors, Voice, VoiceUnsure, VoiceStates, SetMaking, MoveMaking, MoveFailed, SettingsTraining. LockPlates is dark only. The figures are stand-ins for the app's own 3D body.

### Plates on the bar

Shown on the set screen for any exercise loaded on a bar. Other exercises keep the set screen as it is.

- **Where.** The stage stays 452 pt. The figure gets the top 292, and the band below it is 160 pt in the cloth darkened 22% (the floor colour). All text on the band uses the cloth's text colour.
- **Line.** Gabarito 28, 800, 20 pt from the left, 14 pt from the band's top. The bar's own weight sits at the right in SF 15. If the line doesn't fit, drop the bar's weight first, then shrink the line to no less than 20.
- **Drawing.** One end of the bar, centred 104 pt down the band. Shaft 7 pt thick from the left edge, collar 9 by 30, sleeve 14 pt thick from x 65 to 368. Metal is the text colour at 50%. The first plate starts at x 70, plates are 3 pt apart, heaviest nearest the collar.
- **Plates are color coded by weight** (Maruth asked for this; it replaces the all off-white plates). Same colors in light and dark, on every cloth. Corner radius 4. Every plate has a 2 pt #F7F1F4 edge inside its size, so a blue plate still stands out on navy and a red one on crimson. The fill starts inside that edge with radius 2.5. Plates taller than 50 pt get a stitch line 5.5 pt in: white at 60% on red and blue, ink at 42% on the rest.
- The number is always on the plate. Color is never the only way to tell plates apart. Three-digit labels such as "1.25" drop to 15 pt.
- Plate colors are their own small set. Don't use cloth colors for plates or plate colors for anything else. The band, line and Done button keep the exercise's cloth.

| Plate color | Fill | Number |
|---|---|---|
| red | #D12A2F | #FFFFFF |
| blue | #2F62D0 | #FFFFFF |
| yellow | #F6C71E | #1D1519 |
| green | #43AE66 | #1D1519 |
| white | #F7F1F4 | #1D1519 |
| gray | #A79AA2 | #1D1519 |

| lb | Color | Height | Width |
|---|---|---|---|
| 55 | red | 88 | 50 |
| 45 | blue | 88 | 50 |
| 35 | yellow | 78 | 48 |
| 25 | green | 66 | 46 |
| 10 | white | 52 | 44 |
| 5 | red | 42 | 40 |
| 2.5 | gray | 36 | 40 |

| kg | Color | Height | Width |
|---|---|---|---|
| 25 | red | 88 | 50 |
| 20 | blue | 88 | 50 |
| 15 | yellow | 78 | 48 |
| 10 | green | 52 | 44 |
| 5 | white | 42 | 40 |
| 2.5 | red | 36 | 40 |
| 1.25 | gray | 36 | 40 |

Any other plate is gray, at the size of the nearest lighter plate in the table. See PlateColors.

Up to eight plates are drawn one by one, narrowing together to no less than 32 pt so they fit. With nine or more, equal plates join into one 120 pt block marked "10 ×9". If the blocks still don't fit, narrow them together.

| Case | Line |
|---|---|
| normal | "45 + 10 each side" |
| repeated plates | "45 ×4 + 25 each side". The count always follows the plate, so it can't be read as reps × weight |
| empty bar | "Just the bar" |
| one end, such as a landmine | "25 + 10 on one end", with "plates only" at the right. The weight logged is the plates, not the bar. The drawing shows a pivot ring at the far left and the collar at x 136 |
| can't be made | "Can't make 132 with your plates", then two 76 pt buttons with the nearest loads below and above and their plates. If only one exists, show one |
| lighter than the bar | "The bar alone is 45", then one button for 45 |

- Never round without asking. The weight stays as it was until a button is tapped, and Done logs the number shown.
- Plus and minus move between weights that can be loaded. The coach should only plan weights that can be loaded.
- **Rest screen.** Under "Next", say what to change on the bar in Gabarito 22: "Add 10 each side", "Take 10 off each side", "Same plates", or the full line when plates have to be swapped.
- **Lock Screen.** The same line goes under the set in Gabarito 17, white. On rest it says what to change.
- VoiceOver reads the band as one item: "Load 45 and 10 on each side. 45 pound bar".

- **Largest text sizes.** Reps, weight, Missed and Done stay on screen without scrolling. Give way in this order, stopping as soon as it fits: the figure (120 pt without plates, gone with plates), then the cue and "Last time" move below the buttons, then the name shrinks to one line (28 pt at least), then the bar drawing. The words "45 + 10 each side" always stay.

### Hands-free

One rule carries everything: **a solid ink bar means the microphone is on, and a pale outlined bar means it is off.** The bar must follow the real state of the microphone, not what the app meant to do.

- **Off.** A 46 pt round button with headphones, left of Coach on set, rest and hold. VoiceOver: "Hands-free, off".
- **On.** The row with "Last time" and Coach becomes one 350 by 56 pt bar at y 772. Stop is always on it, and stops both speech and the microphone at once. Tapping the words opens the coach.

| State | Bar | Mark | Words |
|---|---|---|---|
| speaking | surface, 2 pt inkSoft outline | speaker | what is being said, "Speaking, mic is off" |
| listening | ink, stitches 4.5 pt in, canvas colour at 62% | microphone in a 42 pt canvas disc | "Listening", then two things to say |
| heard | as listening | as listening | "8 at 155 logged", with Undo for 5 seconds |
| not sure | as listening | as listening | "Was that 8 or 18?" Missed and Done become the two answers, same height |
| no microphone | as speaking | crossed-out microphone | "Can't use the mic". Fix opens the permission when that's the cause, otherwise leave Fix out |

- While listening, the stitches move slowly round the bar when it hears a voice. With Reduce Motion they stay still.
- Not sure logs nothing until answered. After two tries say "Tap it instead" and keep Missed and Done.
- Missed needs the word "missed". Silence is never logged as anything.
- Screen buttons keep working in every state. If someone taps Done, stop talking.
- It ends with the workout. The microphone never stays on after the last set.
- On the Lock Screen, a 38 pt microphone disc with "Mic on" sits at the right of the card whenever the microphone is on.
- What it says is short: exercise, reps and weight, plates to change, rest over. The last five seconds of a hold are counted out loud.

### No exercise without an animation

- **Ready.** As now. On animations the coach made, the 3D viewer has a small "Looks off?" text button that asks the coach to make it again.
- **Making, set screen (SetMaking).** The stage shows a standing figure drawn as a sewing pattern: dashed outline, 3 pt, dash 9, gap 7, with nothing filled in. It is always the same neutral standing pose, so nobody copies it as the exercise. An ink capsule on the floor says "Making the animation". "Last time" becomes "See the steps". Reps, weight, Missed and Done all work.
- **Making, exercise screen (MoveMaking).** The stage is half the screen's height, so the steps can be read at once.
- **Couldn't make it (MoveFailed).** The stage is 300 pt in the cloth's open tint, with "No animation yet", one sentence, and a dashed "Try again". The steps follow. Offline, the sentence is "This needs the internet. I'll try again when you're back on." On the set screen, keep the pattern figure and make the capsule a button that says "No animation yet. Try again".
- The coach writes the steps first and the animation second, so there is always something to follow. Three to five steps, one sentence each.
- When an animation arrives during a set, swap it in at the next rest. On the exercise screen, crossfade to it at once.
- Don't show a percentage or a time unless it is measured.

### Settings (SettingsTraining)

- **Bar and plates.** Weights moves here from Coach. Then Bar, "Plates you have" (52 pt tiles, four to a row, 8 pt apart; the plate's own color when owned, dashed with no fill when not; 55 starts as not owned; the white tile gets a 2 pt line-colored border in light), and "Limited pairs", which adds a stepper for each plate. Changing the units swaps the plate list.
- **Hands-free.** Voice in workouts (off hides the headphones button), Listen to me (off means it only talks), Start with every workout (off at first).
- **Sounds.** Message sound, then Timer sounds, which moves here from Coach.

### Today without a coach message

The app's own line, such as "No workout today, 3 things left.", is SF 16 in inkSoft, 20 pt from the left, with no bubble and no coach mark, so it never looks like something the coach said.

## Meals (2026-12-24): plans, recipes, prep, groceries

Maruth asked for "the ability for the coach to give you meal plans and suggested recipes / meal prep for the week with grocery lists". Screens in `design/screens/`, each with a dark version ending in `Night`: MealChat, MealWeek, TodayMeal, MealSwap, Recipe, Prep, PrepTimer, Groceries, MealStates. LockPrep is dark only. All the food and numbers in them are sample data.

### Rules

1. **A planned meal is not a promise.** Skipping one is never a miss and never touches reliability. "Ate it" logs the food, and that feeds whatever food promise exists. If someone wants prep to count, the coach can make it a promise like any other.
2. **Nothing assumes a structure.** A plan is a set of dates, each with any number of meals. No fixed breakfast, lunch and dinner, no required snacks, and a plan can be one meal or ten days. Meals can be left open on purpose.
3. **Groceries are computed, never written by the coach.** The list is the sum of the ingredients of the planned meals, so it can't disagree with them. Items added by hand are kept apart and survive a change of plan.
4. **Allergies come first.** Before the first plan the coach asks about allergies and foods they hate, and saves the answer. Every plan, swap and suggestion is checked against the saved list in code as well as by the coach, using ingredient names. If something can't be checked, say so instead of guessing.
   **"Check the label".** Shown when an ingredient can't be fully checked against a saved allergy. Ink text with an outlined `tag` symbol in ink, SF Medium 15, no red, no yellow, no filled box. It always names the allergy, wraps instead of truncating, and is read out by VoiceOver with the row it belongs to.
   - Plan card in chat, and the "Look first" screen: under the "18 meals, 13 from one Sunday prep" line and above the buttons, "Check 2 labels for nuts". Tapping it opens "Look first". It never blocks "Use it".
   - Recipe: the same line under "35 min. About 51 g protein", then a second line in each affected ingredient's row, "Check the label for nuts".
   - Groceries: the same second line in the item's row, because that is where the label gets read. It stays after the item is ticked.
   - Swap: the same line under the suggestion.
   - An ingredient known to contain a saved allergy never appears with this note. The meal isn't suggested at all.
5. **Nutrition is an estimate.** Say "about". Protein leads, kcal shows only on the recipe, unless the person's own promise is about something else, in which case that leads.
6. **"Today's cooked" and "Can't" leave planned meals alone.** The coach can move uneaten portions afterwards.

### Cloth

Each recipe in a plan gets a cloth, in the exercise order: teal, mustard, sky, pink, navy, lilac, then repeat. The coach can set it. A recipe keeps its cloth for the whole plan. Recipe cloths appear only on meal screens, prep, and the plan card in chat. On Today, the meal card uses the food promise's cloth (`foodCloth`), or ink if there is no food promise, so a colour on Today still means a promise.

| Meal | Piece |
|---|---|
| planned | open tint |
| eaten | kept: cloth, print, stitches |
| eaten something else, or skipped | restCloth with the X knot. It doesn't count, so it uses the "excused" look, never the miss stitches |
| left open | canvas with a small plus. Tapping it asks for ideas |
| frozen | open tint with a snowflake |

### Data

- `MealPlan`: id, title, meals, state (suggested, active, past). Only one is active. A suggested plan changes nothing until "Use it".
- `PlannedMeal`: id, date, label (free text), recipe id or plain title, portions, state, place (to cook, fridge, freezer), logged food id.
- `Recipe`: id, title, minutes, portions, ingredients, steps, nutrients per portion (the same keys as `FoodEntry`), days it keeps, freezes or not, cloth, source link if it came from the web.
- `Ingredient`: name, amount, unit, aisle, probably at home or not. Add amounts only when the units convert. Otherwise list both, such as "1 cup + 2 cans".
- `PrepSession`: ordered steps, each with recipe id, title, lines, optional timer. It is worked out across recipes, so the oven and the hob overlap.
- The existing `NutritionPlan.meals` can stay as the coach's general examples. The meal plan is separate.

Suggested coach tools: suggest or change a meal plan, save a recipe, set up a prep session, set a meal's state, change the grocery list. Meals and groceries also go into the snapshot, so the coach can answer "what can I make with what's left".

### Screens

- **Chat (MealChat).** The plan arrives as a card 300 pt wide: the week as flat cloth, 132 pt tall, then its name at Gabarito 22, "18 meals, 13 from one Sunday prep", then "Use it" (ink) and "Look first" (raised). A single recipe suggestion uses the workout card layout with a 56 pt swatch, its name, minutes and protein, and "Add it". A suggested recipe has no cloth until it is in a plan, so its swatch is raised.
- **Plan tab.** The Meals row is the first thing under the title "Next seven days", above the days, and shows without scrolling on the SE. It is a white card, 20 pt from both sides, so it doesn't read as an eighth day: the week in cloth at 74 by 72 on the left, "Meals" in Gabarito 20, "Next: chicken burrito bowl" in SF 15 inkSoft, and a chevron. The whole card opens Meals. When nothing more is planned the second line is "Nothing planned after today". With no meal plan, the same card has seven open-tint squares as its thumbnail, "Meals", "No plan yet", and a small "Plan them" button in ink that opens the chat. There is no fifth tab.
- **Other ways in.** Today has a "Meals" text link with a chevron, 44 pt tall, on the right of the "Food" heading. It is there whenever a meal plan is active, also when no meal is due. The meal card itself still opens its recipe. In chat, once a plan is accepted, the card's two buttons become one: "Open meals". Before that they stay "Use it" and "Look first".
- **Meals (MealWeek).** Edge to edge, 216 pt tall, one column per day, cut into that day's number of meals. Corners wobble by 5 pt with the same seeded random as the day block. The chosen day has a 3 pt ink outline, and today is chosen at first. Below: that day's meals with 56 pt swatches and one button each ("Ate it", or "Cook" when it isn't cooked), then tiles for Prep and Groceries with stitch rows, then recipes with one small swatch per portion. More than seven days scrolls sideways at 56 pt a column. Hold a meal to swap, move or skip it.
- **Recipe.** Its cloth is a strip 150 pt tall, cut into its portions, each with its day. Then "For 5 portions" with minus and plus, which rescale the amounts, the ingredients, and three to eight steps. Before cooking, the bottom button is "Cook this". When portions are waiting it is "Ate Wednesday's" with "Cook again" beside it. If changing portions changes the groceries, say so: "Adds 1 lb of chicken to your list".
- **Prep (Prep, PrepTimer).** A workout's bones: 470 pt stage in the recipe's cloth with no print, step at Gabarito 42, amounts at SF 20 so they can be read from across the kitchen, log cabin top right with one strip per step (setting up is the crimson centre, clearing away is the plum last strip). Running timers sit under the stage as rows: 30 pt swatch, name, 18 stitches, time at Gabarito 30. Skip is a plain raised button, not a dashed one, because skipping a step admits nothing. Keep the screen awake. Hands-free works here with the same bar. A single "Cook this" opens the same screen.
- **Timers.** Show up to three rows, soonest first, then "1 more". A timer starts when its step is done, and that button says so: "Done, start 25 min". When one ends, its step takes the stage, and the step they were on comes back afterwards. Schedule a local notification for each, so they ring with the app closed.
- **Groceries.** Grouped by aisle, 56 pt rows: box, name, amount to buy, and a 16 pt swatch for each recipe that uses it. Show shop sizes ("2 cans"), rounded up. Ticking fills the box in ink, greys the text, and sews a 2 pt running stitch under the name, left to right, 0.25 s, with a light tick. One stitch at the top per item. Ticked rows stay where they are. "Probably at home" items are buttons that move onto the list. Share sends plain text through the share sheet. The list works offline.
- **Today (TodayMeal).** One card under the coach's bubbles: the next planned meal that hasn't been dealt with. "Ate it" logs it. "Something else" opens Add food, and what they log replaces the meal. After "Ate it" the card becomes "Bowl logged, 51 g protein" with Undo for 5 seconds, and the protein piece updates at once. No card when nothing more is planned today, but the "Meals" link stays.
- **Swap (MealSwap).** Three ideas at most, each with minutes, protein, and what it would need: "Nothing to buy" or "Buy tortillas". Ideas that use what's already there come first. Say what happens to the food already cooked. "Move it" and "Leave it open" are always there, and "Or say what you fancy" sends the words to the coach.
- **Other cases (MealStates).** No plan, being planned, prep that didn't happen, a freezer reminder the evening before, items added after shopping, and a logged meal. While a plan is being worked out, days sew in as they arrive, and the person can leave. If it fails, keep the days that arrived and offer "Try again".
- **Lock Screen (LockPrep).** Kept under the 160 pt limit: with a step showing, Done sits at the right of the header and up to two timers go on one line. When a timer ends, the card shows what to check and two buttons.

### Food safety, built in

These come from US food safety guidance: cooked food keeps 3 to 4 days in the fridge, goes in within 2 hours, and is reheated to 165 F. ([University of Nebraska-Lincoln](https://food.unl.edu/article/leftover-food-safety))

- Never plan a cooked portion more than 4 days after it was cooked unless it goes in the freezer. Check this in code, not only in the prompt.
- Poultry steps end with "165°F in the middle", never with time alone.
- Remind them the evening before a frozen portion is needed.
- When a portion passes its last day, stop offering "Ate it" as the main button. Say "That's been in the fridge 5 days. Bin it."

### Accessibility

- Each meal in the week is a button: "Wednesday lunch, chicken burrito bowl, planned". Swatches in the grocery list read as "for chicken burrito bowl and turkey chili".
- At accessibility text sizes the week becomes a list by day.
- Prep: VoiceOver announces a finished timer at once.

## Saying what isn't happening (2026-12-24)

Replaces "Rough day". Screens: `TodayMiss`, `TodayMissed`, `TodayCooked`, `MissStates` and `Tour1` to `Tour5`, each with a `Night` version. The board "Tap through it: a miss, and the walkthrough" on the canvas runs the whole flow.

**The rule: never ask someone to give something up without showing what.** A miss for one promise is a button on that promise's own piece. The button for the whole day carries a drawing of the block as it will look afterwards, and says how many promises it covers.

**One tap, always.** Maruth, 2026-12-24: "is it possible to make marking "can't do" single tap? feel like 2 tap might be just enough friction for someone to not". So there is no picker and no confirm anywhere in this section. Undo is the safety net. This replaces the earlier "Can't do one" button and its "What's not happening?" picker, so remove those if they were built.

### Can't, on every open piece (TodayMiss, TodayMissed)

- Every open piece has a small button in its top right corner, where a kept piece shows its tick: "Can't", 60 by 36 pt, 12 pt in from the piece's top and right anchors, 8 pt radius, 1.7 pt dashed ink outline, no fill, Gabarito 15.5 bold. The tap area is 60 by 48 pt and never reaches past the piece.
- One tap logs an honest miss: plain cloth drops in with the existing miss motion and haptic, the piece says "Missed", and the same corner now says "Undo" (solid raised fill, no outline; #7D6975 in dark). It stays "Undo" for the rest of the day. Tapping anywhere else on a missed piece also undoes it.
- Tapping the rest of an open piece still keeps it, and Start still starts the workout. Test that the corner never triggers either one, and that a scroll starting on it logs nothing.
- Kept, partly kept and excused pieces have no corner button.
- A workout that is running has no "Can't", since it has its own Missed and Finish.
- The squat figure on the workout piece moves left and down so it clears the button: 110 pt box at x 98, y 32 with six promises, x 88, y 30 with four.
- It fits the smallest pieces of a nine-promise day (`MissStates`). With ten or more, use the list. At accessibility text sizes each row of the list ends in the same "Can't" button, 52 pt tall.
- The coach sends at most one or two short texts, such as "protein's out, noted. happens". Wait 5 seconds after the last tap and send one event with every change, so three quick taps don't make three replies. An undo inside that time cancels it.
- VoiceOver: a separate button, "Can't: Protein" or "Undo: Protein", read right after its piece.

### The button under the block

16 pt below the day block, above the coach's bubbles. One full-width button, 62 pt tall, 2 pt dashed inkSoft outline, 8 pt radius: a 38 pt live thumbnail of today's block in a 1 pt frame with every open piece in plain cloth, then "Today's cooked" (Gabarito 18 bold) and the count (SF 14, inkSoft).

| Open promises | Second line |
|---|---|
| 3 or more | "Miss all 4 left" |
| 2 | "Miss the last 2" |
| 1 or 0 | no button. The last piece's own "Can't" does it, and the coach's bubbles move up |

- "Open" means pending today. Kept, partly kept, missed and excused pieces are never touched.
- While a workout is running it is left out, and the button reads "Rest is cooked" / "Miss the other 3".
- It covers every kind of promise, not only food.

### Today's cooked (TodayCooked)

- One tap, no confirm. Open pieces drop in as plain cloth one after another, 60 ms apart, with one soft tap in total.
- The row becomes "3 logged as missed" / "Tap a piece to take it back", with Undo. It stays for the rest of the day.
- Undo restores exactly what this tap changed. Tapping one piece takes back only that one, and the count follows. When nothing from that tap is left, the row returns to normal.
- These are honest misses and count as misses. A day off that shouldn't count goes through the coach, or "Doesn't count today" in the hold menu.
- The coach sends one or two short texts. It may point out one easy promise that is still possible tonight, such as bedtime. It asks nothing about what was eaten.
- If a measured promise reaches its goal later (steps, protein), the piece becomes kept.
- Times-per-week promises: use the outcome the engine gives. If the week can still be kept, the piece says "Not today" with the excused look, not a miss, and it is left out of the "logged as missed" count.
- `ownBadDay` now covers every open promise, not only nutrition. Keep `createdEntries` for Undo. Change the tool, prompt, demo coach, VoiceOver text and tests that say "Rough day" or "food promises". The coach's tool takes either "all" or a list of promises.

### Same words everywhere

- Hold menu on a piece: "Did it", "Did some of it", "Miss it", "Doesn't count today", and "Clear" when something is logged. For yesterday, "Missed it".
- Yesterday with two or more gaps: one dashed button under its block, "Missed them all" / "Fill all 3 gaps", with Undo.
- On the welcome screens, "Bad days get one tap" stays true.

### Show me around: a practice run

Runs once, after the cloths are picked, or the first time Today opens with promises if someone chose "Change something first". It uses their own promises and cloths on the real Today layout. **Nothing in it is saved**: run it on a copy of the day, and send no logs, coach events, Health writes or notifications.

| Step | Lit up | Coach says | Moves on when |
|---|---|---|---|
| 1 | one small open piece, not the workout | "this is today. one piece per promise" / "say you did the walk. tap it" | they tap it and it sews in |
| 2 | one other open piece, with a ring round its "Can't" | "one's not happening? hit Can't on it" / "it goes in as plain cloth, still in the quilt", then "that's it. one tap" / "see? still in the quilt" | they tap "Can't". It moves on by itself after 1.5 s |
| 3 | "Today's cooked" | "day fell apart? one tap, done" / "everything left counts as missed. undo's right there" | they tap it, see the block change, then Next |
| 4 | an empty 28-day quilt with this one day sewn in | "each day becomes one block. 28 make a quilt" / "your number: how often you did what you said" | Next |
| 5 | Start, and a ring round the Coach tab | "that's it. hit Start when you train" / "anything else, text me. that's the Coach tab" | "Start my day" |

- The header says "Practice run" with five stitches for progress, and Skip on every step. No tab bar until step 5.
- The lit part has a solid 3 to 4 pt ink outline. Dashes mean a miss, so never use them to point at something. Everything else fades to 32% and ignores taps.
- The lines are fixed text, not generated, so it works offline and costs nothing. Put the promise's own name in step 1, for example "say you did “Walk after lunch”. tap it".
- "Can't" shows only in step 2, and only on the lit piece. With one promise, skip step 2 and step 3. With two, skip step 3. If today has no promises, use the next day that has some. With no workout in the plan, step 5 lights only the Coach tab and drops the first line.
- After "Start my day", crossfade to the real Today with every piece as it really is.
- VoiceOver: focus moves to the lit part, and the coach's lines are read first. Reduce Motion uses crossfades.
- People already using the app get one card on Today after the update: "Today works a bit differently" / "A one minute practice run. Nothing gets saved." with "Show me" and "No thanks". It never comes back after either.
- Settings has "Show me around", which runs it again at any time.

## Road (2026-12-25): the long view of a plan

Maruth asked for "natural abstractions for things like marathon/triathlon/running plans generally". One drawing covers a race, a season and a rehab. Screens: PlanRoad, Road (marathon), RoadTri, RoadRehab, RoadStates, each with a `Night` version, plus PlanRoadSE and RoadLarge. All names and numbers are samples.

**The idea.** A strip quilt: one upright strip of cloth per week, cut to the time in that week, so a plan that builds and tapers draws its own hills. A running stitch along the bottom sews the weeks together, and a needle marks today. Tall is not better than short, so nothing praises a high week or warns about a low one.

### The strip

| Part | On the screen | On the card |
|---|---|---|
| Size | edge to edge, 250 pt tall including names. 210 with largest text | card width less 32, 66 pt tall |
| Gap between weeks | 4 pt | 2 pt |
| Extra gap between stretches | 6 pt | 3 pt |
| Top edge of a week | slants up to 2.2 pt at each end, seeded by the road | up to 0.8 pt |
| Stitches inside cloth | inset 4, 1.3 pt, dash 4, gap 3.4, on pieces taller than 14 pt | none |
| Prints | only when a week is 40 pt wide or more | none |

- **Height** is time, on one scale for the whole strip: the largest week, planned or done, fills it. Never two scales.
- **Color** is the promise's own cloth, so running looks the same here, on Today and in the quilt. Pieces stack from the bottom in plan order. A stretch has no color of its own, and color never means a zone or how hard something is.
- **A week, bottom to top.** Done: solid cloth. Then missed: one piece of plain cloth for all sports, with miss stitches (a single dashed line when it is under 12 pt tall, a thin inkSoft outline on the white card). Then not logged: a 1 pt outline with nothing in it. Excused and paused time leaves the strip and the totals.
- **This week**: done pieces solid at the bottom, what's left as open tints above, anything already missed on top.
- **Later weeks**: open tints. In this feature only, open is 55% cloth in dark instead of 45%, because these pieces are small.
- **More done than planned** just makes the week taller. The numbers say "5 h of 4 h 30". No mark, no praise.
- **Nothing planned yet**: a dashed inkSoft line on the baseline, 1.6 pt. An empty week in the past looks the same.
- **The thread**, 3 pt under the cloth: ink stitches up to today (2.6 pt, dash 7, gap 5), then a needle 22 pt long with its point on today, then faint dots to the end. Card: 2 pt, 4.5 and 3.5, needle 14 pt.
- **Events**: an eight-pointed star block in ink, 22 pt across (12 on the card), floating 7 pt above the tallest week it overlaps (3 on the card). Square centre with a canvas-colored hole. Past events are inkSoft. Two in one week share one star. Keep the whole star inside the edges.
- **Stretch names**: Gabarito 15 under the thread, at the first week of the stretch, current one 800 in ink, the rest 600 in inkSoft. Leave out a name that doesn't fit. The week card always says it. At accessibility text sizes leave them all out.
- **The chosen week** has a 3 pt ink outline.
- **How many weeks.** From the earliest to the latest stretch, event or session. On the screen a week is never narrower than 14 pt, then the strip scrolls sideways and opens with this week a third of the way in. The card always fits every week. Past 60 weeks the card shows the 60 around today.

### What counts as time

Use a session's planned seconds, and the logged seconds for done. Training on an ordinary weekly schedule counts too, with the workout's planned minutes. With only a distance, work the time out from the person's own recent pace in that sport and write "about". If any session has neither, the whole road counts sessions instead ("3 of 5"), so heights stay comparable. Weeks start on the person's calendar's first weekday.

### The card on Plan (PlanRoad)

- Order on Plan: title, Meals, Road, seven days, Food. Meals stays first, because Maruth asked for it to be easy to find.
- White card, 20 pt from both sides, radius 14, padding 14, 16, 12. Name in Gabarito 20, one line in SF 15 inkSoft, chevron, strip. 10 pt below Meals. The whole card opens Road.
- The words, by what exists:

| Case | Name | Line |
|---|---|---|
| an event ahead | "Riverside Marathon" | "53 days to go. Build, week 4 of 7" |
| the day itself | "Riverside Marathon" | "Today" |
| the day before | "Riverside Marathon" | "Tomorrow" |
| no event ahead | "Back to stairs", the stretch | "Week 1 of 3" |
| between stretches, no event | "Your road" | "Next: Build, starts Jan 4" |
| an event only | "DEXA scan" | "12 days to go", and no strip |

- With no road there is no card. Seven days after its last day the road leaves Plan.
- A planned session's row in the seven days uses its title and outline: "Long run", "26 km, zone 2".

### The screen (Road)

1. Back chevron. Then the days in Gabarito 78, 900, plain ink, with "days to Riverside Marathon" (22) and the date (16, inkSoft) beside it. Never cut these digits from cloth, that belongs to reliability. With no event ahead: the stretch at 36 and "Week 1 of 3". On the day: the name at 36 and "Today".
2. The strip.
3. **The week card.** "This week" (Gabarito 22) between two 44 pt chevrons. Other weeks use their dates, "Jan 4 to 10". Under it "Build, week 4 of 7", then the stretch's focus in SF 16, centred.
   - One row per sport: a 32 pt swatch filled from the bottom by the share done, the promise's name, and "1 h 35 of 4 h 50". Later weeks show only the planned amount. If two promises share a sport, they stay two rows, because color is the promise.
   - Then the sessions by day, with title and outline. Done has a tick. Missed says "Missed" in inkSoft. Not logged says nothing. An event has its star. Tapping a session opens its workout, tapping a past one opens what was logged.
   - With nothing planned: "Nothing planned yet", no button.
4. Tap or drag along the strip to choose a week, with one light tick per week. Swiping the card does the same. "This week" as a text button comes back when another week is chosen.

There is no edit button and no form. Changing the road happens in chat.

### Motion

When the screen opens, the thread sews from the left to today in 0.6 s and the needle stops. Weeks don't grow or bounce. When a session is logged while the strip is visible, its piece sews in like any other. With Reduce Motion, nothing moves.

### Limits, largest text, VoiceOver

- Event and stretch names 28 characters, focus 60, session title 28, outline 60.
- RoadLarge: the count and name become one heading that wraps, chevrons get their own row, sport names and numbers stack, days are written in full above the session. The strip doesn't scale.
- Card at largest text: the words wrap and the strip stays 66 pt.
- PlanRoadSE: Meals, Road and the first days fit above the tab bar, with no coach bubble. The picture still shows the old bubble.
- VoiceOver reads the strip as one adjustable item: "Week 9 of 16, Build. Running 1 hour 35 of 4 hours 50. Strength 30 of 60 minutes." Swipe up or down changes the week. The star's event is read with its week. The card reads as one button.

### Star (reference Swift, not compiled)

```swift
/// Sawtooth star centred on c, r from the centre to a point.
func star(_ c: CGPoint, r: CGFloat) -> Path {
    let q = r / 2
    var p = Path(CGRect(x: c.x - q, y: c.y - q, width: r, height: r))
    for (a, b) in [(0.0, -1.0), (1, 0), (0, 1), (-1, 0)] {
        for s in [1.0, -1.0] {   // two teeth on each side
            let ox = -b * q * s, oy = a * q * s
            p.move(to: CGPoint(x: c.x + ox + a * q, y: c.y + oy + b * q))
            p.addLine(to: CGPoint(x: c.x + ox + a * r, y: c.y + oy + b * r))
            p.addLine(to: CGPoint(x: c.x + a * q, y: c.y + b * q))
            p.closeSubpath()
        }
    }
    return p   // then a square of 0.45 r in the background color on top
}
```

## Sessions: targets, distance and counting up (2026-12-25)

Screens: SetDistance, SetRepeats, CountUp, HowFar, each with a `Night` version. LockDistance is dark only. The runner is a stand-in for the app's 3D body.

### Before it starts

- Same set screen, same 452 pt stage. The big numbers are what was planned, with no plus and minus.
- **One amount** (SetDistance): the number at Gabarito 76, unit in SF 16, target label beside it.
- **Distance and time** (SetRepeats): two numbers at 58, like reps and weight, target label centred under them.
- **The target is a label**: a 38 pt outlined tag, 1.7 pt in ink, radius 4, Gabarito 19, in the coach's words. It isn't a button and has no color of its own, so "zone 2" never looks like a zone chart. Limit 24 characters. Past 14 it goes on its own line under the number.
- `load` that isn't a number ("Red band") takes the weight's place at Gabarito 24, with no plus and minus.
- Hours show as "1:30:00" in timers, "1 h 30" in text.
- Buttons: Missed, and Start instead of Done. "Already did it" at the bottom left opens HowFar with the plan filled in, for people whose watch did the work. Time-only sets have it too, with the time first and distance optional. It never disappears at any text size. A single-set exercise leaves out "Set 1 of 1".

### Counting up (CountUp)

- The hold screen's layout in the exercise's cloth: name, one line, stitched square, buttons. The time is at 74 pt with hours, 100 without.
- With only a distance, one lap of the square is a minute and starts again. The app doesn't know how far someone is, so nothing may look like distance progress. With a planned time, one lap is the whole time, and past it the square stays full while the time keeps counting.
- Pause (solid 2 pt white edge, changed 2026-12-25: dashed means missed) and Done. Done is the text color on dark cloths, ink on light ones. It keeps counting when the phone is locked or the app is closed, from a saved start time.
- "Lock your phone if you like. It keeps counting." shows the first three times, then never again.

### The real distance (HowFar)

- Opens after Done when the exercise has one distance set. Sheet over the cloth, 250 pt from the top. The planned distance is filled in. The number at 84 opens the number pad, plus and minus move 0.1 km or mi, or 50 m or 25 yd in short sets.
- "All 26 km" sets it back to the plan. "Not sure" saves the time without a distance and never counts it as less. Below: time, which can be edited, and pace, worked out, for running and walking. Speed for cycling, time per 100 for swimming, nothing for other sports.
- **Repeats don't ask.** Done logs the planned distance and the real time, and rest starts at once. The rest screen says "Last one: 800 m in 3:27" with "Change", which opens the same sheet.
- When Health already has the effort, fill the sheet from it and say "From Apple Watch" under the number.

### Lock Screen (LockDistance)

Second line is the amount and the target. Counting up: the time at 34 on the right, then Pause and Done. Done there logs the planned distance with the real time. The session then opens on HowFar the next time the app is opened. It never blocks anything.

## Other versions, one tap away (2026-12-25)

Screens: Versions, VersionsChair, VersionsLarge.

- A row of capsules on the stage's floor, 392 pt from the top, 44 pt tall, 8 pt apart, scrolling sideways. First is always "As planned", then the coach's labels in the coach's order. Selected: filled with the cloth's text color. Others: 1.7 pt outline in it. With no options there is no row. Label limit 16 characters.
- With plates, the row sits just above the plate band.
- One tap switches: the figure crossfades in 0.2 s, and the name, cue, amounts and load change with it. One soft tap. No confirmation, no sheet. Tapping "As planned" goes back. If the numbers were changed by hand, each version keeps its own while the exercise is open.
- The words on when to use it replace the cue for that set: "For days the knee is sore."
- The choice stays for the remaining sets of this exercise in this workout. Finished sets stay as they were. The next workout starts on "As planned" unless the coach changes it.
- The cloth and the place in the log cabin don't change. It's the same promise, and an easier version counts in full. Nothing says "only", "just" or "instead".
- The row also shows on rest, under "Next", in ink on canvas. While a timer runs it is hidden. Pausing brings it back.
- Hands-free: saying a label switches to it.
- The coach is told quietly. There is no message about it on the session screen.
- Largest text (VersionsLarge): the row stays one tap, 56 pt tall, the chosen one scrolled fully into view. The figure shrinks to about 100 pt, then goes. The load goes under the reps, Done above Missed at full width.
- VoiceOver: "Version, With a chair, selected, 3 of 4".

## How did it feel (2026-12-25)

Screens: FeltScale, FeltOptions, FeltStates.

- **Where.** On the rest screen the card takes the log cabin's place, and the cabin shrinks to 76 pt under it. After the last set it takes the height that's left instead, between 76 and 240 pt, so a tall phone isn't half empty. After the last set, or for a whole workout, it goes above the summary. For something Health recorded it comes in chat, with the same buttons. It is never a pop-up, and never sits between Done and the rest timer.
- **Card.** White, radius 14. "Quick one", or "1 of 2" when there are more, "Skip" at the right (44 pt), the question at Gabarito 26, then the answers. Question limit 60 characters.
- **0 to 10.** Eleven pieces, 58 pt tall, 3 pt apart. They act as one slider, so a tap or a drag anywhere works although each piece is only 26 pt wide. Pieces up to the answer turn into the exercise's cloth, with stitches. The number says it, never the color: no green to red, no faces. Words at both ends, up to 16 characters each. Nothing is selected at first.
- **Options.** Up to five answer buttons, as in chat. Label limit 24 characters.
- **One tap answers it.** For the slider, letting go does. It folds to "Left knee 3 of 10" with "Change", then the next question, then the cabin comes back when the card has been still for 1.5 s.
- The timer never waits. Skip rest, or rest ending, counts as skipping. A skipped question isn't asked again in that workout, and nothing says it was skipped.
- The app never gives advice from the number. If the coach has something to say, it arrives as a normal message, straight away when the person reported pain.
- **Unasked** (FeltStates): "Say how it felt" in the three dots on the set, rest and end screens. Pain, Effort, Energy, Other, then where, 0 to 10, a note, Save. Only the first is needed.
- **Largest text**: the numbers become a grid, four to a row, 60 pt tall, ends written as a sentence. While the question is open the countdown sits in the top row, Gabarito 34, between the chevron and the three dots, without the cabin. The card scrolls, with Skip rest pinned at the bottom under a 24 pt fade.
- VoiceOver: one adjustable item, "Left knee, 0 no pain, 10 worst it gets", and "Not answered" until it is.

## Days before the plan began, in the 28-day quilt (2026-12-25)

A hole means a day that was due and never logged. Days before the first promise came due are not holes. Draw them with no fill, so the page shows through, and a dashed stitch outline in inkSoft at 35%, 1.5 pt, shared between neighbours. No diagonal, not tappable. With nothing sewn yet the whole quilt is this open stitched grid with today ringed, never a black slab. "Tap a day to open it" shows once there is a day to open.

## A day in Plan, opened (2026-12-25)

Maruth asked to tap any day in Plan, see that day's promises, and go on into the workout. No drawing; this is the app thread's layout with these rules.

- **Every day opens the same screen**, also a day with one promise, a rest day and today. The whole row is the target, with a chevron.
- **Order:** back, weekday title, "Dec 27, 3 promises", the larger block, the promise card (workout first, Food last), Meals, the flexible line, "Change this day".
- **The block is a way in too:** tapping a piece opens the same detail as its row. Each row's swatch is that piece's cloth, in the state the block shows.
- **Rows stay short:** title plus one line, at most two lines at normal text sizes. The line is built from the plan's numbers ("6 exercises, about 50 min", "150 g protein"), never cut from the coach's note. The full note is one tap further in.
- **Food and Meals don't repeat each other:** the Food row gives the target, Meals gives the dishes. No meals planned means no Meals heading.
- **No workout set:** no workout row and no empty slot. The flexible line sits in the workout's place at the top of the card, without a chevron.
- **Rest day:** the sleeper, "Nothing due", then meals, then "Change this day".
- **Today:** shows what is already done, in the real states. Marking stays on the Today tab.
- **Back** returns to the same scroll position in Plan.
- **Largest text and SE:** the block shrinks before any text does; swatch sits above the title if the row gets tight.

## Menus, questions, page controls and the status bar (2026-12-25)

- **Never glass over cloth.** Menus: fill surface, 16 pt corners, 1 pt hairline edge, shadow black 18%, blur 24, y 8. Rows 48 pt, icon and text ink. Rows that can't be used are left out.
- **Yes or no questions** ("End this workout?", "Erase everything?"): a sheet from the bottom sized to its content, on canvas. Title Gabarito 28, text inkSoft 17, full width 56 pt buttons 12 pt apart. The safe action filled ink, the one that throws something away raised with crimson text (#B3173A light, #F0567A dark), staying as plain ink text. When the only action erases, it is the raised one with crimson text. Pulling down means stay. Dim black 30%.
- **Status bar on scrolling pages:** solid canvas to its bottom edge, then a 12 pt fade. No blur. A full-bleed cloth that doesn't scroll may run under it, except a finished block, which starts below it.
- **Page controls:** plain chevron, bin or X in ink, 44 pt touch area, on the 20 pt margin. Titles in Gabarito, left. In a workout, the chevron and the small block share one line, at the same height on every screen.
- **Dashed edges** are only for a miss, giving something up, or a slot not filled yet. Pause and play have a solid edge.
- **A block with one piece** carries its exercise's silhouette, white 92%, 45% of the block's height, on the end and summary screens.
- **Can't be pressed yet:** fill raised, text inkSoft, full opacity.
- **Time:** "2 h 01", "40 s", "1:30" over "hours". A number and its unit never split over two lines.

## Lock Screen, island and largest text, additions (2026-12-25)

- Every time in the island or on the Lock Screen that isn't for the thing named beside it carries its own name ("Chicken, oven" over 9:23). Times align right.
- Open island with a set: "8 × 20 kg" top right at the size of the time, "Set 2 of 3" under it. Names 17 pt, always the same size.
- Rest names the next exercise: "Next: Goblet squat, 8 × 20 kg". One set of a hold: "Hold for 40 s".
- An alert leaves the Lock Screen once it no longer matters: next set started, rest skipped, workout over, timer answered.
- Largest text: a swatch goes above its title in every list. One pinned button at most, except Missed and Done. Pinned buttons stand on solid canvas with a 12 pt fade. Chat bubbles run to the right margin with the coach's block above.
- A list of days opens at today.
- Text over four lines folds to four with "Read all of it", underlined.

## The 3D figure, additions (2026-12-25)

- **The pose matches the written steps.** Where they differ, the pose is wrong. Every new built-in exercise is checked against its own steps at both ends.
- **Dashed path**: one per exercise, for the joint that leads. Rounded corners, dashes the same length on screen from every angle, hidden when shorter than 24 pt on screen.
- **Lines on the body**: both sides always, the near side solid, the far side at 40%.
- **Walls, counters and chair backs** use the mat's lighter green. Between the camera and the body they fade in 0.2 s to an 8% fill with a 2 pt outline in the open tint. The body stays black.
- **Water** fills the stage from its surface to the bottom and side edges. No floor circle.
