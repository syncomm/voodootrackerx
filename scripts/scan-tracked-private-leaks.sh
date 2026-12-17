#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

declare -a MARKER_LABELS=()
declare -a MARKER_VALUES=()

add_marker() {
  local label="$1"
  local marker
  shift
  printf -v marker "%s" "$@"
  MARKER_LABELS+=("$label")
  MARKER_VALUES+=("$marker")
}

add_marker "macOS absolute home path" "/" "Users"
add_marker "local desktop path component" "Desk" "top"
add_marker "maintainer machine note with apostrophe" "Gregory" "'" "s machine"
add_marker "maintainer machine note" "Gregory" "s machine"
add_marker "private module sentinel with underscore" "_" "DARK" "L"
add_marker "private module sentinel" "DARK" "L"
add_marker "private corpus label-map filename" "vtx-private-xm-corpus-label" "-map"

is_allowed_tracker_fixture() {
  case "$1" in
    tests/fixtures/minimal.xm | \
    tests/reference-xm/generated/basic-instrument-sample.xm | \
    tests/reference-xm/generated/multi-pattern-loop-boundary.xm | \
    tests/reference-xm/generated/instrument-sustained-defaults.xm | \
    tests/reference-xm/generated/instrument-metadata-matrix.xm | \
    tests/reference-xm/generated/instrument-envelopes-keymap.xm | \
    tests/reference-xm/generated/instrument-autovibrato-composition-linear.xm | \
    tests/reference-xm/generated/instrument-autovibrato-composition-amiga.xm | \
    tests/reference-xm/generated/instrument-autovibrato-musical-study-linear.xm | \
    tests/reference-xm/generated/instrument-autovibrato-musical-study-amiga.xm | \
    tests/reference-xm/generated/new-source-onset.xm | \
    tests/reference-xm/generated/panning-slide-semantics.xm | \
    tests/reference-xm/generated/panning-slide-musical-study.xm | \
    tests/reference-xm/generated/glissando-tone-output.xm | \
    tests/reference-xm/generated/fxx-timing.xm | \
    tests/reference-xm/generated/portamento-scaling-linear.xm | \
    tests/reference-xm/generated/portamento-scaling-amiga.xm | \
    tests/reference-xm/generated/tremolo-effects.xm | \
    tests/reference-xm/generated/vibrato-semantics.xm | \
    tests/reference-xm/generated/amiga-vibrato.xm | \
    tests/reference-xm/generated/effect-memory.xm | \
    tests/reference-xm/generated/envelope-release-fadeout-timing.xm | \
    tests/reference-xm/generated/instrument-only-volume-semantics.xm | \
    tests/reference-xm/generated/empty-slot-playback-state.xm | \
    tests/reference-xm/generated/note-only-routing.xm | \
    tests/reference-xm/generated/volume-column-slide-timing.xm | \
    tests/reference-xm/generated/volume-column-pan-slide-timing.xm | \
    tests/reference-xm/generated/vibrato-empty-route-state.xm | \
    tests/reference-xm/generated/volume-column-vibrato.xm | \
    tests/reference-xm/generated/global-volume-slide-timing.xm | \
    tests/reference-xm/generated/global-volume-slide-memory.xm | \
    tests/reference-xm/generated/authored-bxx-fade-v1.xm | \
    tests/reference-xm/generated/tracker-effect-labels-v1.xm | \
    tests/reference-xm/generated/global-volume-publication.xm | \
    tests/reference-xm/generated/cold-a00-output-restoration.xm | \
    tests/reference-xm/generated/cold-600-local-publication.xm | \
    tests/reference-xm/generated/cold-500-local-publication.xm | \
    tests/reference-xm/generated/fine-volume-directional-memory.xm | \
    tests/reference-xm/generated/fine-pitch-directional-memory.xm | \
    tests/reference-xm/generated/extra-fine-pitch-directional-memory.xm | \
    tests/reference-xm/generated/e90-row-entry-retrigger.xm | \
    tests/reference-xm/generated/rxy-counter-timing-carry.xm | \
    tests/reference-xm/generated/delayed-instrument-only-edx.xm | \
    tests/reference-xm/generated/noteoff-kxx-precedence.xm | \
    tests/reference-xm/generated/masked-zero-kxx-v1.xm | \
    tests/reference-xm/generated/pure-delayed-keyoff-v1-minimal-linear.xm | \
    tests/reference-xm/generated/pure-delayed-keyoff-v1-minimal-amiga.xm | \
    tests/reference-xm/generated/pure-delayed-keyoff-v1-held-linear.xm | \
    tests/reference-xm/generated/pure-delayed-keyoff-v1-held-amiga.xm | \
    tests/reference-xm/generated/linear-arpeggio-ordering.xm | \
    tests/reference-xm/generated/amiga-arpeggio-ordering.xm | \
    tests/reference-xm/generated/amiga-portamento-up.xm | \
    tests/reference-xm/generated/amiga-tone-portamento-consumers.xm | \
    tests/reference-xm/generated/ordinary-trigger-tone-target-lifetime.xm | \
    tests/reference-xm/generated/tone-portamento-direction-latch.xm | \
    tests/reference-xm/generated/amiga-fine-extra-fine-finetune.xm | \
    tests/reference-xm/generated/bounded-pitch-conversion-linear.xm | \
    tests/reference-xm/generated/bounded-pitch-conversion-amiga.xm | \
    tests/reference-xm/generated/extreme-pitch-state-amiga.xm | \
    tests/reference-xm/generated/volume-envelope-q8.xm | \
    tests/reference-xm/generated/volume-lxx-loop-end.xm | \
    tests/reference-xm/generated/cold-volume-envelope-start.xm | \
    tests/reference-xm/generated/extreme-pitch-state-linear.xm | \
    tests/reference-xm/generated/cold-tone-portamento-initialization.xm | \
    tests/reference-xm/generated/tone-portamento-retained-source-reset.xm | \
    tests/reference-xm/generated/regular-portamento-memory-admission.xm | \
    tests/fixtures/minimal.mod)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_forbidden_artifact_path() {
  case "$1" in
    *.wav | *.dmg | *.jsonl | *.profraw | *.trace | *.log | *.app | *.app/*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_tracker_module_path() {
  case "$1" in
    *.xm | *.mod)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

declare -a FAILURES=()

while IFS= read -r -d '' path; do
  if is_forbidden_artifact_path "$path"; then
    FAILURES+=("$path: tracked generated/local artifact path is not allowed")
  fi

  if is_tracker_module_path "$path" && ! is_allowed_tracker_fixture "$path"; then
    FAILURES+=("$path: tracked tracker module is not in the public fixture allowlist")
  fi

  if [[ -f "$path" ]] && grep -Iq . "$path"; then
    for index in "${!MARKER_VALUES[@]}"; do
      marker="${MARKER_VALUES[$index]}"
      label="${MARKER_LABELS[$index]}"
      while IFS=: read -r line_number _; do
        FAILURES+=("$path:$line_number: contains blocked marker ($label)")
      done < <(grep -nF "$marker" -- "$path" || true)
    done
  fi
done < <(git ls-files -z)

if ((${#FAILURES[@]} > 0)); then
  echo "Tracked private/local/artifact leak scan failed:" >&2
  printf '  - %s\n' "${FAILURES[@]}" >&2
  echo >&2
  echo "Move private inputs and generated outputs outside the repository, or add only reviewed public fixtures to the allowlist." >&2
  exit 1
fi

echo "Tracked private/local/artifact leak scan passed."
