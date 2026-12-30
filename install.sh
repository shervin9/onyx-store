#!/bin/sh
# Onyx Commerce installer: your own online store on your own server.
#
#   curl -fsSL https://raw.githubusercontent.com/shervin9/onyx-store/main/install.sh | sudo sh -s -- --key <your key>
#   … --key <your key> --domain example.com     # the domain already points to this server
#
# Needs: Ubuntu 22.04+ or Debian 12+, 2 GB of memory, free ports 80 and 443. Safe to run again.
set -eu
IMAGE="${ONYX_IMAGE:-get.useonyx.dev/onyx-store:latest}"
LOGIN=/srv/onyx/app/login # the key, kept for updates (docker config)

main() {
  fail() { echo "✗ $1" >&2; exit 1; }
  [ "$(id -u)" -eq 0 ] || fail "Run it as root: curl … | sudo sh -s -- --key <your key>"
  [ "$(uname -m)" = x86_64 ] || fail "Only x86_64 (amd64) servers are supported."

  # --key is used here; every other option is passed on
  key=""
  for arg in "$@"; do
    shift
    case "$arg" in
      --key) key="?" ;;
      *) if [ "$key" = "?" ]; then key="$arg"; else set -- "$@" "$arg"; fi ;;
    esac
  done
  [ -n "$key" ] || [ -f "$LOGIN/config.json" ] || fail "An install key is needed: … | sudo sh -s -- --key <your key>"
  case "$key" in "" | ?*-?*) ;; *) fail "The install key is not complete. Copy the whole command again." ;; esac

  command -v apt-get >/dev/null || fail "Only Ubuntu and Debian are supported."
  command -v systemctl >/dev/null || fail "systemd is needed."

  export DEBIAN_FRONTEND=noninteractive
  if ! command -v python3 >/dev/null || ! command -v curl >/dev/null || ! command -v ip >/dev/null || ! command -v ssh-keygen >/dev/null; then
    echo "▸ Installing required packages"
    apt-get update -qq && apt-get install -y -qq python3 curl ca-certificates iproute2 openssh-client >/dev/null
  fi
  if ! docker compose version >/dev/null 2>&1; then
    echo "▸ Installing Docker"
    if ! curl -fsSL --max-time 60 https://get.docker.com -o /tmp/onyx-docker.sh || ! sh /tmp/onyx-docker.sh >/dev/null 2>&1; then
      # download.docker.com is not reachable from every network: use the distribution's packages
      apt-get update -qq
      apt-get install -y -qq docker.io >/dev/null
      apt-get install -y -qq docker-compose-v2 >/dev/null 2>&1 || apt-get install -y -qq docker-compose-plugin >/dev/null \
        || fail "Docker Compose could not be installed."
    fi
    rm -f /tmp/onyx-docker.sh
    systemctl enable --now docker >/dev/null 2>&1
  fi

  # small servers: without swap, an update (old and new version side by side) can run out of memory
  if [ "$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)" -lt 3500 ] && [ "$(awk '/SwapTotal/{print $2}' /proc/meminfo)" = 0 ]; then
    echo "▸ Adding 2 GB of swap"
    if fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile; then
      grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    else
      rm -f /swapfile
    fi
  fi

  mkdir -p /srv/onyx/app
  if [ -n "$key" ]; then
    echo "▸ Checking the install key"
    (umask 077; mkdir -p "$LOGIN")
    # key = <name>-<secret>
    if ! out="$(printf %s "${key##*-}" | docker --config "$LOGIN" login "${IMAGE%%/*}" -u "${key%-*}" --password-stdin 2>&1)"; then
      case "$out" in
        *nauthorized*) fail "This install key is not valid or has been revoked." ;;
        *) echo "$out" >&2; fail "Could not reach ${IMAGE%%/*}. Check the server's internet connection." ;;
      esac
    fi
  fi

  echo "▸ Fetching the installer"
  docker --config "$LOGIN" pull -q "$IMAGE" >/dev/null || fail "Could not download $IMAGE. Check the install key and the server's internet connection."
  rm -rf /srv/onyx/app/next
  mkdir /srv/onyx/app/next
  id="$(docker create "$IMAGE" -)"
  docker cp "$id:/onyx/." /srv/onyx/app/next >/dev/null
  docker rm "$id" >/dev/null
  echo "$IMAGE" > /srv/onyx/app/channel
  exec python3 /srv/onyx/app/next/onyx.py install "$@"
}

# the whole script is read before anything runs, so a cut connection cannot run half of it
main "$@"
