#!/usr/bin/env bash
# Local orchestrator for arcnode demo-video captions: strips + resamples the
# take locally, sends only audio to the GPU host (173.211.12.43 / arketyped)
# for faster-whisper, brings the SRT back next to the original file.
#
# Not Ansible-managed — there's no "Joe's laptop" host in inventory.ini, so
# this installs by hand: copy it onto your laptop's PATH and chmod +x it.
# The remote half (CUDA, faster-whisper, large-v3, the `transcribe` wrapper)
# is provisioned by content-creation.yml in this repo.
#
# Reason: video stripped to 16kHz mono FLAC before it leaves the laptop — a
# 12-min take goes from ~600MB-1GB to ~10-13MB, and whisper downmixes to
# 16kHz mono internally anyway, so there's no accuracy cost. No stdin
# piping: some whisper builds want a seekable file, and a broken pipe
# mid-run loses the whole transcribe — a ~10MB scp is about a second and
# is trivially restartable if it drops.
set -euo pipefail

REMOTE_HOST="admin@173.211.12.43"
REMOTE_PORT="8922"
SSH_KEY="$HOME/sb-mac.pem"   # adjust to wherever this laptop keeps the key

if [ $# -ne 1 ]; then
  echo "usage: transcribe-remote <video-or-audio-file>" >&2
  exit 1
fi

input="$1"
dir="$(cd "$(dirname "$input")" && pwd)"
base="$(basename "${input%.*}")"
srt="$dir/$base.srt"

flac="$(mktemp --suffix=.flac)"
trap 'rm -f "$flac"' EXIT

echo "extracting audio locally..." >&2
ffmpeg -y -loglevel error -i "$input" -vn -ac 1 -ar 16000 -c:a flac "$flac"

remote_flac="/tmp/transcribe-$(basename "$flac")"
remote_srt="${remote_flac%.flac}.srt"

echo "sending audio ($(du -h "$flac" | cut -f1))..." >&2
scp -i "$SSH_KEY" -P "$REMOTE_PORT" -q "$flac" "$REMOTE_HOST:$remote_flac"

echo "transcribing on the GPU host..." >&2
ssh -i "$SSH_KEY" -p "$REMOTE_PORT" "$REMOTE_HOST" "transcribe '$remote_flac'" >&2

echo "fetching SRT..." >&2
scp -i "$SSH_KEY" -P "$REMOTE_PORT" -q "$REMOTE_HOST:$remote_srt" "$srt"

ssh -i "$SSH_KEY" -p "$REMOTE_PORT" "$REMOTE_HOST" "rm -f '$remote_flac' '$remote_srt'"

echo "wrote $srt" >&2
