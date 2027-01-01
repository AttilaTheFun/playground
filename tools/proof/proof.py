#!/usr/bin/env python3
"""Shaker's release proof: its app on the tier-1 platforms (and on
Linux and Windows when named), each with its one renderer (SwiftUI on iOS
and the Mac, Compose on Android, DOM on the web, OpenGL on Linux, DirectX
on Windows): its projects, a project open, and 2048 and the Pokédex built on
the device by the compiler it carries and running. On the web, the proof
clicks through the Examples package. Isomer's own proof (the Storybook) is
isomer's tools/proof/proof.py, whose machinery this is.

  tools/proof/proof.py [ios] [macos] [android] [web] [linux] [windows] --review <dir>
      [--commit <sha>] [--version 0.47.N] [--quick] [--held windows=<file>]
      [--web-toolchain <dir>] [--linux-packages <dir>] [--android-abi x86_64]
      [--build-to <dir> | --from <dir> [--here]]

CI's proof builds in its Linux container and pictures on GitHub's own
machines (tools/ci/proof.sh): --build-to keeps each platform's app in
<dir>/<platform>/ and stops; --from <dir> pictures those rather than
building; --here pictures on this machine, nothing leased (an iPhone
simulator made here, this Mac's screen, the emulator adb sees, this
machine's Chrome).

--quick takes the same screens (Shaker's are few) and marks the
runs `"scope": "quick"`, naming no release, so they never stand for one: a
release is always proven by a full run.

What changes between runs without the app changing is held still or left
out: the iPhone's status bar (Shireworks' simctl override from an ios lease's
start: 9:41; a simulator made here, the same override), Android's cropped
off (its demo mode held it still one run and not the next), and on the
desktops everything but the app's window (a Mac's and Windows' screenshots
are cropped to the app's frontmost window (a Mac slot's by Shireworks), a
Mac's rounded corners cut away, Linux's below GNOME's top bar and right of
its dock).

Each platform's pictures are a folder of the review store's snapshots,
<dir>/review-<platform>-shaker/manifest.json (AttilaTheFun/reviews'
MANIFEST.md). CI runs it (tools/ci/proof.sh), which writes those folders'
pictures into the `proof` artifact in Reviews' format 2
(tools/ci/proof_write.swift); only CI's proof counts. The launch
hooks reach each platform as it passes a process environment: simctl's
SIMCTL_CHILD_ (`shireworks.sh simctl --env`), `open --env`, an Android
intent's ISO_ extras, the web page's ISO_ query, the desktops' environment.

The builds are this checkout's, made here (-c opt) before the platforms
start, except Linux's (packaged in a Linux container by tools/ci/proof.sh,
--linux-packages) and Windows' (on its VM). Then the platforms run at once,
each on a lease of its own (an iOS simulator, in Shireworks' primary macOS
VM, driven through Shireworks' API alone (PROOF_IOS=local: simctl on this Mac, for a
server whose simulators are its Mac's), an Android emulator, a slot of Shireworks'
 primary macOS VM (PROOF_MAC=vm: a macOS VM of its own), Linux and
Windows VMs; the web in this machine's headless Chrome), released however
the run ends. Stamp the build's version first, as CI does
(tools/shaker/stamp.py), and check the files out after.
"""
import argparse, json, os, re, shlex, shutil, subprocess, sys, tempfile, threading, time

# The repository's root: Shaker's Bazel module.
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = {"name": "Shaker", "bundle": "com.LoganShire.Shaker"}
# Only the local platform drivers can open specific products from the
# Examples package. The optional launch-only adapters capture startup once.
# Old project-name environment variables cannot select a package product.

# What the app is launched with, whatever the machine: UTC, so anything it
# shows of the clock shows the same on GitHub's runners (UTC) and Shireworks'
#  Macs (US Eastern), as the rule for pictures asks (a fixed time
# zone). Android and the web set theirs below.
HELD_ENVIRONMENT = {"TZ": "UTC"}

failures = []
lock = threading.Lock()
# --here: the platform is this machine (GitHub's runners, in CI's proof: an
# iPhone simulator made here, this Mac's screen, the emulator adb sees, this
# machine's Chrome), nothing leased.
HERE = False


def log(message):
    name = threading.current_thread().name
    with lock:
        print(f"[proof {name}] {message}", flush=True)


def failed(command, result):
    """A command's failure, for the log: its output, less any password
    (a failed lease's answer may carry its passwords, and CI's log is
    public)."""
    text = f"{command}\n{result.stdout[-3000:]}{result.stderr[-3000:]}"
    return RuntimeError(re.sub(r'("\w*[Pp]assword"\s*:\s*")[^"]*"', r'\1***"', text))


def sh(command, check=True, cwd=ROOT, **kwargs):
    result = subprocess.run(command, shell=isinstance(command, str), cwd=cwd, capture_output=True, text=True, **kwargs)
    if check and result.returncode != 0:
        raise failed(command, result)
    return result


def bazel_output(target, *flags, suffix=""):
    sh(["bazel", "build", target, *flags])
    files = sh(["bazel", "cquery", "--output=files", target, *flags]).stdout.split()
    # cquery names outputs under the execution root (no bazel-out link in
    # the workspace where convenience symlinks are off, as in CI).
    root = sh(["bazel", "info", "execution_root", *flags]).stdout.strip()
    return os.path.join(root, next(f for f in files if f.endswith(suffix)))


def crop(path, box):
    """A screenshot cut down to `box` (left, top, right, bottom), within the
    screenshot (a window larger than the screen is cut to what shows); kept
    whole when nothing of the box is on it."""
    try:
        from PIL import Image
        image = Image.open(path)
        left, top, right, bottom = box
        left, top, right, bottom = max(0, left), max(0, top), min(image.width, right), min(image.height, bottom)
        if left < right and top < bottom:
            image.crop((left, top, right, bottom)).save(path)
    except Exception as error:
        log(f"crop {os.path.basename(path)}: {error}")


# A Mac window's corners in the VM's screenshots (macOS 27, at 1x): the curve
# is 14 pixels in from its outer pixel; two more for a darker shadow.
CORNER_RADIUS = 16


def flat(path):
    """Whether a capture is one colour throughout (a window that came back
    unpainted)."""
    from PIL import Image
    return all(low == high for low, high in Image.open(path).convert("RGB").getextrema())


def cut_corners(path):
    """A Mac window's shot without what isn't the window's: its outer pixel
    and the curve of its corners, where its edge blends with its shadow and
    the desktop behind (Shireworks' proof saw the edge 15-20 levels darker
    in one of two runs, the window's own pixels the same), made transparent."""
    try:
        from PIL import Image, ImageDraw
        image = Image.open(path).convert("RGBA")
        image = image.crop((1, 1, image.width - 1, image.height - 1))
        mask = Image.new("L", image.size, 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, image.width - 1, image.height - 1), radius=CORNER_RADIUS, fill=255)
        Image.composite(image, Image.new("RGBA", image.size, (0, 0, 0, 0)), mask).save(path)
    except Exception as error:
        log(f"corners {os.path.basename(path)}: {error}")


def steady_shot(shoot, path, tries=6, pause=2.0):
    """`shoot(path)` again until two shots in a row are the same, at most
    `tries` more: what was still settling as the screen came up (iOS's
    glass toolbar of a build that just started) settles before it counts."""
    shoot(path)
    again = path + ".again.png"
    for _ in range(tries):
        time.sleep(pause)
        shoot(again)
        same = open(path, "rb").read() == open(again, "rb").read()
        os.replace(again, path)
        if same:
            return


def phone_screen(path):
    from PIL import Image
    with Image.open(path) as picture:
        return picture.convert("L").resize((60, 130))


def similar(first, second):
    # Equal-sized grayscale thumbnails. As before, mean difference below 8.
    return sum(abs(a - b) for a, b in zip(first, second)) < 8 * len(first)


def settled_home(first, second, detailed, home, outgoing):
    if home is not None and similar(first, home) and similar(second, home):
        return home
    if first != second or not detailed:
        return None
    # Icons can appear well before the wallpaper. Only learn a changed
    # home screen if we can rule out the app still being on screen.
    if home is not None and (outgoing is None or similar(second, outgoing)):
        return None
    return second


def has_detail(shot):
    # Below the status bar and clear of the screen's round corners.
    low, high = shot.crop((8, 16, 52, 114)).getextrema()
    return high - low > 8


def has_drawn(path, home):
    """Neither the home screen nor the one-colour launch screen."""
    shot = phone_screen(path)
    return not similar(shot.tobytes(), home) and has_detail(shot)


def wait_until(check, seconds):
    """Whether `check()` came true within `seconds`."""
    deadline = time.time() + seconds
    while time.time() < deadline:
        try:
            if check():
                return True
        except Exception:
            pass
        time.sleep(0.25)
    return False


# --- Shireworks (its API through tools/ci/shireworks.sh)

SHIREWORKS = os.path.join(ROOT, "tools", "ci", "shireworks.sh")
held = {}


def exports(text):
    """A lease's SHIREWORKS_* exports (`export SHIREWORKS_ID=…` lines)."""
    env = {}
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("export "):
            line = line[len("export "):]
        name, sep, value = line.partition("=")
        if sep and re.fullmatch(r"SHIREWORKS_[A-Z0-9_]+", name):
            env[name] = shlex.split(value)[0] if value else ""
    return env


def lease(platform, *flags):
    """A lease's exports (SHIREWORKS_ID, SHIREWORKS_SSH, SHIREWORKS_UDID…)."""
    if platform in held:
        env = exports(open(held[platform]).read())
        env["held"] = True
        log(f"using held {platform} {env['SHIREWORKS_ID']}")
        return env
    # It waits: CI's leases queue for a machine other runs hold.
    out = sh([SHIREWORKS, "lease", platform, "--minutes=180", *flags]).stdout
    env = exports(out)
    # Its VNC password never in CI's log (a workflow command; the line itself isn't shown).
    if os.environ.get("GITHUB_ACTIONS") and env.get("SHIREWORKS_VNC_PASSWORD"):
        print(f"::add-mask::{env['SHIREWORKS_VNC_PASSWORD']}", flush=True)
    log(f"leased {platform} {env['SHIREWORKS_ID']}")
    return env


def release(env):
    if env and not env.get("held"):
        sh([SHIREWORKS, "release", env["SHIREWORKS_ID"]], check=False)


def ssh(env, command, check=True):
    command_line = shlex.split(env["SHIREWORKS_SSH"]) + [command]
    result = sh(command_line, check=False)
    if check and result.returncode != 0:
        raise failed(command_line, result)
    return result


def scp(env, source, destination):
    # The known-hosts file the lease's ssh command names.
    known = re.search(r"UserKnownHostsFile=(\S+)", env["SHIREWORKS_SSH"])
    sh(["scp", "-q", "-P", env["SHIREWORKS_SSH_PORT"], "-o", f"UserKnownHostsFile={known.group(1) if known else '/dev/null'}",
        "-o", "StrictHostKeyChecking=accept-new", source,
        f"{env.get('SHIREWORKS_SSH_USER', 'runner')}@{env['SHIREWORKS_HOST']}:{destination}"])


def machine_shot(env, path):
    sh([SHIREWORKS, "screenshot", env["SHIREWORKS_ID"], path])

# --- The review store

class Review:
    def __init__(self, folder, commit, version, quick=False):
        self.folder, self.commit, self.version, self.quick = folder, commit, version, quick

    def manifest(self, name, device, orientation, items):
        """A cell's manifest. A quick run's names no release and says so:
        it never stands for one."""
        manifest = {"schema": 1, "app": APP["name"], "version": self.version,
                    "release": None if self.quick else self.version, "commit": self.commit, "kind": "snapshots",
                    "target": name, "device": device, "orientation": orientation,
                    "started": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "items": items}
        if self.quick:
            manifest["scope"] = "quick"
        return manifest

    def dir(self, name):
        path = os.path.join(self.folder, f"review-{name}")
        os.makedirs(path, exist_ok=True)
        return path

    def cell(self, name, device, orientation, shots):
        """`shots`: (item name, capture file) pairs; a missing capture is a failure."""
        out = self.dir(name)
        items = [{"name": item, "status": "new", "capture": capture} for item, capture in shots
                 if os.path.exists(os.path.join(out, capture))]
        missing = [item for item, capture in shots if not os.path.exists(os.path.join(out, capture))]
        with lock:
            failures.extend(f"{name}: {item}" for item in missing)
        with open(os.path.join(out, "manifest.json"), "w") as output:
            json.dump(self.manifest(name, device, orientation, items), output, indent=1)
        log(f"{name}: {len(items)} screens" + (f", MISSING {missing}" if missing else ""))


def shoot_shaker(review, platform, device, orientation, launcher, waits):
    """Record the workspace on a host without package controls."""
    name = f"{platform}-shaker"
    out = review.dir(name)
    shots = [("Projects", "projects.png")]
    try:
        launcher({}, waits["open"], os.path.join(out, "projects.png"))
    except Exception as error:
        log(f"shaker projects: {error}")
    review.cell(name, device, orientation, shots)


def check_project_startup(work, *arguments):
    """Check the actual project list after the ordinary captures, on this host only."""
    checker = os.path.join(work, "check-startup")
    if not os.path.exists(checker):
        sh(["xcrun", "swiftc", "-j", "1", "-parse-as-library", "-D", "STARTUP_PROOF",
            os.path.join(ROOT, "tools/proof/ProjectStartup.swift"), "-o", checker], timeout=120)
    if subprocess.run([checker, *arguments]).returncode:
        raise RuntimeError(f"Shaker {arguments[0]} check failed")


# --- iOS (a simulator lease: since Shireworks put its `ios` leases in
# its primary macOS VM, the simulator isn't on this Mac, so everything goes
# through Shireworks' API: simctl, put, get, screenshot. PROOF_IOS=local:
# simctl here, against the lease's SHIREWORKS_UDID, for a server whose simulators
# are its own Mac's, primary.macos.simulators 0. --here: a simulator made
# on this Mac, GitHub's `xcode-27` runner.)

def build_ios():
    # The compiler linked into the app (its staged embedded_toolchain).
    return bazel_output("//apple/shaker_ios_application:shaker_ios_sim_application",
                        "-c", "opt", "--ios_multi_cpus=sim_arm64", "--define", "iso_shaker_embedded=1", suffix=".ipa")


def shireworks_api():
    """The Shireworks server's API level (`shireworks.sh capabilities`)."""
    return json.loads(sh([SHIREWORKS, "capabilities"]).stdout).get("api", 0)


class LeasedSimulator:
    """An `ios` lease's simulator, wherever Shireworks runs it (its
    primary macOS VM since 0.14), through Shireworks' API alone: `simctl` (`--env=NAME=
    VALUE` its SIMCTL_CHILD_NAME), `screenshot` (masked, the status bar held
    at 9:41 since the lease began). API 20 for the environment."""

    def __init__(self, lease_id):
        self.id = lease_id

    def simctl(self, *arguments, environment=None, check=True):
        command = [SHIREWORKS, "simctl", self.id]
        if environment:
            command += [f"--env={key}={value}" for key, value in environment.items()]
        return sh(command + list(arguments), check=check)

    def install_ipa(self, ipa):
        # Through Shireworks' storage, which unpacks the .ipa itself: simctl
        # install of a local .app zips it here first, with ditto, which only
        # a Mac has (the proof runs in a Linux container).
        put = json.loads(sh([SHIREWORKS, "storage-put", ipa, "--ttl=2h"]).stdout)
        sh([SHIREWORKS, "install", self.id, (put.get("object") or put)["sha256"]])

    def prepare(self):
        # Light, as every platform's shots are. (The status bar: Shireworks holds
        # every ios lease's at 9:41 from the start.)
        self.simctl("ui", "booted", "appearance", "light", check=False)

    def terminate(self, bundle):
        self.simctl("terminate", "booted", bundle, check=False)   # not running: fine

    def launch(self, bundle, environment):
        result = self.simctl("launch", "booted", bundle, environment=environment, check=False)
        if result.returncode != 0:
            log(f"launch {bundle}: {result.stdout[-500:]}{result.stderr[-500:]}")

    def screenshot(self, path):
        sh([SHIREWORKS, "screenshot", self.id, path])


class LocalSimulator:
    """PROOF_IOS=local or --here: the simulator on this Mac, by simctl here
    (SHIREWORKS_UDID)."""

    def __init__(self, udid):
        self.udid = udid

    def install(self, app):
        sh(["xcrun", "simctl", "install", self.udid, app])

    def prepare(self):
        # The status bar held still, as every snapshot holds it: 9:41, full
        # Wi-Fi and signal, a full battery, no carrier.
        sh(["xcrun", "simctl", "status_bar", self.udid, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active",
            "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4", "--operatorName", "",
            "--batteryState", "charged", "--batteryLevel", "100"], check=False)
        sh(["xcrun", "simctl", "ui", self.udid, "appearance", "light"], check=False)

    def terminate(self, bundle):
        sh(["xcrun", "simctl", "terminate", self.udid, bundle], check=False)

    def launch(self, bundle, environment):
        variables = dict(os.environ)
        for key, value in environment.items():
            variables["SIMCTL_CHILD_" + key] = value
        try:
            result = sh(["xcrun", "simctl", "launch", self.udid, bundle], env=variables, timeout=300)
            match = re.search(re.escape(bundle) + r":\s*(\d+)\s*$", result.stdout)
            return match[1] if match else None
        except subprocess.TimeoutExpired as error:
            raise RuntimeError("Waited 300 s for simctl to launch Shaker in the iPhone simulator") from error

    def screenshot(self, path):
        sh(["xcrun", "simctl", "io", self.udid, "screenshot", "--mask=black", path])


def here_simulator():
    """--here: an iPhone simulator of the run's own on this Mac (GitHub's
    `xcode-27` runner), as Shireworks' ios leases are: an iPhone 17 of the
    newest iOS this Xcode has (PROOF_IOS_DEVICE, PROOF_IOS_RUNTIME to
    choose), booted. Its exports, as a lease's."""
    device = os.environ.get("PROOF_IOS_DEVICE", "iPhone 17")
    runtimes = json.loads(sh(["xcrun", "simctl", "list", "runtimes", "-j"]).stdout)["runtimes"]
    ios = [r for r in runtimes if r.get("platform") == "iOS" and r.get("isAvailable")
           and any(d.get("name") == device for d in r.get("supportedDeviceTypes", []))]
    wanted = os.environ.get("PROOF_IOS_RUNTIME")
    if wanted:
        ios = [r for r in ios if r["version"] == wanted]
    if not ios:
        raise RuntimeError(f"no iOS runtime here for {device} ({wanted or 'any'})")
    runtime = max(ios, key=lambda r: [int(n) for n in r["version"].split(".")])
    udid = sh(["xcrun", "simctl", "create", f"proof-{os.getpid()}", device, runtime["identifier"]]).stdout.strip()
    sh(["xcrun", "simctl", "boot", udid])
    sh(["xcrun", "simctl", "bootstatus", udid, "-b"])
    log(f"made {device}, iOS {runtime['version']}: {udid}")
    return {"SHIREWORKS_ID": udid, "SHIREWORKS_UDID": udid, "here": True}


def apple_review(work):
    # One Xcode build serves both platforms in the same CI job.
    if HERE and os.environ.get("SHAKER_APPLE_REVIEW") == "prebuilt":
        return os.path.join(ROOT, ".ci", "apple-review")
    helper = os.path.join(work, "apple-review")
    sh(["xcrun", "swiftc", "@tools/proof/AppleReview.rsp", "-o", helper], timeout=180)
    return helper


def compact_on_device(review, simulator, work):
    results = os.path.join(work, "compact")
    try:
        helper = apple_review(work)
        sh([helper, "compact", "--installed", simulator.udid, results])
        os.makedirs(review.folder, exist_ok=True)
        captures = os.path.abspath(os.path.join(review.folder, "review-ios-shaker"))
        receipt = sh([helper, "pictures", results, captures])
        items = [(shot["name"], shot["capture"]) for shot in json.loads(receipt.stdout)]
        review.cell("ios-shaker", "iPhone (simulator)", "portrait", items)
    except Exception:
        if os.path.isdir(results):
            shutil.copytree(results, os.path.join(review.folder, "ios-failures", "compact"))
        raise


def ios(review, ipa):
    local = HERE or os.environ.get("PROOF_IOS", "lease") == "local"
    if not local and (api := shireworks_api()) < 20:
        raise RuntimeError(f"the iPhone's proof needs Shireworks' API 20 (an ios lease's launch environment); "
                           f"this server's is {api}. PROOF_IOS=local for a server whose simulators are its Mac's")
    env = here_simulator() if HERE else lease("ios")
    work = None
    try:
        simulator = LocalSimulator(env["SHIREWORKS_UDID"]) if local else LeasedSimulator(env["SHIREWORKS_ID"])
        if local:
            work = tempfile.mkdtemp(prefix="proof-ios-")
            sh(["unzip", "-q", ipa, "-d", work])
            payload = os.path.join(work, "Payload")
            app = os.path.join(payload, os.listdir(payload)[0])
            simulator.install(app)
        else:
            simulator.install_ipa(ipa)
        simulator.prepare()
        if env.get("here"):
            # First boot can saturate the guest. Let the Mac start only
            # after bootstatus, installation and status-bar setup.
            if ready := os.environ.get("SHAKER_PHONE_READY"):
                with open(ready, "x"):
                    pass
            compact_on_device(review, simulator, work)
            check_project_startup(work, "--ios", app, "--udid", simulator.udid)
            return

        # This is a new install. Learn the home screen once before the first
        # launch. After terminate returns the previous app may still be on
        # screen, even for several pictures. Never use it as a new baseline.
        home = outgoing = None

        def capture(environment, wait, path, folder):
            nonlocal outgoing
            # Closed first: launched with another app in front, iOS shows a
            # "◀ <that app>" link in the status bar.
            simulator.terminate(APP["bundle"])
            before = os.path.join(folder, "before.png")
            frame = os.path.join(folder, "last.png")
            def returned():
                nonlocal home
                simulator.screenshot(before)
                first = phone_screen(before).tobytes()
                simulator.screenshot(before)
                second = phone_screen(before)
                candidate = settled_home(first, second.tobytes(), has_detail(second), home, outgoing)
                if candidate is None:
                    return False
                home = candidate
                return True
            if not wait_until(returned, 60):
                raise RuntimeError("The iPhone did not settle on the home screen in a minute")
            outgoing = None
            launched = time.time()
            pid = simulator.launch(APP["bundle"], {**HELD_ENVIRONMENT, **environment})
            # `wait` counts from the app's first picture of its own: on a busy
            # machine that alone can take longer. Two in a row: one can be of
            # the app opening over the home screen, its launch screen next.
            def drawn():
                for _ in range(2):
                    simulator.screenshot(frame)
                    if not has_drawn(frame, home):
                        return False
                return True
            started = time.time()
            shown = wait_until(drawn, 120)
            if shown:
                log(f"{os.path.basename(path)}: drawn {time.time() - started:.0f} s after its launch")
                time.sleep(wait)
                steady_shot(simulator.screenshot, frame)
            if not shown or not has_drawn(frame, home):
                if env.get("here") and pid:
                    try:
                        check_project_startup(work, "--diagnose", folder, simulator.udid, pid, str(launched))
                    except Exception as error:
                        log(f"diagnostics failed: {error}")
                raise RuntimeError("Shaker disappeared before capture" if shown else "Shaker drew nothing in 2 minutes")
            outgoing = phone_screen(frame).tobytes()
            os.replace(frame, path)

        def launcher(environment, wait, path):
            # An intermediate frame is evidence on failure, never a release picture.
            with tempfile.TemporaryDirectory(dir=review.folder) as folder:
                try:
                    capture(environment, wait, path, folder)
                except Exception:
                    name = os.path.splitext(os.path.basename(path))[0]
                    shutil.copytree(folder, os.path.join(review.folder, "ios-failures", name))
                    raise

        shoot_shaker(review, "ios", "iPhone (simulator)", "portrait", launcher, {"open": 5, "run": 25})
        simulator.terminate(APP["bundle"])
    finally:
        if work:
            shutil.rmtree(work, ignore_errors=True)
        if env.get("here"):
            sh(["xcrun", "simctl", "shutdown", env["SHIREWORKS_UDID"]], check=False)
            sh(["xcrun", "simctl", "delete", env["SHIREWORKS_UDID"]], check=False)
        else:
            release(env)


# --- macOS (a slot of Shireworks' primary macOS VM; PROOF_MAC=vm: a whole
# vanilla VM, as until 2026-11-03; --here this Mac. Either way the app
# built here, copied in)

def build_macos():
    return bazel_output("//apple/shaker_macos_application", "-c", "opt", suffix=".zip")


# What the Mac app is launched with, on a slot and a VM alike. Light, as
# every platform's shots are, whatever the session is in (the VMs' and the
# primary's come up dark, and a defaults write doesn't change a running
# session's appearance): the app's own choice. A caret that doesn't blink
# (the Pokédex's focused search field was shot mid-blink): on for a day.
# Light, in the app's argument domain (AppKit reads AppleInterfaceStyle as
# a user default): the primary's screen is shared, and its user's own
# appearance (Dark, once another run set it) is not the proof's to change.
MAC_ARGUMENTS = ["-AppleInterfaceStyle", "Light", "-NSRequiresAquaSystemAppearance", "YES",
                 "-NSTextInsertionPointBlinkPeriodOn", "100000000", "-NSTextInsertionPointBlinkPeriodOff", "0"]

# A slot's app, run by `shireworks.sh run --gui` in the primary's console
# session (its user's, not the slot's). Started by `open -n -a`, as the Dock
# starts it, so that its window is frontmost and active (started by its
# binary, it stayed behind, inactive: grey traffic lights, no vibrancy), its
# environment passed by `--env` and its arguments by `--args`; then found by
# its binary's path, which is under this slot's own home (no other slot's
# copy matches it), waited for, and ended with the exec (the server signals
# the exec's process group when the client goes, and this script ends the
# app then).
SLOT_LAUNCH = """
app=$1; shift
binary="$app/Contents/MacOS/$(basename "$app" .app)"
# Its environment for the app (LaunchServices starts it, not this shell).
set --  --args "$@"
for name in $(env | grep -oE '^(ISO_[A-Z0-9_]+|CFFIXED_USER_HOME)=' | tr -d =); do
    set -- --env "$name=$(printenv "$name")" "$@"
done
/usr/bin/open -n -a "$app" "$@" || exit 1
for _ in $(seq 1 50); do pid=$(/usr/bin/pgrep -n -f "^$binary") && break; sleep 0.2; done
[ -n "$pid" ] || exit 1
trap 'kill "$pid" 2> /dev/null; exit 0' TERM INT HUP
while kill -0 "$pid" 2> /dev/null; do sleep 1; done
"""


def macos(review, archive):
    """On a slot of Shireworks' primary macOS VM (a `mac` lease), unless
    PROOF_MAC=vm: then a whole macOS VM of its own; --here this Mac."""
    if HERE:
        macos_here(review, archive)
    elif os.environ.get("PROOF_MAC", "slot") == "vm":
        macos_vm(review, archive)
    else:
        macos_slot(review, archive)


# CoreGraphics lists windows front to back. A separate Run window is
# smaller than the editor behind it. Use the first visible normal window
# at least as large as ProjectRunWindow's minimum, including single-window runs.
MAC_WINDOW_JS = r"""
ObjC.import('CoreGraphics');
function run(argv) {
  const pid = Number(argv[0]);
  const list = ObjC.castRefToObject($.CGWindowListCopyWindowInfo(
    $.kCGWindowListOptionOnScreenOnly | $.kCGWindowListExcludeDesktopElements, 0));
  for (let i = 0; i < list.count; i++) {
    const w = list.objectAtIndex(i);
    if (ObjC.unwrap(w.objectForKey('kCGWindowOwnerPID')) !== pid) continue;
    if (ObjC.unwrap(w.objectForKey('kCGWindowLayer')) !== 0) continue;
    if (ObjC.unwrap(w.objectForKey('kCGWindowAlpha')) === 0) continue;
    const b = w.objectForKey('kCGWindowBounds');
    if (ObjC.unwrap(b.objectForKey('Width')) < 380 || ObjC.unwrap(b.objectForKey('Height')) < 360) continue;
    const number = ObjC.unwrap(w.objectForKey('kCGWindowNumber'));
    if (number > 0) return String(number);
  }
  return '';
}
"""


def capture_mac_window(window, path):
    # After a boot the window can be listed before it can be pictured.
    # Give that specific refusal another 20 seconds, looking up the ID anew.
    for attempt in range(11):
        if attempt:
            time.sleep(2)
        number = window()
        log(f"macos {os.path.basename(path)}: capture {attempt + 1}/11, window {number or 'missing'}")
        if not number:
            if 0 < attempt < 10:
                continue
            raise RuntimeError(f"no window of {APP['name']} on the screen")
        command = ["screencapture", "-x", "-o", "-l", number, path]
        result = sh(command, check=False)
        if result.returncode == 0:
            return
        message = (result.stdout + result.stderr).strip()
        if message != "could not create image from window" or attempt == 10:
            raise failed(command, result)
        log(f"macos {os.path.basename(path)}: {message}, looking up the window again")


def macos_here(review, archive):
    """--here: this Mac's own screen (GitHub's `xcode-27` runner, its screen
    made Shireworks' slots' 1920 by 1200 by tools/ci/proof.sh): the app
    unzipped here, opened as the Dock opens it, pictured by its window alone
    (`screencapture -l`: no shadow, nothing behind), with a home of the
    proof's own (CFFIXED_USER_HOME), as on a slot."""
    # Its real path: /var/folders is /private/var/folders to a running
    # app, which pgrep finds by its binary's path.
    if ready := os.environ.get("SHAKER_PHONE_READY"):
        if not wait_until(lambda: os.path.isfile(ready), 480):
            raise RuntimeError("The iPhone did not finish starting in eight minutes")
        log("iPhone ready, starting Mac window checks")
    work = os.path.realpath(tempfile.mkdtemp(prefix="proof-macos-"))
    home = os.path.join(work, "home")
    os.makedirs(home)
    script = os.path.join(work, "window.js")
    with open(script, "w") as file:
        file.write(MAC_WINDOW_JS)
    sh(["ditto", "-x", "-k", archive, work])
    bundle = os.path.join(work, f"{APP['name']}.app")
    running = {}

    def alive(pid):
        return subprocess.run(["kill", "-0", str(pid)], capture_output=True).returncode == 0

    def stop():
        pid = running.pop("pid", None)
        child = running.pop("child", None)
        if child is not None:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
            return
        if pid:
            subprocess.run(["kill", str(pid)], capture_output=True)
            if not wait_until(lambda: not alive(pid), 10):
                subprocess.run(["kill", "-9", str(pid)], capture_output=True)

    def window():
        pid = running.get("pid")
        return sh(["osascript", "-l", "JavaScript", script, str(pid)], check=False).stdout.strip() if pid else ""

    def shoot(path):
        # Publish only a completed shot. Review.cell counts files by name.
        with tempfile.TemporaryDirectory(dir=os.path.dirname(path)) as folder:
            candidate = os.path.join(folder, os.path.basename(path))
            for attempt in range(3):
                capture_mac_window(window, candidate)
                if not flat(candidate):
                    break
                log(f"macos {os.path.basename(path)}: a flat capture (try {attempt + 1} of 3)")
                time.sleep(2)
            if flat(candidate):
                raise RuntimeError(f"No detail in Mac review {os.path.basename(path)}")
            if os.path.basename(path) == "projects.png":
                deadline = time.monotonic() + 45
                while not json.loads(sh([helper, "gallery", candidate]).stdout):
                    if time.monotonic() >= deadline:
                        raise RuntimeError("Missing thumbnails in the Mac gallery")
                    time.sleep(0.5)
                    capture_mac_window(window, candidate)
            cut_corners(candidate)
            os.replace(candidate, path)

    def launch_editor(directory, stamp, document=None):
        stop()
        executable = sh(["plutil", "-extract", "CFBundleExecutable", "raw", "-o", "-",
                         os.path.join(bundle, "Contents", "Info.plist")]).stdout.strip()
        binary = os.path.join(bundle, "Contents", "MacOS", executable)
        command = ["open", "-n", "-a", bundle]
        if document is not None:
            command.append(document)
        for key, value in {"CFFIXED_USER_HOME": directory, "HOME": directory, **HELD_ENVIRONMENT,
                           "ISO_SHAKER_PROJECTS_PROBE": stamp}.items():
            command += ["--env", f"{key}={value}"]
        sh(command + ["--args", *MAC_ARGUMENTS, "-AppleShowScrollBars", "WhenScrolling",
                      "-ApplePersistenceIgnoreState", "YES"])

        def started():
            found = subprocess.run(["pgrep", "-n", "-f", f"^{re.escape(binary)}([[:space:]]|$)"], capture_output=True, text=True).stdout.strip()
            if found:
                running["pid"] = int(found)
            return bool(found)
        if not wait_until(started, 30):
            raise RuntimeError(f"{APP['name']} didn't start")
        if not wait_until(lambda: window() != "", 60):
            raise RuntimeError(f"no window of {APP['name']} in a minute")
        proof = os.path.join(directory, "Library/Application Support/shaker", f".startup-{stamp}.json")

        def opened():
            if not os.path.exists(proof):
                return False
            with open(proof) as stream:
                receipt = json.load(stream)
            if receipt["errors"]:
                raise RuntimeError("Shaker could not load Examples")
            return receipt["document"] == ["opened"] if document else receipt["rows"] == ["Examples"]
        if not wait_until(opened, 60):
            raise RuntimeError("Shaker did not present the requested project")

    import uuid
    version = sh(["sw_vers", "-productVersion"]).stdout.strip()
    identity = "macos-shaker"
    pictures = review.dir(identity)
    items = []

    def picture(key, title):
        time.sleep(2)
        filename = key + ".png"
        steady_shot(shoot, os.path.join(pictures, filename), tries=4, pause=0.75)
        items.append((title, filename))

    try:
        helper = apple_review(work)
        launch_editor(home, str(uuid.uuid4()).upper())
        picture("projects", "Projects")
        for module, screen, editor, title in [
                ("Game2048", "game2048", "editor", "2048"),
                ("Pokedex", "pokedex", "project", "Pokédex")]:
            stop()
            directory = os.path.join(work, module)
            os.mkdir(directory)
            # The document name is visible in the sidebar. Keep it stable
            # across reviews, inside each run's new private directory.
            stamp = str(uuid.uuid5(uuid.NAMESPACE_URL, "https://github.com/AttilaTheFun/shaker/Examples/" + module)).upper()
            document = os.path.join(directory, "Launch-" + stamp + ".shaker")
            original = sh([helper, "stage", os.path.join(bundle, "Contents/Resources/Examples.zip"),
                           os.path.join(ROOT, "Examples"), document, module]).stdout
            launch_editor(directory, stamp, document)
            picture(editor, title + " package in Shaker")
            stop()
            sh([helper, "verify", document], input=original)
            # A separately built product is evidence about the shipped
            # Swift, not a simulated approval of Shaker's native Run dialog.
            options = ["xcrun", "swift", "build", "--package-path", document,
                       "--scratch-path", os.path.join(directory, "scratch"), "--jobs", "2"]
            sh([*options, "--product", module], timeout=240)
            output = sh([*options, "--show-bin-path"]).stdout.strip()
            binary = os.path.join(output, module)
            env = {**os.environ, **HELD_ENVIRONMENT, "HOME": directory, "CFFIXED_USER_HOME": directory,
                   "ISO_SHAKER_CANNED_NETWORK": "1"}
            with open(os.path.join(directory, "launch.log"), "w") as stream:
                guest = subprocess.Popen([binary, *MAC_ARGUMENTS, "-ApplePersistenceIgnoreState", "YES"],
                                         cwd=directory, env=env, stdout=stream, stderr=stream)
            running.update(pid=guest.pid, child=guest)
            if not wait_until(lambda: guest.poll() is not None or bool(window()), 60) or guest.poll() is not None:
                raise RuntimeError(f"No Mac window for {module}")
            picture(screen, title + " built independently from the bundled Swift source")
            stop()
            sh([helper, "verify", document], input=original)
        review.cell(identity, f"Mac (macOS {version})", "landscape", items)
        check_project_startup(work, "--mac", bundle)
    finally:
        stop()
        shutil.rmtree(work, ignore_errors=True)


def macos_slot(review, archive):
    """The Mac's pictures on a slot: the app unzipped in the slot's home, run
    by `exec --gui` (one GUI run at a time on the primary, the server
    queueing the others' turns) and pictured by `screenshot --window`, which
    the server crops to the app's frontmost window.

    The primary is shared and lives on, where a VM lease was fresh: what
    the app keeps goes to a home of the proof's own (CFFIXED_USER_HOME, which
    Foundation's home directory, Application Support and the defaults
    follow), not the console user's, so Shaker's projects and
    defaults start as on a fresh VM; and the scroll bars are set in the
    app's argument domain rather than the session's defaults."""
    env = lease("mac")
    slot = env["SHIREWORKS_ID"]
    running = []

    def run(*command, check=True):
        return sh([SHIREWORKS, "run", slot, "--", *command], check=check)

    def stop():
        # The exec's client ended: the server ends its process group (TERM,
        # then KILL), so the app with it.
        while running:
            process = running.pop()
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()

    work = f"/tmp/shaker-proof-{slot}"
    home = f"{work}/home"
    name = APP["name"]
    try:
        apps = run("/bin/sh", "-c", 'printf %s "$HOME"').stdout.strip()
        sh([SHIREWORKS, "put", slot, archive, "shaker.zip"])
        run("/bin/sh", "-c", 'rm -rf "$1.app" && /usr/bin/ditto -x -k shaker.zip . && rm shaker.zip', "unzip", name)
        # The slot's user makes it; the console user's app writes in it.
        run("/bin/sh", "-c", 'rm -rf "$1" && mkdir -p "$1/home" && chmod 777 "$1" "$1/home"', "work", work)
        logs = tempfile.mkdtemp(prefix="proof-macos-")

        def shoot(path):
            # A window's capture can come back all black, between two good
            # ones: a flat picture is taken again.
            for attempt in range(3):
                sh([SHIREWORKS, "screenshot", slot, path, f"--window={APP['bundle']}"])
                if not flat(path):
                    break
                log(f"macos {os.path.basename(path)}: a flat capture (try {attempt + 1} of 3)")
                time.sleep(2)
            cut_corners(path)

        def launcher(environment, wait, path):
            stop()
            variables = {"CFFIXED_USER_HOME": home, **HELD_ENVIRONMENT, **environment}
            command = [SHIREWORKS, "run", slot, "--gui", *(f"--env={k}={v}" for k, v in variables.items()), "--",
                       "/bin/sh", "-c", SLOT_LAUNCH, "launch", f"{apps}/{name}.app",
                       *MAC_ARGUMENTS, "-AppleShowScrollBars", "WhenScrolling", "-ApplePersistenceIgnoreState", "YES"]
            output = open(os.path.join(logs, "shaker.log"), "ab")
            process = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT)
            running.append(process)
            # Its window once the GUI turn is the slot's (another slot's run
            # may hold it): until then the screenshot is refused.
            probe = os.path.join(logs, "window.png")
            deadline = time.time() + 900
            while subprocess.run([SHIREWORKS, "screenshot", slot, probe, f"--window={APP['bundle']}"],
                                 capture_output=True).returncode != 0:
                if process.poll() is not None:
                    raise RuntimeError(f"{name} ended ({process.returncode}) before its window showed: {output.name}")
                if time.time() > deadline:
                    raise RuntimeError(f"no window of {name} in 15 minutes")
                time.sleep(1)
            time.sleep(wait)
            shoot(path)

        shoot_shaker(review, "macos", "Mac (macOS 27 VM)", "landscape", launcher, {"open": 6, "run": 30})
    finally:
        stop()
        # The proof's folder outlives the slot (it's the primary's /tmp, not
        # the slot's home): the console user's files in it removed by that
        # user (a GUI turn), then the folder by the slot's.
        sh([SHIREWORKS, "run", slot, "--gui", "--", "/bin/rm", "-rf", home], check=False)
        run("/bin/rm", "-rf", work, check=False)
        release(env)


def macos_vm(review, archive):
    env = lease("macos")
    name = APP["name"]
    try:
        scp(env, archive, "/tmp/shaker.zip")
        ssh(env, f"cd /tmp && rm -rf {name}.app && ditto -x -k shaker.zip .")
        # The app's window, where the screenshot is cropped to (window_rect.swift).
        helper = os.path.join(tempfile.mkdtemp(prefix="proof-macos-"), "window_rect")
        sh(["swiftc", "-O", "-target", "arm64-apple-macos14", os.path.join(ROOT, "tools", "proof", "window_rect.swift"), "-o", helper])
        scp(env, helper, "/tmp/window_rect")
        # Scroll bars as overlays, shown only while scrolling. "Automatic" (the
        # default) chose by the pointing devices it saw, so one lease drew
        # legacy scroll bars, which take the sidebar's width, and another
        # didn't. Set before the app opens, which reads it as it starts, by
        # runner itself (the SSH session's user): under `launchctl asuser`
        # it was root's, and runner's apps never saw it.
        ssh(env, "defaults write -g AppleShowScrollBars -string WhenScrolling")
        shown = ssh(env, "defaults read -g AppleShowScrollBars", check=False).stdout.strip()
        if shown != "WhenScrolling":
            raise RuntimeError(f"AppleShowScrollBars is {shown!r}, not WhenScrolling")

        def shoot(path):
            machine_shot(env, path)
            rect = ssh(env, f"sudo launchctl asuser $(id -u runner) /tmp/window_rect {name}", check=False).stdout.split()
            if len(rect) == 4:
                x, y, w, h = map(int, rect)
                crop(path, (x, y, x + w, y + h))
                cut_corners(path)

        def launcher(environment, wait, path):
            ssh(env, f"pkill -x {name}; sleep 1", check=False)
            flags = " ".join(f"--env {k}={shlex.quote(v)}" for k, v in {**HELD_ENVIRONMENT, **environment}.items())
            ssh(env, f"sudo launchctl asuser $(id -u runner) open -n {flags} /tmp/{name}.app"
                f" --args {shlex.join(MAC_ARGUMENTS)}")
            time.sleep(wait)
            shoot(path)

        shoot_shaker(review, "macos", "Mac (macOS 27 VM)", "landscape", launcher, {"open": 6, "run": 30})
        ssh(env, f"pkill -x {name}", check=False)
    finally:
        release(env)


# --- Android (an emulator lease)

def build_android(abi=None):
    """The app, for `abi` if given (x86_64, for GitHub's Ubuntu runner's
    emulator, once the compiler it carries has an x86_64 build: it is
    arm64's alone today)."""
    flags = ["-c", "opt"] + ([f"--android_platforms=@rules_android//:{abi}"] if abi else [])
    return bazel_output("//android/shaker_android_application:shaker_android_application_apk", *flags, suffix="_apk.apk")


def android(review, apk):
    """On an emulator leased from Shireworks, or --here the one this
    machine's adb sees (PROOF_ADB, PROOF_ANDROID_SERIAL: GitHub's Ubuntu
    runner's, tools/ci/hosted_android_emulator.sh)."""
    env = None if HERE else lease("android")
    try:
        if HERE:
            adb = [os.environ.get("PROOF_ADB", "adb"), "-s", os.environ["PROOF_ANDROID_SERIAL"]]
        else:
            adb = [SHIREWORKS, "adb", env["SHIREWORKS_ID"]]
        bundle = APP["bundle"]
        sh(adb + ["install", "-r", apk])
        sh(adb + ["shell", "pm", "clear", bundle], check=False)

        def launcher(environment, wait, path):
            sh(adb + ["shell", "am", "force-stop", bundle], check=False)
            arguments = []
            for key, value in environment.items(): arguments += ["--es", key, value]
            # adb shell joins its arguments into one line for the device's sh.
            sh(adb + ["shell", "am", "start", "-n", f"{bundle}/.MainActivity", *map(shlex.quote, arguments)])
            time.sleep(wait)
            shot(path)

        # Light, as every platform's shots are.
        sh(adb + ["shell", "cmd", "uimode", "night", "no"], check=False)
        # UTC, as every platform's pictures (HELD_ENVIRONMENT).
        sh(adb + ["shell", "cmd", "alarm", "set-timezone", "UTC"], check=False)
        # The status bar is cropped off every picture, as the desktops' shots
        # are cropped to the app's window: SystemUI's demo mode held it still
        # one run and not the next (the cellular icon drawn two ways, then the
        # Wi-Fi icon gone, then no status bar at all, on one emulator image),
        # and every such run changed every Android picture. Its height is
        # the phone's own (the statusBars inset: 63 px on the 420 dpi phone).
        # Android 13 (Waydroid's, on Nimbus' runners) names it
        # ITYPE_STATUS_BAR, later ones statusBars.
        windows = sh(adb + ["shell", "dumpsys", "window"], check=False).stdout
        inset = re.search(r"type=(?:statusBars|ITYPE_STATUS_BAR) frame=\[0,0\]\[\d+,(\d+)\]", windows)
        if not inset:
            raise SystemExit("proof: no status bar inset in the Android phone's dumpsys window")
        status_bar = int(inset.group(1))

        def shot(path):
            if HERE:
                with open(path, "wb") as file:
                    subprocess.run(adb + ["exec-out", "screencap", "-p"], stdout=file, check=True)
            else:
                machine_shot(env, path)
            from PIL import Image
            image = Image.open(path)
            image.crop((0, status_bar, image.width, image.height)).save(path)
        if HERE:
            from PIL import Image
            name = "android-shaker"
            output = os.path.abspath(review.dir(name))
            with tempfile.TemporaryDirectory(prefix="proof-android-") as work:
                driver = os.path.join(work, "android-review")
                sh(["swiftc", "-swift-version", "6", "-parse-as-library",
                    "tools/proof/AndroidReview.swift", "tools/proof/AndroidReviewMain.swift",
                    "-o", driver], timeout=120)
                result = sh([driver], env=dict(os.environ, PROOF_ANDROID_PACKAGE=bundle,
                                               PROOF_ANDROID_CAPTURES=output), timeout=600)
                print(result.stdout, end="", flush=True)
            receipt = os.path.join(output, "shots.json")
            with open(receipt) as file:
                items = [(shot["name"], shot["capture"]) for shot in json.load(file)]
            os.remove(receipt)
            for _, filename in items:
                path = os.path.join(output, filename)
                with Image.open(path) as image:
                    image.crop((0, status_bar, image.width, image.height)).save(path)
            review.cell(name, "Android phone (emulator)", "portrait", items)
            return
        # The first launch after an install shows the splash a while longer.
        launcher({}, 8, os.path.join(tempfile.mkdtemp(), "warm.png"))
        shoot_shaker(review, "android", "Android phone (emulator)", "portrait", launcher, {"open": 6, "run": 30})
        sh(adb + ["shell", "am", "force-stop", bundle], check=False)
    finally:
        release(env)


# --- The web (the optimized site loaded through a private DevTools pipe)

def build_web(toolchain):
    """Shaker's whole site (the splash page and Shaker under
    app/), with the in-browser compiler staged from `toolchain`
    (package_site.sh)."""
    work = tempfile.mkdtemp(prefix="proof-web-")
    sh([os.path.join(ROOT, "tools", "shaker", "package_site.sh"), "--toolchain-from", toolchain,
        "--out", os.path.join(work, "site.tar.gz")])
    os.makedirs(os.path.join(work, "site"))
    sh(["tar", "-xzf", os.path.join(work, "site.tar.gz"), "-C", os.path.join(work, "site")])
    return os.path.join(work, "site")


def web(review, site):
    with tempfile.TemporaryDirectory(prefix="proof-web-review-") as work:
        driver = os.path.join(work, "web-review")
        sh(["swiftc", "-swift-version", "6", "-parse-as-library", "-j", "2",
            "tools/browser_check/Chrome.swift", "tools/browser_check/Site.swift",
            "tools/browser_check/Editor.swift", "tests/e2e/WebReview.swift",
            "-o", driver], timeout=120)
        result = sh([driver, os.path.abspath(site), os.path.abspath(review.folder)],
                    env=dict(os.environ, **HELD_ENVIRONMENT), timeout=900)
        print(result.stderr, end="", flush=True)
        for cell in json.loads(result.stdout):
            review.cell(cell["name"], cell["device"], cell["orientation"], cell["shots"])


# --- Linux (packaged in a Linux container by tools/ci/proof.sh, run on a leased VM)

def build_linux(packaged):
    """The app packaged already: `<packaged>/shaker-linux.tgz` (CI's,
    from a container: tools/ci/proof.sh, when PROOF_PLATFORMS names linux)."""
    if not packaged:
        raise SystemExit("proof: Linux needs --linux-packages (the app packaged in a Linux container, as tools/ci/proof.sh does)")
    return os.path.join(packaged, "shaker-linux.tgz")


def linux(review, package):
    env = lease("linux", "--config=dev")
    try:
        scp(env, package, "/tmp/shaker-linux.tgz")
        ssh(env, "cd /tmp && tar -xzf shaker-linux.tgz")
        ssh(env, "sudo apt-get install -y -q libsdl2-2.0-0 libsdl2-ttf-2.0-0 libwebkit2gtk-4.1-0 libgtk-3-0t64 libcurl4t64 >/dev/null")
        # The window maximized (ISO_WINDOW_MAXIMIZED, the Linux host's): at
        # its own 1100x720 it sat small in the VM's 1920x1080 desktop, which
        # the crop below kept around it.
        session = "XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 DISPLAY=:0 ISO_WINDOW_MAXIMIZED=1"
        kill = "for p in $(pgrep -x shaker) $(pgrep -x shaker_wasm); do kill $p; done"

        def shoot(path):
            machine_shot(env, path)
            # Below GNOME's top bar (its clock) and right of its dock: the
            # maximized window, its title bar included.
            from PIL import Image
            width, height = Image.open(path).size
            crop(path, (67, 32, width, height))

        def launcher(environment, wait, path):
            ssh(env, f"{kill}; sleep 1", check=False)
            assignments = " ".join(f"{k}={shlex.quote(v)}" for k, v in environment.items())
            ssh(env, f"cd /tmp && ({session} {assignments} nohup /tmp/shaker-linux/run.sh >/tmp/shaker.log 2>&1 &)")
            time.sleep(wait)
            shoot(path)

        shoot_shaker(review, "linux", "Ubuntu 26.04 (VM, llvmpipe)", "landscape", launcher, {"open": 8, "run": 50})
        ssh(env, kill, check=False)
    finally:
        release(env)


# --- Windows (built and run on a leased VM with the Swift build layer)

def build_windows():
    """What the Windows VM takes from here: the Shaker SDK and the wasm
    SDK's sysroot and static stdlib (platform-independent files; the VM's
    own Swift toolchain gives the frontend and wasm-ld), and this checkout."""
    work = tempfile.mkdtemp(prefix="proof-windows-")
    sdk = bazel_output("//apple/shaker_ios_application:shaker_sdk", "-c", "opt")
    toolchain = bazel_output("//shared/compiler:toolchain", "-c", "opt")
    environment = dict(os.environ, COPYFILE_DISABLE="1")
    sh(["tar", "--no-xattrs", "-czhf", os.path.join(work, "shaker_sdk.tgz"), "-C", os.path.dirname(sdk), os.path.basename(sdk)], env=environment)
    sh(["tar", "--no-xattrs", "-czhf", os.path.join(work, "wasm_data.tgz"), "-C", os.path.join(toolchain, "shaker_toolchain"), "data"], env=environment)
    source = os.path.join(work, "shaker-src.tgz")
    sh(f"git ls-files -co --exclude-standard -z | tar --no-xattrs -czf {shlex.quote(source)} --null -T -", env=environment)
    return {"sdk": os.path.join(work, "shaker_sdk.tgz"), "data": os.path.join(work, "wasm_data.tgz"), "source": source}


# PowerShell, with $bin the module's bazel-bin: the app in the disposable run
# as it would ship: its executables with the DLLs their runfiles name beside
# them, version.txt, and the compiler beside the app: the VM's Swift
# toolchain's frontend, wasm-ld, macro plugin server and plugins with the
# DLLs they load (Windows' toolchain keeps them all in usr\bin), the wasm
# SDK's data and the Shaker SDK from the build machine.
def windows_package(version, run):
    executables = ["shaker.exe", "shaker_wasm_loader.exe"]
    return "; ".join([
        f"$out = \"$bin\\windows\\shaker_windows_application\"; $app = '{run}\\app'",
        "New-Item -ItemType Directory -ErrorAction Stop $app | Out-Null",
        "Copy-Item " + ", ".join(f"\"$out\\{e}\"" for e in executables) + " $app",
        "Copy-Item \"$bin\\shared\\app\\Examples.zip\" $app -ErrorAction Stop",
        "foreach ($m in " + ", ".join(f"'{e}'" for e in executables) + ") { Get-Content \"$out\\$m.runfiles_manifest\" | "
        "ForEach-Object { $real = $_.Substring($_.IndexOf(' ') + 1); if ($real.EndsWith('.dll')) { Copy-Item $real $app -Force } } }",
        f"Set-Content \"$app\\version.txt\" '{version}'",
        "$tc = (Get-ChildItem \"$env:LOCALAPPDATA\\Programs\\Swift\\Toolchains\" | Select-Object -First 1).FullName + '\\usr\\bin'",
        "New-Item -ItemType Directory -Force \"$app\\shaker_toolchain\\usr\\bin\" | Out-Null",
        "Copy-Item \"$tc\\swift-frontend.exe\", \"$tc\\wasm-ld.exe\", \"$tc\\*.dll\" \"$app\\shaker_toolchain\\usr\\bin\"",
        f"tar -xzf {run}\\wasm_data.tgz -C \"$app\\shaker_toolchain\"",
        f"tar -xzf {run}\\shaker_sdk.tgz -C $app",
    ])


def windows(review, builds):
    import uuid
    from pathlib import Path

    token = str(uuid.uuid4()).upper()
    run = "C:\\proof\\" + token
    upload = run.replace("\\", "/")
    task = "ShakerProof-" + token
    env = lease("windows", "--config=swift-6.3.2")
    ps = lambda command, check=True: ssh(env, command, check)
    stop = (f"Get-Process -Name shaker,shaker_wasm_loader -ErrorAction SilentlyContinue | "
            f"Where-Object {{ $_.Path -in @('{run}\\app\\shaker.exe','{run}\\app\\shaker_wasm_loader.exe') }} | "
            "Stop-Process -ErrorAction SilentlyContinue")
    try:
        # All uploads, tasks, user files and build inputs belong to this
        # run. Never mirror over a checkout or remove any existing profile.
        ps(f"$ErrorActionPreference = 'Stop'; New-Item -ItemType Directory -Path '{run}' | Out-Null; "
           f"New-Item -ItemType Directory -Path '{run}\\src','{run}\\profile','{run}\\tmp' | Out-Null; "
           f"[IO.File]::WriteAllText('{run}\\.disposable','{token}',[Text.Encoding]::ASCII)")
        for path in builds.values():
            scp(env, path, f"{upload}/{os.path.basename(path)}")
        # The Windows build layer supplies Python for rules_swift.
        ps(f"tar -xzf {run}\\shaker-src.tgz -C {run}\\src")
        # Bazel in MSVC's environment (SwiftPM finds link.exe there) with Git's
        # bash for genrules, and Git's find, cp and od ahead of Windows' find
        # (rules_swift_package_manager runs them). Repository rules see the
        # environment only through --repo_env: Swift's SDKROOT and MSVC's.
        build = os.path.join(tempfile.mkdtemp(prefix="proof-windows-"), "build.cmd")
        repo_env = " ".join("--repo_env=" + name for name in [
            "SDKROOT", "PATH", "INCLUDE", "LIB", "LIBPATH", "UniversalCRTSdkDir", "UCRTVersion",
            "WindowsSdkDir", "WindowsSDKVersion", "VCToolsInstallDir", "VCINSTALLDIR", "VSINSTALLDIR"])
        Path(build).write_text("\r\n".join([
            "@echo off",
            'call "C:\\Program Files (x86)\\Microsoft Visual Studio\\2022\\BuildTools\\VC\\Auxiliary\\Build\\vcvarsall.bat" arm64 >nul',
            'set "BAZEL_SH=C:\\Program Files\\Git\\bin\\bash.exe"',
            'set "PATH=%PATH:C:\\WINDOWS\\system32;=C:\\Program Files\\Git\\usr\\bin;C:\\WINDOWS\\system32;%"',
            f"cd /d {run}\\src",
            # The command, then its arguments.
            "set command=%1",
            "shift",
            # Startup option, then the command, its --repo_env flags (`info`
            # must see the same ones to name the same output base), then the rest.
            f"bazel --output_user_root=C:/b %command% {repo_env} %1 %2 %3 %4 %5 %6 %7 %8 %9",
        ]) + "\r\n")
        scp(env, build, f"{upload}/build.cmd")
        ps(f"cmd /c {run}\\build.cmd build -c opt //windows/shaker_windows_application:shaker "
           "//windows/shaker_windows_application:shaker_wasm_loader")
        ps(f"$bin = (cmd /c {run}\\build.cmd info -c opt bazel-bin 2>$null | Select-Object -Last 1); "
           + windows_package(review.version, run))

        scripts = tempfile.mkdtemp(prefix="proof-windows-run-")

        def powershell_string(value):
            # ASCII only, whatever the console's code page: other characters
            # as [char] codes ("Pokédex").
            return '"' + "".join(c if ord(c) < 128 and c not in '"$`' else f"$([char]0x{ord(c):X})" for c in value) + '"'

        # The foreground window's visible bounds (DWM's, without the shadow)
        # within the desktop's work area (the screen less the taskbar), read
        # in the desktop's session as the launch is: what a screenshot is
        # cropped to, so the taskbar's clock and the wallpaper don't count. A
        # window taller than the screen reaches behind the taskbar.
        rect_script = os.path.join(scripts, "rect.ps1")
        Path(rect_script).write_text("\r\n".join([
            'Add-Type @"',
            "using System; using System.Runtime.InteropServices;",
            "public static class ProofWindow {",
            '  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();',
            '  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr w, int a, out Rect r, int s);',
            '  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(int a, int b, ref Rect r, int c);',
            "  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }",
            "}",
            '"@',
            "$r = New-Object ProofWindow+Rect",
            "[ProofWindow]::DwmGetWindowAttribute([ProofWindow]::GetForegroundWindow(), 9, [ref]$r, 16) | Out-Null",
            "$w = New-Object ProofWindow+Rect",
            "[ProofWindow]::SystemParametersInfo(0x30, 0, [ref]$w, 0) | Out-Null",
            f'"$([Math]::Max($r.L, $w.L)) $([Math]::Max($r.T, $w.T)) $([Math]::Min($r.R, $w.R)) $([Math]::Min($r.B, $w.B))" | Set-Content {run}\\rect.txt',
        ]) + "\r\n")
        scp(env, rect_script, f"{upload}/rect.ps1")

        def window_box():
            ps(f"if (Test-Path {run}\\rect.txt) {{ Remove-Item {run}\\rect.txt }}; "
               f"schtasks /create /f /tn {task}-Rect /tr 'powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File {run}\\rect.ps1' "
               f"/sc once /st 23:59 /ru runner /it | Out-Null; schtasks /run /tn {task}-Rect | Out-Null", check=False)
            for _ in range(10):
                time.sleep(1)
                found = ssh(env, f"if (Test-Path {run}\\rect.txt) {{ Get-Content {run}\\rect.txt }}", check=False).stdout.split()
                if len(found) == 4:
                    return tuple(map(int, found))
            return None

        def launcher(environment, wait, path):
            # The logged-in desktop session runs it (SSH's has no desktop),
            # through a task: a script of its own, copied in, sets the
            # environment and starts the app.
            script = os.path.join(scripts, "run.ps1")
            Path(script).write_text("\r\n".join(
                ["$ErrorActionPreference = 'Stop'", f"Set-Location '{run}\\app'",
                 f"$env:USERPROFILE = '{run}\\profile'", "$env:LOCALAPPDATA = $env:USERPROFILE",
                 "$env:APPDATA = $env:USERPROFILE", f"$env:TEMP = '{run}\\tmp'", "$env:TMP = $env:TEMP",
                 f"$env:SHAKER_DISPOSABLE_WINDOWS_PROOF = '{token}'"]
                + [f"$env:{k} = {powershell_string(v)}" for k, v in environment.items()]
                + ["Start-Process .\\shaker.exe"]) + "\r\n")
            scp(env, script, f"{upload}/run.ps1")
            ps(f"{stop}; "
               f"schtasks /create /f /tn {task} /tr 'powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File {run}\\run.ps1' "
               f"/sc once /st 23:59 /ru runner /it | Out-Null; schtasks /run /tn {task} | Out-Null")
            time.sleep(wait)
            shoot(path)

        def shoot(path):
            machine_shot(env, path)
            box = window_box()
            if box:
                # Less the window's outer pixel, its border, which blends
                # with the desktop behind it differently from run to run.
                left, top, right, bottom = box
                crop(path, (left + 1, top + 1, right - 1, bottom - 1))

        # The first launch after packaging is scanned by Windows first: longer.
        launcher({}, 30, os.path.join(tempfile.mkdtemp(), "warm.png"))
        shoot_shaker(review, "windows", "Windows 11 (VM, ARM64)", "landscape", launcher, {"open": 12, "run": 60})
    finally:
        try:
            ps(f"{stop}; schtasks /delete /f /tn {task}; schtasks /delete /f /tn {task}-Rect", check=False)
        finally:
            release(env)


PLATFORMS = {
    "ios": (build_ios, ios), "macos": (build_macos, macos), "android": (build_android, android),
    "web": (None, web), "linux": (build_linux, linux), "windows": (build_windows, windows),
}


def keep(built, folder):
    """--build-to: a platform's build copied into `folder`: shaker.<ipa|zip|apk>,
    or shaker/ (a web site), for a run elsewhere to take --from.
    (Windows' build is its VM's, and Linux's a package already: neither is
    kept so.)"""
    os.makedirs(folder, exist_ok=True)
    if os.path.isdir(built):
        shutil.copytree(built, os.path.join(folder, "shaker"), dirs_exist_ok=True)
    else:
        shutil.copyfile(built, os.path.join(folder, "shaker" + os.path.splitext(built)[1]))
    log(f"kept Shaker in {folder}")


def kept(folder):
    """--from: what --build-to kept in `folder`."""
    for entry in sorted(os.listdir(folder)):
        if os.path.splitext(entry)[0] == "shaker":
            return os.path.join(folder, entry)
    raise SystemExit(f"proof: no Shaker in {folder}")


def main():
    global HERE
    parser = argparse.ArgumentParser()
    parser.add_argument("platforms", nargs="*", default=list(PLATFORMS))
    parser.add_argument("--review", required=True)
    parser.add_argument("--commit", default=sh(["git", "rev-parse", "HEAD"], check=False).stdout.strip() or os.environ.get("GITHUB_SHA", ""))
    parser.add_argument("--version", default=None)
    parser.add_argument("--quick", action="store_true",
                        help="mark the runs a quick proof's, which never stands for a release (the screens are the same)")
    parser.add_argument("--web-toolchain", default=None,
                        help="a staged in-browser compiler (an earlier site's app/toolchain) for the web Shaker")
    parser.add_argument("--linux-packages", default=None,
                        help="the Linux app packaged already (<dir>/shaker-linux.tgz): CI's, from a container")
    parser.add_argument("--held", action="append", default=[], metavar="PLATFORM=FILE",
                        help="a lease you hold, its `shireworks.sh lease` output in FILE: used, not released")
    parser.add_argument("--here", action="store_true",
                        help="picture on this machine, nothing leased (CI's proof on GitHub's runners)")
    parser.add_argument("--android-abi", default=None, help="the Android app built for this ABI (x86_64)")
    parser.add_argument("--build-to", default=None, metavar="DIR",
                        help="build the platforms' apps into DIR/<platform>/ and stop, for --from elsewhere")
    parser.add_argument("--from", dest="built", default=None, metavar="DIR",
                        help="picture the apps --build-to kept in DIR/<platform>/ rather than building them")
    args = parser.parse_args()
    HERE = args.here
    held.update(item.split("=", 1) for item in args.held)
    version = args.version or re.search(r'version_name = "([^"]+)"', open(os.path.join(
        ROOT, "android/shaker_android_application/BUILD.bazel")).read()).group(1)
    review = Review(args.review, args.commit, version, quick=args.quick)
    log(f"{version} at {args.commit[:10]}: platforms {', '.join(args.platforms)}")

    # This machine's builds first (Bazel runs one command a workspace at a
    # time); Linux's and Windows' are made where they run, so in their threads.
    builds = {}
    for name in args.platforms:
        make, _ = PLATFORMS[name]
        if args.built:
            builds[name] = lambda folder=os.path.join(args.built, name): kept(folder)
        elif name == "web":
            if not args.web_toolchain:
                raise SystemExit("the web needs --web-toolchain (an earlier site's app/toolchain)")
            builds[name] = lambda toolchain=os.path.abspath(args.web_toolchain): build_web(toolchain)
        elif name == "linux":
            builds[name] = lambda packaged=args.linux_packages: build_linux(packaged)
        elif name == "windows":
            builds[name] = make
        else:
            log(f"building {name}")
            built = make(args.android_abi) if name == "android" else make()
            builds[name] = lambda built=built: built
    if args.build_to:
        for name in args.platforms:
            keep(builds[name](), os.path.join(args.build_to, name))
        return

    def run(name):
        try:
            PLATFORMS[name][1](review, builds[name]())
        except BaseException as error:
            with lock:
                failures.append(f"{name}: {error}")
            log(f"FAILED: {error}")

    threads = [threading.Thread(target=run, args=(name,), name=name) for name in args.platforms]
    for thread in threads: thread.start()
    for thread in threads: thread.join()
    log("done" if not failures else f"{len(failures)} missing or failed: {failures}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
