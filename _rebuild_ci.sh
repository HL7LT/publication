#!/bin/bash
# Rebuilds HL7LT IGs on build.fhir.org. See REBUILD.md.
# Keep in step with _rebuild_ci.ps1.
set -euo pipefail

ORG="HL7LT"
BRANCH="main"
TRIGGER_URL="https://us-central1-fhir-org-starter-project.cloudfunctions.net/ig-commit-trigger"
BUILD_URL="https://build.fhir.org/ig/$ORG"
# Builds look up "current" dependencies in this index, which is updated about a minute after a build.
INDEX_URL="https://build.fhir.org/ig/qas.json"
POLL_SECONDS="${POLL_SECONDS:-30}"
TIMEOUT_MINUTES="${TIMEOUT_MINUTES:-30}"

# Dependency order: each stage needs the packages of the stages before it.
STAGES=(
  "ig-eu-ehds"
  "ig-lt-base"
  "ig-lt-lab ig-lt-lifestyle ig-lt-vitalsigns"
  "ig-lt-breast ig-lt-cervical ig-lt-colorectal ig-lt-cvd ig-lt-lung ig-lt-prostate ig-lt-espbi"
)

usage() {
  cat <<USAGE
Usage: $0 --status [ig ...]     Show the state of the builds, change nothing
       $0 [--no-wait] all       Rebuild every IG, stage by stage
       $0 [--no-wait] ig ...    Rebuild the named IGs, e.g. eu base cvd
USAGE
}

# Last-Modified of a URL as a sortable "YYYY-MM-DD HH:MM:SS"; empty if the page doesn't exist.
modified() {
  curl -sSIL --max-time 30 "$1" | tr -d '\r' | awk '
    /^HTTP\// { code = $2; stamp = "" }
    tolower($1) == "last-modified:" {
      month = (index("JanFebMarAprMayJunJulAugSepOctNovDec", $4) + 2) / 3
      stamp = sprintf("%s-%02d-%02d %s", $5, month, $3, $6)
    }
    END { if (code == 200) print stamp; else if (code != 404) exit 1 }'
}

read_state() { # sets OK_AT and FAILED_AT
  OK_AT=$(modified "$BUILD_URL/$1/branches/$BRANCH/qa.json") &&
  FAILED_AT=$(modified "$BUILD_URL/$1/branches/$BRANCH/failure/build.log")
}

print_state() { # returns 1 unless the latest build succeeded
  local log="$BUILD_URL/$1/branches/$BRANCH/failure/build.log" missing
  if [[ -z "$OK_AT" && -z "$FAILED_AT" ]]; then
    echo "MISSING  $1  no build on the server"
    return 1
  elif [[ "$FAILED_AT" > "$OK_AT" ]]; then
    echo "FAILED   $1  $FAILED_AT UTC${OK_AT:+ (site still shows the build of $OK_AT)}"
    missing=$(curl -sSL --max-time 60 "$log" | grep -aoE 'Failed to load [a-z0-9.-]+#[A-Za-z0-9.-]+' | sed 's/Failed to load //; s/[.:]$//' | sort -u | tr '\n' ' ' || true)
    [[ -z "$missing" ]] || echo "         packages not found: $missing"
    echo "         log: $log"
    return 1
  fi
  echo "OK       $1  $OK_AT UTC  $BUILD_URL/$1/"
}

trigger() {
  local response
  response=$(curl -sS --max-time 60 -X POST "$TRIGGER_URL" -H 'Content-Type: application/json' \
    -w ' HTTP %{http_code}' \
    -d "{\"ref\":\"refs/heads/$BRANCH\",\"repository\":{\"full_name\":\"$ORG/$1\"}}") || return 1
  # "ok":true with "created":false means that a build of this IG is already running or queued.
  if [[ "$response" != *" HTTP 200" ]] || [[ "$response" != *'"created":true'* && "$response" != *'"ok":true'* ]]; then
    echo "ERROR    $1  build not scheduled: $response" >&2
    return 1
  fi
  echo "STARTED  $1"
}

repo_name() {
  local name="$1" stage repo
  [[ "$name" == "eu" ]] && name="ig-eu-ehds"
  for stage in "${STAGES[@]}"; do
    for repo in $stage; do
      if [[ "$repo" == "$name" || "$repo" == "ig-lt-$name" ]]; then echo "$repo"; return; fi
    done
  done
  echo "Unknown IG: $1" >&2
  return 1
}

STATUS=false; WAIT=true; ALL=false; SELECTED=" "
for arg in "$@"; do
  case "$arg" in
    --status) STATUS=true ;;
    --no-wait) WAIT=false ;;
    -h|--help) usage; exit 0 ;;
    all) ALL=true ;;
    -*) usage >&2; exit 2 ;;
    *) repo=$(repo_name "$arg") || exit 2; SELECTED="$SELECTED$repo " ;;
  esac
done
if [[ "$SELECTED" == " " ]]; then
  if ! $ALL && ! $STATUS; then usage >&2; exit 2; fi
  ALL=true
fi

FAILURES=0
for stage in "${STAGES[@]}"; do
  PENDING=""; LATEST=""
  for repo in $stage; do
    if ! $ALL && [[ "$SELECTED" != *" $repo "* ]]; then continue; fi
    if ! read_state "$repo"; then
      echo "ERROR    $repo  cannot read the build state" >&2; FAILURES=$((FAILURES + 1)); continue
    fi
    if $STATUS; then
      print_state "$repo" || FAILURES=$((FAILURES + 1))
    elif trigger "$repo"; then
      PENDING="$PENDING $repo|${OK_AT// /_}|${FAILED_AT// /_}"
    else
      FAILURES=$((FAILURES + 1))
    fi
  done
  if $STATUS || ! $WAIT; then continue; fi

  # A build is finished when its result or its failure log on the server changes.
  DEADLINE=$((SECONDS + TIMEOUT_MINUTES * 60))
  while true; do
    if [[ -z "$PENDING" ]]; then
      if (( FAILURES > 0 )) || [[ -z "$LATEST" ]]; then break; fi
      INDEX_AT=$(modified "$INDEX_URL") || INDEX_AT=""
      if [[ "$INDEX_AT" > "$LATEST" ]]; then break; fi
    fi
    if (( SECONDS >= DEADLINE )); then
      for item in $PENDING; do echo "TIMEOUT  ${item%%|*}  no result after $TIMEOUT_MINUTES minutes. It may still be running: check later with --status" >&2; done
      [[ -n "$PENDING" ]] || echo "TIMEOUT  the package index was not updated after $TIMEOUT_MINUTES minutes" >&2
      FAILURES=$((FAILURES + 1)); break
    fi
    sleep "$POLL_SECONDS"
    LEFT=""
    for item in $PENDING; do
      repo="${item%%|*}"
      if ! read_state "$repo" || [[ "$repo|${OK_AT// /_}|${FAILED_AT// /_}" == "$item" ]]; then
        LEFT="$LEFT $item"
      else
        print_state "$repo" || FAILURES=$((FAILURES + 1))
        if [[ "$OK_AT" > "$LATEST" ]]; then LATEST="$OK_AT"; fi
      fi
    done
    PENDING="$LEFT"
  done

  if (( FAILURES > 0 )); then
    echo "Stopped: later IGs depend on this stage. Fix the errors above and run again." >&2
    exit 1
  fi
done
(( FAILURES == 0 ))
