"""Runs the tests, shared out over a few simulators that stay on between runs. Started by Tools/test.sh."""
import atexit, fcntl, json, os, re, shutil, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PHONE = "iPhone 18 Pro"
SIMULATORS = int(os.environ.get("SIMULATORS", 6))   # the most for one run
IN_ALL = 7                                          # one more, so a few tests can run next to a full run
SHARED = Path.home() / "Library/Caches/nines-tests"   # every checkout on this Mac takes turns on the same simulators
RESULT = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)")
MAY_SKIP = {"testAudits", "testLargestText"}   # They only make pictures for a person to look at, when SHOTS is set.
began = time.time()


def say(text): print(f"{int(time.time() - began):4d} s  {text}", flush=True)
def out(*cmd): return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout
def quiet(*cmd): subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def clean_commit():
    """The commit being tested, or nothing if there are changes on top of it."""
    return None if out("git", "status", "--porcelain").strip() else out("git", "rev-parse", "HEAD").strip()


class Simulator:
    def __init__(self, number, lock): self.name, self.lock, self.id = f"Nines {number}", lock, None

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


def take_simulators(most, meanwhile):
    """Whichever are free, once that's at least half of what it asks for. A full run on one or two would take longer than waiting."""
    SHARED.mkdir(parents=True, exist_ok=True)
    said = False
    while True:
        taken = []
        for n in range(1, max(IN_ALL, SIMULATORS) + 1):
            lock = open(SHARED / f"{n}.lock", "w")
            try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError: lock.close(); continue
            taken.append(Simulator(n, lock))
            if len(taken) == most: break
        if len(taken) >= most / 2: return taken
        for s in taken: s.lock.close()
        if not said: say("Other runs have too many of the simulators. Waiting for some."); said = True
        meanwhile()
        time.sleep(1)


# A simulator's home screen can stop telling XCTest that it's done moving. From then on every touch outside the app takes a minute.
STUCK = re.compile(r"Wait for com\.apple\.springboard to idle\n(?:(?! +t =).*\n)* +t = +[\d.]+s App animations complete notification not received")
restarted = []   # The tests that were cut off by that, and ran again after a restart.


def run(simulator, tests, xctestrun, name):
    """Returns {test: ("passed", "failed" or "skipped", seconds)} for what ran."""
    results, left = {}, list(tests)
    for part in range(1, 5):
        this = name if part == 1 else f"{name}-{part}"
        log, bundle = Path(f"build/{this}.log"), Path(f"build/{this}.xcresult")
        shutil.rmtree(bundle, ignore_errors=True)
        stuck = False
        with open(log, "w") as f:
            going = subprocess.Popen(["xcodebuild", "test-without-building", "-xctestrun", xctestrun, "-destination", f"platform=iOS Simulator,id={simulator.id}",
                                      "-derivedDataPath", f"build/dd-{name}", "-resultBundlePath", str(bundle), "-parallel-testing-enabled", "NO",
                                      *[f"-only-testing:{t}" for t in left]], stdout=f, stderr=subprocess.STDOUT)
            while going.poll() is None:
                time.sleep(1)
                if part < 4 and STUCK.search(log.read_text(errors="replace")): stuck = True; going.terminate(); going.wait(); break
        text = log.read_text(errors="replace")
        done = {"/".join(m[:3]): (m[3], float(m[4])) for m in RESULT.findall(text)}
        results.update(done)
        left = [t for t in left if not any(d == t or d.startswith(t + "/") for d in done)]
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

    # The longest first, each to whichever simulator has the least to do.
    known = SHARED / "seconds.json"
    seconds = json.loads(known.read_text()) if known.exists() else {}
    work = {"CoachTests": seconds.get("CoachTests", 60), **{t: seconds.get(t, 25) for t in taps}}
    simulators = take_simulators(max(1, min(SIMULATORS, len(work), round(sum(work.values()) / 45))), check_build)
    shares = [[] for _ in simulators]
    for t in sorted(work, key=work.get, reverse=True): min(shares, key=lambda s: sum(work[x] for x in s)).append(t)

    with ThreadPoolExecutor() as pool:
        starting = [pool.submit(s.start, bundles) for s in simulators]
        building.wait(); check_build()
        xctestrun = str(next(products.glob("*.xctestrun")))
        say("Built.")
        for s in starting: s.result()
        say(f"Running {len(taps)} tap-through tests and the logic tests on {len(simulators)} simulator{'s' * (len(simulators) > 1)}.")
        results, ran_on = {}, {}
        for s, r in zip(simulators, pool.map(lambda n: run(simulators[n], shares[n], xctestrun, f"run-{n + 1}"), range(len(simulators)))):
            results.update(r); ran_on.update({t: s for t in r})

    logic = [t for t in results if t.startswith("CoachTests/")]
    skipped = [t for t, (how, _) in results.items() if how == "skipped"]
    unasked = [t for t in skipped if t.split("/")[-1] not in MAY_SKIP]
    failed = [t for t, (how, _) in results.items() if how == "failed"] + [t for t in taps if t not in results] + ([] if logic else ["CoachTests"])
    say(f"{len(results) - len(skipped) - sum(t in results for t in failed)} passed, {len(failed)} failed, {len(skipped)} skipped{': ' * bool(skipped)}{', '.join(t.split('/')[-1] for t in skipped)}.")
    # A busy Mac can trip a test that watches the clock, and a simulator can stop showing alerts until it's made again.
    # So a few failures get one more go, alone, on a new simulator. A real one fails again.
    if 0 < len(failed) <= 5:
        say(f"Once more, one at a time: {', '.join(t.split('/')[-1] for t in failed)}.")
        spare = ran_on.get(failed[0], simulators[0]).remake(bundles)
        again = run(spare, failed, xctestrun, "again")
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
