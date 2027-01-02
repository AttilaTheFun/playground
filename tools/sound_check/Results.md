# Rebuilding instrument sounds in Swift

The [match](README.md) is the lower of two measurements. The waveform score compares every sample. The noise check looks for added background sound in the worst stretch of up to 300 ms. The goal is 99% on **both** for each recording. A high number can still miss a change in the attack, breath or width of a note.

In Shaker 0.77, **54 of 60** recorded notes reached 99% in Compact, **59 of 60** in Balanced and **59 of 60** in Detailed. Each of the first ten recordings passed at every setting. The extra pitches exposed the misses. All 12 synthetic controls reproduced every decoded sample exactly at all three settings. This study covers single notes. Speech, chords and full mixes are outside its scope.

## Results

| Recordings | Setting | At least 99% | Lowest match | Mean match | Lowest noise check | Largest Swift file |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| First five sets | Compact | 45/50 | 98.54% | 99.56% | 99.95% | 97,914 B |
| First five sets | Balanced | 50/50 | 99.00% | 99.72% | 99.97% | 112,726 B |
| First five sets | Detailed | 50/50 | 99.02% | 99.74% | 99.93% | 130,490 B |
| New pitches | Compact | 9/10 | 98.64% | 99.53% | 99.98% | 87,590 B |
| New pitches | Balanced | 9/10 | 98.59% | 99.59% | 99.94% | 110,242 B |
| New pitches | Detailed | 9/10 | 98.63% | 99.62% | 99.97% | 130,986 B |
| All | Compact | 54/60 | 98.54% | 99.55% | 99.95% | 97,914 B |
| All | Balanced | 59/60 | 98.59% | 99.70% | 99.94% | 112,726 B |
| All | Detailed | 59/60 | 98.63% | 99.72% | 99.93% | 130,986 B |

The previous [90% study](FirstStudy.md) measured whole-file error alone. The new fit separates brief impacts from ringing tones and limits filtered noise to energy measured between peaks. This avoids turning a slightly mistuned harmonic into a long burst of noise. A second fit adjusts the oscillators together. For short sounds Compact also compares what it can save by trimming the quiet ends of each oscillator.

In this version the fit also checks for rapid changes in loudness at the start of a note and at the end of a ringing tone. Listen for the breath before the flute settles, the first impact on a piano string and the stereo position of a sustained note. A waveform score alone cannot tell you which version sounds best.

The G2 upright piano was the only miss in Balanced and Detailed. This note scored 98.64% in Compact, 98.59% in Balanced and 98.63% in Detailed. The tables below mark all misses in bold.

## How to verify

- Only decoded PCM enters analysis. Each output is editable Swift with named oscillators and envelopes. The benchmark reads the source back, verifies that it has no resources or effects, renders it, then decodes the WAV for comparison. It does not shift, crop or level-match the audio.
- All 216 exported Swift functions produced the same WAV bytes as the source reader. We repeated the comparison in Chromium using the Wasm worker from the optimized website package. The generated Swift, reconstructed WAVs and scores matched native Swift for every input and setting. Rendering the saved source again in the worker reproduced all 216 WAVs byte for byte.
- To hear the difference yourself, open **Chime** in a **Creative Album** and [analyze a WAV](../../docs/media-recipes.md#turn-a-wav-into-editable-swift). Loop the beginning of a note and switch between Original and each reconstruction. These numerical tests measure the files before playback. Room acoustics, speakers and headphones can all affect what you hear.
- These are regression checks. The final set was reserved for an earlier evaluation and has since been heard and measured. The selection follows the [same rule](FirstStudy.md#how-we-tested) with the letter C and all five earlier pitches excluded for each instrument. The input hashes are in [Instruments.tsv](Instruments.tsv) and [AdditionalNotes.tsv](AdditionalNotes.tsv).
- Compare the exact analyzer source with this command at the package root. It covers the oscillator bank, resonance fit and scores.

~~~sh
LC_ALL=C sha256sum Sources/ShakerMedia/{AddedNoise,ReconstructionScore,ResonanceFit,Spectral*}.swift | LC_ALL=C sort -k2 | sha256sum
~~~

Expected digest is `820f600dbab188ce8eb09f6cf8309bdaccfdb11dd02a3f3c86ab978b4a19a58a`.

## Analysis time

Elapsed milliseconds for one note, across all 60 recordings in a shared Linux container. The native benchmark and Chromium worker both used optimized builds. Host load varied during these runs. These times describe the cost of creating a model once. Playback uses the rendered result.

| Setting | Native median | Native slowest | Chromium median | Chromium slowest |
| --- | ---: | ---: | ---: | ---: |
| Compact | 432 | 4,842 | 904 | 8,135 |
| Balanced | 316 | 5,325 | 500 | 7,506 |
| Detailed | 318 | 5,901 | 524 | 9,860 |

Compact can take longer because it also searches for a smaller representation. On the first 50 recordings, the previous Compact fit took 48 ms at the median in native Swift and 151 ms in the browser. The new fit took 411 ms and 847 ms on those same inputs.

## Per-note results

Each pair shows **waveform / noise check**. Bold marks a miss. For Compact and Detailed, Swift is the UTF-8 byte count followed by its percentage of decoded PCM bytes. The constants column gives the count of numeric literals as a percentage of the number of PCM samples. All Swift files fit within 128 KiB. All Compact files fit within one tenth of decoded PCM size. Scores are truncated to two decimal places. Pass counts use unrounded values.

### New pitches

| Instrument | Compact | Swift | Constants | Balanced | Detailed | Swift | Constants |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Clarinet F4 | 99.59% / 100.00% | 11,372 (9.94%) | 1.40% | 99.69% / 99.99% | 99.73% / 99.99% | 50,284 (43.95%) | 6.38% |
| Flute A5 | 99.90% / 99.99% | 18,016 (9.98%) | 1.35% | 99.92% / 99.99% | 99.92% / 99.98% | 28,568 (15.82%) | 2.28% |
| Glockenspiel C6 | 99.82% / 99.99% | 44,624 (3.37%) | 0.54% | 99.85% / 99.99% | 99.86% / 99.99% | 50,564 (3.82%) | 0.63% |
| Harp A2 | 99.68% / 99.98% | 47,256 (2.35%) | 0.44% | 99.74% / 99.99% | 99.74% / 99.99% | 52,604 (2.62%) | 0.50% |
| French horn G1 | 99.58% / 99.99% | 26,607 (9.99%) | 1.60% | 99.38% / 99.94% | 99.68% / 99.97% | 62,195 (23.34%) | 3.75% |
| Marimba C6 | 99.63% / 99.99% | 26,081 (5.90%) | 0.89% | 99.65% / 99.99% | 99.40% / 99.99% | 74,783 (16.91%) | 2.60% |
| Oboe A♯4 | 99.66% / 99.99% | 12,579 (9.99%) | 1.56% | 99.81% / 99.99% | 99.81% / 99.99% | 56,209 (44.63%) | 6.66% |
| Upright piano G2 | **98.64% / 99.99%** | 87,590 (3.81%) | 0.71% | **98.59% / 99.99%** | **98.63% / 99.99%** | 109,459 (4.77%) | 0.89% |
| Trumpet D♯3 | 99.00% / 99.99% | 22,731 (9.98%) | 1.52% | 99.36% / 99.99% | 99.62% / 99.99% | 130,986 (57.50%) | 10.45% |
| Violin pizzicato G4 | 99.83% / 99.99% | 23,736 (9.98%) | 1.38% | 99.88% / 99.99% | 99.87% / 99.99% | 43,843 (18.44%) | 2.60% |

### First recordings

| Instrument | Compact | Swift | Constants | Balanced | Detailed | Swift | Constants |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Clarinet D3 | 99.55% / 99.99% | 10,086 (9.99%) | 1.36% | 99.84% / 99.99% | 99.87% / 99.99% | 72,423 (71.71%) | 10.81% |
| Flute A4 | 99.63% / 99.99% | 13,266 (9.96%) | 1.18% | 99.86% / 99.99% | 99.87% / 99.99% | 47,632 (35.75%) | 5.27% |
| Glockenspiel C5 | 99.46% / 99.99% | 36,798 (2.89%) | 0.39% | 99.49% / 99.99% | 99.58% / 99.99% | 47,082 (3.70%) | 0.51% |
| Harp C3 | 99.84% / 99.99% | 17,808 (1.13%) | 0.16% | 99.86% / 99.99% | 99.86% / 99.99% | 18,952 (1.20%) | 0.17% |
| French horn A2 | 99.93% / 99.97% | 25,761 (9.97%) | 1.44% | 99.97% / 99.97% | 99.98% / 99.99% | 61,489 (23.80%) | 3.72% |
| Marimba C4 | 99.92% / 99.99% | 12,930 (2.96%) | 0.37% | 99.93% / 99.99% | 99.95% / 99.99% | 16,069 (3.68%) | 0.49% |
| Oboe F3 | 99.55% / 99.99% | 14,643 (9.98%) | 1.38% | 99.88% / 99.99% | 99.89% / 99.97% | 74,593 (50.82%) | 7.52% |
| Upright piano G4 | 99.54% / 99.98% | 59,876 (2.68%) | 0.40% | 99.54% / 99.99% | 99.58% / 99.98% | 86,751 (3.88%) | 0.59% |
| Trumpet D4 | 99.72% / 99.99% | 23,587 (10.00%) | 1.36% | 99.86% / 99.99% | 99.89% / 99.99% | 83,201 (35.27%) | 5.46% |
| Violin pizzicato C4 | 99.92% / 99.99% | 26,655 (9.99%) | 1.48% | 99.94% / 99.99% | 99.96% / 99.99% | 39,721 (14.89%) | 2.16% |

### Second pitches

| Instrument | Compact | Swift | Constants | Balanced | Detailed | Swift | Constants |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Clarinet F3 | 99.74% / 100.00% | 9,199 (9.88%) | 1.14% | 99.78% / 100.00% | 99.79% / 100.00% | 28,726 (30.85%) | 4.27% |
| Flute C4 | 99.90% / 99.99% | 11,821 (9.91%) | 1.22% | 99.96% / 99.99% | 99.97% / 99.99% | 34,255 (28.72%) | 4.30% |
| Glockenspiel G4 | 99.55% / 99.99% | 72,598 (5.49%) | 0.93% | 99.61% / 99.99% | 99.63% / 99.99% | 81,174 (6.13%) | 1.03% |
| Harp D4 | 99.74% / 99.96% | 55,961 (2.91%) | 0.44% | 99.75% / 99.97% | 99.78% / 99.99% | 72,309 (3.76%) | 0.56% |
| French horn F2 | 99.91% / 99.99% | 18,386 (9.90%) | 1.30% | 99.97% / 99.99% | 99.97% / 99.99% | 47,121 (25.38%) | 3.95% |
| Marimba B2 | 99.77% / 99.99% | 9,235 (0.98%) | 0.14% | 99.77% / 99.99% | 99.78% / 99.99% | 11,473 (1.22%) | 0.18% |
| Oboe D4 | 99.46% / 99.99% | 11,944 (9.90%) | 1.22% | 99.84% / 99.99% | 99.85% / 99.99% | 49,897 (41.37%) | 6.36% |
| Upright piano C4 | 99.54% / 99.99% | 79,475 (4.09%) | 0.77% | 99.60% / 99.99% | 99.62% / 99.99% | 93,290 (4.80%) | 0.93% |
| Trumpet G3 | **98.59% / 99.99%** | 25,179 (9.91%) | 1.53% | 99.28% / 99.98% | 99.30% / 99.99% | 106,416 (41.87%) | 6.29% |
| Violin pizzicato A4 | 99.46% / 99.99% | 35,950 (9.16%) | 1.54% | 99.49% / 99.99% | 99.72% / 99.99% | 81,114 (20.66%) | 3.53% |

### Third pitches

| Instrument | Compact | Swift | Constants | Balanced | Detailed | Swift | Constants |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Clarinet D4 | **98.87% / 99.99%** | 10,944 (9.92%) | 1.38% | 99.67% / 100.00% | 99.75% / 100.00% | 72,656 (65.86%) | 9.96% |
| Flute E5 | 99.84% / 99.99% | 14,593 (9.95%) | 1.19% | 99.94% / 99.99% | 99.94% / 99.99% | 46,831 (31.92%) | 4.68% |
| Glockenspiel G5 | 99.74% / 99.99% | 27,229 (3.85%) | 0.51% | 99.76% / 99.99% | 99.78% / 99.99% | 29,829 (4.22%) | 0.55% |
| Harp A4 | 99.46% / 99.99% | 60,710 (2.83%) | 0.44% | 99.51% / 99.99% | 99.61% / 99.99% | 74,630 (3.48%) | 0.52% |
| French horn C3 | 99.90% / 99.99% | 27,712 (9.87%) | 1.49% | 99.95% / 99.99% | 99.97% / 99.99% | 78,513 (27.95%) | 4.25% |
| Marimba G4 | 99.82% / 99.99% | 20,517 (3.85%) | 0.46% | 99.85% / 99.99% | 99.84% / 99.99% | 23,838 (4.47%) | 0.56% |
| Oboe F4 | 99.69% / 99.99% | 12,300 (9.90%) | 1.24% | 99.85% / 99.99% | 99.85% / 99.99% | 48,159 (38.77%) | 5.76% |
| Upright piano C5 | 99.64% / 99.99% | 55,499 (2.91%) | 0.45% | 99.69% / 99.99% | 99.72% / 99.99% | 72,369 (3.80%) | 0.57% |
| Trumpet F4 | 99.62% / 99.99% | 21,076 (9.93%) | 1.28% | 99.75% / 99.99% | 99.76% / 99.99% | 60,242 (28.38%) | 4.17% |
| Violin pizzicato E4 | 99.86% / 99.99% | 33,186 (9.76%) | 1.38% | 99.90% / 99.99% | 99.93% / 99.99% | 64,582 (18.99%) | 2.93% |

### Fourth pitches

| Instrument | Compact | Swift | Constants | Balanced | Detailed | Swift | Constants |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Clarinet A♯2 | **98.91% / 100.00%** | 9,729 (9.88%) | 1.43% | 99.39% / 99.99% | 99.49% / 100.00% | 80,327 (81.58%) | 12.47% |
| Flute E4 | 99.69% / 99.99% | 15,586 (9.95%) | 1.23% | 99.86% / 99.99% | 99.87% / 99.99% | 47,017 (30.01%) | 4.44% |
| Glockenspiel C7 | 99.46% / 99.99% | 46,207 (9.94%) | 1.58% | 99.52% / 99.99% | 99.60% / 99.99% | 56,833 (12.23%) | 1.93% |
| Harp G1 | 99.07% / 99.99% | 97,914 (8.23%) | 1.60% | 99.18% / 99.99% | 99.25% / 99.99% | 115,488 (9.71%) | 1.88% |
| French horn D2 | 99.48% / 99.99% | 21,208 (9.89%) | 1.31% | 99.85% / 99.99% | 99.91% / 99.99% | 61,180 (28.54%) | 4.45% |
| Marimba B4 | 99.87% / 99.99% | 13,856 (4.79%) | 0.64% | 99.87% / 99.99% | 99.87% / 99.99% | 16,039 (5.55%) | 0.75% |
| Oboe F5 | **98.73% / 99.95%** | 10,654 (9.86%) | 1.53% | 99.69% / 99.99% | 99.73% / 99.99% | 66,778 (61.82%) | 9.27% |
| Upright piano C6 | 99.71% / 99.99% | 46,133 (4.02%) | 0.66% | 99.49% / 99.99% | 99.64% / 99.99% | 58,522 (5.10%) | 0.75% |
| Trumpet C5 | 99.72% / 99.99% | 28,860 (9.87%) | 1.32% | 99.80% / 99.99% | 99.83% / 99.99% | 61,944 (21.18%) | 3.17% |
| Violin pizzicato A5 | 99.57% / 99.99% | 23,045 (9.94%) | 1.29% | 99.80% / 99.99% | 99.74% / 99.99% | 51,657 (22.28%) | 3.20% |

### Fifth pitches

| Instrument | Compact | Swift | Constants | Balanced | Detailed | Swift | Constants |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Clarinet A♯4 | 99.57% / 100.00% | 10,840 (9.99%) | 1.49% | 99.67% / 99.99% | 99.78% / 99.99% | 66,358 (61.13%) | 9.23% |
| Flute A3 | 99.67% / 99.98% | 12,647 (9.99%) | 1.55% | 99.87% / 99.99% | 99.87% / 99.99% | 62,782 (49.60%) | 7.48% |
| Glockenspiel G6 | 99.62% / 99.99% | 23,913 (4.08%) | 0.51% | 99.61% / 99.99% | 99.66% / 99.99% | 31,387 (5.36%) | 0.70% |
| Harp F4 | 99.82% / 99.99% | 34,477 (1.80%) | 0.26% | 99.83% / 99.99% | 99.85% / 99.99% | 39,801 (2.08%) | 0.31% |
| French horn C1 | 99.27% / 99.99% | 23,593 (9.99%) | 1.61% | 99.84% / 99.99% | 99.02% / 99.93% | 79,274 (33.55%) | 5.58% |
| Marimba F5 | 99.34% / 99.99% | 24,789 (9.95%) | 1.69% | 99.53% / 99.99% | 99.53% / 99.99% | 38,530 (15.47%) | 2.59% |
| Oboe A♯3 | 99.69% / 99.99% | 13,635 (9.99%) | 1.45% | 99.80% / 99.99% | 99.82% / 99.99% | 76,265 (55.90%) | 8.44% |
| Upright piano G5 | 99.60% / 99.99% | 50,909 (3.07%) | 0.45% | 99.56% / 99.99% | 99.71% / 99.99% | 66,873 (4.03%) | 0.60% |
| Trumpet A♯3 | 99.43% / 99.99% | 23,614 (9.99%) | 1.58% | 99.67% / 99.98% | 99.72% / 99.98% | 130,490 (55.19%) | 9.67% |
| Violin pizzicato A3 | **98.54% / 99.99%** | 25,134 (9.97%) | 1.59% | 99.00% / 99.99% | 99.11% / 99.99% | 75,656 (30.00%) | 5.13% |
