# Orbit · The Lost Chord

Six worlds are singing out of tune. Step off the Meadow, follow the sound
and bring all six voices home. After the first flight, listen for the
overtones. Each changes what you hear on the next trip.

## Fly in Shaker

On Mac, select **Orbit** in the sidebar and choose **Project → Run** (⌘R).
The game opens in a separate window. If Orbit is hidden, choose **File →
Examples → Show Orbit**. If that menu is missing, choose **SwiftUI** in
**Settings → Rendering** and reopen Shaker.

On iPhone or iPad, open **Orbit** and tap **Run**.

Shaker includes the game and its Swift source. You can fly offline from
the first launch. **Orbit** in the sidebar is your editable copy. The
**Examples** project beside it contains Slalom and Reading Room.

Updates keep your files. To try the latest source without disturbing your
copy, Control-click **Orbit** on Mac and choose **Save Fresh Copy of Orbit…**.
Your current project stays open. Select the new folder in the sidebar
(**Orbit Copy** by default), then choose **Project → Run**.
On iPhone or iPad, choose **+ → New Project…**, pick the **Orbit** template
and give the new project a different name. Tap **Run** in the new project.

Each folder has its own **Continue** in Shaker on that device. To find a
checkpoint from before the update, select the original **Orbit** in the Mac
sidebar or in **Projects** on iPhone or iPad and choose **Run**.
Inline previews keep progress temporarily.

In a browser, two tabs playing the same copy can reach different bells.
If another tab saved first, pause and choose **Open newer save** to leave
your current flight and fly from its checkpoint. **Resume** keeps this
flight in memory without replacing the other save. You can still export
it from Theater. Removing a browser project leaves its checkpoint in
site storage, where it still counts against the limit. If storage is
full, free some space and choose **Retry save** to save the missed checkpoint.

Choose **Begin flight**. If you see **Continue**, choose **Flights → Begin
flight** to start on the Meadow. At **Jump to Frost**, click inside the
game and press **Space**, or tap **Jump**. Coast to Frost without steering.
After landing, walk to the beacon to hear the second voice.

- Move with WASD, turn with ← and → or drag to look. Keys 1–4 select
  Attract, Repel, Anchor and Tether. Hold F or the right mouse button
  to use the tool. R returns to a checkpoint and P pauses.
- On a touchscreen, move with the left stick and drag to look. Tap **Switch**
  to cycle through tools and press the named tool to use it.

In the Mac Run window, choose **Show Inspector** (⌥⌘I). On iPhone, iPad,
in a browser or in an inline preview, choose **Edit** while flying.
Select a planet and try **Gravity**, or choose **Traveler** and change
**Jump speed** (**Jump** in the game). These adjustments are recorded with
the flight. If paused, choose **Resume** to feel the change.

Set Frost’s **Orbit period** to 8 seconds, then increase **Orbit radius**
to 2.5 m. In the game these are **Period** and **Orbit**.
Watch the moon move farther across the sky. You can
also change the orbit while standing on Frost. Your boots follow the
ground as it moves, and a jump carries that motion into space. Set the
radius to zero to stop the moon on its path. **Spin** still turns the
surface. Eclipse stays at a fixed point for the slingshot.

## Use the current source after an upgrade

Shaker keeps your existing Orbit folder, including edits. Preview and Run
play the built-in game, which may be newer than that folder. A remix link
requires matching game files. To get them, create a separate project.

- On Mac, choose **File → New Project…**, enter a new folder name and
  location, click **Next**, choose **Orbit** and click **Create**.
- On iPhone or iPad, return to **Projects** and tap **+ → New Project…**.
  Tap **Choose Folder…**, enter a new name, select **Orbit** under
  **Template** and tap **Create**.

Copy your edits from the old `Gravity.swift` into the new project’s
`Orbit/Abilities/Gravity.swift`. Wait for the save, then choose **Share Orbit
Remix**. The link includes that file and supported opening settings.
On iPhone and iPad, Run uses the built-in gravity function. You can try
your edited function using the remix link in a browser.

## Add a midair boost on Mac

1. In the editor, choose **File → Open Quickly…** (⇧⌘O) and open
   `Gravity.swift`. Choose **View → Show Preview** (⌥⌘Return) if needed.
2. Click **Start Live Preview** if the preview is stopped. Wait for **Live**.
3. In `gravityV1`, replace `return 0` with `return airborne * 4.0`.
   Shaker autosaves. If prompted, review the change and click **Apply**.
   Wait for **Live**, **Ground 0.0** and **Air 4.0**.
4. Play beside the code or click **Show Running Orbit** if you used **Run**.
   Choose **Begin flight** if needed. Click the game, press and release
   **Space** to jump, then press it again in midair for a 4 m/s push forward.
   To undo the edit, click in the source and choose **Edit → Undo** (⌘Z).

If the edit fails to compile, **Previous version** means the last working
function is still active. Fix the error or undo the edit.

Only `gravityV1` updates live. Preview and Run use the built-in game and
warn when they leave out changes to other Swift files. To run those edits,
Control-click the project you edited in the sidebar and choose **Show in
Finder**. Open its `Package.swift` in Xcode or run `swift run Orbit` in the folder.

## Edit a browser copy

On a site that bundles Orbit and Shaker, begin a flight and choose
**Edit → Swift → Open in Shaker**, then **Create Copy** in the new tab.
You can also download
**Swift ZIP** from Orbit and choose **+ → Open Orbit ZIP…** in Shaker.
Each opens a separate browser copy at `Gravity.swift`. To start fresh
in Shaker, choose **+ → New Orbit Project**.

To fly beside your code, select the eye (**Preview Gravity.swift**) and
choose **Start Live Preview**. Begin a flight, then replace `return 0` with
`return 4.0 * energy * airborne`. Wait for **Live · Air 4.0** and press
Jump again in midair. The time beside **Live** measures compilation and
preparation of the new function. It excludes autosave and drawing.

While previewing, saved edits to this function take effect automatically.
A failed edit leaves the last working function in place. Use Undo in the
editor to restore the previous text. Opening a file from storage, even
the same one, ends the preview. The preview leaves **Continue** untouched.
Use **Edit → Swift → Copy link** or **Swift ZIP** in the game to share
the working version and its current settings.

**Run Product** rechecks the saved Swift files before opening the bundled
game with your `Gravity.swift` and inspector settings. Review the edits and
choose **Play remix** when prompted. For structural changes, unzip the
download and build `Examples/Package.swift` with SwiftPM.

## Try the jump again

After a jump, press **T** or choose **Pause → Theater**. Choose **Last jump**
or drag the timeline, then drag the scene to change the camera. **Back**
returns to the moment you opened Theater. **Play here** lets you fly from
the selected moment. After taking a different path, reopen Theater and
choose **Swap takes** to compare it with the original.

## Share a flight

On the web, choose **Theater → Export → Copy replay link**. The link
includes the whole flight and opens at the playhead. Copy at the end to
start at the beginning. To share a file, choose **Export → Replay file**.
On the title screen, choose **Open replay** and select the `.orbit` file.

Choose **Watch replay** to see the sender's flight, or **Play here** to
take the controls at the shared moment. Open **Theater → Swap takes** to
compare your path with the original.

Replays contain only flight inputs. Watching a shared flight or choosing
**Play here** leaves **Continue** untouched. Export your take to keep it.
The game can reopen flights up to five minutes long. Files can be up to
1,000,000 bytes. If the URL fragment exceeds 16,384 characters, use a file.

Short recordings keep their original JSON format. When a replay or a
checkpoint would be too big, Orbit packs the button changes and exact
stick values automatically. Open these compact recordings with the same
version of Orbit or a newer one. **Continue** keeps the most recent
checkpoint that fits in 900,000 bytes.

If the browser cannot save progress, pause the flight and choose **Retry
save** after freeing some storage. Orbit keeps the previous checkpoint
until the write succeeds. Try again before leaving the flight. Inline
editor previews have their own temporary progress.

## Save a missed landing as a test

Jump toward Frost and hold right to overshoot it. In **Theater → Export**,
choose **Test first missed landing**, then **Save test**. Orbit searches
the current take from the start. It keeps your camera and playhead still.
The file includes just the inputs through the first miss and the expected
result. Try **Last jump → Play here** and jump again without steering.

From the standalone Orbit folder, check the saved file on Mac or Linux.

```sh
swift run Orbit --check-landing Landing.orbit
swift run Orbit --replay Landing.orbit
```

The check repeats the jump without a display, serializes a snapshot of the
approach and restores it in a second world with a manual clock. Both worlds
must agree at impact. Add `--expect-arrival` to require that a physics change
lets the original inputs reach the destination by the end of the take.
Changing the controls tests a different attempt.

For an existing replay, use
`swift run Orbit --capture-landing Flight.orbit Landing.orbit`.
From the repository root, use `swift run --package-path Examples Orbit`
in place of `swift run Orbit`. Use the same revision for capture and replay
unless you are deliberately testing a change.

## Build outside Shaker

On Mac, run `swift run --package-path Examples Orbit` from a trusted
checkout. For a browser build, run `bazel build -c opt //Examples/Orbit:web_site`
and serve the generated directory over HTTPS or localhost.

## Replay without a display

Run these commands from the checkout.

```bash
swift run --package-path Examples Orbit --record Dawn.orbit
swift run --package-path Examples Orbit --replay Dawn.orbit
```

A take stores changes to the controls at 120 ticks per second. A replay
starts from the same initial world. Command-line replays can span up to
one hour and contain up to 72,000 control changes in 16 MiB. Moving the
camera in Theater leaves the recorded flight unchanged.

The repository’s Examples workspace builds against its parent package.
Shaker bundles the same game sources with a standalone `Package.swift`
that pins a published version of Shaker on GitHub. SwiftPM needs network
access for its first fetch outside the app. The editable project contains
only the game, its manifest and notices.

See [the Linux checks](../tools/orbit_check/README.md) for automated
flight, browser and package tests, and [ShakerWorld](world.md) for the
simulation and clock APIs.
