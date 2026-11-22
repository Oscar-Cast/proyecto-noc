#!/usr/bin/env bash
# =============================================================================
# orquestador.sh - Orquestador principal del NOC automatizado
#
# Uso: ./orquestador.sh [opciones]
#   -m          Monitoreo de CPU, memoria y disco      (monitoreo.sh)
#   -l          Análisis de logs del servidor web      (analisis_logs.sh)
#   -r          Respaldo versionado con Git            (respaldo_versionado.sh)
#   -a          Auditoría de seguridad; sin -u audita a todos (auditoria_seguridad.sh)
#   -u usuario  Usuario a auditar con -a (opcional)
#   -t          Todas las operaciones (m, l, r, a) en ese orden
#   -c          Instala en el crontab del usuario las tareas programadas
#   -h          Muestra esta ayuda
#
# Ejemplos:
#   ./orquestador.sh -t
#   ./orquestador.sh -m -l
#   ./orquestador.sh -a -u alumno
#
# Crontab sugerido (lo instala -c):
#   */15 * * * * <ruta>/orquestador.sh -m >/dev/null 2>&1
#   0 * * * *    <ruta>/orquestador.sh -l >/dev/null 2>&1
#   30 2 * * *   <ruta>/orquestador.sh -t >/dev/null 2>&1
#
# Salida: 0 = todas las operaciones exitosas, 1 = alguna operación falló
# =============================================================================
set -euo pipefail
set -o errtrace
export LC_ALL=C
# cron arranca con un PATH mínimo
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${PATH:-}"

readonly SCRIPT_NOMBRE="orquestador"
readonly ETIQUETA="orquestador_noc"
DIR_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly DIR_SCRIPTS
# shellcheck source=config/noc.conf
[[ -f "$DIR_SCRIPTS/config/noc.conf" ]] && source "$DIR_SCRIPTS/config/noc.conf"
: "${DIR_PROYECTO:=$HOME/proyecto_final}"
: "${AUDITORIA:=$DIR_PROYECTO/auditoria.log}"
: "${DIR_LOGS:=$DIR_PROYECTO/logs}"
mkdir -p "$DIR_LOGS"
readonly LOG_LOCAL="$DIR_LOGS/${SCRIPT_NOMBRE}.log"
readonly OPERACIONES_LOG="$DIR_PROYECTO/operaciones.log"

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
    echo "orquestador.sh: error en la línea $linea (ver $LOG_LOCAL)" >&2
    exit 1
}
trap 'manejar_error "$LINENO" "$BASH_COMMAND"' ERR

uso() { awk 'NR > 1 && /^#/ { if ($0 !~ /^# =+$/) { sub(/^# ?/, ""); print }; next } NR > 1 { exit }' "$0"; }

# operaciones.log:  fecha | OPERACIÓN | ESTADO | detalle
anotar_operacion() {
    printf '%s | %-20s | %-6s | %s\n' "$(date '+%F %T')" "$1" "$2" "$3" >> "$OPERACIONES_LOG"
}

# ----------------------------------------------------------------------------
# ejecutar_script NOMBRE_OPERACIÓN SCRIPT [ARGUMENTOS...]
#   valida existencia y permiso de ejecución, registra inicio/fin y duración
# ----------------------------------------------------------------------------
FALLIDAS=()
EXITOSAS=()
ejecutar_script() {
    local operacion="$1" script="$DIR_SCRIPTS/$2"; shift 2

    if [[ ! -f "$script" ]]; then
        registrar err "$operacion: no existe $script"
        anotar_operacion "$operacion" "ERROR" "script inexistente: $script"
        FALLIDAS+=("$operacion"); return 0
    fi
    if [[ ! -x "$script" ]]; then
        registrar err "$operacion: $script no es ejecutable (chmod +x)"
        anotar_operacion "$operacion" "ERROR" "script sin permiso de ejecución"
        FALLIDAS+=("$operacion"); return 0
    fi

    echo
    echo "################  ${operacion^^}  ################"
    registrar info "INICIO de $operacion ($script $*)"
    anotar_operacion "$operacion" "INICIO" "$script $*"
    local inicio=$SECONDS codigo=0
    # dentro de "if" el fallo del hijo NO dispara el trap ERR: se gestiona aquí
    if "$script" "$@"; then codigo=0; else codigo=$?; fi
    local duracion=$((SECONDS - inicio))

    if (( codigo == 0 )); then
        registrar info "FIN de $operacion: OK (${duracion}s)"
        anotar_operacion "$operacion" "FIN" "OK en ${duracion}s"
        EXITOSAS+=("$operacion")
    else
        registrar err "FIN de $operacion: FALLÓ con código $codigo (${duracion}s)"
        anotar_operacion "$operacion" "FIN" "FALLO código=$codigo en ${duracion}s"
        FALLIDAS+=("$operacion")
    fi
}

# Una función por operación
op_monitoreo()   { ejecutar_script "monitoreo"          monitoreo.sh; }
op_logs()        { ejecutar_script "analisis_logs"      analisis_logs.sh; }
op_respaldo()    { ejecutar_script "respaldo"           respaldo_versionado.sh; }
op_auditoria()   {
    if [[ -n "$USUARIO_AUDITAR" ]]; then
        ejecutar_script "auditoria_seguridad" auditoria_seguridad.sh "$USUARIO_AUDITAR"
    else
        ejecutar_script "auditoria_seguridad" auditoria_seguridad.sh
    fi
}

instalar_cron() {
    local yo="$DIR_SCRIPTS/orquestador.sh"
    local bloque
    bloque="# >>> NOC automatizado (orquestador.sh) >>>
*/15 * * * * $yo -m >/dev/null 2>&1
0 * * * * $yo -l >/dev/null 2>&1
30 2 * * * $yo -t >/dev/null 2>&1
# <<< NOC automatizado <<<"
    command -v crontab >/dev/null || { registrar err "crontab no está instalado (paquete cronie / cron)"; return 1; }
    # se elimina un bloque anterior para no duplicar (idempotente)
    { crontab -l 2>/dev/null | sed '/# >>> NOC automatizado/,/# <<< NOC automatizado/d' || true
      echo "$bloque"; } | crontab -
    registrar notice "Tareas programadas instaladas en el crontab de $(id -un)"
    echo "Crontab actual:"; crontab -l
}

# ----------------------------------------------------------------------------
main() {
    local hacer_m=0 hacer_l=0 hacer_r=0 hacer_a=0 hacer_c=0 opt
    USUARIO_AUDITAR=""
    (( $# > 0 )) || { uso; exit 1; }

    while getopts ":mlrau:tch" opt; do
        case "$opt" in
            m) hacer_m=1 ;;
            l) hacer_l=1 ;;
            r) hacer_r=1 ;;
            a) hacer_a=1 ;;
            u) USUARIO_AUDITAR="$OPTARG" ;;
            t) hacer_m=1; hacer_l=1; hacer_r=1; hacer_a=1 ;;
            c) hacer_c=1 ;;
            h) uso; exit 0 ;;
            :) echo "La opción -$OPTARG requiere un argumento" >&2; exit 1 ;;
            *) echo "Opción inválida: -$OPTARG" >&2; uso; exit 1 ;;
        esac
    done
    shift $((OPTIND - 1))
    (( $# == 0 )) || { echo "Argumentos no reconocidos: $*" >&2; exit 1; }

    registrar notice "===== Orquestador iniciado (opciones: m=$hacer_m l=$hacer_l r=$hacer_r a=$hacer_a c=$hacer_c) ====="
    anotar_operacion "orquestador" "INICIO" "pid $$ usuario $(id -un)"

    (( hacer_c )) && instalar_cron
    (( hacer_m )) && op_monitoreo
    (( hacer_l )) && op_logs
    (( hacer_r )) && op_respaldo
    (( hacer_a )) && op_auditoria

    echo
    echo "================  RESUMEN  ================"
    echo " Exitosas: ${EXITOSAS[*]:-ninguna}"
    echo " Fallidas: ${FALLIDAS[*]:-ninguna}"
    echo " Bitácoras: $OPERACIONES_LOG | $AUDITORIA"
    if (( ${#FALLIDAS[@]} > 0 )); then
        registrar err "===== Orquestador terminó con fallos: ${FALLIDAS[*]} ====="
        anotar_operacion "orquestador" "FIN" "FALLO en: ${FALLIDAS[*]}"
        exit 1
    fi
    registrar notice "===== Orquestador terminó correctamente ====="
    anotar_operacion "orquestador" "FIN" "OK"
    exit 0
}

main "$@"
