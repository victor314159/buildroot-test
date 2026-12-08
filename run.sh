#!/usr/bin/env bash
# Lance le benchmark : build de l'image Docker puis exécution.
# Usage : ./run.sh [label]      (label par défaut : hostname court)
# Variables optionnelles : BR_VERSION, JOBS (force le nombre de jobs make)
set -euo pipefail
cd "$(dirname "$0")"

BR_VERSION="${BR_VERSION:-2026.02.3}"
LABEL="${1:-$(hostname -s)}"
IMAGE="buildroot-bench:${BR_VERSION}"
VOLUME="buildroot-bench-work"

case "$(uname -s)" in
  Darwin)
    HOST_OS="macOS $(sw_vers -productVersion) ($(uname -m))"
    HOST_CPU="$(sysctl -n machdep.cpu.brand_string) — $(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo ?)P+$(sysctl -n hw.perflevel1.physicalcpu 2>/dev/null || echo ?)E cœurs"
    HOST_MEM="$(( $(sysctl -n hw.memsize) / 1073741824 )) GiB"
    ;;
  Linux)
    HOST_OS="$(. /etc/os-release && echo "$PRETTY_NAME") ($(uname -m))"
    HOST_CPU="$(lscpu | awk -F: '/Model name/{gsub(/^ +/,"",$2); print $2; exit}') — $(nproc) threads"
    HOST_MEM="$(awk '/MemTotal/{printf "%d GiB", $2/1048576}' /proc/meminfo)"
    ;;
  *)
    HOST_OS="$(uname -a)"; HOST_CPU="?"; HOST_MEM="?"
    ;;
esac

mkdir -p results

echo "==> docker build ($IMAGE)"
docker build \
  --build-arg UID="$(id -u)" --build-arg GID="$(id -g)" \
  --build-arg BR_VERSION="$BR_VERSION" \
  -t "$IMAGE" .

# Volume nommé (FS natif de la VM/hôte) : bien plus rapide qu'un bind-mount,
# surtout sur macOS. Recréé à chaque run pour partir de zéro.
docker volume rm -f "$VOLUME" >/dev/null 2>&1 || true
docker volume create "$VOLUME" >/dev/null

LOG="results/run-${LABEL}-$(date +%Y%m%d-%H%M%S).log"
echo "==> docker run (log : $LOG)"
set +e
docker run --rm --init \
  -e HOST_LABEL="$LABEL" -e HOST_OS="$HOST_OS" -e HOST_CPU="$HOST_CPU" -e HOST_MEM="$HOST_MEM" \
  ${JOBS:+-e JOBS="$JOBS"} \
  -v "$VOLUME:/build" \
  -v "$PWD/results:/out" \
  "$IMAGE" 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e

docker volume rm -f "$VOLUME" >/dev/null 2>&1 || true
exit "$RC"
