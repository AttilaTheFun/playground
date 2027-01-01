# Measuring sample reconstruction

Run `bazel run -c opt //tools/sound_check -- "$PWD/original.wav" "$PWD/rebuilt.wav"` for a single JSON result. The first WAV is the reference. Both files must decode to the same sample rate, frame count and channel layout in Shaker. The comparison is on the signed 16-bit PCM samples used by the editor. Differences in RIFF metadata do not count. A mismatch or invalid WAV is an error.

## Scoring version 1

Sum the squares of the reference samples across all frames and channels to get reference energy E. Sum the squared differences at those same positions to get error energy D. The score is `max(0, 1 - D/E)`. A silent reference scores one against silence and zero against anything else. No time shift, cropping, gain fitting, pitch correction or channel mixing is permitted. A reconstruction with 90% agreement has no more than a tenth of the reference energy in its error signal, equivalent to at least 10 dB signal to error.

The exact flag requires **zero differing PCM samples**. Never use a rounded score to establish an exact match. An inverted recording can sound similar but score zero. For noise or uncertain phase, check the separate spectrum and envelope measurements and listen to both sounds.

## Local noise check

The target is **99% on both checks** for each recording in Compact and Detailed. The combined `match` is the lower of the original whole-file waveform `score` and `addedNoise.score`. The benchmark measures the WAV rendered from the Swift file. Listen at the reported time if the noise check is lower. Neither number estimates how many listeners will hear a difference.

Every 25 ms, compare a centered Blackman spectrum of each channel. Use the smallest power of two covering 1/30 second. From 125 Hz to Nyquist, split into octaves and estimate background power as twice the power of the quieter half of each band's bins, rounded up in count. This reduces the influence of pitched harmonics. Sum channel powers. In each sliding 300 ms span or the entire clip if shorter, compare the square roots of those power sums. Square only increases and sum over the bands. Divide by the larger total signal energy in that span plus a floor for each frame of 0.001 times peak reference frame energy or 0.000005 per channel, whichever is higher. The check is one minus the largest such ratio, clamped at zero.

This one-sided diagnostic addresses a specific failure mode. Added noise during a quiet decay can cost very little on a whole-file measure. It does not penalize loss of natural noise, such as breath. The waveform score accounts for missing notes, changed pitch and shifted attacks. See the [earlier 90% measurements](FirstStudy.md) for the historical baseline.

## Benchmark contract

* Analyze a WAV without giving the analyzer its name, pitch, instrument or generator parameters. Export an editable Swift recipe, parse it again and render only the parsed recipe. Compare the resulting WAV to the untouched input.
* Require all ten synthetic cases and the two additional time-varying controls to have zero differing samples. Report how many instrument recordings reach 99% individually. Never round up to count a pass.
* Bound each passing recipe to 131,072 UTF-8 bytes in addition to the synth's limits on voices, points and render work. Use named oscillator and filter parameters with sparse curves. No stored input, waveform array, per-sample correction stream, external file, or bank of dense transform coefficients.
* Include sample and recipe sizes, time to analyze and render, sample error counts and independent diagnostics. Compare the starting code and the candidate on the same inputs. Keep the original recording available in the editor.

## Repeat the frozen checks

On Linux arm64, both targets participate in `bazel test //...`. To run just these tests and see each file's result, use

```
bazel test -c opt --test_output=all //tests/sound_check:signals_test //tests/sound_check:instruments_test
```

The first test exercises the comparison CLI and runs all twelve synthetic inputs at all three settings. It needs no recordings. The second checks three recordings of each instrument. Each noise score must reach 99%. The waveform threshold is also 99%, except for Compact on the second and third recordings where CI guards against falling below 98%. Two of those 20 results still miss 99%. Compact must fit in 10% of decoded PCM bytes for every reference sound. Both tests run the `sound_check` executable offline and write temporary output.

On a cold run Bazel fetches 21,638,968 bytes of CC0 recordings from raw.githubusercontent.com and verifies their pinned hashes. A missing or corrupt recording fails the check.

To use a pre-populated directory, add `--repo_env=SHAKER_SOUND_CHECK_DIR=/absolute/path/to/recordings` to the Bazel command. Each file belongs at `<set>/<instrument>.wav` below that directory, for example `train/horn.wav`. This setting disables fetching the recordings. The test stages regular files from the runfiles tree and verifies every hash with Linux's `/usr/bin/sha256sum` in either mode. Missing or changed recordings fail the test.

### Rebuild your own samples

Use a new directory for each run. The tool writes a Swift recipe and reconstructed WAV for each regular WAV in the input directory. The JSON lines include the exact score, sample errors, numeric literal count, UTF-8 size, timings, band difference and normalized envelope error. The last two diagnostics never change the score.

```sh
bazel build -c opt //tools/sound_check
check="$(bazel info -c opt bazel-bin)/tools/sound_check/sound_check"
dir="$(mktemp -d)"
"$check" signals "$dir/controls"
"$check" bench compact "$dir/controls" "$dir/compact"
"$check" "$dir/controls/ramped-square.wav" "$dir/compact/ramped-square.wav"
```

Use `bench detailed` or `bench balanced` with a new output path to compare settings. For a personal recording, point `bench` at the folder containing the note. Analysis and comparison use the same short-clip limits as the editor.

### Recordings and licenses

Each row lists the set, instrument, SHA-256 and URL at a fixed upstream revision. No recordings ship with Shaker. [Instruments.tsv](Instruments.tsv) contains the 30 notes in the recurring check. [AdditionalNotes.tsv](AdditionalNotes.tsv) contains the later 30 evaluation notes, including misses, so a comparison can be repeated without changing the original test. Retrieve only the listed WAVs and verify each hash before running them. Each directory should contain ten files named after the instrument column.

* [VSCO 2 Community Edition](https://github.com/sgossner/VSCO-2-CE/tree/52ceb8232052f43e60090dbdccc6eff7d0252ac2) supplies the French horn, trumpet, clarinet, oboe, flute, harp, upright piano and violin pizzicato. [CC0 1.0 text](VSCO-2-CE-CC0.txt)
* [Versilian Community Sample Library](https://github.com/sgossner/VCSL/tree/7f9e4b50cf48d03092cbcb8091c77bc67cd81409) supplies the marimba and glockenspiel. [CC0 1.0 text](VCSL-CC0.txt)

See [measured results](Results.md) for the per-note scores and sizes, the selection procedure and the limits of these comparisons.
