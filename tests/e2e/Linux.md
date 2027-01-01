# Linux editor checks

Run the native checks on Linux with Xvfb and the XTest extension available.

```sh
bazel test -c opt --test_output=errors //tests/e2e:linux_media_test //tests/e2e:linux_creative_mcp_test
```

Each test launches the packaged executable on a separate display in a
temporary home. It sends real pointer and keyboard events. On a timeout,
look for the captured display in the target’s test outputs.

Check the system SDL2_ttf version before measuring a control. The Linux CI
image uses the 2.24 line-spacing behavior. With 2.22 the same wrapped text
can move later buttons by almost a full line. On systems with development
headers installed, `pkg-config --modversion SDL2_ttf` identifies the headers.
Check the library linked by the app as well when comparing two builds.

For a new control, locate its label in a narrow band and wait for its
center and the window to settle. Send the click once. Check the resulting
label, drawing, saved file or downloaded bytes before continuing. A second
click can undo the first or conceal a missed interaction.
