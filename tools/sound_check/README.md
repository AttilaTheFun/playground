# Measuring sample reconstruction

Run `bazel run -c opt //tools/sound_check -- "$PWD/original.wav" "$PWD/rebuilt.wav"` for a single JSON result. The first WAV is the reference. Both files must decode to the same sample rate, frame count and channel layout in Shaker. The comparison is on the signed 16-bit PCM samples used by the editor. Differences in RIFF metadata do not count. A mismatch or invalid WAV is an error.

## Scoring version 1

Sum the squares of the reference samples across all frames and channels to get reference energy E. Sum the squared differences at those same positions to get error energy D. The score is `max(0, 1 - D/E)`. A silent reference scores one against silence and zero against anything else. No time shift, cropping, gain fitting, pitch correction or channel mixing is permitted. A reconstruction with 90% agreement has no more than a tenth of the reference energy in its error signal, equivalent to at least 10 dB signal to error.

The exact flag requires **zero differing PCM samples**. Never use a rounded score to establish an exact match. An inverted recording can sound similar but score zero. For noise or uncertain phase, check the separate spectrum and envelope measurements and listen to both sounds.

## Benchmark contract

* Analyze a WAV without giving the analyzer its name, pitch, instrument or generator parameters. Export an editable Swift recipe, parse it again and render only the parsed recipe. Compare the resulting WAV to the untouched input.
* Require ten distinct synthetic cases with zero differing samples. The regression test also requires the two additional time-varying controls to match exactly. For recorded instruments, require at least 90% for **each** recording, including the tuning, held-out and confirmation sets. Keep the score, thresholds and inputs unchanged.
* Bound each passing recipe to 131,072 UTF-8 bytes in addition to the synth's limits on voices, points and render work. Use named oscillator and filter parameters with sparse curves. No stored input, waveform array, per-sample correction stream, external file, or bank of dense transform coefficients.
* Include sample and recipe sizes, time to analyze and render, sample error counts and independent diagnostics. Compare the starting code and the candidate on the same inputs. Keep the original recording available in the editor.

## Repeat the frozen checks

On Linux arm64, both targets participate in `bazel test //...`. To run just these tests and see each file's result, use

```
bazel test -c opt --test_output=all //tests/sound_check:signals_test //tests/sound_check:instruments_test
```

The first test exercises the comparison CLI and runs all twelve synthetic inputs at compact, balanced and detailed quality. It needs no recordings. The second tests the same ten instruments in each of `train`, `test` and `confirm` at detailed quality. Each test invokes the existing `sound_check` executable. Outputs are temporary. The test actions run offline.

[Instruments.tsv](Instruments.tsv) is the complete recording manifest. Its columns are set, instrument, SHA-256 and upstream URL. These CC0 recordings come from the VSCO 2 Community Edition and Versilian Community Sample Library. On a cold run Bazel fetches about 21 MiB from raw.githubusercontent.com and verifies the pinned hashes. The recordings are test data only.

To use a pre-populated directory, add `--repo_env=SHAKER_SOUND_CHECK_DIR=/absolute/path/to/recordings` to the Bazel command. Each file belongs at `<set>/<instrument>.wav` below that directory, for example `train/horn.wav`. This setting disables fetching the recordings. The test stages regular files from the runfiles tree and verifies every hash with Linux's `/usr/bin/sha256sum` in either mode. Missing or changed recordings fail the test.
