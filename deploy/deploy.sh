#!/usr/bin/env bash
# Deploy Bezgelor to a server provisioned by deploy/provision.sh. Runs on the operator's
# machine, from a checkout of this repository, and talks to the server as root over SSH;
# the server side is bezgelor-release (deploy/bin/). docs/deploy/README.md has the procedure.
#
#   deploy/deploy.sh --host HOST provision                 copy deploy/ to the server and run
#                                                          provision.sh (passes DOMAIN, INSTANCE,
#                                                          ACME_EMAIL and SWAP_SIZE on)
#   deploy/deploy.sh --host HOST [--instance NAME] deploy [REF]
#                                                          build REF (a tag, a commit; default
#                                                          HEAD) and make it the instance's current
#   deploy/deploy.sh --host HOST [--instance NAME] hot [REF]
#                                                          build REF on the server and load the
#                                                          modules it changes into the running
#                                                          instance, without a restart, when
#                                                          tools/deploy/hot_check.py classifies the
#                                                          running commit..REF as HOT; otherwise
#                                                          print its reasons and stop (exit 3) for
#                                                          a deploy in the maintenance window
#                                                          (docs/deploy/hot-deploy.md)
#   deploy/deploy.sh --host HOST [--instance NAME] build [REF]
#                                                          build REF and install it for the
#                                                          instance without activating it; prints
#                                                          the release id (activate it later, or
#                                                          start a new test world with it:
#                                                          bezgelor-instance wipe NAME --release ID)
#   deploy/deploy.sh --host HOST [--instance NAME] rollback   switch back to the previous release
#   deploy/deploy.sh --host HOST [--instance NAME] status     releases, service state and /health
#   deploy/deploy.sh --host HOST add-instance NAME [bezgelor-instance add options]
#                                                          create another instance on the server
#
# Options:
#   --host HOST       the server (or BEZGELOR_HOST); SSH as root unless --user (or BEZGELOR_USER) says otherwise
#   --user USER       the SSH user (default: BEZGELOR_USER, else root). Once the server is hardened
#                     (deploy/production/harden-ssh.sh) root cannot log in: use the operator user, which
#                     needs passwordless sudo; the script then runs the server-side steps with sudo
#   --instance NAME   the instance (default: BEZGELOR_INSTANCE, else production)
#   --local           build the release on this machine and upload it, instead of building on the
#                     server. Only for a build machine whose OS matches the server (Debian 12 or Ubuntu 24.04):
#                     a release carries its Erlang runtime, linked against the build machine's glibc.
#   --dry-run, -n     print the commands that would run on the server and send nothing (it does not
#                     even connect); the commit and the release id are still worked out here.
#                     On the server itself, `bezgelor-release --instance NAME --dry-run activate ID`
#                     shows what the release tool would change.
#
# The release is built from the committed tree at REF (`git archive`), never from uncommitted
# changes, and carries release_info.json (its tag, commit and the commits it contains), made here
# because the archive has no git history. The server keeps the last 5 releases of each instance
# (bezgelor-release prune).
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
host="${BEZGELOR_HOST:-}"
user="${BEZGELOR_USER:-root}"
instance="${BEZGELOR_INSTANCE:-production}"
local_build=0
dry_run=0

usage() {
  sed -n '2,/^set -euo pipefail/{/^set -euo pipefail/d;p;}' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --host)
      host="${2:-}"
      shift 2
      ;;
    --user)
      user="${2:-}"
      shift 2
      ;;
    --instance)
      instance="${2:-}"
      shift 2
      ;;
    --local)
      local_build=1
      shift
      ;;
    --dry-run | -n)
      dry_run=1
      shift
      ;;
    -h | --help) usage ;;
    -*) usage ;;
    *) break ;;
  esac
done

command="${1:-}"
[ -n "$command" ] || usage
shift
[ -n "$host" ] || {
  echo "deploy: no server; pass --host HOST or set BEZGELOR_HOST" >&2
  exit 2
}
[[ "$instance" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || {
  echo "deploy: invalid instance name: $instance" >&2
  exit 2
}

target="$user@$host"
ssh_opts=(-o BatchMode=yes -o ServerAliveInterval=30)
# The remote command is built here on purpose (ids and settings expand locally).
# shellcheck disable=SC2029
remote() {
  if [ "$dry_run" = 1 ]; then
    printf '[dry-run] on %s: %s\n' "$host" "$*"
  else
    ssh "${ssh_opts[@]}" "$target" "$@"
  fi
}

if [ "$user" = root ]; then
  sudo_prefix=""
else
  sudo_prefix="sudo "
fi

# bezgelor-release with the instance (and --dry-run, to see the server's side of it).
release_tool="${sudo_prefix}bezgelor-release --instance $instance"

provision() {
  echo "==> copying deploy/ to $host:/root/bezgelor-deploy and provisioning"
  if [ "$dry_run" = 1 ]; then
    echo "[dry-run] would copy deploy/ and run provision.sh (DOMAIN=${DOMAIN:-bezgelor.com} INSTANCE=${INSTANCE:-production})"
    return 0
  fi
  tar -C "$repo/deploy" -cf - . |
    remote "${sudo_prefix}rm -rf /root/bezgelor-deploy && ${sudo_prefix}mkdir -p /root/bezgelor-deploy && ${sudo_prefix}tar -x -C /root/bezgelor-deploy"
  remote "${sudo_prefix}env DOMAIN='${DOMAIN:-bezgelor.com}' INSTANCE='${INSTANCE:-production}' ACME_EMAIL='${ACME_EMAIL:-}' SWAP_SIZE='${SWAP_SIZE:-4G}' /root/bezgelor-deploy/provision.sh"
}

add_instance() {
  local name="${1:-}"
  [ -n "$name" ] || usage
  shift
  remote "${sudo_prefix}bezgelor-instance add $name $(printf '%q ' "$@")"
}

# The release id: UTC time, then the tag on the commit (else the short commit), so ids sort by
# time and say what they are.
release_id() { # sha
  local tag
  tag="$(git -C "$repo" tag --points-at "$1" --sort=-version:refname | head -n1)"
  printf '%s-%s' "$(date -u +%Y%m%dT%H%M%SZ)" "${tag:-${1:0:10}}"
}

# hot: is the running commit..sha safe to load into the running node? Exits 3 when not.
classify_hot() { # sha
  local sha="$1" running rc
  if [ "$dry_run" = 1 ]; then
    remote "$release_tool commit"
    echo "[dry-run] would classify the running commit..$sha with tools/deploy/hot_check.py --target release"
    return 0
  fi
  running="$(remote "$release_tool commit")"
  if [ -z "$running" ] || ! git -C "$repo" rev-parse --verify --quiet "$running^{commit}" >/dev/null; then
    echo "deploy: the running release's commit (${running:-unknown}) is not known here; deploy with a restart" >&2
    exit 3
  fi
  echo "==> classifying ${running:0:10}..${sha:0:10}"
  rc=0
  python3 "$repo/tools/deploy/hot_check.py" --repo "$repo" --target release "$running" "$sha" || rc=$?
  case "$rc" in
    0) ;;
    3)
      echo "deploy: this change needs a restart; deploy it with 'deploy' in the maintenance window" >&2
      exit 3
      ;;
    *) exit 2 ;;
  esac
}

deploy() {
  local ref="${1:-HEAD}" mode="${2:-activate}" sha id info
  sha="$(git -C "$repo" rev-parse --verify "$ref^{commit}")"
  id="$(release_id "$sha")"
  if [ "$mode" = hot ]; then
    if [ "$local_build" = 1 ]; then
      # Only the build tree kept on the server rebuilds just the changed modules; a fresh build
      # differs everywhere, and bezgelor-release hot refuses it.
      echo "deploy: hot builds on the server; drop --local" >&2
      exit 2
    fi
    classify_hot "$sha"
  fi
  if [ "$ref" = HEAD ] && [ -n "$(git -C "$repo" status --porcelain --untracked-files=no)" ]; then
    echo "deploy: note: uncommitted changes are not deployed (building $sha)" >&2
  fi

  # What the release is built from, shipped inside the archive: the server has no history.
  info="$(mktemp -d)"
  trap "rm -rf '$info'" EXIT
  "$repo/deploy/release-info.sh" --commit "$sha" --out "$info/release_info.json"
  echo "==> deploying $sha as $id to instance $instance: $(jq -r '"tag \(.tag // "none"), \(.commits | length) commits listed, previous tag \(.previous_tag // "none")"' "$info/release_info.json")"

  # The server-side tools from this checkout, so they match the release being deployed.
  echo "==> updating bezgelor-release on $host"
  remote "${sudo_prefix}tee /usr/local/sbin/bezgelor-release >/dev/null && ${sudo_prefix}chmod 0755 /usr/local/sbin/bezgelor-release" \
    <"$repo/deploy/bin/bezgelor-release"

  if [ "$dry_run" = 1 ]; then
    if [ "$local_build" = 1 ]; then
      echo "[dry-run] would build $sha here (release_info.json from the archive's commit) and upload it"
      remote "$release_tool receive-tarball $id"
    else
      echo "[dry-run] would send the source of $sha with release_info.json (git archive)"
      remote "$release_tool receive-source $id"
      remote "$release_tool build $id"
    fi
    if [ "$mode" = build ]; then
      echo "[dry-run] built and installed $id for $instance, not activated"
      return 0
    fi
    remote "$release_tool $mode $id"
    remote "$release_tool prune"
    return 0
  fi

  if [ "$local_build" = 1 ]; then
    local tmp tarball
    tmp="$(mktemp -d)"
    trap "rm -rf '$tmp' '$info'" EXIT
    echo "==> building $sha locally in $tmp"
    git -C "$repo" archive --format=tar --add-file="$info/release_info.json" "$sha" | tar -x -C "$tmp"
    tarball="$("$tmp/deploy/build-release.sh" | tail -n1)"
    echo "==> uploading $(du -h "$tarball" | cut -f1) release as $id"
    remote "$release_tool receive-tarball $id" <"$tarball"
  else
    echo "==> sending source $sha to $host as $id"
    git -C "$repo" archive --format=tar --add-file="$info/release_info.json" "$sha" |
      remote "$release_tool receive-source $id"
    echo "==> building on $host"
    remote "$release_tool build $id"
  fi

  if [ "$mode" = build ]; then
    # Nothing is pruned: the release just built is not current yet.
    echo "==> built and installed $id for $instance, not activated"
    echo "$id"
    return 0
  fi
  if [ "$mode" = hot ]; then
    echo "==> loading $id into the running instance"
  else
    echo "==> activating $id"
  fi
  remote "$release_tool $mode $id"
  remote "$release_tool prune" || true
  echo "==> deployed $id to $instance ($mode)"
}

case "$command" in
  provision) provision ;;
  add-instance) add_instance "$@" ;;
  deploy) deploy "${1:-HEAD}" activate ;;
  hot) deploy "${1:-HEAD}" hot ;;
  build) deploy "${1:-HEAD}" build ;;
  rollback) remote "$release_tool rollback" ;;
  status) remote "$release_tool status" ;;
  *) usage ;;
esac
