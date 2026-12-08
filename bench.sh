#!/usr/bin/env bash
# Benchmark Buildroot : fetch des sources puis compilation + génération de l'image.
# Tourne dans le conteneur. Résultats et images copiés dans /out.
set -euo pipefail

BR_VERSION="${BR_VERSION:?BR_VERSION manquant}"
DEFCONFIG="${DEFCONFIG:-freescale_imx8mpevk_defconfig}"
WORK=/build
OUT=/out
BR_DIR="$WORK/buildroot-$BR_VERSION"
export BR2_DL_DIR="$WORK/dl"

STAMP="$(date +%Y%m%d-%H%M%S)"
LABEL="${HOST_LABEL:-$(hostname)}"
REPORT="$OUT/report-${LABEL}-${STAMP}.txt"

now() { date +%s.%N; }
sub() { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.1f", b-a}'; }
hms() { awk -v s="$1" 'BEGIN{s=int(s+0.5); printf "%02dh %02dm %02ds", s/3600, (s%3600)/60, s%60}'; }
log() { printf '\n==== [%s] %s\n' "$(date +%T)" "$*"; }

# Repart de zéro : aucun cache, aucun téléchargement préexistant
rm -rf "${WORK:?}"/* 2>/dev/null || true
mkdir -p "$BR2_DL_DIR" "$OUT"

T_START=$(now)

# ---------------------------------------------------------------- 1. FETCH
log "FETCH 1/2 : téléchargement de Buildroot $BR_VERSION"
t0=$(now)
wget -q -O "$WORK/buildroot.tar.xz" "https://buildroot.org/downloads/buildroot-${BR_VERSION}.tar.xz"
tar -xf "$WORK/buildroot.tar.xz" -C "$WORK"
rm -f "$WORK/buildroot.tar.xz"
T_BR_FETCH=$(sub "$t0" "$(now)")

cd "$BR_DIR"
make -s "$DEFCONFIG" >/dev/null
if [[ -n "${JOBS:-}" ]]; then
    ./utils/config --set-val BR2_JLEVEL "$JOBS"
    make -s olddefconfig >/dev/null
fi

log "FETCH 2/2 : make source (toutes les sources des paquets)"
t0=$(now)
set +e
make source 2>&1 | tee "$WORK/source.log" | grep --line-buffered -E '^>>> '
SRC_RC=${PIPESTATUS[0]}
set -e
[[ $SRC_RC -eq 0 ]] || { echo "make source a échoué"; cp "$WORK/source.log" "$OUT/"; exit 1; }
T_SRC_FETCH=$(sub "$t0" "$(now)")
DL_SIZE=$(du -sh "$BR2_DL_DIR" | cut -f1)
DL_BYTES=$(du -sb "$BR2_DL_DIR" | cut -f1)
DL_COUNT=$(find "$BR2_DL_DIR" -mindepth 1 -maxdepth 1 -type d | wc -l)

# ---------------------------------------------------------------- 2. BUILD
log "BUILD : make (toolchain, U-Boot, ATF, noyau, rootfs, sdcard.img)"
t0=$(now)
set +e
make 2>&1 | tee "$WORK/build.log" | grep --line-buffered -E '^>>> '
BUILD_RC=${PIPESTATUS[0]}
set -e
T_BUILD=$(sub "$t0" "$(now)")
T_TOTAL=$(sub "$T_START" "$(now)")

DL_BYTES_AFTER=$(du -sb "$BR2_DL_DIR" | cut -f1)

# ---------------------------------------------------------------- 3. RAPPORT
IMG="$BR_DIR/output/images/sdcard.img"
if [[ $BUILD_RC -eq 0 && -f "$IMG" ]]; then
    STATUS="OK"
    mkdir -p "$OUT/images-$LABEL"
    cp "$BR_DIR"/output/images/{sdcard.img,Image,imx8-boot-sd.bin,rootfs.ext4,*.dtb} "$OUT/images-$LABEL/" 2>/dev/null || true
    IMG_SIZE=$(du -h --apparent-size "$IMG" | cut -f1)
else
    STATUS="ÉCHEC (code $BUILD_RC) — voir build-${LABEL}-${STAMP}.log"
    IMG_SIZE="-"
fi
cp "$WORK/build.log" "$OUT/build-${LABEL}-${STAMP}.log"

PKG_COUNT=$(ls "$BR_DIR/output/build" 2>/dev/null | grep -vc -e '^build-time.log$' -e '^packages-file-list' || true)
CPU_MODEL=$(lscpu | awk -F: '/Model name/{gsub(/^ +/,"",$2); print $2; exit}')

TOP_PKGS=""
if [[ -f "$BR_DIR/output/build/build-time.log" ]]; then
    TOP_PKGS=$(awk -F: '{
            gsub(/ /,"",$2); pkg=$4; gsub(/ /,"",pkg); k=pkg SUBSEP $3
            if ($2=="start") s[k]=$1
            else if ($2=="end" && (k in s)) t[pkg]+=$1-s[k]
        } END { for (p in t) printf "%s %s\n", t[p], p }' "$BR_DIR/output/build/build-time.log" \
        | sort -rn | head -15 \
        | while read -r secs pkg; do printf "  %-32s %8.1f s  (%s)\n" "$pkg" "$secs" "$(hms "$secs")"; done)
fi

WARN=""
if [[ "$DL_BYTES_AFTER" != "$DL_BYTES" ]]; then
    WARN="ATTENTION : des sources ont été téléchargées pendant la phase BUILD (le temps de build inclut du réseau)."
fi

{
cat <<EOF

################################################################################
#                     RAPPORT DE TEMPS — BUILDROOT BENCHMARK                   #
################################################################################
 Machine (label)     : $LABEL
 Hôte                : ${HOST_OS:-?}
 CPU hôte            : ${HOST_CPU:-?}
 RAM hôte            : ${HOST_MEM:-?}
 Conteneur           : $(uname -m), $(nproc) CPUs visibles, $(awk '/MemTotal/{printf "%.1f GiB", $2/1048576}' /proc/meminfo) RAM
 CPU (vu conteneur)  : ${CPU_MODEL:-?}
 Docker / noyau      : $(uname -r)
 Buildroot           : $BR_VERSION
 Defconfig           : $DEFCONFIG
 Jobs (BR2_JLEVEL)   : ${JOBS:-auto (nproc+1)}
 Date                : $(date -Iseconds)
 Statut              : $STATUS
--------------------------------------------------------------------------------
 PHASE                                          SECONDES      DURÉE
 1. Fetch Buildroot (tarball)              $(printf '%12s' "$T_BR_FETCH")   $(hms "$T_BR_FETCH")
 2. Fetch sources (make source)            $(printf '%12s' "$T_SRC_FETCH")   $(hms "$T_SRC_FETCH")
    -> $DL_COUNT paquets téléchargés, $DL_SIZE
 3. Compilation + image (make)             $(printf '%12s' "$T_BUILD")   $(hms "$T_BUILD")
--------------------------------------------------------------------------------
 TOTAL                                     $(printf '%12s' "$T_TOTAL")   $(hms "$T_TOTAL")
--------------------------------------------------------------------------------
 Paquets construits  : $PKG_COUNT
 sdcard.img          : $IMG_SIZE
 $WARN

 Top 15 des paquets les plus longs (somme des étapes) :
$TOP_PKGS
################################################################################
EOF
} | tee "$REPORT"

echo "Rapport : results/$(basename "$REPORT")"
[[ "$STATUS" == "OK" ]]
