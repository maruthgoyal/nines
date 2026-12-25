# Building blocks for any kind of training

Maruth's ask: "give natural abstractions for things like marathon/triathlon/running plans generally", "emphasis on providing the right abstractions and components so the agent can do everything".

So: no "marathon mode", no templates, no plan generator. General pieces that the coach fills in, and good-looking components that show whatever it filled in. A race build, a triathlon, a ski season, a meet peak, rehab after surgery and gentle band work for a sore knee should all fall out of the same pieces.

## 1. The data (first commit: models, saving, tools, tests, no new screens)

Every new saved field is optional, and old saves must load unchanged.

**Road**: `Plan.road`, where this is heading.
- `events`: id, title, day, note. A race, a tune-up race, a trip, a scan.
- `stretches`: id, title, from, to, focus. "Base", "Build", "Taper", "Back to stairs". They can't overlap, gaps are fine.
- Tool `set_road`. Leaving a list out keeps it, sending one replaces it.

**Planned sessions**: `Plan.sessions`, one promise on one day.
- id, promise_id, day, title, optional note, sport, meters, distance_unit, seconds, target (free text: "easy", "zone 2", "5:10 /km"), workout_id.
- An outline is enough. With a workout_id it opens that workout. Without one the app makes a one-set workout from the outline, so week 14 costs the coach one line now and can get detail nearer the time.
- One session per promise per day. Two sports in a day are two promises, or one workout with two exercises (a brick).
- Tool `plan_sessions`: add or change by id, `remove_ids`, all or nothing. Refuses days before today, or today when that promise is already settled.
- Schedule gets the type `planned`: the promise is due exactly on the days it has sessions. Store it as `dates` and rebuild the set through `setSchedule(from: today)` when sessions change, so past days are never re-judged. An empty `dates` must load from disk. Saving the promise again as `planned` keeps its days.
- A pause skips the sessions inside it. Tell the coach which ones in the result, so it can move them.
- Sessions travel with plan versions, so restore brings them back. Restoring must not change past days.

**Sets**
- `actual_meters`, and `mark_set` takes `meters`.
- `distance_unit`: m, km, mi, yd. Meters stay the stored truth. Left out: `Profile.distanceUnit` (new, optional; missing means miles in a US or UK region, otherwise km). Short distances stay in meters unless a unit is given.
- `label` is always shown, whatever else the set has.
- `load`: free text for resistance that isn't a number, such as "red band" or "light band, doubled".
- When a set has distance and time, show both.
- Limits: `seconds` up to 86,400, workout `minutes` up to 1,440. Hours show as "1:30:00" or "1 h 30 min".

**Exercises**
- `sport`: optional, one of a single table that covers all of Apple Health's workout types ("running", "cycling", "swimming", "yoga", "rowing", "physical therapy"...). Used for matching and for saving to Health. Left out means nothing special.
- `options`: up to 4 other versions of the exercise, each with a short label ("Easier", "With a chair", "Harder", "Indoors") and a full exercise without options of its own. The person can switch with one tap mid-set, without waiting for the coach, and back again. Finished sets stay as they were. The coach is told. An option can carry a few words on when to use it.

**How it felt**
- `felt` on a set and on a session: a list of what (free text: "pain", "effort", "energy"), optional where ("left knee"), optional score 0 to 10, optional note, and who said it.
- `ask` on an exercise or a workout: up to 3 short questions the coach wants answered there, each with a what, an optional where, and either a 0 to 10 scale or up to 5 options. No questions, no screen. Never blocks Done, always skippable.
- The person can add one unasked from the session. Tool `log_felt` does it for the coach. `read_data` workout history includes them.

**What the coach sees**
- Snapshot: next event with days to go, current stretch and week number in it, the next seven days of planned sessions, and the last planned day when it's under 14 days away.
- `read_data` gets a `calendar` section: road plus sessions, looking `days` both ways, with what happened on past ones.

## 2. Apple Health

- Read distance, average and highest heart rate, energy, climb and laps or segments with each workout. `read_health` "workouts" returns them, plus average pace or speed. Multi-sport workouts come back as their parts.
- A Health workout keeps a promise when the app day and sport match what was planned that day. The sport comes from the session, or else from the workout's exercises.
  - With a planned distance (or else time): 90% or more is kept, less is partly kept with the true fraction. No amount planned: any matching workout keeps it.
  - Two recordings of the same effort (watch and Strava overlapping) count once. Separate efforts add up.
  - Never write over anything logged by hand, by the coach or by finishing a workout here. Never log a miss. Never match a workout that this app wrote.
  - Say where it came from, such as "12.1 km in 1:05:30, Apple Watch".
- Saving to Health uses the exercise's sport, with distance when it was logged. Don't save when another app already recorded an overlapping workout.
- New read types need asking again. Ask once, when a plan first has a sport and Health is connected, through the existing connect card. Never at launch.

## 3. Components

- **Session screen**: target line under the big number, entry for the real distance, both values when there are two. A distance set can count up: Start, then Done saves the time. The Live Activity shows the same.
- **Today and next seven days**: a planned session shows its title and outline ("16 km, easy").
- **Road**: card on Plan and a screen behind it. Stretches as one long sewn strip, today marked, events as patches, days to go. Below, week by week: planned against done, by sport, in time. Same screen for a race or a rehab. No road, no card.
- Limits in `ScreenText.swift` apply to every new field. Add road and sessions to the long-text fixture.

## 4. Animations

Every exercise gets one, as before. Running, walking, cycling, freestyle swimming and rowing become built-in movements, with a bike, a rower and a water line as props. This comes last, on top of the props the gentle workouts thread is adding.

## 5. The coach's instructions

Short. Training is anything: lifting, running, riding, swimming, yoga, rehab, walking to the shop. For a date or a long build, use the road and planned sessions, detail the next week or two and outline the rest, and adjust from what they actually did. The watch or their usual app records the effort; this app keeps the promise. "Gym banter" becomes banter that fits the person.

## 6. Tests

- Old saves load and look the same. New saves round trip.
- Fixtures: 16-week marathon with a tune-up race; Olympic triathlon with a brick and two sports in a day; pool intervals in yards; yoga flow; gentle band session with chair options.
- Matching: overlap, two runs in a day, wrong sport, 60% of the distance, already logged by hand, late arrival, just after midnight (the app's day turns at 3am), our own saved workout.
- Moving, removing and pausing sessions; restore; past days unchanged throughout.
- Pictures of every changed screen, light and dark, largest text and SE.
