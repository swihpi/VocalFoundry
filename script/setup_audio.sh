#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="${1:-$HOME/Library/Application Support/VocalFoundry/v}"
if [[ ! -x "$dest/bin/python" ]]; then
  python3.10 -m venv "$dest"
fi
"$dest/bin/python" -c 'import sys; assert sys.prefix != sys.base_prefix and sys.version_info[:2]==(3,10), "Use a Python 3.10 virtual environment"'
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export CPLUS_INCLUDE_PATH="$SDKROOT/usr/include/c++/v1${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
export PIP_DISABLE_PIP_VERSION_CHECK=1
"$dest/bin/python" -m pip install -r Engine/requirements.txt
"$dest/bin/python" -m pip check
"$dest/bin/python" -I -c 'import numpy, scipy, soundfile, pyworld, aaf2, mido, parselmouth, imageio_ffmpeg;print("FFmpeg",imageio_ffmpeg.get_ffmpeg_version())'
