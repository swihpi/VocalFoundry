# VocalFoundry

**A native macOS studio for adding a singing voice to music you already wrote.**

[Build on Apple Silicon](docs/Setup.md) · [Five steps](#from-instrumental-to-mix) · [Inside the engine](#what-runs-where) · [Development status](#where-it-still-needs-work)

## It started with one line

I had an instrumental in GarageBand. I liked the piano opening, the way the drums came in, and the space the guitars left for a voice. I wanted to hear what the song could become with a singer.

The first voice sounded artificial. A later take gave me a chorus I wanted to keep, but the opening line wandered out of tune. Fixing two words made the next phrase come in late. I kept coming back to the same question. **Why should I risk losing a good chorus just to fix the first line?**

That question shaped VocalFoundry. I wanted to bring in my own recording, talk through the lyrics, audition a singer and keep the parts that worked. And when I went back to GarageBand, I wanted the vocal on its own track.

## From instrumental to mix

These are captures of the native SwiftUI views with a fictional session called *Last Ferry*. Its lyrics, waveforms and arrangement are illustrative test data. Click any image to inspect the controls at full resolution.

### 01 · Listen and map the song

Import an instrumental. Local analysis proposes a tempo, key, chords and section boundaries. Play through the transitions, split a section at the cursor and mark the solo as instrumental. The map tells the writing and generation tools where to leave space.

![Analyse view showing a section timeline and editable arrangement with an instrumental solo](docs/screenshots/step-1.png)

### 02 · Give the lyrics a point of view

For *Last Ferry*, the brief follows a ferry operator on the last crossing before a bridge opens. Write directly in the section cards or ask Codex for a draft. Read the syllable estimates beside each line, compare versions and keep a chorus while rewriting a verse.

![Lyrics view with the ferry operator brief, writing controls and separate verse and chorus editors](docs/screenshots/step-2.png)

### 03 · Cast the voices

Pick a profile for each singer. Shape the direction with register, emotion, power, breath and rasp. Assign A, B or both to individual sections, then choose where harmonies enter. For a duet, render the two singers separately.

![Vocal direction with two singer profiles, performance sliders and section assignments](docs/screenshots/step-3.png)

### 04 · Find the take worth keeping

Start with a short passage. Try a recorded guide, change the seed or audition alternatives. If the verse works except for the first line, protect the chorus and replace just that phrase. Check the join with the instrumental playing. Save the isolated vocal when you want to continue in another DAW.

![Generate view showing aligned vocal lanes, reference controls, takes and pitch tools](docs/screenshots/step-4.png)

### 05 · Mix against the original

Bring up the lead against the original recording. Solo the backing part, balance it under the chorus and compare the dry and processed sound. Save a snapshot, measure the mix and export an MP3 or a lossless master.

![Studio console with instrumental, lead, backing and master channels below the timeline](docs/screenshots/step-5.png)

## What runs where

### Codex App Server · writing and production advice

The Mac measures the audio first. When you approve a request, [the client](Engine/assistant.py) starts `codex app-server` as a local child process and exchanges JSON-RPC messages over standard input and output. It uses a temporary working directory, an ephemeral read-only thread and disables shell and web search. You do not need to expose a listening port.

**Local server describes the connection on your Mac.** The signed-in Codex service processes the model request and account usage can apply. The text may include unpublished lyrics, your brief, recent conversation, section timings, chords, tempo observations and mixer settings. The app sends no song audio to Codex. Leave Offline Studio enabled to work without those requests.

For example, ask “Keep the chorus and make the first verse easier to sing.” Codex can propose revised lines or a structured edit. Review the proposal before applying it. The Mac handles audio changes.

### ACE-Step 1.5 Turbo · singing and separation

1. [The worker](Engine/worker.py) builds a reference from the selected music and optional melody or vocal guide. A guide that already contains the band uses a separate path to avoid doubling the accompaniment.
2. [The synthesis process](Engine/neural.py) imports the local ComfyUI runtime directly. It encodes the lyrics, vocal direction, timing, language and key, then conditions part of the sampling process on the audio reference. A seed controls variation. Reference strength controls how long that reference influences sampling.
3. ACE-Step generates a musical performance that can include accompaniment. HDemucs estimates the vocal component in overlapping chunks. The app aligns that stem with the original instrumental and keeps it as an editable take.
4. Listen for bleed, missing words, tuning and changes in singer identity. Automated checks can point to suspicious passages. A clean score cannot tell you whether the singer meant the line.

## Build and run

This is a **source-only** repository. Bring your own music, local runtimes and weights. Start with the [setup guide](docs/Setup.md) for exact filenames, hashes and settings.

```sh
git clone https://github.com/swihpi/VocalFoundry.git
cd VocalFoundry
bash script/build_and_run.sh --build
open Build-0.9.4/VocalFoundry.app
```

## New in 0.9.4

[Read the workflow test and its limitations](docs/Changes-0.9.4.md). Match recurring sections, pin a singer reference, direct the timing of individual sounds and audition a corrected entrance. The app now reports export peaks even when normalization is off. Command–1 through Command–5 moves between stages.

## Earlier in 0.9.3

[Section maps and phrase repair](docs/Setup.md#editing-a-changing-arrangement-in-093) grew out of the problem with that opening line. A short repair uses the entire section for context and keeps the original active. Audition it dry before accepting it. In a local test, a 3.8-second repair preserved every sample outside the selection. It also blurred a few words that automatic checks missed. That listening test is why repairs require a decision from the musician.

## Where it still needs work

This development build runs on Apple Silicon. Complex arrangements need listening checks. Singer continuity, pronunciation and note timing vary across takes. The entire workflow has yet to pass a clean-machine acceptance run. Keep independent backups of important projects.

The bundled [HDemucs implementation](Engine/hdemucs.py) retains its upstream MIT notice. External tools, model weights, voices and services have separate terms. Check the rights for your recordings and intended use before publishing a song.
