"""Runs the tests, on a few simulators that stay on between runs. Started by Tools/test.sh."""
import atexit, fcntl, json, os, re, shutil, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PHONE = "iPhone 18 Pro"
SIMULATORS = int(os.environ.get("SIMULATORS", 6))   # the most for one run
IN_ALL = 7                                          # one more, so a few tests can run next to a full run
SHARED = Path.home() / "Library/Caches/nines-tests"   # every checkout on this Mac takes turns on the same simulators
RESULT = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)")
STARTED = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' started")
# These run only when asked for: three make pictures for a person to look at, one needs a file on the simulator, and one asks the real coach.
MAY_SKIP = {"testAudits", "testMilestonePictures", "testLargestText", "testTheSampleComesInFromSettings", "testFreshThreadRemembers"}
began = time.time()


def say(text): print(f"{int(time.time() - began):4d} s  {text}", flush=True)
def out(*cmd): return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout
def quiet(*cmd): subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def clean_commit():
    """The commit being tested, or nothing if there are changes on top of it."""
    return None if out("git", "status", "--porcelain").strip() else out("git", "rev-parse", "HEAD").strip()


class Simulator:
    def __init__(self, number, lock): self.number, self.name, self.lock, self.id = number, f"Nines {number}", lock, None

    def start(self, bundles):
        """Boots it if it's off, and removes the app, so nothing an earlier run saved or allowed can hide a problem."""
        listed = json.loads(out("xcrun", "simctl", "list", "--json", "devices", "runtimes"))
        newest = max((r for r in listed["runtimes"] if r["isAvailable"] and "iOS" in r["identifier"]), key=lambda r: [int(n) for n in r["version"].split(".")])["identifier"]
        for runtime, devices in listed["devices"].items():
            for d in devices:
                if d["name"] != self.name: continue
                if runtime == newest and d["isAvailable"] and not self.id: self.id = d["udid"]
                else: quiet("xcrun", "simctl", "shutdown", d["udid"]); quiet("xcrun", "simctl", "delete", d["udid"])
        self.id = self.id or out("xcrun", "simctl", "create", self.name, PHONE, newest).strip()
        subprocess.run(["Tools/start-simulator.sh", self.id], check=True, stdout=subprocess.DEVNULL)
        for b in bundles: quiet("xcrun", "simctl", "uninstall", self.id, b)
        return self

    def remake(self, bundles):
        quiet("xcrun", "simctl", "shutdown", self.id); quiet("xcrun", "simctl", "delete", self.id)
        self.id = None
        return self.start(bundles)


def lock(name, how=fcntl.LOCK_EX):
    """The lock of that name, or nothing if another run has it."""
    SHARED.mkdir(parents=True, exist_ok=True)
    f = open(SHARED / f"{name}.lock", "w")
    try: fcntl.flock(f, how | fcntl.LOCK_NB); return f
    except BlockingIOError: f.close()


def someone_waits():
    """Whether another run has no simulator at all. It holds this lock until it has one."""
    f = lock("waiting", fcntl.LOCK_SH)
    if f: f.close()
    return not f


class Queue:
    """The tests that are left, the longest first. Each simulator takes a batch when it's free, and a simulator that comes free joins in."""
    def __init__(self, work, most, xctestrun, bundles):
        self.work, self.most, self.xctestrun, self.bundles = work, most, xctestrun, bundles
        self.left = sorted(work, key=work.get, reverse=True)
        self.mine, self.bad, self.results, self.guard, self.parts, self.gave = [], set(), {}, threading.Lock(), {}, 0

    def batch(self):
        """Large ones first, as every batch costs about 25 seconds of its own, and smaller ones towards the end, so all finish together.
        Counts with every simulator it could get, so one that starts alone doesn't take what the others could do once they join."""
        size, batch = max(80, sum(self.work[t] for t in self.left) / 1.3 / self.most), []
        for t in list(self.left):
            if not batch or sum(self.work[x] for x in batch) + self.work[t] <= size: batch.append(t); self.left.remove(t)
        return batch

    def join(self):
        """Takes one more simulator, if one is free and no other run needs it more."""
        with self.guard:
            if not self.left or len(self.mine) >= self.most or (self.mine and someone_waits()): return None
            for n in range(1, max(IN_ALL, SIMULATORS) + 1):
                if n in self.bad: continue
                f = lock(n)
                if f: self.mine.append(Simulator(n, f)); return self.mine[-1]

    def leave(self, simulator):
        self.mine.remove(simulator); simulator.lock.close()

    def serve(self, simulator):
        """What one simulator does until nothing is left, or another run needs it."""
        try: simulator.start(self.bundles)
        except subprocess.CalledProcessError:
            say(f"{simulator.name} doesn't start. Going on without it.")
            with self.guard: self.bad.add(simulator.number); self.leave(simulator)
            return
        xctestrun, done, name = self.xctestrun(), False, f"run-{simulator.number}"
        while True:
            with self.guard:
                last = len(self.mine) == 1
                if not xctestrun or not self.left:
                    if not last: self.leave(simulator)   # The last one stays, for a second go.
                    return
                if done and not last and time.time() - self.gave > 5 and someone_waits():
                    say(f"Another run has no simulator. It can have {simulator.name}.")
                    self.gave = time.time(); self.leave(simulator); return
                batch = self.batch()
                part = self.parts[name] = self.parts.get(name, 0) + 1
            got = run(simulator, batch, xctestrun, name if part == 1 else f"{name}.{part}", name)
            done = True
            with self.guard:
                self.results.update(got)
                if not got:
                    say(f"{simulator.name} runs nothing. Going on without it. See build/{name}*.log.")
                    self.left = sorted(self.left + batch, key=self.work.get, reverse=True)
                    self.bad.add(simulator.number); self.leave(simulator); return


# A simulator's home screen can stop telling XCTest that it's done moving. From then on every touch outside the app takes a minute.
STUCK = re.compile(r"Wait for com\.apple\.springboard to idle\n(?:(?! +t =).*\n)* +t = +[\d.]+s App animations complete notification not received")
restarted = []   # The tests that were cut off by that, and ran again after a restart.


def run(simulator, tests, xctestrun, name, folder):
    """Returns {test: ("passed", "failed" or "skipped", seconds)} for what ran."""
    results, left = {}, list(tests)
    for part in range(1, 5):
        this = name if part == 1 else f"{name}-{part}"
        log, bundle = Path(f"build/{this}.log"), Path(f"build/{this}.xcresult")
        shutil.rmtree(bundle, ignore_errors=True)
        stuck = False
        with open(log, "w") as f:
            going = subprocess.Popen(["xcodebuild", "test-without-building", "-xctestrun", xctestrun, "-destination", f"platform=iOS Simulator,id={simulator.id}",
                                      "-derivedDataPath", f"build/dd-{folder}", "-resultBundlePath", str(bundle), "-parallel-testing-enabled", "NO",
                                      *[f"-only-testing:{t}" for t in left]], stdout=f, stderr=subprocess.STDOUT)
            while going.poll() is None:
                time.sleep(1)
                if part < 4 and STUCK.search(log.read_text(errors="replace")): stuck = True; going.terminate(); going.wait(); break
        text = log.read_text(errors="replace")
        done = {"/".join(m[:3]): (m[3], float(m[4])) for m in RESULT.findall(text)}
        results.update(done)
        left = [t for t in left if not any(d == t or d.startswith(t + "/") for d in done)]
        if not stuck:
            # A test that takes the app down with it never gets a result of its own.
            for m in STARTED.findall(text): results.setdefault("/".join(m), ("failed", 0.0))
        if not stuck or not left: break
        cut = re.findall(r"Test Case '-\[\w+\.\w+ (\w+)\]' started", text)[-1]
        restarted.append(cut)
        say(f"{simulator.name} got stuck in {cut}. Restarting it, then going on from there.")
        quiet("xcrun", "simctl", "shutdown", simulator.id)
        subprocess.run(["Tools/start-simulator.sh", simulator.id], check=True, stdout=subprocess.DEVNULL)
    return results


def main(names):
    Path("build").mkdir(exist_ok=True)
    only = open("build/tests.lock", "w")   # Two runs in one checkout would build over each other.
    try: fcntl.flock(only, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError: say("Another run is going in this checkout. Waiting for it."); fcntl.flock(only, fcntl.LOCK_EX)
    tested = clean_commit()
    for old in [*Path("build").glob("run-*.log"), Path("build/again.log")]: old.unlink(missing_ok=True)
    for old in Path("build").glob("run-*.xcresult"): shutil.rmtree(old)
    every = re.findall(r"func (test\w+)\(", Path("UITests/FlowTests.swift").read_text())
    unknown = [n for n in names if n != "logic" and n not in every]
    if unknown: sys.exit(f"There is no tap-through test called {', '.join(unknown)}.")
    taps = [f"CoachUITests/FlowTests/{t}" for t in every if not names or t in names]

    # It builds while it waits for simulators and while they start.
    bundles = set(re.findall(r"PRODUCT_BUNDLE_IDENTIFIER: (\S+)", Path("project.yml").read_text()))
    products = Path("build/dd/Build/Products")
    for old in products.glob("*.xctestrun"): old.unlink()
    # Tools/release.sh builds from the same project at the same time, and has already made it.
    if "GENERATED" not in os.environ: subprocess.run(["xcodegen", "generate", "--quiet"], check=True)
    with open("build/build.log", "w") as f:
        building = subprocess.Popen(["xcodebuild", "build-for-testing", "-project", "Coach.xcodeproj", "-scheme", "Coach", "-derivedDataPath", "build/dd",
                                     "-destination", "generic/platform=iOS Simulator", "ARCHS=arm64"], stdout=f, stderr=subprocess.STDOUT)
    atexit.register(lambda: building.poll() is None and building.terminate())

    def check_build():
        if not building.poll(): return   # Still going, or it worked.
        lines = Path("build/build.log").read_text(errors="replace").splitlines()
        print("\n".join([l for l in lines if "error:" in l] or lines[-60:]), flush=True); sys.exit("It doesn't build. See build/build.log.")

    known = SHARED / "seconds.json"
    seconds = json.loads(known.read_text()) if known.exists() else {}
    work = {"CoachTests": seconds.get("CoachTests", 60), **{t: seconds.get(t, 25) for t in taps}}

    def built(): return None if building.wait() else str(next(products.glob("*.xctestrun")))
    queue = Queue(work, max(1, min(SIMULATORS, len(work), round(sum(work.values()) / 45))), built, bundles)
    with ThreadPoolExecutor(max_workers=50) as pool:
        serving, waiting, said = [], None, False
        while queue.left or not all(s.done() for s in serving):
            check_build()
            if building.poll() == 0 and not said: said = True; say(f"Built. Running {len(taps)} tap-through tests and the logic tests on up to {queue.most} simulator{'s' * (queue.most > 1)}.")
            while new := queue.join(): say(f"{new.name} joins."); serving.append(pool.submit(queue.serve, new))
            if queue.mine:
                if waiting: waiting.close(); waiting = None
            elif len(queue.bad) >= max(IN_ALL, SIMULATORS): break
            elif not waiting and queue.left:
                waiting = lock("waiting")
                if waiting: say("Other runs have every simulator. Waiting for one.")
            time.sleep(1)
        for s in serving: s.result()
    results = queue.results

    logic = [t for t in results if t.startswith("CoachTests/")]
    skipped = [t for t, (how, _) in results.items() if how == "skipped"]
    unasked = [t for t in skipped if t.split("/")[-1] not in MAY_SKIP]
    failed = [t for t, (how, _) in results.items() if how == "failed"] + [t for t in taps if t not in results] + ([] if logic else ["CoachTests"])
    say(f"{len(results) - len(skipped) - sum(t in results for t in failed)} passed, {len(failed)} failed, {len(skipped)} skipped{': ' * bool(skipped)}{', '.join(t.split('/')[-1] for t in skipped)}.")
    # A busy Mac can trip a test that watches the clock, and a simulator can stop showing alerts until it's made again.
    # So a few failures get one more go, alone, on a new simulator. A real one fails again.
    if 0 < len(failed) <= 5:
        say(f"Once more, one at a time: {', '.join(t.split('/')[-1] for t in failed)}.")
        again = run(queue.mine[0].remake(bundles), failed, built(), "again", "again") if queue.mine else {}
        shaky = [t for t in failed if again.get(t, ("failed",))[0] == "passed"]
        if shaky: say(f"Passed the second time: {', '.join(t.split('/')[-1] for t in shaky)}. The first failures are in build/run-*.log.")
        results.update(again); failed = [t for t in failed if t not in shaky]

    # Another run may have written its own meanwhile. Halfway to the new time, so one slow run doesn't upset the next one's shares.
    took = {t: s for t, (how, s) in results.items() if how == "passed" and t in taps}
    if logic: took["CoachTests"] = 5 + sum(results[t][1] for t in logic)
    seconds = json.loads(known.read_text()) if known.exists() else {}
    seconds.update({t: (seconds.get(t, s) + s) / 2 for t, s in took.items()})
    fresh = SHARED / f"seconds-{os.getpid()}.json"
    fresh.write_text(json.dumps(seconds, indent=1, sort_keys=True)); fresh.replace(known)
    if failed: sys.exit("Failed: " + ", ".join(failed) + ". See build/run-*.log and build/again.log.")
    if unasked: sys.exit("These skipped themselves, which only the picture tests may: " + ", ".join(unasked) + ".")
    # What passed on which commit, for Tools/release.sh.
    if tested and tested == clean_commit():
        with open("build/tested", "a") as f: f.write(f"{tested} {'every test' if not names else ' '.join(['logic'] + [n for n in names if n != 'logic' and f'CoachUITests/FlowTests/{n}' not in skipped])}\n")
    say("All the others passed." if skipped else "All of them passed.")


main(sys.argv[1:])
