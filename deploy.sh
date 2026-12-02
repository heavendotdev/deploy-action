#!/usr/bin/env bash
# Deploys one commit to a Heaven Computer and waits until it is live: the
# step of the Deploy to Heaven action (action.yml), which reads its inputs
# from the environment. It pushes HEAVEN_SHA to HEAVEN_BRANCH of the
# repository HEAVEN_PATH on HEAVEN_COMPUTER with a git-only key, over SSH
# that trusts only the pinned host key, then asks Heaven how the deploy of
# that very commit ended (heaven-deploy status, which waits), even when the
# push said it was up to date. It succeeds only when Heaven says that
# commit's deploy went live and that commit is the one live now; anything
# else fails the step, with Heaven's reason and the deploy's log. It needs
# bash, git, ssh and python3, which GitHub's own runners have. Use it as
# heavendotdev/deploy-action (https://heaven.dev/docs/github-actions).
set -euo pipefail

# heaven.dev's SSH host key, as the heaven program pins it. A deploy to
# heaven.dev trusts this key alone, so the job never asks and never
# connects to anything else that answers for heaven.dev.
heaven_known_host='heaven.dev ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKzUSsak9h/tVFoPa85ucL/sPyo+/JrqcBgvZgRyVs6o'

# fail ends the step with an error that says why, on one line: the text is
# escaped as a workflow command's data, so GitHub shows it as written.
fail() {
  local why=$*
  why=${why//\%/%25}
  why=${why//$'\r'/%0D}
  why=${why//$'\n'/%0A}
  printf '::error title=Deploy to Heaven::%s\n' "$why"
  exit 1
}

# quoted prints what the Computer or git said, which may hold anything, with
# GitHub's workflow commands switched off around it, until a token nothing
# printed before it could know.
quoted() {
  local token
  token="heaven-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  printf '::stop-commands::%s\n' "$token"
  printf '%s\n' "$1"
  printf '::%s::\n' "$token"
}

output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
  fi
}

computer=${HEAVEN_COMPUTER:-}
path=${HEAVEN_PATH:-app}
branch=${HEAVEN_BRANCH:-main}
sha=${HEAVEN_SHA:-${GITHUB_SHA:-}}
host=${HEAVEN_HOST:-heaven.dev}
known=${HEAVEN_KNOWN_HOSTS:-}
force=${HEAVEN_FORCE:-false}
timeout=${HEAVEN_TIMEOUT:-1200}

[ -n "${HEAVEN_SSH_KEY:-}" ] || fail "ssh-key is empty. Store the git-only key's private half as a secret and pass it as ssh-key."
[[ $computer =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || fail "computer must be a Computer's name: lowercase letters, digits and dashes."
[[ $path =~ ^[A-Za-z0-9._~/][A-Za-z0-9._~/-]{0,254}$ ]] || fail "path must be a path on the Computer, such as app or ~/app."
git check-ref-format --branch "$branch" >/dev/null 2>&1 && [[ $branch != -* ]] || fail "branch is not a branch name: $branch"
[[ $sha =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] || fail "sha must be a whole commit name, as github.sha is."
[[ $host =~ ^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$ ]] || fail "host must be a host name, such as heaven.dev."
[[ $timeout =~ ^[1-9][0-9]{0,5}$ ]] || fail "timeout must be a number of seconds."
case $force in true | false) ;; *) fail "force must be true or false." ;; esac
# Heaven's answer is read with Python's own JSON reader, so a runner without
# it would deploy and then fail to say how: refuse before pushing.
python3 -I -c 'import json, re' >/dev/null 2>&1 || fail "This runner has no python3, which the step needs to read Heaven's answer. Install python3 on it."

if [ -z "$known" ]; then
  [ "$host" = heaven.dev ] || fail "Give known-hosts: the known_hosts line of $host's SSH host key. Only heaven.dev's is built in."
  known=$heaven_known_host
fi
# Every line pins a key for host, and nothing else.
while IFS= read -r line; do
  [ -z "$line" ] && continue
  read -r names kind key rest <<<"$line"
  [[ ,$names, == *",$host,"* && $kind =~ ^(ssh-ed25519|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|ssh-rsa)$ && $key =~ ^[A-Za-z0-9+/]+=*$ && -z $rest ]] ||
    fail "known-hosts must be lines of the form '$host KEYTYPE KEY'."
done <<<"$known"

[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || fail "No repository here. Run actions/checkout first."
[ "$(git rev-parse --is-shallow-repository)" = false ] || fail "The checkout is shallow, and Heaven refuses a push from a shallow clone. Check out with fetch-depth: 0."
git cat-file -e "$sha^{commit}" 2>/dev/null || fail "$sha is not a commit in this checkout."

dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/heaven-deploy.XXXXXX")
trap 'rm -rf "$dir"' EXIT
(
  umask 077
  printf '%s\n' "$HEAVEN_SSH_KEY" >"$dir/key"
  printf '%s\n' "$known" >"$dir/known_hosts"
)
# git and the status read both connect through this, with this key and the
# pinned host key alone, never asking.
cat >"$dir/ssh" <<EOF
#!/bin/sh
exec ssh -i '$dir/key' -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o StrictHostKeyChecking=yes -o 'UserKnownHostsFile=$dir/known_hosts' -o GlobalKnownHostsFile=/dev/null -o ServerAliveInterval=15 -o ServerAliveCountMax=4 "\$@"
EOF
chmod 700 "$dir/ssh"
export GIT_SSH="$dir/ssh" GIT_SSH_VARIANT=ssh GIT_TERMINAL_PROMPT=0
unset GIT_SSH_COMMAND

# within runs a command until timeout seconds have passed since the push
# began.
within() {
  local left=$((timeout - (SECONDS - began)))
  [ "$left" -gt 10 ] || left=10
  "$@" &
  local pid=$! watcher status=0
  (
    sleep "$left"
    kill -TERM "$pid"
  ) >/dev/null 2>&1 &
  watcher=$!
  wait "$pid" || status=$?
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" 2>/dev/null || true
  return "$status"
}

target="$computer@$host"
refspec="$sha:refs/heads/$branch"
[ "$force" = true ] && refspec="+$refspec"
echo "Pushing $sha to $branch of $path on $computer."
began=$SECONDS
push_status=0
within git push --porcelain "$target:$path" "$refspec" >"$dir/push" 2>&1 || push_status=$?
quoted "$(cat "$dir/push")"

# The push's own status says little for certain: it may have moved the
# branch and failed its deploy, or deployed and lost its connection after.
# Heaven's record of this commit's deploy decides.
echo "Waiting for Heaven to finish deploying $sha."
status_status=0
within "$dir/ssh" "$target" "heaven-deploy status '$path' $sha --wait" >"$dir/status" 2>"$dir/status.err" || status_status=$?
case $status_status in
0) ;;
69)
  quoted "$(cat "$dir/status.err")"
  output state unavailable
  fail "$computer started before deploys, so nothing was deployed. Restart $computer to take them up, then run this again."
  ;;
*)
  quoted "$(cat "$dir/status.err")"
  if [ "$push_status" -ne 0 ]; then
    fail "The push failed (status $push_status), and how the deploy of $sha went could not be read (status $status_status)."
  fi
  fail "How the deploy of $sha went could not be read (status $status_status)."
  ;;
esac

# Heaven's answer is all that status prints: one line holding one JSON
# object. This reads it with Python's JSON reader, refuses anything else
# (another line, words around it, a field twice or of the wrong kind), and
# prints the fields the step uses, one per line, each checked: state, sha,
# live (the commit live now, which Heaven keeps apart from this commit's
# deploy), url (only for a public website) and message (Heaven's reason,
# on one line, printable characters only).
read_answer='
import json, re, sys

def refuse(why):
    sys.stdout.write(why + "\n")
    sys.exit(3)

def once(pairs):
    fields = {}
    for name, value in pairs:
        if name in fields:
            refuse("it gives a field twice")
        fields[name] = value
    return fields

lines = sys.stdin.buffer.read().split(b"\n")
if lines[-1] == b"":
    lines.pop()
if len(lines) != 1:
    refuse("it was %d lines, not one" % len(lines))
try:
    answer = json.loads(lines[0].decode("utf-8"), object_pairs_hook=once)
except Exception:
    refuse("it is not one JSON object")
if not isinstance(answer, dict):
    refuse("it is not one JSON object")

commit = re.compile(r"[0-9a-f]{40}([0-9a-f]{24})?")

def text(name, pattern=None, required=False):
    if name not in answer and not required:
        return ""
    value = answer.get(name)
    if not isinstance(value, str) or (pattern and not pattern.fullmatch(value)):
        refuse("its " + name + " is not what Heaven gives")
    return value

state = text("state", re.compile(r"[a-z]+"), True)
sha = text("sha", commit, True)
live = text("live", commit)
url = text("url")
message = text("message")
public = answer.get("public", False)
if not isinstance(public, bool):
    refuse("its public is not what Heaven gives")
if not (public and re.fullmatch(r"https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~/-]*)?", url)):
    url = ""
message = " ".join("".join(c if c.isprintable() else " " for c in message).split())[:500]
sys.stdout.buffer.write("\n".join([state, sha, live, url, message, ""]).encode("utf-8"))
'
read_status=0
python3 -I -c "$read_answer" <"$dir/status" >"$dir/answer" 2>"$dir/answer.err" || read_status=$?
if [ "$read_status" -ne 0 ]; then
  why=
  [ "$read_status" -eq 3 ] && why=$(head -n 1 "$dir/answer")
  echo "Heaven's answer:"
  quoted "$(
    head -c 65536 "$dir/status"
    cat "$dir/answer.err"
  )"
  fail "Heaven's answer about $sha could not be read${why:+: $why}."
fi
{
  IFS= read -r state
  IFS= read -r reported
  IFS= read -r live
  IFS= read -r url
  IFS= read -r message
} <"$dir/answer"

[ "$reported" = "$sha" ] || fail "Heaven answered about another commit ($reported), not $sha."
if [ "$state" = live ] && [ "$live" != "$sha" ]; then
  fail "Heaven's answer contradicts itself: it says $sha is live, and that the commit live on $computer is ${live:-none}."
fi
output state "$state"
output sha "$sha"
# A push git refused, as it refuses one that is no fast-forward of the
# Computer's branch (after a rewritten history), moved nothing, so Heaven
# knows no deploy of the commit: say why, which git says only in its hints.
if [ "$state" = unknown ] && [ "$push_status" -ne 0 ] && grep -q $'^!\t[^\t]*\t\\[rejected\\] ' "$dir/push"; then
  fail "The push was refused, so nothing was deployed: $sha is not a fast-forward of $branch on $computer. After a rewritten history, such as an amend or a rebase, set force: true."
fi
if [ "$state" != live ]; then
  echo "The deploy's log:"
  logs=$(within "$dir/ssh" "$target" "heaven-deploy logs '$path' $sha" 2>&1 || true)
  quoted "$logs"
  fail "$sha is not live on $computer: $state${message:+, $message}."
fi
if [ -n "$url" ]; then
  output url "$url"
  echo "$sha is live at $url."
else
  echo "$sha is live on $computer."
fi
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf '%s is live on %s.\n' "$sha" "$computer" >>"$GITHUB_STEP_SUMMARY"
fi
