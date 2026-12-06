#!/usr/bin/env bash
# Shared helpers for liquid-sync's bash scripts. Source it; don't run it.
# It defines functions only and sets no shell options: callers own
# `set -euo pipefail`.
#
# Callers set PROG (the prefix for die and warn) before using these. Helpers
# that talk to CouchDB read the curl credentials line from COUCH_AUTH, which
# curl_auth_line builds. It goes to curl on stdin, never in argv.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "lib/common.sh is sourced by liquid-sync's scripts, not run" >&2
  exit 1
fi

die() { echo "${PROG:-liquid-sync}: $*" >&2; exit 1; }
warn() { echo "${PROG:-liquid-sync}: warning: $*" >&2; }
info() { printf '%s\n' "$*"; }

# Print the value of KEY from an env file without sourcing the file.
# Usage: env_value FILE KEY
env_value() {
  local line
  line="$(grep -E "^$2=" "$1" | tail -n 1)" || return 1
  line="${line#*=}"
  # Strip one pair of surrounding quotes, as compose's env_file does.
  case "$line" in
    \"*\") line="${line:1:${#line}-2}" ;;
    \'*\') line="${line:1:${#line}-2}" ;;
  esac
  printf '%s' "$line"
}

# Print a curl config line holding the credentials. Backslashes and double
# quotes are escaped for curl's quoted-string syntax.
# Usage: COUCH_AUTH="$(curl_auth_line USER PASS)"
escape() { local s="${1//\\/\\\\}"; printf '%s' "${s//\"/\\\"}"; }
curl_auth_line() { printf 'user = "%s:%s"' "$(escape "$1")" "$(escape "$2")"; }

# GET URL/PATH with the COUCH_AUTH credentials. Extra arguments go to curl;
# a later --max-time overrides the default. Credentials go to curl on stdin
# (--config -), never in argv, so they don't show in ps.
# Usage: couch_get URL PATH [curl args...]
couch_get() {
  local url="$1" path="$2"
  shift 2
  printf '%s\n' "$COUCH_AUTH" \
    | curl -sS --max-time 10 --config - "$@" "$url$path"
}

# The podman binary: $PODMAN, else podman on PATH, else the macOS .pkg
# installer's /opt/podman/bin/podman.
podman_bin() {
  if [ -n "${PODMAN:-}" ]; then
    printf '%s\n' "$PODMAN"
  elif command -v podman >/dev/null 2>&1; then
    command -v podman
  else
    printf '%s\n' /opt/podman/bin/podman
  fi
}

# Poll URL/_up every 2 s with the COUCH_AUTH credentials until it returns 200.
# Returns 1 on timeout. Dies at once on 401 or 403, so a container still
# running on an older password doesn't look like a slow start.
# Usage: wait_for_couch URL TIMEOUT_SECONDS
wait_for_couch() {
  local url="$1" timeout="$2" start status
  start="$SECONDS"
  while :; do
    status="$(couch_get "$url" /_up --max-time 2 -o /dev/null -w '%{http_code}' \
      </dev/null 2>/dev/null)" || status="000"
    case "$status" in
      200) return 0 ;;
      401|403) die "CouchDB refused the admin credentials (HTTP $status)" ;;
    esac
    [ $((SECONDS - start)) -lt "$timeout" ] || return 1
    sleep 2
  done
}

# Send METHOD URL/PATH to CouchDB. AUTH_LINE is a curl `user = "…"` config line
# (curl_auth_line), passed as an argument so no password is ever exported.
# EXTRA_CONFIG holds further config lines, such as a `data-binary = "…"` body
# and its `header = "Content-Type: application/json"`. Both go to curl on
# stdin (--config -), never in argv. Prints the body, then the HTTP status on
# its own last line, and returns non-zero when curl itself fails. It never
# uses -f, so error bodies are kept. A caller treats a last line that isn't
# three digits as a failure.
# Usage: couch_req AUTH_LINE METHOD URL PATH [EXTRA_CONFIG]
couch_req() {
  local auth="$1" method="$2" url="$3" path="$4" extra="${5:-}"
  {
    printf '%s\n' "$auth"
    [ -z "$extra" ] || printf '%s\n' "$extra"
  } | curl -sS --max-time 10 -X "$method" -w '\n%{http_code}' --config - "$url$path"
}

# Read the admin login from ROOT/couchdb.env (parsed, never sourced) into
# ADMIN_USER and COUCH_AUTH. Neither is exported. Makes no request. PREFIX
# (e.g. "init:") starts each error message.
# Usage: load_admin_env ROOT PREFIX
load_admin_env() {
  local env_file="$1/couchdb.env" prefix="$2" pass
  [ -r "$env_file" ] || die "$prefix couchdb.env not found in $1; run ./liquid-sync init first"
  ADMIN_USER="$(env_value "$env_file" COUCHDB_USER)" \
    || die "$prefix COUCHDB_USER not found in couchdb.env"
  pass="$(env_value "$env_file" COUCHDB_PASSWORD)" \
    || die "$prefix COUCHDB_PASSWORD not found in couchdb.env"
  [ -n "$ADMIN_USER" ] && [ -n "$pass" ] \
    || die "$prefix COUCHDB_USER or COUCHDB_PASSWORD is empty in couchdb.env"
  COUCH_AUTH="$(curl_auth_line "$ADMIN_USER" "$pass")"
}

# Escape a string for the inside of a JSON string literal: backslash first,
# then the double quote. Callers only pass printable ASCII.
json_escape() { local s="${1//\\/\\\\}"; printf '%s' "${s//\"/\\\"}"; }

# A random 32-character alphanumeric password from /dev/urandom. Every stage
# reads finite input, so nothing dies of SIGPIPE under pipefail.
random_password() {
  head -c 48 /dev/urandom | base64 | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-32
}

# Field extractors for CouchDB's compact one-line JSON. Each prints the value
# and returns 0, or prints nothing and returns 1 when the field is absent.
# They match the first occurrence, so a caller that needs certainty about a
# document's shape checks it first (security_class, user_no_roles).
# Usage: json_num FIELD BODY    (an unsigned integer, e.g. doc_count)
#        json_str FIELD BODY    (a string with no escapes, e.g. _rev)
#        json_list OBJ LIST BODY (the raw inner text of OBJ's LIST array)
json_num() {
  local re="\"$1\":([0-9]+)"
  [[ $2 =~ $re ]] || return 1
  printf '%s' "${BASH_REMATCH[1]}"
}
json_str() {
  local re="\"$1\":\"([^\"\\\\]*)\""
  [[ $2 =~ $re ]] || return 1
  printf '%s' "${BASH_REMATCH[1]}"
}
json_list() {
  local obj_re="\"$1\":\\{([^{}]*)\\}" list_re="\"$2\":\\[([^]]*)\\]" inner
  [[ $3 =~ $obj_re ]] || return 1
  inner="${BASH_REMATCH[1]}"
  [[ $inner =~ $list_re ]] || return 1
  printf '%s' "${BASH_REMATCH[1]}"
}

# Sort a database's _security object into "ours" (exactly 0013 R3's: no
# admins, the vault's own user as the only member), "default" (no names, and
# roles only [] or ["_admin"]: CouchDB 3.5's
# {"members":{"roles":["_admin"]},"admins":{"roles":["_admin"]}} for a new
# database, or {}), or "foreign". A missing object or list counts as [].
# Anything the strict shape check can't read is "foreign", never "ours", so
# vault add refuses rather than taking over a database it doesn't own.
# Usage: security_class VAULT BODY
security_class() {
  local vault="$1" body="$2"
  local obj='"(admins|members)":\{([^{}]*)\}'
  local top="^\\{($obj(,$obj)?)?\\}\$"
  local str='"[^"\\]*"'
  local arr="\\[($str(,$str)*)?\\]"
  local lst="\"(names|roles)\":$arr"
  local inner_re="^($lst(,$lst)?)?\$"
  if ! [[ $body =~ $top ]]; then echo foreign; return; fi
  # The same key twice is ambiguous: refuse it.
  if [ -n "${BASH_REMATCH[5]}" ] && [ "${BASH_REMATCH[2]}" = "${BASH_REMATCH[5]}" ]; then
    echo foreign; return
  fi
  local o l inner
  for o in admins members; do
    inner="$(json_list_inner "$o" "$body")"
    if ! [[ $inner =~ $inner_re ]]; then echo foreign; return; fi
    for l in names roles; do
      local count="${inner//\"$l\":/$'\x01'}"
      count="${count//[!$'\x01']/}"
      if [ "${#count}" -gt 1 ]; then echo foreign; return; fi
    done
  done
  local an ar mn mr
  an="$(json_list admins names "$body" || true)"
  ar="$(json_list admins roles "$body" || true)"
  mn="$(json_list members names "$body" || true)"
  mr="$(json_list members roles "$body" || true)"
  if [ -z "$an" ] && [ -z "$ar" ] && [ "$mn" = "\"$vault\"" ] && [ -z "$mr" ]; then
    echo ours
  elif [ -z "$an" ] && [ -z "$mn" ] \
    && { [ -z "$ar" ] || [ "$ar" = '"_admin"' ]; } \
    && { [ -z "$mr" ] || [ "$mr" = '"_admin"' ]; }; then
    echo default
  else
    echo foreign
  fi
}

# The raw inner text of top-level object OBJ in BODY, or nothing if absent.
json_list_inner() {
  local re="\"$1\":\\{([^{}]*)\\}"
  [[ $2 =~ $re ]] || return 0
  printf '%s' "${BASH_REMATCH[1]}"
}

# True when BODY is a flat user document (no nested objects or escapes) with
# exactly one "roles" key, whose value is [].
# Usage: user_no_roles BODY
user_no_roles() {
  local body="$1" rest
  local flat='^\{[^{}\\]*\}$'
  [[ $body =~ $flat ]] || return 1
  rest="${body/\"roles\":/}"
  [ "$rest" != "$body" ] && [[ $rest != *\"roles\":* ]] || return 1
  [[ $body == *\"roles\":\[\]* ]]
}

# True when user document BODY holds a key other than the ones a whole-
# document PUT with a new password keeps or CouchDB regenerates (0013 R7).
# Usage: user_extra_keys BODY
user_extra_keys() {
  local body="$1" k
  for k in _id _rev name type roles password_scheme iterations derived_key salt pbkdf2_prf; do
    body="${body//\"$k\":/}"
  done
  [[ $body =~ \"[^\"]*\": ]]
}
