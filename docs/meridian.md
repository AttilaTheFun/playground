# Meridian

Open **Watch** in [Studio](studio.md). Scrub the 12-second clip, or expand Wheel train and focus on the regulator. Follow camera tracks the shot. Orbit, pan, zoom or focus to leave it and explore the animated mechanism from a fixed viewpoint. Reset or Follow camera brings you back. Exporting a project or animated GLB retains the original camera movement.

The balance oscillates at 2.5 Hz, with five beats per second. The escape wheel advances half a tooth on each beat. Mating wheels turn in opposite directions. The third wheel and the pinion share a shaft and turn once every 12 seconds. The pinion drives the center wheel with a 12∶60 ratio. Its seconds hand advances 72 degrees over the clip.

```swift
import ShakerExamples
import ShakerDocument
import ShakerGLTF

let movement = PocketWatch.clip()
let watch = Document(PocketWatch.scene(), animation: movement)
let closeUp = try watch.pose(at: 1.8)
let glb = try GLTF.binary(watch.scene, animation: movement)
```

The case, numerals, train, crown and chain are procedural Swift geometry. The parts under `watch` use millimeters. The parent scales everything by 0.001 into scene meters. The teeth have 20-degree involute flanks, a small clearance and simplified root relief. To mesh two SpurGears, give them the same module and space their centers by the sum of their pitch radii. The bore radius must be smaller than the root radius.

The model illustrates the mechanism through authored motion. The hairspring and winding works are static. The clip omits spring forces, backlash dynamics, physical contacts and hidden gearing for the minute and hour hands. Use it for animation and visual study. The meshes are not manufacturing plans.

## Render and export

```sh
shaker create watch -o Meridian.shaker
shaker validate Meridian.shaker --closed
shaker inspect Meridian.shaker --path watch/movement/Center/rim --geometry
shaker render Meridian.shaker --time 3 --width 1280 --height 720 --samples 32 --exposure 0.82 -o watch.png
shaker export Meridian.shaker -o Meridian.glb
```

Animated GLB in Studio exports all the tracks. GLB alone exports the displayed pose. The command line exports the animation by default. Pass `--time 3` to export a still at three seconds.

## Move through the mechanism

The `watchFilm` template adds a camera track. Start wide, move in on the oscillating balance, follow the wheel train, then pull back to the dial. Each shot uses the same angle of view. The offline renderer samples the lens during the move. GLB carries the camera transform.

```sh
shaker create watchFilm -o Film.shaker
shaker sequence Film.shaker --fps 30 --width 1280 --height 720 --samples 32 --exposure 0.82 -o dial.png
```

This produces 360 PNG files named `dial-000000.png` through `dial-000359.png`. To render just the second half, add `--first 180 --frames 180`. If you have FFmpeg, encode the frames with the same rate.

```sh
ffmpeg -framerate 30 -i dial-%06d.png -c:v libx264 -crf 16 -pix_fmt yuv420p -movflags +faststart Meridian.mp4
```
