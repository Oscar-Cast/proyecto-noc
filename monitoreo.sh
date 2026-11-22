#!/usr/bin/env bash
# =============================================================================
# monitoreo.sh - Monitoreo proactivo de CPU, memoria y disco con alertas
#
# Captura:  CPU (top -bn1, ps -eo), memoria (free -m), disco (df -h /)
# Evalúa:   umbrales configurables (disco > 80 %, memoria > 85 %, carga > 2.0)
# Genera:   reporte TXT por ejecución + CSV acumulativo (reportes/monitoreo.csv)
# Alerta:   correo con mailx (si CORREO_ALERTAS está definido y mailx existe)
#           o, en su defecto, una línea en alertas.log
#
# Uso:  ./monitoreo.sh [-d %disco] [-m %memoria] [-c carga] [-h]
#   -d  umbral de disco      (def. UMBRAL_DISCO=80)
#   -m  umbral de memoria    (def. UMBRAL_MEMORIA=85)
#   -c  umbral de load avg   (def. UMBRAL_CARGA=2.0)
# Salida: 0 = monitoreo completado (con o sin alertas), 1 = error
# =============================================================================
set -euo pipefail
set -o errtrace
export LC_ALL=C

readonly SCRIPT_NOMBRE="monitoreo"
readonly ETIQUETA="monitoreo"
DIR_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly DIR_SCRIPTS
# shellcheck source=config/noc.conf
[[ -f "$DIR_SCRIPTS/config/noc.conf" ]] && source "$DIR_SCRIPTS/config/noc.conf"
: "${DIR_PROYECTO:=$HOME/proyecto_final}"
: "${AUDITORIA:=$DIR_PROYECTO/auditoria.log}"
: "${DIR_LOGS:=$DIR_PROYECTO/logs}"
: "${DIR_REPORTES:=$DIR_PROYECTO/reportes}"
: "${UMBRAL_DISCO:=80}" "${UMBRAL_MEMORIA:=85}" "${UMBRAL_CARGA:=2.0}" "${CORREO_ALERTAS:=}"
mkdir -p "$DIR_LOGS" "$DIR_REPORTES"
readonly LOG_LOCAL="$DIR_LOGS/${SCRIPT_NOMBRE}.log"
readonly ALERTAS_LOG="$DIR_PROYECTO/alertas.log"
readonly CSV="$DIR_REPORTES/monitoreo.csv"

registrar() {
    local nivel="$1"; shift
    local mensaje="$*"
    local fecha; fecha="$(date '+%F %T')"
    logger -t "$ETIQUETA" -p "user.${nivel}" -- "$mensaje" 2>/dev/null || true
    printf '%s | %s | %s: %s\n' "$fecha" "$SCRIPT_NOMBRE" "${nivel^^}" "$mensaje" >> "$LOG_LOCAL"
    printf '%s | %s | %s\n' "$fecha" "$SCRIPT_NOMBRE" "$mensaje" >> "$AUDITORIA"
}

manejar_error() {
    local codigo=$?
    local linea="$1" comando="$2"
    registrar err "ERROR código=$codigo línea=$linea comando='$comando'"
    echo "monitoreo.sh: error en la línea $linea (ver $LOG_LOCAL)" >&2
    exit 1
}
trap 'manejar_error "$LINENO" "$BASH_COMMAND"' ERR

uso() { awk 'NR > 1 && /^#/ { if ($0 !~ /^# =+$/) { sub(/^# ?/, ""); print }; next } NR > 1 { exit }' "$0"; }

es_numero() { [[ "$1" =~ ^[0-9]+([.][0-9]+)?$ ]]; }

# supera VALOR UMBRAL -> verdadero si VALOR > UMBRAL (admite decimales)
supera() { awk -v v="$1" -v u="$2" 'BEGIN { exit !(v > u) }'; }

# ----------------------------------------------------------------------------
# Captura de métricas
# ----------------------------------------------------------------------------
capturar_cpu() {
    # %CPU usado = 100 - %idle, a partir de la línea "%Cpu(s): ... xx.x id, ..."
    CPU_USO="$(top -bn1 | awk -F',' '/Cpu\(s\)/ {
                    for (i = 1; i <= NF; i++) if ($i ~ / id/) { gsub(/[^0-9.]/, "", $i); printf "%.1f", 100 - $i }
               }')"
    [[ -n "$CPU_USO" ]] || CPU_USO="0.0"
    read -r CARGA1 CARGA5 CARGA15 _ < /proc/loadavg
    NUCLEOS="$(nproc)"
    TOP_PROCESOS="$(ps -eo pid,user,comm,%cpu,%mem --sort=-%cpu | head -n 6)"
    registrar info "CPU capturada: uso=${CPU_USO}% carga=${CARGA1}/${CARGA5}/${CARGA15} núcleos=${NUCLEOS}"
}

capturar_memoria() {
    # usado real = total - disponible (columna "available" de free -m)
    read -r MEM_TOTAL MEM_USADA MEM_PCT < <(free -m | awk '/^Mem:/ {
            usada = $2 - $7; printf "%d %d %.1f\n", $2, usada, usada * 100 / $2 }')
    registrar info "Memoria capturada: ${MEM_USADA}/${MEM_TOTAL} MiB (${MEM_PCT}%)"
}

capturar_disco() {
    read -r DISCO_TAM DISCO_USADO DISCO_LIBRE DISCO_PCT < <(df -hP / | awk 'NR == 2 {
            gsub("%", "", $5); print $2, $3, $4, $5 }')
    registrar info "Disco / capturado: ${DISCO_USADO}/${DISCO_TAM} usado (${DISCO_PCT}%)"
}

# ----------------------------------------------------------------------------
# Evaluación de umbrales y alertas
# ----------------------------------------------------------------------------
evaluar_umbrales() {
    ALERTAS=()
    supera "$DISCO_PCT" "$UMBRAL_DISCO"  && ALERTAS+=("DISCO ${DISCO_PCT}% > ${UMBRAL_DISCO}%")
    supera "$MEM_PCT"   "$UMBRAL_MEMORIA" && ALERTAS+=("MEMORIA ${MEM_PCT}% > ${UMBRAL_MEMORIA}%")
    supera "$CARGA1"    "$UMBRAL_CARGA"  && ALERTAS+=("CARGA ${CARGA1} > ${UMBRAL_CARGA}")
    if (( ${#ALERTAS[@]} > 0 )); then
        ESTADO="ALERTA"
        registrar warning "Umbrales superados: ${ALERTAS[*]}"
    else
        ESTADO="OK"
        registrar info "Todas las métricas dentro de los umbrales"
    fi
}

enviar_alertas() {
    (( ${#ALERTAS[@]} > 0 )) || return 0
    local asunto
    asunto="[NOC][$(hostname)] ALERTA de recursos $(date '+%F %T')"
    local cuerpo; cuerpo="$(printf '%s\n' "${ALERTAS[@]}")"
    if [[ -n "$CORREO_ALERTAS" ]] && command -v mailx >/dev/null; then
        if printf '%s\n\nReporte: %s\n' "$cuerpo" "$REPORTE_TXT" | mailx -s "$asunto" "$CORREO_ALERTAS"; then
            registrar notice "Alerta enviada por correo a $CORREO_ALERTAS"
            return 0
        fi
        registrar warning "mailx falló; se registra la alerta en $ALERTAS_LOG"
    fi
    local a
    for a in "${ALERTAS[@]}"; do
        printf '%s | %s | ALERTA | %s\n' "$(date '+%F %T')" "$(hostname)" "$a" >> "$ALERTAS_LOG"
    done
    registrar notice "Alertas registradas en $ALERTAS_LOG"
}

# ----------------------------------------------------------------------------
# Reportes
# ----------------------------------------------------------------------------
generar_reportes() {
    local marca; marca="$(date '+%F_%H%M%S')"
    REPORTE_TXT="$DIR_REPORTES/monitoreo_${marca}.txt"
    {
        echo "==============================================================="
        echo " REPORTE DE MONITOREO - $(hostname) - $(date '+%F %T')"
        echo "==============================================================="
        printf ' %-10s %-34s %s\n' "Recurso" "Valor" "Umbral"
        printf ' %-10s %-34s %s\n' "CPU" "${CPU_USO}% (${NUCLEOS} CPUs)" "-"
        printf ' %-10s %-34s %s\n' "Carga" "${CARGA1} / ${CARGA5} / ${CARGA15}" "> ${UMBRAL_CARGA}"
        printf ' %-10s %-34s %s\n' "Memoria" "${MEM_USADA}/${MEM_TOTAL} MiB (${MEM_PCT}%)" "> ${UMBRAL_MEMORIA}%"
        printf ' %-10s %-34s %s\n' "Disco /" "${DISCO_USADO}/${DISCO_TAM} (${DISCO_PCT}%, libre ${DISCO_LIBRE})" "> ${UMBRAL_DISCO}%"
        echo "---------------------------------------------------------------"
        echo " ESTADO: $ESTADO"
        if (( ${#ALERTAS[@]} > 0 )); then printf '   - %s\n' "${ALERTAS[@]}"; fi
        echo "---------------------------------------------------------------"
        echo " Top 5 procesos por CPU (ps -eo):"
        echo "$TOP_PROCESOS" | sed 's/^/   /'
    } > "$REPORTE_TXT"
    registrar info "Reporte TXT generado: $REPORTE_TXT"

    if [[ ! -s "$CSV" ]]; then
        echo "fecha,host,cpu_pct,carga_1m,mem_pct,disco_pct,estado" > "$CSV"
    fi
    printf '%s,%s,%s,%s,%s,%s,%s\n' "$(date '+%F %T')" "$(hostname)" \
        "$CPU_USO" "$CARGA1" "$MEM_PCT" "$DISCO_PCT" "$ESTADO" >> "$CSV"
    registrar info "Fila agregada al CSV acumulativo: $CSV"
}

# ----------------------------------------------------------------------------
main() {
    local opt
    while getopts ":d:m:c:h" opt; do
        case "$opt" in
            d) UMBRAL_DISCO="$OPTARG" ;;
            m) UMBRAL_MEMORIA="$OPTARG" ;;
            c) UMBRAL_CARGA="$OPTARG" ;;
            h) uso; exit 0 ;;
            :) echo "La opción -$OPTARG requiere un valor" >&2; exit 1 ;;
            *) echo "Opción inválida: -$OPTARG" >&2; uso; exit 1 ;;
        esac
    done
    local u
    for u in "$UMBRAL_DISCO" "$UMBRAL_MEMORIA" "$UMBRAL_CARGA"; do
        es_numero "$u" || { registrar err "Umbral no numérico: $u"; exit 1; }
    done

    registrar info "Inicio del monitoreo (umbrales: disco>${UMBRAL_DISCO}% mem>${UMBRAL_MEMORIA}% carga>${UMBRAL_CARGA})"
    capturar_cpu
    capturar_memoria
    capturar_disco
    evaluar_umbrales
    generar_reportes
    enviar_alertas
    cat "$REPORTE_TXT"
    registrar info "Fin del monitoreo: estado=$ESTADO"
}

main "$@"
