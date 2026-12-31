# Orbit · The Lost Chord

Six worlds are singing out of tune. Step off the Meadow, follow the sound
and bring all six voices home. After the first flight, listen for the
overtones. Each changes what you hear on the next trip.

On the Mac, run `swift run --package-path Examples Orbit` from a checkout.
For a browser build, run `bazel build -c opt //Examples/Orbit:web_site`
and serve the generated directory over HTTPS or localhost.

Use the left stick to move, drag to look, and tap Jump just as you leave
the ground. On a keyboard use WASD, the arrow keys and Space. Use F or
the secondary mouse button to engage the selected tool. Keys 1 to 4
select attract, repel, anchor and tether. R returns to a checkpoint.
P pauses and T opens Theater. To try the crossing again, rewind to the
approach, move the camera and resume from there.

## Replay without a display

```bash
swift run --package-path Examples Orbit --record Dawn.orbit
swift run --package-path Examples Orbit --replay Dawn.orbit
```

A take stores changes to the controls at 120 ticks per second. A replay
starts from the same initial world. Shared takes can span up to one hour
and contain up to 72,000 control changes in 16 MiB. The recorded camera
is independent of the angle you choose to watch from in Theater.

The repository's Examples workspace builds against its parent package.
The standalone Orbit project instead pins the public Shaker Swift package
to the release version shipped with Shaker. SwiftPM needs network access
for its first fetch. A draft’s new package resolves once its tag is public.
Only the game, its manifest and notices belong in that copy.

See [the Linux checks](../tools/orbit_check/README.md) for automated
flight, browser and package tests, and [ShakerWorld](world.md) for the
simulation and clock APIs.
