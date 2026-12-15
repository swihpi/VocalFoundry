# Build and configure VocalFoundry

Use Apple Silicon, macOS 14 or later and a Swift 6 toolchain with the macOS SDK. The development host was an M4 with 32 GB of unified memory. Memory use depends on the selection length. Begin with a short audition.

## 1 · Build the app

From the repository root run `bash script/build_and_run.sh --build`. This compiles the release executable, copies the Python sources and icon into the bundle and signs locally with an ad hoc signature. Open `Build-0.9.2/VocalFoundry.app`. A separate Xcode project is included.

## 2 · Set up the analysis interpreter

Use a dedicated Python 3.10 environment. Run these commands from the repository root.

```sh
base="$HOME/Library/Application Support/VocalFoundry"
python3.10 -m venv "$base/v"
"$base/v/bin/python" -m pip install -r Engine/requirements.txt
for test in Tests/*.py; do "$base/v/bin/python" -I "$test" || exit 1; done
```

In Settings (Command–comma), set **Python** to the absolute path of that environment’s `v/bin/python`. This process handles file conversion, analysis, editing, export and the optional Codex client. Use trusted executable paths and project files.

## 3 · Configure local generation

Set **Comfy** to a [ComfyUI](https://github.com/Comfy-Org/ComfyUI) root with its own `.venv/bin/python`, Python 3.11 or later, PyTorch with MPS, NumPy, SciPy and the built-in ACE 1.5 nodes. The worker disables custom nodes. No running ComfyUI server is required. Keep this environment separate from analysis.

Obtain the two compatible files separately. The app checks their SHA-256 digests before inference. No weights are downloaded automatically.

| Component | Destination | SHA-256 |
| --- | --- | --- |
| [ACE-Step 1.5 Turbo AIO](https://huggingface.co/Comfy-Org/ACE-Step-1.5/blob/main/checkpoints/ace_step_1.5_turbo_aio.safetensors) | `models/checkpoints/ace_step_1.5_turbo_aio.safetensors` under ComfyUI | `67b0f43aa5c51c840bd0228e6a935d8ff416ec87e5df2fc0637da17a561252bc` |
| [TorchAudio HDemucs](https://download.pytorch.org/torchaudio/models/hdemucs_high_trained.pt) | Set **Separator** to the downloaded file | `a004b2790d73ffeaa535db458a1a79b539dfdbafbccc31f275d07e632ebd7816` |

Use `shasum -a 256` on each file to diagnose mismatches. Repackaged versions can have different hashes.

## 4 · Optional Codex

Set **Codex** to an absolute path to a signed-in [Codex CLI](https://github.com/openai/codex) executable supporting App Server. Sign in externally. Disable Offline Studio when ready and use Check App Server. Review the text disclosure before sending a request. No credentials belong in the repository.

## 5 · Smoke test

Import a copy of a short instrumental. Confirm the arrangement, add lyrics to one section and audition a lead. Save, reopen and export the stem. Compare its timing with the original before generating the entire song.

Run `bash script/layout.sh` for the native screenshot fixture and `bash script/protection.sh` for native audio routing and text comparison. These require a macOS graphical session. Neither invokes a generative model.
