#!/usr/bin/env bash
# OSL worker entrypoint: copy this endpoint's model files from the RunPod global volume to the worker's local
# container disk, then hand over to the stock worker (/start.sh).
#
# Why: the global volume is object-backed. ComfyUI reads model files in scattered small pieces, which ran at
# ~2 MB/s there (benchmark 2 Dec 2026), while parallel byte-range reads ran at ~230 MB/s and the local disk
# writes at ~1.6 GB/s. So: copy first (parallel ranges), then ComfyUI loads from local NVMe.
#
# Env (set per endpoint):
#   OSL_SYNC        space-separated paths under models/ copied BEFORE ComfyUI starts (needed by every job)
#   OSL_BACKGROUND  paths copied after ComfyUI has started (only some jobs need them)
#   OSL_PARALLEL    parallel readers (default 16)      OSL_CHUNK_MB  chunk size (default 256)
# extra_model_paths.yaml lists /models-local before /runpod-volume, so a file that is not copied yet (or failed
# to copy) is still found on the volume: slower, never broken. Partial copies live in /models-local/.partial and
# are renamed into place only when complete.
set -u
SRC="${OSL_SRC:-/runpod-volume/models}"
DST="${OSL_DST:-/models-local}"
P="${OSL_PARALLEL:-16}"
CHUNK_MB="${OSL_CHUNK_MB:-256}"
export CH=$((CHUNK_MB / 16)) # chunk size in 16 MiB dd blocks

log() { echo "osl-hydrate: $*"; }
now() { date +%s.%N; }

copy_set() { # $1 label, $2 space-separated relative paths
  local label=$1 list=$2 jobs t0 t1 total=0 rel src dst part size n i rc
  [ -n "$list" ] || return 0
  jobs=$(mktemp)
  t0=$(now)
  for rel in $list; do
    src="$SRC/$rel" dst="$DST/$rel" part="$DST/.partial/$rel"
    if [ -f "$dst" ]; then continue; fi
    if [ ! -f "$src" ]; then log "$label: not on volume, skipped: $rel"; continue; fi
    size=$(stat -c %s "$src")
    total=$((total + size))
    mkdir -p "$(dirname "$part")" "$(dirname "$dst")"
    fallocate -l "$size" "$part" 2>/dev/null || truncate -s "$size" "$part"
    n=$(((size + CHUNK_MB * 1048576 - 1) / (CHUNK_MB * 1048576)))
    for ((i = 0; i < n; i++)); do echo "$src $part $i"; done >>"$jobs"
  done
  local free
  free=$(df --output=avail -B1 "$DST" | tail -1)
  if [ "$total" -gt "$free" ]; then
    log "$label: needs $((total / 1000000000)) GB, only $((free / 1000000000)) GB free on container disk; using the volume"
    rm -rf "$DST/.partial"
    rm -f "$jobs"
    return 0
  fi
  # Each chunk retries 3× with backoff; chunks that still fail are re-run in later rounds with half the readers
  # (the global volume returns EIO/EAGAIN under heavy parallel reads, seen in US-MO-1 on 2 Dec 2026).
  local chunk_cmd round p=$P n
  chunk_cmd='for t in 1 2 3; do dd if="$0" of="$1" bs=16M skip=$(($2 * CH)) seek=$(($2 * CH)) count=$CH conv=notrunc status=none 2>/dev/null && exit 0; sleep $((t * 2)); done; echo "$0 $1 $2" >>"$FAILED"; exit 0'
  rc=1
  for round in 1 2 3 4 5; do
    FAILED=$(mktemp)
    export FAILED
    xargs -r -P "$p" -L1 bash -c "$chunk_cmd" <"$jobs"
    if [ ! -s "$FAILED" ]; then
      rc=0
      rm -f "$FAILED"
      break
    fi
    n=$(wc -l <"$FAILED")
    log "$label: round $round: $n chunk(s) failed after retries; re-running them with $((p > 2 ? p / 2 : 1)) readers"
    mv -f "$FAILED" "$jobs"
    p=$((p > 2 ? p / 2 : 1))
  done
  [ "$rc" -eq 0 ] || log "$label: WARNING copy failed after 5 rounds; ComfyUI will read these files from the volume (very slow)"
  for rel in $list; do
    part="$DST/.partial/$rel" dst="$DST/$rel" src="$SRC/$rel"
    [ -f "$part" ] || continue
    if [ "$rc" -eq 0 ] && [ "$(stat -c %s "$part")" = "$(stat -c %s "$src")" ]; then
      mv -f "$part" "$dst"
    else
      log "$label: incomplete, left on volume: $rel"
      rm -f "$part"
    fi
  done
  t1=$(now)
  awk -v b="$total" -v s="$t0" -v e="$t1" -v l="$label" \
    'BEGIN{t=e-s; if(t<0.001)t=0.001; printf "osl-hydrate: %s: %.1f GB in %.1f s (%.0f MB/s)\n", l, b/1e9, t, b/1e6/t}'
  rm -f "$jobs"
}

if [ -d "$SRC" ]; then
  mkdir -p "$DST"
  log "start: sync=[${OSL_SYNC:-}] background=[${OSL_BACKGROUND:-}] parallel=$P chunk=${CHUNK_MB}MB"
  copy_set sync "${OSL_SYNC:-}"
  if [ -n "${OSL_BACKGROUND:-}" ]; then
    (copy_set background "$OSL_BACKGROUND") &
  fi
else
  log "no volume at $SRC; skipping copy"
fi

[ -n "${OSL_NO_EXEC:-}" ] && { wait; exit 0; }
exec /start.sh
