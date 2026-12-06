#!/usr/bin/env bash
# Tests for `./liquid-sync vault add` and `vault list` (0013 AC1-AC9, AC14,
# AC16).
# A stub podman stands in for the LiveSync CLI containers: it proves the
# order, argv, environment, modes and cleanup, not LiveSync's behaviour.
# Each case runs a fresh copy of the scripts in a temp dir, with a fake
# couchdb.env (fake credentials only) and a stub curl first on PATH. The stub
# answers from per-case files that mimic CouchDB 3.5's real responses, and
# logs every call, its argv, its environment and its stdin, so the cases can
# check where each password does and doesn't appear. No real CouchDB, stack
# or env file is touched.
# Prints "ok <case>" or "FAIL <case>: why"; exits 1 on any failure.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
tmp="$(mktemp -d /tmp/liquid-sync-vault-test.XXXXXX)"

# Refuse to delete anything but our own temp dir.
assert_tmp() {
  case "$tmp" in
    /tmp/liquid-sync-vault-test.?*) ;;
    *) echo "refusing to clean up unexpected path: $tmp" >&2; return 1 ;;
  esac
}
assert_tmp
trap 'assert_tmp && rm -rf "$tmp"' EXIT

failed=0
ok() { echo "ok $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }

BASE=http://couch.test
ADMIN_PW="canaryAdmin${$}x"

# The stub curl. It reads -X and the URL from argv and its config from stdin,
# logs the call, and answers from $STUB_DIR/<METHOD>~<path with / as ~>, with
# @<user> added for a login other than the admin's. Numbered variants
# (<key>.1, <key>.2, ...) answer successive calls when present. Each answer
# file is a status line, then the body. With no file it answers 404, and it
# answers 415 to a body sent without a JSON content type, as CouchDB does.
mkdir -p "$tmp/bin"
cat >"$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
method=GET url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -X) i=$((i + 1)); method="${args[$i]}" ;;
    http*) url="${args[$i]}" ;;
  esac
  i=$((i + 1))
done
printf '%s\n' "$*" >>"$LOG_DIR/argv.log"
env >>"$LOG_DIR/env.log"
stdin="$(cat)"
printf '%s\n' "$stdin" >>"$LOG_DIR/stdin.log"

# Undo curl's quoted-string escapes (\\ and \") in a config value.
unquote() {
  local s="$1"
  s="${s#*= \"}"
  s="${s%\"}"
  s="${s//\\\\/$'\x01'}"
  s="${s//\\\"/\"}"
  printf '%s' "${s//$'\x01'/\\}"
}
user="" body="" has_body=0 ct=no
while IFS= read -r line; do
  case "$line" in
    'user = '*) user="$(unquote "$line")"; user="${user%%:*}" ;;
    'data-binary = '*) body="$(unquote "$line")"; has_body=1 ;;
    'header = "Content-Type: application/json"') ct=yes ;;
  esac
done <<<"$stdin"
path="${url#"$BASE"}"
printf '%s %s %s %s\n' "$method" "$path" "$user" "$ct" >>"$LOG_DIR/calls.log"
[ "$has_body" -eq 0 ] || printf '%s\n' "$body" >>"$LOG_DIR/bodies.log"

if [ "$has_body" -eq 1 ] && [ "$ct" = no ]; then
  printf '%s\n%s' '{"error":"bad_content_type","reason":"Content-Type must be application/json"}' 415
  exit 0
fi
key="$method${path//\//\~}"
[ "$user" = admin ] || key="$key@$user"
count_file="$STUB_DIR/.count.$key"
n=$(( $(cat "$count_file" 2>/dev/null || echo 0) + 1 ))
echo "$n" >"$count_file"
answer="$STUB_DIR/$key"
[ -e "$answer.$n" ] && answer="$answer.$n"
if [ -e "$answer" ]; then
  status="$(head -n 1 "$answer")"
  resp="$(tail -n +2 "$answer")"
else
  status=404 resp='{"error":"not_found","reason":"missing"}'
fi
# CouchDB ends each body with a newline, then curl's -w adds \n<status>.
printf '%s\n\n%s' "$resp" "$status"
EOF
chmod +x "$tmp/bin/curl"

# The stub podman. It logs argv, environment and (for run -i) stdin, and adds
# a "PODMAN settings" or "PODMAN setup" line to calls.log so the order with
# curl's calls shows. The settings run writes a fake settings.json; the setup
# run makes the stub curl answer 200 for both of LiveSync's _local documents.
# Files in $STUB_DIR switch it: podman-settings-fail, podman-setup-fail,
# podman-setup-partial (milestone stays 404), podman-setup-sleep (seconds).
cat >"$tmp/bin/podman" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG_DIR/podman-argv.log"
env >>"$LOG_DIR/podman-env.log"
mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
case "${1:-}" in
  inspect) echo "liquid-sync_test "; exit 0 ;;
  image|pull|unshare) exit 0 ;;
  run) ;;
  *) exit 1 ;;
esac
src="" interactive=0 kind=setup prev=""
for a in "$@"; do
  case "$a" in
    -i) interactive=1 ;;
    *:/data:Z) [ "$prev" != -v ] || src="${a%:/data:Z}" ;;
    --entrypoint) kind=settings ;;
  esac
  prev="$a"
done
[ "$interactive" -eq 0 ] || cat >>"$LOG_DIR/podman-stdin.log"
printf 'PODMAN %s\n' "$kind" >>"$LOG_DIR/calls.log"
[ -n "$src" ] && printf '%s dir %s\n' "$kind" "$(mode_of "$src")" >>"$LOG_DIR/podman-modes.log"
if [ "$kind" = settings ]; then
  [ ! -e "$STUB_DIR/podman-settings-fail" ] || exit 1
  printf '{"fake":true}\n' >"$src/settings.json"
  chmod 600 "$src/settings.json"
  exit 0
fi
: >"$LOG_DIR/setup-started"
if [ -e "$STUB_DIR/podman-setup-sleep" ]; then sleep "$(cat "$STUB_DIR/podman-setup-sleep")"; fi
[ ! -e "$STUB_DIR/podman-setup-fail" ] || exit 3
# The answer files are named as the stub curl names them.
answer_200() { printf '200\n{"_id":"%s"}\n' "${1#/notes/}" >"$STUB_DIR/GET${1//\//\~}"; }
[ -e "$STUB_DIR/podman-setup-partial" ] || answer_200 /notes/_local/obsydian_livesync_milestone
answer_200 /notes/_local/obsidian_livesync_sync_parameters
EOF
chmod +x "$tmp/bin/podman"

# A UTF-8 locale for the cases that check the C-locale guards: the first one
# this machine has (macOS has en_US.UTF-8, most Linux images C.UTF-8).
UTF8=C
for l in en_US.UTF-8 C.UTF-8 C.utf8 en_US.utf8; do
  if locale -a 2>/dev/null | grep -qx "$l"; then UTF8="$l"; break; fi
done

n=0
T=""
# Make a fresh copy of the scripts in $tmp/tN with a fake couchdb.env, and
# point T at it. Every case starts with CouchDB up.
new_tree() {
  n=$((n + 1))
  T="$tmp/t$n"
  mkdir -p "$T/lib" "$T/stub" "$T/tmpd"
  cp "$here/liquid-sync" "$T/"
  cp "$here/lib/common.sh" "$T/lib/"
  printf '%s\n' 'COUCHDB_USER=admin' "COUCHDB_PASSWORD=$ADMIN_PW" >"$T/couchdb.env"
  chmod 600 "$T/couchdb.env"
  answer GET /_up 200 '{"seeds":{},"status":"ok"}'
}

# Write the stub's answer for METHOD PATH. Usage: answer METHOD PATH STATUS BODY
# [N] [USER]. N makes it the answer to the Nth such call only.
answer() {
  local key="$1${2//\//\~}"
  [ -z "${6:-}" ] || key="$key@$6"
  [ -z "${5:-}" ] || key="$key.$5"
  printf '%s\n%s\n' "$3" "$4" >"$T/stub/$key"
}

# CouchDB 3.5's shapes, as probed on the local stack (0013 plan step 1).
SEC_DEFAULT='{"members":{"roles":["_admin"]},"admins":{"roles":["_admin"]}}'
sec_ours() { printf '{"admins":{"names":[],"roles":[]},"members":{"names":["%s"],"roles":[]}}' "$1"; }
db_info() {
  printf '{"instance_start_time":"1796571364","db_name":"%s","purge_seq":"0-g1AAAABP","update_seq":"0-g1AAAACL","sizes":{"file":16692,"external":0,"active":0},"props":{},"doc_del_count":7,"doc_count":%s,"disk_format_version":8,"compact_running":false,"cluster":{"q":2,"n":1,"w":1,"r":1}}' "$1" "$2"
}
user_doc() {
  printf '{"_id":"org.couchdb.user:%s","_rev":"1-4f1113443c94a051c04a2d8ea046be45","password_scheme":"pbkdf2","pbkdf2_prf":"sha256","salt":"fakesalt0000000000000000000000ff","iterations":600000,"derived_key":"fakederivedkey00000000000000000000000000000000000000000000000000",%s"name":"%s","roles":%s,"type":"user"}' "$1" "${3:-}" "$1" "$2"
}

# Stub states for vault V. Each sets the GETs for one part.
db_present() { answer GET "/$1" 200 "$(db_info "$1" "${2:-0}")"; }
sec_is() { answer GET "/$1/_security" 200 "$2"; }
user_present() { answer GET "/_users/org.couchdb.user:$1" 200 "$(user_doc "$1" "${2:-[]}" "${3:-}")"; }
# PUT answers for a fresh vault V.
puts_ok() {
  answer PUT "/$1" 201 '{"ok":true}'
  answer PUT "/$1/_security" 200 '{"ok":true}'
  answer PUT "/_users/org.couchdb.user:$1" 201 "{\"ok\":true,\"id\":\"org.couchdb.user:$1\",\"rev\":\"1-de3d\"}"
}
# LiveSync's setup in vault V: both _local documents.
ls_done() {
  answer GET "/$1/_local/obsydian_livesync_milestone" 200 '{"_id":"_local/obsydian_livesync_milestone","_rev":"0-1"}'
  answer GET "/$1/_local/obsidian_livesync_sync_parameters" 200 '{"_id":"_local/obsidian_livesync_sync_parameters","_rev":"0-2"}'
}
# A complete, matching vault V.
complete() { db_present "$1" 3; sec_is "$1" "$(sec_ours "$1")"; user_present "$1"; ls_done "$1"; }

# Run liquid-sync in $T with stdin from $STDIN (default /dev/null, which
# isn't a terminal). Sets rc; output lands in $T/out and $T/err. Nothing
# secret is ever in this environment, so env.log can be grepped for leaks.
# DECOYS=1 exports, with harmless values, every name liquid-sync ever holds
# a password in, to prove an inherited export can't carry one to curl.
DECOY_ENV="pw=decoy pass=decoy doc=decoy auth=decoy extra=decoy s=decoy resp=decoy phrase=decoy json=decoy COUCH_AUTH=decoy ADMIN_USER=decoy"
rc=0
# shellcheck disable=SC2086 # DECOY_ENV splits into words on purpose
run() {
  set +e
  env -u COUCHDB_USER -u COUCHDB_PASSWORD -u LIQUID_SYNC_PUBLIC_URL -u XDG_RUNTIME_DIR \
    PATH="$tmp/bin:$PATH" STUB_DIR="$T/stub" LOG_DIR="$T" BASE="$BASE" \
    PODMAN="${PODMAN_STUB:-$tmp/bin/podman}" TMPDIR="$T/tmpd" \
    COUCHDB_URL="$BASE" ${PUBLIC_URL:+LIQUID_SYNC_PUBLIC_URL="$PUBLIC_URL"} \
    ${DECOYS:+$DECOY_ENV} \
    "$T/liquid-sync" "$@" <"${STDIN:-/dev/null}" >"$T/out" 2>"$T/err"
  rc=$?
  set -e
}

# Run liquid-sync in $T under a pseudo-terminal, as an owner's own terminal
# would. Sets rc from a file the in-pty wrapper writes (script's own exit code
# differs between BSD and util-linux). stderr goes to its own file, and the
# pty's \r and macOS's leading ^D^H^H are stripped from stdout.
tty_kind=""
case "$(uname)" in
  Darwin) command -v script >/dev/null && tty_kind=bsd ;;
  *) script --version 2>/dev/null | grep -q util-linux && tty_kind=util-linux ;;
esac
# shellcheck disable=SC2086 # DECOY_ENV splits into words on purpose
in_tty() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  local wrapper='"$@" 2>"$TTY_ERR"; echo "$?" >"$TTY_RC"'
  rm -f "$T/rc" "$T/fifo"
  if [ -z "$tty_kind" ]; then
    echo "test needs BSD (macOS) or util-linux script(1) for its terminal cases" >"$T/err"
    rc=255; : >"$T/out"; return 0
  fi
  set +e
  if [ "$tty_kind" = bsd ]; then
    # macOS's script rejects a FIFO on stdin, so it gets /dev/null; at EOF it
    # sends ^D to the pty and still waits for the command to finish.
    env -u COUCHDB_USER -u COUCHDB_PASSWORD -u LIQUID_SYNC_PUBLIC_URL -u XDG_RUNTIME_DIR \
      PATH="$tmp/bin:$PATH" STUB_DIR="$T/stub" LOG_DIR="$T" BASE="$BASE" \
      PODMAN="${PODMAN_STUB:-$tmp/bin/podman}" TMPDIR="$T/tmpd" \
      COUCHDB_URL="$BASE" ${PUBLIC_URL:+LIQUID_SYNC_PUBLIC_URL="$PUBLIC_URL"} \
      TTY_ERR="$T/err" TTY_RC="$T/rc" ${DECOYS:+$DECOY_ENV} \
      script -q /dev/null bash -c "$wrapper" _ "$T/liquid-sync" "$@" \
      </dev/null >"$T/out.raw"
  else
    # util-linux's script may stop at EOF on stdin, so stdin is a FIFO held
    # open until the command has finished.
    mkfifo "$T/fifo"
    env -u COUCHDB_USER -u COUCHDB_PASSWORD -u LIQUID_SYNC_PUBLIC_URL -u XDG_RUNTIME_DIR \
      PATH="$tmp/bin:$PATH" STUB_DIR="$T/stub" LOG_DIR="$T" BASE="$BASE" \
      PODMAN="${PODMAN_STUB:-$tmp/bin/podman}" TMPDIR="$T/tmpd" \
      COUCHDB_URL="$BASE" ${PUBLIC_URL:+LIQUID_SYNC_PUBLIC_URL="$PUBLIC_URL"} \
      TTY_ERR="$T/err" TTY_RC="$T/rc" ${DECOYS:+$DECOY_ENV} \
      script -qec "$(printf '%q ' bash -c "$wrapper" _ "$T/liquid-sync" "$@")" /dev/null \
      <"$T/fifo" >"$T/out.raw" &
    local pid=$!
    exec 9>"$T/fifo"
    wait "$pid"
    exec 9>&-
  fi
  set -e
  rc="$(cat "$T/rc" 2>/dev/null || echo 255)"
  LC_ALL=C tr -d '\r\004\010' <"$T/out.raw" >"$T/out"
}

calls() { cat "$T/calls.log" 2>/dev/null || true; }
puts() { calls | grep -v -e '^GET ' -e '^PODMAN ' || true; }
# The writes and container runs, in order.
steps() { calls | grep -v '^GET ' || true; }
no_podman() { [ ! -e "$T/podman-argv.log" ]; }
podman_runs() { grep -c '^run ' "$T/podman-argv.log" 2>/dev/null || true; }
tmp_clean() { [ -z "$(ls -A "$T/tmpd")" ]; }
last_line() { tail -n 1 "$T/out"; }
# True when $1 appears in argv, the environment (curl's or podman's), stdout
# or stderr.
leaked() {
  local f
  for f in "$T/argv.log" "$T/env.log" "$T/podman-argv.log" "$T/podman-env.log" "$T/out" "$T/err"; do
    [ -e "$f" ] && grep -qF -- "$1" "$f" && return 0
  done
  return 1
}

# 0013 AC1: dispatch and help.
new_tree
help_ok=1
for args in "vault" "vault --help" "vault add --help" "vault list --help" "vault -h"; do
  # shellcheck disable=SC2086 # split on purpose
  run $args
  if [ "$rc" -ne 0 ] || ! grep -q 'Usage: ./liquid-sync vault' "$T/out" || [ -s "$T/err" ]; then
    fail "AC1 help and dispatch" "'$args': rc=$rc, want 0 with usage on stdout"; help_ok=0
  fi
done
for args in "vault bogus" "vault add a b" "vault list extra" "vault add" "vault add --bogus notes"; do
  # shellcheck disable=SC2086
  run $args
  if [ "$rc" -ne 2 ] || ! grep -q 'Usage: ./liquid-sync vault' "$T/err" || [ -s "$T/out" ]; then
    fail "AC1 help and dispatch" "'$args': rc=$rc, want 2 with usage on stderr"; help_ok=0
  fi
done
run --help
if ! grep -q '^  vault' "$T/out"; then fail "AC1 help and dispatch" "top-level --help doesn't list vault"; help_ok=0; fi
if [ -e "$T/calls.log" ]; then fail "AC1 help and dispatch" "curl was called"; help_ok=0; fi
[ "$help_ok" -eq 0 ] || ok "AC1 help and dispatch"

# 0013 AC2: names. Every bad name exits 2 with no request; good names get
# past validation (to the stub, which then sees requests). A UTF-8 locale is
# exported so the C-locale guard is exercised.
long="a$(printf 'b%.0s' $(seq 1 48))"
names_ok=1
for bad in Ab 1a a_b a/b "" "$long" notes-archive notes-archiver notes-replicator \
           archiver replicator admin "é" "notes " -x; do
  new_tree
  LC_ALL="$UTF8" run vault add "$bad"
  if [ "$rc" -ne 2 ] || [ -e "$T/calls.log" ]; then
    fail "AC2 names" "'$bad': rc=$rc, want 2 with no request"; names_ok=0
  fi
done
for good in notes my-vault-2 "a$(printf 'b%.0s' $(seq 1 47))"; do
  new_tree
  LC_ALL="$UTF8" run vault add "$good" --dry-run
  if ! grep -q '^GET /_up ' "$T/calls.log" 2>/dev/null; then
    fail "AC2 names" "'$good' didn't pass validation: rc=$rc $(cat "$T/err")"; names_ok=0
  fi
done
[ "$names_ok" -eq 0 ] || ok "AC2 names"

R3_BODY='{"admins":{"names":[],"roles":[]},"members":{"names":["notes"],"roles":[]}}'
USER_PUT=/_users/org.couchdb.user:notes
SESSION_OK='{"ok":true,"userCtx":{"name":"notes","roles":[]},"info":{"authentication_handlers":["cookie","default"],"authenticated":"default"}}'
SESSION_NO='{"error":"unauthorized","reason":"Name or password is incorrect."}'
FRESH_PUTS="PUT /notes admin no
PUT /notes/_security admin yes
PUT $USER_PUT admin yes"

# 0013 AC3, AC4: a fresh add in a terminal.
new_tree
puts_ok notes
in_tty vault add notes
gen="$(sed -n 's/^  Password:   \([A-Za-z0-9]*\)$/\1/p' "$T/out")"
phr="$(sed -n 's/^  Passphrase: \([A-Za-z0-9]*\)$/\1/p' "$T/out")"
LS_GETS="GET /notes/_local/obsydian_livesync_milestone admin no
GET /notes/_local/obsidian_livesync_sync_parameters admin no"
if [ "$rc" -ne 0 ]; then
  fail "AC3 fresh add" "rc=$rc $(cat "$T/err")"
elif [ "$(puts)" != "$FRESH_PUTS" ]; then
  fail "AC3 fresh add" "writes were: $(puts | tr '\n' ';')"
elif [ "$(sed -n 1p "$T/bodies.log")" != "$R3_BODY" ]; then
  fail "AC3 fresh add" "_security body: $(sed -n 1p "$T/bodies.log")"
elif ! printf '%s\n' "$gen" | grep -Eq '^[A-Za-z0-9]{32}$'; then
  fail "AC3 fresh add" "no 32-character alphanumeric password on stdout"
elif [ "$(sed -n 2p "$T/bodies.log")" != "{\"name\":\"notes\",\"password\":\"$gen\",\"roles\":[],\"type\":\"user\"}" ]; then
  fail "AC3 fresh add" "user body doesn't carry roles [], type user and the printed password"
elif ! grep -q "Server URL: $BASE\$" "$T/out" || ! grep -q 'Database:   notes$' "$T/out" \
  || ! grep -q 'Username:   notes$' "$T/out" || ! grep -q 'docs/runbooks/add-device.md' "$T/out"; then
  fail "AC3 fresh add" "join details missing: $(cat "$T/out")"
elif [ "$(steps)" != "$(printf 'PODMAN settings\n%s\nPODMAN setup' "$FRESH_PUTS")" ]; then
  fail "AC3 fresh add" "writes and runs out of order: $(steps | tr '\n' ';')"
elif [ "$(calls | tail -n 2)" != "$LS_GETS" ]; then
  fail "AC3 fresh add" "the _local documents weren't checked after the setup run"
elif ! printf '%s\n' "$phr" | grep -Eq '^[A-Za-z0-9]{32}$' || [ "$phr" = "$gen" ]; then
  fail "AC3 fresh add" "no 32-character alphanumeric passphrase of its own on stdout"
elif [ "$(grep -cF -- "$gen" "$T/out")" -ne 1 ] || [ "$(grep -cF -- "$phr" "$T/out")" -ne 1 ]; then
  fail "AC3 fresh add" "the password or passphrase isn't printed exactly once"
elif ! grep -q 'Generate a random ID key' "$T/out" || grep -q 'sls-id-v1' "$T/out"; then
  fail "AC3 fresh add" "the ID key line is missing, or a recovery code was printed"
elif [ "$(last_line)" != "vault add: changed" ]; then
  fail "AC3 fresh add" "last line: $(last_line)"
else
  ok "AC3 fresh add"
fi
if [ -z "$gen" ]; then
  fail "AC4 no secrets in argv or stderr" "no generated password to look for"
elif grep -qF -- "$gen" "$T/argv.log" "$T/env.log" "$T/err"; then
  fail "AC4 no secrets in argv or stderr" "the generated password is in argv, the environment or stderr"
elif grep -qF -- "$ADMIN_PW" "$T/argv.log" "$T/env.log" "$T/err" "$T/out"; then
  fail "AC4 no secrets in argv or stderr" "the admin password leaked"
elif ! grep -qF -- "$ADMIN_PW" "$T/stdin.log"; then
  fail "AC4 no secrets in argv or stderr" "the admin login didn't reach curl on stdin"
elif [ -z "$phr" ] || grep -qF -- "$phr" "$T/argv.log" "$T/env.log" "$T/err"; then
  fail "AC4 no secrets in argv or stderr" "the passphrase is missing, or in curl's argv, environment or stderr"
elif grep -qF -e "$gen" -e "$phr" -e "$ADMIN_PW" "$T/podman-argv.log" "$T/podman-env.log"; then
  fail "AC4 no secrets in argv or stderr" "a secret is in podman's argv or environment"
elif ! grep -qF -- "\"password\":\"$gen\"" "$T/podman-stdin.log" || ! grep -qF -- "\"passphrase\":\"$phr\"" "$T/podman-stdin.log" \
  || grep -qF -- "$ADMIN_PW" "$T/podman-stdin.log"; then
  fail "AC4 no secrets in argv or stderr" "the settings container didn't get the member's secrets (only) on stdin"
elif [ "$(grep '^run ' "$T/podman-argv.log" | grep -c -e '--rm --cap-drop=all --security-opt no-new-privileges --read-only --tmpfs /tmp --pull=never --userns=keep-id')" -ne 2 ]; then
  fail "AC4 no secrets in argv or stderr" "a podman run lacks the hardening flags: $(grep '^run ' "$T/podman-argv.log" | cut -c1-200)"
elif ! grep -q -- '--network none' "$T/podman-argv.log" || ! grep -q -- '--network liquid-sync_test ' "$T/podman-argv.log" \
  || ! grep -qF 'chmodSync(f, 0o600)' "$T/podman-argv.log"; then
  fail "AC4 no secrets in argv or stderr" "the settings run isn't offline, the setup run isn't on the stack's network, or the file isn't made 0600"
elif [ "$(cat "$T/podman-modes.log")" != "$(printf 'settings dir 700\nsetup dir 700')" ]; then
  fail "AC4 no secrets in argv or stderr" "settings directory modes: $(tr '\n' ';' <"$T/podman-modes.log")"
elif ! tmp_clean; then
  fail "AC4 no secrets in argv or stderr" "the settings directory is left: $(ls -A "$T/tmpd")"
else
  ok "AC4 no secrets in argv or stderr"
fi

# 0013 AC4: not a terminal, a fresh vault: refuse before any write.
new_tree
puts_ok notes
run vault add notes
if [ "$rc" -eq 0 ] || [ -n "$(puts)" ]; then
  fail "AC4 not a terminal" "rc=$rc, writes: $(puts | tr '\n' ';')"
elif ! grep -q 'terminal' "$T/err" || grep -q 'Password' "$T/out" || [ -e "$T/bodies.log" ] || ! no_podman; then
  fail "AC4 not a terminal" "no explanation, a password was produced, or podman ran"
elif grep -qF -- "$ADMIN_PW" "$T/argv.log" "$T/env.log" "$T/out" "$T/err"; then
  fail "AC4 not a terminal" "the admin password leaked"
else
  ok "AC4 not a terminal"
fi

# 0013 AC5: a complete vault is left alone.
new_tree
complete notes
run vault add notes
if [ "$rc" -ne 0 ] || [ -n "$(puts)" ] || ! no_podman; then
  fail "AC5 re-run" "rc=$rc, writes: $(puts | tr '\n' ';'), podman: $(podman_runs)"
elif ! grep -q 'database notes: in place' "$T/out" || ! grep -q '_security: in place' "$T/out" \
  || ! grep -q 'user notes: in place, password unchanged' "$T/out" || ! grep -q 'LiveSync setup: in place' "$T/out"; then
  fail "AC5 re-run" "output doesn't report each part in place: $(cat "$T/out")"
elif grep -q 'Password' "$T/out" || [ "$(last_line)" != "vault add: unchanged" ]; then
  fail "AC5 re-run" "printed a password or last line is $(last_line)"
else
  ok "AC5 re-run"
fi

# 0013 AC5: the 0013 R6 repair after a client's Overwrite Server.
new_tree
db_present notes 3; sec_is notes "$SEC_DEFAULT"; user_present notes; ls_done notes
answer PUT /notes/_security 200 '{"ok":true}'
run vault add notes
if [ "$rc" -ne 0 ] || [ "$(puts)" != "PUT /notes/_security admin yes" ]; then
  fail "AC5 repair" "rc=$rc, writes: $(puts | tr '\n' ';')"
elif ! grep -q '_security set' "$T/out" || [ "$(last_line)" != "vault add: changed" ]; then
  fail "AC5 repair" "output: $(cat "$T/out")"
else
  ok "AC5 repair"
fi

# 0013 AC6: refusals. Each case sets up the stub, then refuses with no PUT.
refusal() {
  local name="$1"
  case "${2:-}" in
    tty) in_tty vault add notes ;;
    # Apply mode with the right password and a passphrase, so only the
    # documents rule can refuse.
    apply)
      answer GET /_session 200 '{"ok":true,"userCtx":{"name":"notes","roles":[]}}' "" notes
      printf '%s\n%s\n' 'Apply-Secret-0123456789' 'Apply-Phrase-0123456789' >"$T/in"
      STDIN="$T/in" run vault add notes --password-stdin
      ;;
    *) run vault add notes ;;
  esac
  if [ "$rc" -ne 2 ] || [ -n "$(puts)" ] || ! no_podman; then
    fail "AC6 $name" "rc=$rc (want 2), writes: $(puts | tr '\n' ';'), podman: $(podman_runs)"
  elif [ ! -s "$T/err" ] || grep -q '^vault add: \(un\)\{0,1\}changed$' "$T/out"; then
    fail "AC6 $name" "no message, or a success line"
  else
    ok "AC6 $name"
  fi
}
new_tree; db_present notes 3; user_present notes
sec_is notes '{"admins":{"names":[],"roles":[]},"members":{"names":["alice"],"roles":[]}}'
refusal "foreign member"
new_tree; db_present notes 3; user_present notes
sec_is notes '{"members":{"names":[],"roles":["staff"]}}'
refusal "role grant"
new_tree; db_present notes 3; user_present notes
sec_is notes '{"admins":{"names":["notes"],"roles":[]},"members":{"names":["notes"],"roles":[]}}'
refusal "vault as db admin"
new_tree; db_present notes 3; sec_is notes "$SEC_DEFAULT"
refusal "not ours"
new_tree; user_present notes '["_admin"]'
refusal "user with role"
new_tree; db_present notes 0; user_present notes
sec_is notes '{"cluster":{},"members":{"names":["notes"],"roles":[]}}'
refusal "extra _security key"
new_tree; db_present notes 3; sec_is notes "$(sec_ours notes)"; user_present notes
refusal "documents, no milestone" apply
new_tree; db_present notes 0; sec_is notes "$(sec_ours notes)"; user_present notes
refusal "interactive setup, user exists" tty
grep -q -- '--password-stdin' "$T/err" || fail "AC6 interactive setup, user exists" "no hint naming --password-stdin: $(cat "$T/err")"
new_tree; db_present notes 1; sec_is notes "$(sec_ours notes)"; user_present notes
answer GET /notes/_local/obsydian_livesync_milestone 200 '{"_id":"_local/obsydian_livesync_milestone"}'
refusal "half set up"
grep -q 'teardown' "$T/err" || fail "AC6 half set up" "no pointer to the teardown: $(cat "$T/err")"
new_tree; db_present notes 1; sec_is notes "$(sec_ours notes)"; user_present notes
answer GET /notes/_local/obsidian_livesync_sync_parameters 200 '{"_id":"_local/obsidian_livesync_sync_parameters"}'
refusal "parameters only, documents" apply

# 0013 AC6: another writer creates the database between the read and the PUT.
new_tree
puts_ok notes
answer PUT /notes 412 '{"error":"file_exists","reason":"The database could not be created, the file already exists."}'
answer GET /notes 200 "$(db_info notes 2)" 2
sec_is notes '{"admins":{"names":[],"roles":[]},"members":{"names":["alice"],"roles":[]}}'
in_tty vault add notes
if [ "$rc" -ne 1 ] || [ "$(puts)" != "PUT /notes admin no" ]; then
  fail "AC6 412 race" "rc=$rc (want 1), writes: $(puts | tr '\n' ';')"
elif grep -q 'Password' "$T/out" || grep -q '^vault add: \(un\)\{0,1\}changed$' "$T/out" || ! tmp_clean; then
  fail "AC6 412 race" "printed a password or a success line, or left the settings directory"
else
  ok "AC6 412 race"
fi

# 0013 AC7: dry runs read only.
dry_ok=1
for form in global command; do
  new_tree
  puts_ok notes
  if [ "$form" = global ]; then in_tty --dry-run vault add notes; else in_tty vault add notes --dry-run; fi
  if [ "$rc" -ne 0 ] || [ -n "$(puts)" ]; then
    fail "AC7 dry run ($form)" "rc=$rc, writes: $(puts | tr '\n' ';')"; dry_ok=0
  elif ! grep -q 'would create database notes' "$T/out" || ! grep -q 'would set notes/_security' "$T/out" \
    || ! grep -q 'would create user notes' "$T/out" || ! grep -q 'would set up LiveSync' "$T/out"; then
    fail "AC7 dry run ($form)" "steps missing: $(cat "$T/out")"; dry_ok=0
  elif ! no_podman; then
    fail "AC7 dry run ($form)" "podman ran"; dry_ok=0
  elif grep -Eq '[A-Za-z0-9]{32}' "$T/out" || [ -e "$T/bodies.log" ]; then
    fail "AC7 dry run ($form)" "a password was produced"; dry_ok=0
  elif [ "$(last_line)" != "vault add: would change" ]; then
    fail "AC7 dry run ($form)" "last line: $(last_line)"; dry_ok=0
  fi
done
[ "$dry_ok" -eq 0 ] || ok "AC7 dry run"
new_tree
puts_ok notes
run vault add notes --dry-run
if [ "$rc" -ne 0 ] || [ -n "$(puts)" ]; then
  fail "AC7 dry run, not a terminal" "rc=$rc, writes: $(puts | tr '\n' ';')"
elif ! grep -q 'would refuse: not a terminal' "$T/out" || [ "$(last_line)" != "vault add: would refuse" ]; then
  fail "AC7 dry run, not a terminal" "output: $(cat "$T/out")"
else
  ok "AC7 dry run, not a terminal"
fi

# 0013 AC8: list.
new_tree
answer GET /_all_dbs 200 '["_replicator","_users","ghost","notes","notes-archive","other"]'
complete notes
sec_is notes-archive '{"admins":{"names":[],"roles":[]},"members":{"names":["archiver","replicator"],"roles":[]}}'
sec_is other "$SEC_DEFAULT"
sec_is ghost "$(sec_ours ghost)"
run vault list
if [ "$rc" -ne 0 ] || [ "$(cat "$T/out")" != "$(printf 'vault\tdocs\nnotes\t3')" ]; then
  fail "AC8 list" "rc=$rc, output: $(cat "$T/out")"
elif calls | grep -q -e '^GET /_users/_security' -e '^GET /_replicator' -e '^PUT'; then
  fail "AC8 list" "requests for system databases, or a write"
else
  ok "AC8 list"
fi
new_tree
answer GET /_all_dbs 200 '["_replicator","_users"]'
run vault list
if [ "$rc" -eq 0 ] && [ "$(cat "$T/out")" = "no vaults" ]; then ok "AC8 list empty"
else fail "AC8 list empty" "rc=$rc, output: $(cat "$T/out")"; fi

# 0013 AC9: errors fail with a message and no success line.
errors_ok=1
no_success() { ! grep -q '^vault add: \(un\)\{0,1\}changed$' "$T/out" && ! grep -q -e 'Password' -e 'Passphrase' "$T/out"; }
new_tree; rm "$T/couchdb.env"
run vault add notes
if [ "$rc" -eq 0 ] || ! grep -q 'couchdb.env' "$T/err" || ! no_success; then
  fail "AC9 errors" "missing couchdb.env: rc=$rc"; errors_ok=0
fi
run vault list
if [ "$rc" -eq 0 ] || ! grep -q 'couchdb.env' "$T/err"; then
  fail "AC9 errors" "list, missing couchdb.env: rc=$rc"; errors_ok=0
fi
new_tree; answer GET /_up 401 '{"error":"unauthorized","reason":"Name or password is incorrect."}'
run vault add notes
if [ "$rc" -eq 0 ] || ! grep -q 'refused the admin credentials' "$T/err" || ! no_success; then
  fail "AC9 errors" "/_up 401: rc=$rc $(cat "$T/err")"; errors_ok=0
fi
new_tree; puts_ok notes; answer PUT "$USER_PUT" 500 '{"error":"internal_server_error"}'
in_tty vault add notes
if [ "$rc" -eq 0 ] || ! grep -q 'HTTP 500' "$T/err" || ! no_success; then
  fail "AC9 errors" "user PUT 500: rc=$rc $(cat "$T/err")"; errors_ok=0
fi
new_tree; answer GET /notes 200 'garbled'
run vault add notes --dry-run
if [ "$rc" -eq 0 ] || ! no_success; then
  fail "AC9 errors" "an unreadable database body: rc=$rc"; errors_ok=0
fi
[ "$errors_ok" -eq 0 ] || ok "AC9 errors"

# 0013 AC9: the LiveSync setup's failures. two_lines writes apply mode's
# input (password, passphrase) into the case's tree.
two_lines() { printf '%s\n%s\n' 'Apply-Secret-0123456789' 'Apply-Phrase-0123456789' >"$T/in"; }
new_tree; puts_ok notes; : >"$T/stub/podman-setup-fail"
in_tty vault add notes
if [ "$rc" -ne 1 ] || grep -q '^vault add: \(un\)\{0,1\}changed$' "$T/out" || ! tmp_clean; then
  fail "AC9 setup run fails" "rc=$rc (want 1), a success line, or the settings directory left"
elif [ "$(grep -c '^PARTIAL: vault add failed after this was set' "$T/out")" -ne 1 ] \
  || [ "$(grep -c '^  Password:   [A-Za-z0-9]\{32\}$' "$T/out")" -ne 1 ] \
  || [ "$(grep -c '^  Passphrase: [A-Za-z0-9]\{32\}$' "$T/out")" -ne 1 ]; then
  fail "AC9 setup run fails" "no single PARTIAL join block: $(cat "$T/out")"
else
  ok "AC9 setup run fails"
fi
new_tree; puts_ok notes; : >"$T/stub/podman-setup-partial"; two_lines
STDIN="$T/in" run vault add notes --password-stdin
if [ "$rc" -eq 1 ] && no_success && tmp_clean && grep -q 'milestone' "$T/err"; then ok "AC9 setup leaves a document missing"
else fail "AC9 setup leaves a document missing" "rc=$rc $(cat "$T/err")"; fi
new_tree; puts_ok notes; : >"$T/stub/podman-settings-fail"
in_tty vault add notes
if [ "$rc" -eq 1 ] && [ -z "$(puts)" ] && no_success && ! grep -q PARTIAL "$T/out" && tmp_clean \
  && [ "$(podman_runs)" -eq 1 ]; then
  ok "AC9 settings container fails"
else
  fail "AC9 settings container fails" "rc=$rc, writes: $(puts | tr '\n' ';'), runs: $(podman_runs), out: $(cat "$T/out")"
fi
new_tree; puts_ok notes; two_lines
STDIN="$T/in" PODMAN_STUB="$T/no-such-podman" run vault add notes --password-stdin
if [ "$rc" -eq 1 ] && [ -z "$(puts)" ] && no_success && grep -q 'podman' "$T/err"; then ok "AC9 podman missing"
else fail "AC9 podman missing" "rc=$rc, writes: $(puts | tr '\n' ';') $(cat "$T/err")"; fi

# 0013 AC9: a signal during the setup run still deletes the settings
# directory. bash runs the trap once the (sleeping) stub returns.
new_tree; puts_ok notes; echo 2 >"$T/stub/podman-setup-sleep"; two_lines
set +e
env -u COUCHDB_USER -u COUCHDB_PASSWORD -u LIQUID_SYNC_PUBLIC_URL -u XDG_RUNTIME_DIR \
  PATH="$tmp/bin:$PATH" STUB_DIR="$T/stub" LOG_DIR="$T" BASE="$BASE" COUCHDB_URL="$BASE" \
  PODMAN="$tmp/bin/podman" TMPDIR="$T/tmpd" \
  "$T/liquid-sync" vault add notes --password-stdin <"$T/in" >"$T/out" 2>"$T/err" &
pid=$!
for _ in $(seq 1 100); do [ -e "$T/setup-started" ] && break; sleep 0.05; done
started=0; [ -e "$T/setup-started" ] && started=1
kill -TERM "$pid" 2>/dev/null
wait "$pid"; rc=$?
set -e
if [ "$started" -eq 1 ] && [ "$rc" -ne 0 ] && tmp_clean && no_success; then ok "AC9 setup killed"
else fail "AC9 setup killed" "started=$started rc=$rc left: $(ls -A "$T/tmpd")"; fi
new_tree; puts_ok notes
PUBLIC_URL=https://example.invalid in_tty vault add notes
if [ "$rc" -eq 0 ] && grep -q '^  Server URL: https://example.invalid$' "$T/out"; then ok "AC9 public URL"
else fail "AC9 public URL" "rc=$rc, output: $(cat "$T/out")"; fi

# 0013 AC14: apply mode (--password-stdin). The password only ever lives in
# a file in the case's tree, never in this script's environment.
APW='Apply-Secret-0123456789'
apply_run() {
  printf '%s' "$1" >"$T/pw.in"
  STDIN="$T/pw.in" run vault add notes --password-stdin "${@:2}"
}
apply_clean() { ! leaked "$1"; }

APP='Apply-Phrase-0123456789'
new_tree; puts_ok notes
apply_run "$APW"$'\n'"$APP"$'\n'
if [ "$rc" -ne 0 ] || [ "$(puts)" != "$FRESH_PUTS" ]; then
  fail "AC14 apply fresh" "rc=$rc $(cat "$T/err"), writes: $(puts | tr '\n' ';')"
elif [ "$(steps)" != "$(printf 'PODMAN settings\n%s\nPODMAN setup' "$FRESH_PUTS")" ]; then
  fail "AC14 apply fresh" "runs out of order: $(steps | tr '\n' ';')"
elif ! grep -qF -- "\"passphrase\":\"$APP\"" "$T/podman-stdin.log" || ! apply_clean "$APP" \
  || grep -qF -- "$APP" "$T/stdin.log" "$T/bodies.log"; then
  fail "AC14 apply fresh" "the passphrase went somewhere other than the settings container's stdin"
elif [ "$(sed -n 2p "$T/bodies.log")" != "{\"name\":\"notes\",\"password\":\"$APW\",\"roles\":[],\"type\":\"user\"}" ]; then
  fail "AC14 apply fresh" "user body doesn't carry the supplied password"
elif ! apply_clean "$APW" || grep -qF -- "$ADMIN_PW" "$T/argv.log" "$T/env.log"; then
  fail "AC14 apply fresh" "a password appears in argv, the environment, stdout or stderr"
elif ! grep -q 'user notes created' "$T/out" || ! grep -q 'LiveSync setup written' "$T/out" \
  || [ "$(last_line)" != "vault add: changed" ]; then
  fail "AC14 apply fresh" "output: $(cat "$T/out")"
else
  ok "AC14 apply fresh"
fi

new_tree; complete notes; answer GET /_session 200 "$SESSION_OK" "" notes
apply_run "$APW"$'\n'
if [ "$rc" -eq 0 ] && [ -z "$(puts)" ] && [ "$(last_line)" = "vault add: unchanged" ] \
  && grep -q "^GET /_session notes no$" "$T/calls.log" && apply_clean "$APW"; then
  ok "AC14 apply converged"
else
  fail "AC14 apply converged" "rc=$rc, writes: $(puts | tr '\n' ';') last: $(last_line)"
fi

# A 200 from /_session that names no user (credentials not applied) is never
# taken as a match.
new_tree; complete notes
answer GET /_session 200 '{"ok":true,"userCtx":{"name":null,"roles":[]},"info":{"authentication_handlers":["cookie","default"]}}' "" notes
apply_run "$APW"
if [ "$rc" -eq 1 ] && [ -z "$(puts)" ] && no_success; then ok "AC14 apply session names no user"
else fail "AC14 apply session names no user" "rc=$rc, writes: $(puts | tr '\n' ';')"; fi

new_tree; complete notes; answer GET /_session 401 "$SESSION_NO" "" notes
answer PUT "$USER_PUT" 201 '{"ok":true,"id":"org.couchdb.user:notes","rev":"2-8cd5"}'
apply_run "$APW"
want_doc="{\"_id\":\"org.couchdb.user:notes\",\"_rev\":\"1-4f1113443c94a051c04a2d8ea046be45\",\"name\":\"notes\",\"password\":\"$APW\",\"roles\":[],\"type\":\"user\"}"
if [ "$rc" -ne 0 ] || [ "$(puts)" != "PUT $USER_PUT admin yes" ]; then
  fail "AC14 apply new password" "rc=$rc, writes: $(puts | tr '\n' ';')"
elif [ "$(cat "$T/bodies.log")" != "$want_doc" ]; then
  fail "AC14 apply new password" "body: $(cat "$T/bodies.log")"
elif ! grep -q 'password updated' "$T/out" || [ "$(last_line)" != "vault add: changed" ] || ! apply_clean "$APW"; then
  fail "AC14 apply new password" "output: $(cat "$T/out")"
else
  ok "AC14 apply new password"
fi

bad_ok=1
for bad in "" $'\n' "123456789012345" $'tab\there-0123456789' $'trailing-cr-0123456789\r' \
           $'del\x7f-0123456789012' $'non-ascii-\xc3\xa9-0123456789'; do
  new_tree
  LC_ALL="$UTF8" apply_run "$bad"
  if [ "$rc" -ne 2 ] || [ -e "$T/calls.log" ]; then
    fail "AC14 apply bad password" "$(printf '%q' "$bad"): rc=$rc, want 2 with no request"; bad_ok=0
  fi
done
new_tree
in_tty vault add notes --password-stdin
if [ "$rc" -ne 2 ] || [ -e "$T/calls.log" ]; then
  fail "AC14 apply bad password" "a terminal on stdin: rc=$rc"; bad_ok=0
fi
new_tree
LC_ALL="$UTF8" apply_run "1234567890123456" --dry-run
if ! grep -q '^GET /_up ' "$T/calls.log" 2>/dev/null; then
  fail "AC14 apply bad password" "16 printable bytes were refused: $(cat "$T/err")"; bad_ok=0
fi
[ "$bad_ok" -eq 0 ] || ok "AC14 apply bad password"

# A vault that's set up but lost its user needs only line 1.
line_ok=1
for case in ' sp-Password-1234 |no final newline' $'first-line-pass-123\nsecond line|two lines'; do
  input="${case%|*}"
  want="${input%%$'\n'*}"
  new_tree; puts_ok notes; db_present notes 3; sec_is notes "$R3_BODY"; ls_done notes
  apply_run "$input"
  if [ "$rc" -ne 0 ] || ! grep -qF -- "\"password\":\"$want\"," "$T/bodies.log"; then
    fail "AC14 apply exact line" "${case#*|}: rc=$rc, body: $(sed -n 2p "$T/bodies.log" 2>/dev/null)"; line_ok=0
  fi
done
new_tree; puts_ok notes
apply_run "$APW"$'\n'' sp-Phrase-0123456789 '
if [ "$rc" -ne 0 ] || ! grep -qF -- '"passphrase":" sp-Phrase-0123456789 "' "$T/podman-stdin.log"; then
  fail "AC14 apply exact line" "passphrase with spaces, no final newline: rc=$rc $(cat "$T/err")"; line_ok=0
fi
[ "$line_ok" -eq 0 ] || ok "AC14 apply exact line"

new_tree; db_present notes 3; sec_is notes "$SEC_DEFAULT"; user_present notes; ls_done notes
answer GET /_session 401 "$SESSION_NO" "" notes
answer PUT /notes/_security 200 '{"ok":true}'
answer PUT "$USER_PUT" 201 '{"ok":true}'
apply_run "$APW"
if [ "$rc" -eq 0 ] && [ "$(puts)" = "$(printf 'PUT /notes/_security admin yes\nPUT %s admin yes' "$USER_PUT")" ] \
  && [ "$(last_line)" = "vault add: changed" ]; then
  ok "AC14 apply repair"
else
  fail "AC14 apply repair" "rc=$rc, writes: $(puts | tr '\n' ';')"
fi

new_tree; puts_ok notes; user_present notes; answer GET /_session 200 "$SESSION_OK" "" notes
apply_run "$APW"$'\n'"$APP"
if [ "$rc" -eq 0 ] && [ "$(puts)" = "$(printf 'PUT /notes admin no\nPUT /notes/_security admin yes')" ] \
  && [ "$(last_line)" = "vault add: changed" ]; then
  ok "AC14 apply lost database"
else
  fail "AC14 apply lost database" "rc=$rc, writes: $(puts | tr '\n' ';')"
fi

new_tree; puts_ok notes; db_present notes 3; sec_is notes "$R3_BODY"; ls_done notes
apply_run "$APW"
if [ "$rc" -eq 0 ] && [ "$(puts)" = "PUT $USER_PUT admin yes" ] && [ "$(last_line)" = "vault add: changed" ]; then
  ok "AC14 apply lost user"
else
  fail "AC14 apply lost user" "rc=$rc, writes: $(puts | tr '\n' ';')"
fi

race_ok=1
new_tree; puts_ok notes; answer PUT "$USER_PUT" 409 '{"error":"conflict","reason":"Document update conflict."}'
apply_run "$APW"$'\n'"$APP"
if [ "$rc" -ne 1 ] || [ "$(puts | grep -c "$USER_PUT")" -ne 1 ] || ! no_success || ! apply_clean "$APW" \
  || [ "$(podman_runs)" -ne 1 ] || ! tmp_clean; then
  fail "AC14 apply create race" "rc=$rc, writes: $(puts | tr '\n' ';')"; race_ok=0
fi
[ "$race_ok" -eq 0 ] || ok "AC14 apply create race"
new_tree; complete notes; answer GET /_session 401 "$SESSION_NO" "" notes
answer PUT "$USER_PUT" 409 '{"error":"conflict","reason":"Document update conflict."}'
apply_run "$APW"
if [ "$rc" -eq 1 ] && [ "$(puts)" = "PUT $USER_PUT admin yes" ] && no_success && apply_clean "$APW"; then
  ok "AC14 apply update race"
else
  fail "AC14 apply update race" "rc=$rc, writes: $(puts | tr '\n' ';')"
fi

new_tree; db_present notes 3; sec_is notes "$R3_BODY"; user_present notes '[]' '"foo-1":"x",'; ls_done notes
answer GET /_session 401 "$SESSION_NO" "" notes
apply_run "$APW"
if [ "$rc" -eq 2 ] && [ -z "$(puts)" ] && [ -s "$T/err" ]; then ok "AC14 apply extra fields"
else fail "AC14 apply extra fields" "rc=$rc, writes: $(puts | tr '\n' ';')"; fi

# A password with " and \ reaches the body as JSON that decodes to itself.
QPW='q"uo\te-Pass\\word-1'
new_tree; puts_ok notes
apply_run "$QPW"$'\n'"$APP"
got="$(sed -n 2p "$T/bodies.log" 2>/dev/null)"
got="${got#*\"password\":\"}"
got="${got%\",\"roles\":*}"
decoded="${got//\\\\/$'\x01'}"
decoded="${decoded//\\\"/\"}"
decoded="${decoded//$'\x01'/\\}"
stripped="${got//\\\\/}"
stripped="${stripped//\\\"/}"
if [ "$rc" -ne 0 ] || [ "$decoded" != "$QPW" ]; then
  fail "AC14 apply quoting" "rc=$rc, decoded: $decoded"
elif [[ $stripped == *[\"\\]* ]]; then
  fail "AC14 apply quoting" "an unescaped quote or backslash in the JSON: $got"
elif grep -qF -- "$QPW" "$T/argv.log" "$T/env.log" "$T/out" "$T/err" "$T/podman-argv.log" "$T/podman-env.log"; then
  fail "AC14 apply quoting" "the password appears in argv, the environment or output"
else
  ok "AC14 apply quoting"
fi

new_tree; complete notes; answer GET /_session 401 "$SESSION_NO" "" notes
apply_run "$APW" --dry-run
if [ "$rc" -eq 0 ] && [ -z "$(puts)" ] && grep -q 'would update password' "$T/out" \
  && [ "$(last_line)" = "vault add: would change" ] && apply_clean "$APW"; then
  ok "AC14 apply dry run"
else
  fail "AC14 apply dry run" "rc=$rc, output: $(cat "$T/out")"
fi

# 0013 AC14: apply mode and LiveSync's setup.
new_tree; puts_ok notes
apply_run "$APW"$'\n'
if [ "$rc" -eq 2 ] && [ -z "$(puts)" ] && no_podman && grep -q 'line 2' "$T/err"; then ok "AC14 apply missing setup lines"
else fail "AC14 apply missing setup lines" "rc=$rc, writes: $(puts | tr '\n' ';') $(cat "$T/err")"; fi
new_tree; puts_ok notes
apply_run "$APW"$'\n''short-phrase'$'\n'
if [ "$rc" -eq 2 ] && [ -z "$(puts)" ] && no_podman; then ok "AC14 apply bad passphrase"
else fail "AC14 apply bad passphrase" "rc=$rc, writes: $(puts | tr '\n' ';')"; fi
# A vault with the user and _security but no LiveSync setup: what a failed
# setup run, or a client's attempt, leaves.
setup_existing() {
  local name="$1"
  apply_run "$APW"$'\n'"$APP"$'\n'
  if [ "$rc" -eq 0 ] && [ -z "$(puts)" ] && [ "$(steps)" = "$(printf 'PODMAN settings\nPODMAN setup')" ] \
    && grep -q 'LiveSync setup written' "$T/out" && [ "$(last_line)" = "vault add: changed" ] && tmp_clean; then
    ok "AC14 $name"
  else
    fail "AC14 $name" "rc=$rc, steps: $(steps | tr '\n' ';') $(cat "$T/err")"
  fi
}
new_tree; db_present notes 0; sec_is notes "$R3_BODY"; user_present notes; answer GET /_session 200 "$SESSION_OK" "" notes
setup_existing "apply set up existing"
new_tree; db_present notes 0; sec_is notes "$R3_BODY"; user_present notes; answer GET /_session 200 "$SESSION_OK" "" notes
answer GET /notes/_local/obsidian_livesync_sync_parameters 200 '{"_id":"_local/obsidian_livesync_sync_parameters"}'
setup_existing "apply parameters only"
new_tree; db_present notes 1; sec_is notes "$R3_BODY"; user_present notes; answer GET /_session 200 "$SESSION_OK" "" notes
answer GET /notes/obsydian_livesync_version 200 '{"_id":"obsydian_livesync_version","_rev":"2-582c","version":12}'
setup_existing "apply version document only"

# 0013 R5: names the caller exported can't carry a password to curl.
decoy_ok=1
new_tree; puts_ok notes
DECOYS=1 in_tty vault add notes
gen="$(sed -n 's/^  Password:   \([A-Za-z0-9]*\)$/\1/p' "$T/out")"
phr="$(sed -n 's/^  Passphrase: \([A-Za-z0-9]*\)$/\1/p' "$T/out")"
if [ "$rc" -ne 0 ] || [ -z "$gen" ] || [ -z "$phr" ] \
  || grep -qF -e "$gen" -e "$phr" -e "$ADMIN_PW" "$T/env.log" "$T/podman-env.log"; then
  fail "R5 exported names" "interactive: rc=$rc, or a secret in curl's or podman's environment"; decoy_ok=0
fi
new_tree; complete notes; answer GET /_session 401 "$SESSION_NO" "" notes
answer PUT "$USER_PUT" 201 '{"ok":true}'
DECOYS=1 apply_run "$APW"
if [ "$rc" -ne 0 ] || grep -qF -- "$APW" "$T/env.log" || grep -qF -- "$ADMIN_PW" "$T/env.log"; then
  fail "R5 exported names" "apply: rc=$rc, or a password in curl's environment"; decoy_ok=0
fi
[ "$decoy_ok" -eq 0 ] || ok "R5 exported names"

# A dry run reports a refusal found by the reads, as a real run's refusal,
# and exits 0 with 0013 R15's "would refuse" line; it writes nothing.
new_tree; db_present notes 3; user_present notes
sec_is notes '{"admins":{"names":[],"roles":[]},"members":{"names":["alice"],"roles":[]}}'
run vault add notes --dry-run
if [ "$rc" -eq 0 ] && [ -z "$(puts)" ] && grep -q '^vault add: would refuse: .*grants others' "$T/out" \
  && [ "$(last_line)" = "vault add: would refuse" ]; then
  ok "AC7 dry run, refusal"
else
  fail "AC7 dry run, refusal" "rc=$rc, output: $(cat "$T/out")"
fi

# 0013 AC16: the runbooks say how to join a vault vault add set up.
docs_ok=1
# shellcheck disable=SC2016 # a literal command line in the runbook
teardown='as_admin -X DELETE "$COUCH/<vault>"'
dev="$here/docs/runbooks/add-device.md"
for phrase in "joining an existing setup" "Generate a random ID key" "recovery code" \
              "--password-stdin" "Removing a test vault" "$teardown"; do
  grep -qF -- "$phrase" "$dev" || { fail "AC16 runbooks" "add-device.md lacks: $phrase"; docs_ok=0; }
done
grep -q 'Never.*Overwrite' "$dev" || { fail "AC16 runbooks" "add-device.md doesn't say Never ... Overwrite"; docs_ok=0; }
grep -q 'vault add' "$here/docs/runbooks/local-sync-test.md" || { fail "AC16 runbooks" "local-sync-test.md doesn't use vault add"; docs_ok=0; }
[ "$docs_ok" -eq 0 ] || ok "AC16 runbooks"

exit "$failed"
