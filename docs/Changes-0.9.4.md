# VocalFoundry 0.9.4 · production work

This development build adds repeat matching, word-level direction, late-entry repair, tone references, keyboard navigation, recording checks and recovery. No developer distribution signing, live Apple speech recognition or advanced mixer work was included.

## What to try

* **Analyse** compares chord and timbre patterns across sections of similar lengths. The reference song matched verse two to verse one and both returning choruses to the first chorus. A lone loud passage no longer automatically becomes a chorus. Confirm the map before writing.
* **Lyrics** offers to copy earlier words for repeat candidates. Word timing and pronunciation keeps your printed lyric separate from the sung spelling. Adjust onset, duration, attack and release. Separate sounds with a hyphen to adjust relative lengths in the temporary word guide. Existing recordings used as guides override those timings. Editing the lyric suspends its old instructions.
* **Generate** lets you pin a take per singer for tonal comparison and for phrase repair if that section contains voice. Check take marks late entrances and unusually quiet word windows. Click a timestamp to select the passage. Align entry creates an alternate take and retains a short lead-in. Compare it dry before accepting it. It cannot recover words already sung across the next boundary.
* **Navigate** uses Command–1 through Command–5 for stages, Option–Command–Left or Right for sections and Command–period to stop processing. The transport, mixer controls and reference selector have descriptive accessibility labels.
* **Recording** shows elapsed time and input level. Invalid, silent or very short recordings leave the previous guide in place.
* **Storage** uses mapped PCM for long imports, bounds waveform processing and checks memory and disk requirements. Invalid arrangement data can trigger recovery even when the JSON parses. The app preserves a damaged metadata file separately.
* **Export** reports loudness and peak warnings for unnormalized mixes as well as normalized renders.

## Reference workflow

A new project started from a 159.19-second instrumental. The text-only Codex test used an invented ferry story and measured musical information. No prior lyric, vocal guide or reference vocal was imported. The section map was reviewed and the solo and outro were marked instrumental.

| Original acceptance steps | Observed outcome |
| --- | --- |
| 1–6 | Native app launch and native test workspace, new project, original MP3 import, 92 BPM, F major, eight sections and chords. The text assistant returned an interpretation. |
| 7–9 | The test supplied a free-text brief, accepted a structured lyric response and selected the female profile. |
| 10–12 | A ten-second audition was silent. A full-verse retry worked. ACE-Step and HDemucs rendered a full lead. Harmony was derived from that lead. |
| 13–16 | Source bytes matched. Three lanes were displayed. Levels, EQ, reverb and chorus were applied to the graph and rendered. A live manual control sweep remains open. |
| 17–19 | The system flagged timing and pitch issues. Verse regeneration changed only the verse. The test matched take levels and compared excerpts. |
| 20–24 | Exported stereo lead WAV, mix MP3 and mix WAV, saved and reopened the package. The test checked active files, EQ, locks and playhead. It did not compare every stored setting. |

The initial mix peaked at +0.7 dBTP. Replaying the saved session with the alternate verse and a −14 LUFS target produced −17.6 LUFS and −2.2 dBTP for MP3 and −16.9 LUFS and −1.5 dBTP for WAV. Peak headroom constrained gain. All three files decoded to 7,020,288 frames. The original source and all lead samples outside verse one matched byte for byte.

## Limits

This development test still needs musical review. The full take entered late, missed words and had sparse singing in the second verse. The alternate first verse improved its opening. Tone checks compare spectra and cannot verify identity. Word windows estimate timing without transcription. Sound segments use user-entered spelling and duration weights.

The integration driver exercised the Swift model and renderer and captured the five views. A separate window test clicked the five stage buttons. A complete hands-on GUI walkthrough, physical microphone and VoiceOver tests, a second Mac, actual low-memory pressure and extended sessions remain open. The fresh analysis environment reused the Mac’s existing toolchain and external model installations.
