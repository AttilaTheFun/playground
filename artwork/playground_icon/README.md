# Playground icon

`Playground.icon` is the Icon Composer document for the Playground: three
flush ribbons folding into a play triangle on a deep navy ground. The iOS
and Mac apps compile it through `app_icons`. `Playground-1024.png` is its 1024 px
export for the web sites' favicon and touch icon; regenerate it after an
edit with Icon Composer's own ictool (the one in Xcode's usr/bin rejects
these flags):

    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
      Playground.icon --export-image --output-file Playground-1024.png \
      --platform iOS --rendition Default --width 1024 --height 1024 --scale 1

## Xcode's own images of it

`Playground.icon/Flattened` holds the icon as Xcode draws it on a Mac: a PNG
for each of its 16 images, and `index.json`, with the digest of the icon's
sources and the Xcode that drew them. The published iPhone and Mac apps are
built in juicebox, whose emulated GPU draws an icon a level or two off here
and there, so the release job puts these images in before it signs the apps
(build_tools' `icons put`, `//tools/ci_tools:icons`). It fails when the
icon's sources changed since, the apps were built with another Xcode, an
image is missing, or anything but the icon's pixels would change.

Render them again after any change to the icon, and for each new Xcode, on a
Mac with that Xcode (never in juicebox), from the repository's root:

    bazel run //tools/ci_tools:icons -- render artwork/playground_icon/Playground.icon

Without a Mac, CI leases one: push the branch, then

    gh workflow run build.yml --ref <branch> -f run=icons

and unpack the run's `icon` artifact over the folder
(`gh run download <run> -n icon -D artwork/playground_icon/Playground.icon/Flattened`).
Commit the folder with the change that asked for it.
