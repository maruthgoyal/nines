# What was tested, and how

This ran on iOS 27.2 and 27.3 simulators in December 2026. On a real iPhone 18 Pro, the app has only been installed and opened, and it stayed open for 40 seconds.
All food, body scans, photos, videos, Health readings and calendar events used in testing were made up.

- **Tap-through**: a UI test in `UITests/FlowTests.swift` taps the real app, using the demo coach.
- **Logic**: a unit test in `Tests/`.
- **Live**: a conversation with the real coach, in a separate test database.
- **Scripted**: the live coach's own code, with a made-up key and scripted replies in place of the internet.
- **Seen**: checked on screen, in a screenshot or a recording.

## Results

| Area | What was checked | How |
|---|---|---|
| Onboarding | Start to finish, choices and typed answers, Send appears on the first pick, wrong key explained | Tap-through, live |
| Setup with a bad connection | Lost during a reply, while answering, and while the plan is built, then reconnecting or reopening the app: no answer lost, no dead end, one plan | Tap-through (scripted), logic |
| Coach tools | Every tool at least once, with real replies | Live, logic |
| Changing the plan | Add, drop, pause, move or lift a pause, go back to an earlier version, promises that haven't started keep their dates | Live, scripted, logic |
| Coach-made animations | The steps come first and a set can be finished while it's drawn, it appears by itself, one that can't be made keeps its steps and Try again, a landmine, cable, machine, floor and two holds pass the checks | Tap-through (scripted), logic, seen. Not yet drawn by the real coach on 27.3 |
| Workouts | Whole workout, early finish, misses, undo, double tap, timers, rest, holds, swaps, shortening, surviving a force quit | Tap-through, live, logic |
| Lock Screen | Done, Missed, Skip rest, Start timer, with the app in the background and in front; the number shown is the number logged. Done with the app closed | Tap-through on the real card; closed: seen |
| Dynamic Island | Small and open | Seen |
| Rest alert | Arrives on time when another app is open. Opening it doesn't crash the app, which it did in every version up to 0.1.0 (4.1) | Tap-through; with the app closed: seen |
| Can't | One tap on the corner of an open piece misses it and nothing else; never keeps it or starts a workout; a scroll that begins on it logs nothing; Undo; the coach answers once for several taps, and not at all for one taken straight back. Not on a workout under way | Tap-through, logic, seen |
| Today's cooked | Covers every open promise and says how many; Undo for all or one at a time; a workout under way is left out; the same for the gaps of a day that's over; by chat too | Tap-through, live, logic |
| Practice run | After setup, from the one-time card for people who had the app before, and from Settings. Saves nothing and tells the coach nothing. Leaves out steps when there are only one or two promises | Tap-through, logic, seen |
| Plates | Which plates go on for kg and lb, limited pairs, one-ended lifts, weights that can't be made. The app asks before it changes a weight | Logic, tap-through, seen |
| Sounds | Message and timer sounds play only when their own switch is on, and follow silent mode. With music on, a rest or hold rings over it at the music's own volume, silent mode or not, and never twice | Logic, seen |
| Language | No swearing in the app's text, and the coach stays clean even when asked to swear | Logic, live |
| Food | From a photo, from words, same again, remove | Live, tap-through |
| PDFs and web | A made-up body scan report, web search | Live |
| Form check | A made-up video; marks only joints it found | Seen, live, logic |
| Gear | Bands, chairs, walls, rails, canes and loose pieces: they survive the coach's format, hold the body up, turn, and nothing goes through them. A band never jumps or changes its pieces, and gets longer with the effort | Logic, seen |
| 3D figure | Turn, zoom, scrub, slow motion; no figure for an exercise without its own | Seen, logic |
| Apple Health | Refused, partly allowed, allowed; reads; saves a meal and a workout | Seen, live |
| Calendar, check-ins | Reads times correctly; check-in notification on time; cancel; alerts come back after trying the demo | Live, seen |
| Notifications off | Refused at the prompt, turned on in iPhone Settings, turned off again: the chat, Settings and what the coach is told all follow; saved check-ins are booked again when it's on | Scripted, seen, logic |
| Day off | Told to the coach, or marked by hand: Today drops the coach's older texts, the chat keeps them, undo brings them back | Seen, logic |
| What the coach said, on Today | Only texts from today (days start at 3 AM, also with the app left open), and none about a day that has since been planned differently. Otherwise a plain line about the day. The chat keeps everything | Tap-through with scripted replies, `-ahead 1` and a moved clock, logic |
| Updating the app | From 4e3411b and c117bc8, installed over them: setup, plans with one restored and changes still to come, a week of answers, a workout with its rest running, a long chat with a photo and cards, notification settings and booked check-ins. Every record compared before and after. Then the chat, the workout and an old plan carried on with | Scripted, seen, logic |
| Saved data that can't be read | Left where it is, or copied byte for byte before something new takes its place, and a notice says what it was. Losing the profile doesn't send anyone back through setup | Seen, logic |
| Pieces on Today | Tap, long press and menu. A menu left open as the minute changes still works, and a long press while the app is frozen never marks the piece. Both went wrong up to c04087f, and showed up as an occasional failure of `testKeepUndoAndMiss` | Tap-through |
| Reliability | Rates, honest misses, partial credit, pauses, flexible weeks, time zones, clock changes, day starts at 3 AM | Logic |
| Crowded days | 5 to 12 promises on Today; 12 on Quilt, Plan and the cloth picker | Seen, logic |
| Long chats | 3,000 messages | Seen |
| Chat while a reply arrives | Scripted replies in uneven pieces: long, with a search, with cards, dropped partway, declined. In the Coach tab, setup and the workout sheet; keyboard opening and closing; typing several lines; largest-but-two text; dark; Reduce Motion. No text goes away, nothing jumps, no blank moments. Scrolled up, it stays put; sending goes back to the bottom | Position logged every frame, video, tap-through, logic |
| Bad network | Offline, busy, reply cut off, bad key, no credit, refusal | Seen, logic |
| Key and data | Change key, remove key, erase everything, using a fake key | Tap-through |
| Accounts | Sign-in, what's shared before they agree, what's free and what it costs before it starts, picking a plan there, a phone that's had its trial, failed sign-in, signed out by the server, offline, signing out and back in, deleting. The free trial, paid and free plans in Settings | Tap-through with a made-up server, logic, seen in light, dark and the largest text |
| Plans and codes | The plan with its price, the end of the trial, Apple's own code sheet: opened, cancelled, and a code used | Tap-through and by script with a made-up App Store. Not yet with a real code or a real purchase |
| The real server | Everything but the public pages is refused without signing in; the app says so when it can't be reached | Live. Not yet a real Sign in with Apple |
| Sizes | iPhone 17e, 18 Pro, 18 Pro Max | Seen |
| Dark mode | Every main screen on all three sizes | Seen |
| Largest text | Every main screen on the smallest and largest phone | Seen |
| VoiceOver | Labels, values and actions read from the screen's accessibility tree, plus Apple's automatic audit | Seen, tap-through |
| Reduce Motion | Pieces fade in place instead of moving | Seen |

Tab labels measured from the screen: at least 6.0:1 in light and 7.1:1 in dark, selected or not. 4.5:1 is needed.
Apple's audit still gives contrast warnings for them, and for text that is part-way under the fade behind the tab bar.

The coach's voice runs on the Mac's processor in a simulator. How fast it is on an iPhone, how long its first load takes there and whether it speaks with the phone locked need a real one.
With the phone connected, Console shows its times under the subsystem `voice`: numbers only, never what it said.

## Needs a real iPhone

- Taking photos and filming a set, and finding joints on a real body
- How the taps and buzzes feel
- How fast the Lock Screen buttons react. The simulator took about 5 seconds, nearly all of it iOS starting its own process
- Real Health data, including from a watch
- The end of a rest over music from another app, phone locked and in headphones: music goes down, not off, and it rings once
- The Lock Screen moving on when a rest ends. It needs Health to allow saving workouts, because a workout session is what keeps the app awake. Without that, iOS is a minute or two late
- Talking to the coach by voice
- Hands-free for real: how well it hears over a gym, whether the mic starts again after it speaks with the phone locked, calls and headphones coming and going, music getting quieter, and how the voice sounds
- VoiceOver by ear
- Heat, battery and how smooth it feels in a full workout

## Known limits

- During a workout, text stops growing at the third-largest accessibility size, so the numbers and buttons stay on screen together
- When rest ends while the phone is locked, the card can take up to a minute to move on by itself
- The live coach needs an internet connection and an Anthropic key

## Checking the chat for jumps

In a debug build, `-net script -stream 1` plays the replies in `REPLIES` in uneven pieces with pauses, searches and dropped connections. The debug port's `{"trace":"start"}` and `{"trace":"stop"}` write the chat's position on every frame to `Documents/debug/trace.csv`. Numbers alone missed a blank chat once, so record a video too. Run one or two simulators at most: a busy Mac causes pauses that aren't the app's.

## Checking hands-free without a microphone

In a debug build, `-ears script` hears the phrases in `HEARD`, one per listen, `-ears refused` acts as if the microphone was turned down, `-ears none` as if the phone can't recognise speech by itself, and `-ears busy` as if another app has the microphone. Nothing is said aloud then. The recogniser itself can only be tried on a real iPhone.

## Checking meals

In a debug build, `-evening 1` shows what waits for five in the afternoon, and `-meals` fills a made-up week of food: `suggested`, `open` (in use, nothing cooked), `prep` (half way, two timers), `soon` (the same, and both ring within a minute), `ring` (a timer has gone off), `active` (half way through the week), `frozen` (tomorrow's meal is in the freezer), `missed` (the prep day went by) or `shopped` (a meal changed after the shopping). `MealTests` checks that every state passes the app's own food rules.

## Checking an animation

`Tools/figure.sh drills out.png Tests/Fixtures/drills.json` runs the app's own checks on animations in the coach's format and draws them from the side and front. The checks can't tell whether it's the right exercise, so look at the picture.
`Tools/figure.sh corners 375 194 28 Tests/Fixtures/drills.json` draws every exercise at the size of a set on the smallest phone, all through its movement, and measures how close it comes to the buttons in the corners. 12 pt is the least. A cable may run past them.
In a debug build, `-net script -filled 1 -exercise "Landmine press"` starts a workout of that one exercise, and `DRAWN` in the environment holds the replies that draw it.

## Milestone quilts

A sandbox never celebrates by itself, so other tests aren't interrupted. `-celebrate 1` turns that on, and then:

- `-almost 1` leaves one piece of the first week's quilt to sew: today's walk.
- `-milestone month:4` opens the celebration of the fourth month. The others are `week:1`, `twoWeeks:1`, `quarter:1`, `half:1` and `year:1`.
- `-at 1.5` holds that celebration at that second, and `-card 1` shows the picture they'd share.
- `-cloths sky,mustard,pink` sews it from those cloths, not the plan's own.

## Checking an update against older saved data

`Tests/Fixtures` holds stores that older versions really wrote, with made-up data only. `UpdateTests` opens each one, and fails if a field an older version saved is no longer understood.
When a version ships and what it saves has changed, add one: fill that version in a simulator with `-store name -fakekey 1`, close it, copy `test-name.store` from its Application Support folder, and add it to the list in `UpdateTests` with its day and record counts.
New fields in saved models have to be optional. One that isn't makes every older record unreadable.

## Running the tests

`Tools/test.sh`, or see `docs/RELEASING.md`. With `TEST_RUNNER_SHOTS=<folder>` set it also saves pictures there, and runs the three tests that only make pictures and notes to read: `testAudits`, `testLargestText` and `testMilestonePictures`.

To keep them quick, wait with `see`, `wait` and `appears`, which look at once. XCTest's own waits take at least a second each, and `sleep` always takes all of its time. Most tests run with `-motionless 1`, which turns animations off. A test about movement leaves it out.
