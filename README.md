# VocalFoundry

**A native macOS studio for adding a singing voice to music you already wrote.**

[Build on Apple Silicon](docs/Setup.md) · [Five steps](#from-instrumental-to-mix) · [Inside the engine](#what-runs-where) · [Development status](#where-it-still-needs-work)

## Why I built VocalFoundry

I’m a musician. I write and record my own instrumentals in GarageBand, and I often hear where a voice should come in before I have the words for it. I can play the part, but I don’t have the singing voice I hear for these songs. That left me with arrangements I liked and no way to hear them as finished songs.

When I tried adding a generated vocal, the first take sounded artificial. A later one nailed the chorus, then sang the opening line out of tune. Fixing two words made the next phrase come in late. I wanted to keep the chorus and fix the line without starting over.

That’s why I built VocalFoundry. I can bring in a recording, describe what the song should say, cast a singer and hear the result against the music I played. When a take gets something right, I can keep it. When I want to finish in GarageBand, I can take the vocal stem back with me.

## From instrumental to mix

All five screenshots come from the same saved song in the running macOS app. The original waveform stays visible from arrangement through mixdown.

### 01 · Analyse

Import your instrumental. VocalFoundry proposes the tempo, key, chords and section boundaries. Listen to the transitions and adjust the map so the singer knows where to come in and where to leave room for the instruments.

![Analyse showing the original waveform, detected chords and editable section boundaries](docs/screenshots/step-1.png)

### 02 · Lyrics

Give the song a subject, point of view or a single line you want to build around. Ask Codex to write to the arrangement, then edit the lyrics section by section. Keep a chorus you like while rewriting the verse.

![Lyrics showing the instrumental waveform, a song brief and editable lyrics for each chorus](docs/screenshots/step-2.png)

### 03 · Vocals

Choose a singer and shape the delivery with controls for emotion, power, breath and rasp. Assign Singer A, Singer B or both to individual sections. Choose where backing vocals enter.

![Vocals showing two singer profiles, performance controls and section assignments](docs/screenshots/step-3.png)

### 04 · Generate

Click **Generate Complete Song**. Automatic mode follows the section assignments, runs ACE-Step locally and saves the vocals as separate takes. It can retry weak passages, reuse matching lyrics from another section and preserve protected audio. The progress panel reports sampling, separation and mixing. Select a take to see its measured pitch against its guide and the planned word positions.

![Generate showing the recorded instrumental and vocal waveforms, automatic production controls and the pitch chart](docs/screenshots/step-4.png)

### 05 · Studio

Balance the lead and backing vocals against your instrumental. Adjust EQ, reverb and dynamics, measure the mix and export an MP3 or lossless master. Export the vocal stem on its own if you want to finish the song in GarageBand or another DAW.

![Studio showing the original and vocal waveforms above the instrumental, lead, backing and master channels](docs/screenshots/step-5.png)

## What runs where

### Codex App Server · writing and production advice

The Mac measures the audio first. When you approve a request, [the client](Engine/assistant.py) starts `codex app-server` as a local child process and exchanges JSON-RPC messages over standard input and output. It uses a temporary working directory, an ephemeral read-only thread and disables shell and web search. You do not need to expose a listening port.

**Local server describes the connection on your Mac.** The signed-in Codex service processes the model request and account usage can apply. The text may include unpublished lyrics, your brief, recent conversation, section timings, chords, tempo observations and mixer settings. The app sends no song audio to Codex. Enable Offline Studio to work without those requests.

For example, ask “Keep the chorus and make the first verse easier to sing.” Codex can propose revised lines or a structured edit. Review the proposal before applying it. The Mac handles audio changes.

### ACE-Step 1.5 Turbo · singing and separation

1. [The worker](Engine/worker.py) builds a reference from the selected music and optional melody or vocal guide. A guide that already contains the band uses a separate path to avoid doubling the accompaniment.
2. [The synthesis process](Engine/neural.py) imports the local ComfyUI runtime directly. It encodes the lyrics, vocal direction, timing, language and key, then conditions part of the sampling process on the audio reference. A seed controls variation. Reference strength controls how long that reference influences sampling.
3. ACE-Step generates a musical performance that can include accompaniment. HDemucs estimates the vocal component in overlapping chunks. The app aligns that stem with the original instrumental and keeps it as an editable take.
4. Listen for bleed, missing words, tuning and changes in singer identity. Automated checks can point to suspicious passages. Listen back to confirm that the take kept the intended words and phrasing.

## Build and run

This is a **source-only** repository. Bring your own music, local runtimes and weights. Start with the [setup guide](docs/Setup.md) for exact filenames, hashes and settings.

```sh
git clone https://github.com/swihpi/VocalFoundry.git
cd VocalFoundry
bash script/build_and_run.sh --build
open Build-0.9.6/VocalFoundry.app
```

## New in 0.9.6

**Automatic Vocal Production** is the default. One run can render both assigned singers, repair selected passages, arrange backing harmonies, set an initial mix and save an MP3 preview. Quick mode makes one attempt per eligible section and singer. Studio mode retains alternative takes for auditioning. Pitch analysis runs when you select a vocal stem, without changing its guide.

See the [0.9.4 workflow test](docs/Changes-0.9.4.md) for the earlier work on section maps, singer references and phrase repairs.

## Where it still needs work

This development build runs on Apple Silicon. Complex arrangements need listening checks. Singer continuity, pronunciation and note timing vary across takes. The entire workflow has yet to pass a clean-machine acceptance run. Keep independent backups of important projects.

The bundled [HDemucs implementation](Engine/hdemucs.py) retains its upstream MIT notice. External tools, model weights, voices and services have separate terms. Check the rights for your recordings and intended use before publishing a song.
