# Shaker icon

`Shaker.icon` is the Icon Composer document for Shaker: a
folded S on a violet gradient. Its upper fold, lower fold and sweeping
ribbon are original SVG layers. Keep the source layers and icon.json in
`.github/Shaker.icon` identical to the ones here. The iOS
and Mac apps compile it through `app_icons`. `Shaker-1024.png` is its 1024 px
export for the web sites' favicon and touch icon; regenerate it after an
edit with Icon Composer's own ictool (the one in Xcode's usr/bin rejects
these flags):

    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
      Shaker.icon --export-image --output-file Shaker-1024.png \
      --platform iOS --rendition Default --width 1024 --height 1024 --scale 1

Export the launcher and repository icons from the same render.

    sips -z 192 192 Shaker-1024.png --out ic_launcher.png
    sips -z 512 512 Shaker-1024.png --out ../../.github/icon.png

## Xcode's own images of it

`Shaker.icon/Flattened` holds the icon as Xcode draws it on a Mac: a PNG
for each of its 16 images, and `index.json`, with the digest of the icon's
sources and the Xcode that drew them. The published iPhone and Mac apps are
built in juicebox, whose emulated GPU draws an icon a level or two off here
and there, so the release job puts these images in before it signs the apps
(build_tools' `icons put`, `//tools/ci_tools:icons`). It fails when the
icon's sources changed since, the apps were built with another Xcode, an
image is missing, or anything but the icon's pixels would change.

Render them again after any change to the icon, and for each new Xcode, on a
Mac with that Xcode (never in juicebox), from the repository's root:

    bazel run //tools/ci_tools:icons -- render artwork/shaker_icon/Shaker.icon

Without a Mac, CI leases one: push the branch, then

    gh workflow run build.yml --ref <branch> -f run=icons

and unpack the run's `icon` artifact over the folder
(`gh run download <run> -n icon -D artwork/shaker_icon/Shaker.icon/Flattened`).
Commit the folder with the change that asked for it.
