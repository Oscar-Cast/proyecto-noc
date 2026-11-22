#!/usr/bin/env bash
# =============================================================================
# analisis_logs.sh - Análisis del access.log del portal web (Nginx)
#
#  1. Copia el access.log desde el Bastion Host con scp (clave SSH)
#  2. sed : normaliza timestamps  [22/Nov/2026:08:40:01 -0600] -> [2026-11-22 08:40:01]
#  3. BRE : filtra errores 4xx / 5xx
#  4. ERE : detecta patrones sospechosos
#           - múltiples 401 en /login (posible fuerza bruta)
#           - accesos a /admin
#           - IPs fuera de la red corporativa (RED_CORPORATIVA_ERE)
#           - firmas de ataque comunes (../, /etc/passwd, .env, wp-login, sqlmap...)
#  5. awk : total de peticiones, peticiones por código, top 5 IPs, top 5 rutas,
#           bytes transmitidos
#  6. Exporta reportes/reporte_logs_AAAA-MM-DD.txt
#
# Uso:  ./analisis_logs.sh [-f access.log_local] [-h]
#   -f  analiza un archivo local en lugar de traerlo del Bastion (pruebas)
# Salida: 0 = análisis completado, 1 = error
# =============================================================================
set -euo pipefail
set -o errtrace
export LC_ALL=C

readonly SCRIPT_NOMBRE="analisis_logs"
readonly ETIQUETA="analisis_logs"
DIR_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly DIR_SCRIPTS
# shellcheck source=config/noc.conf
[[ -f "$DIR_SCRIPTS/config/noc.conf" ]] && source "$DIR_SCRIPTS/config/noc.conf"
: "${DIR_PROYECTO:=$HOME/proyecto_final}"
: "${AUDITORIA:=$DIR_PROYECTO/auditoria.log}"
: "${DIR_LOGS:=$DIR_PROYECTO/logs}"
: "${DIR_REPORTES:=$DIR_PROYECTO/reportes}"
: "${BASTION_HOST:=localhost}" "${BASTION_PUERTO:=2222}" "${BASTION_USUARIO:=noc}"
: "${CLAVE_SSH:=$HOME/.ssh/noc_bastion}" "${KNOWN_HOSTS_NOC:=$DIR_PROYECTO/.known_hosts}"
: "${BASTION_DIR_WEB:=/config/web}"
[[ -n "${RED_CORPORATIVA_ERE:-}" ]] || RED_CORPORATIVA_ERE='^(10\.10\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.1\.[0-9]{1,3})$' 
: "${UMBRAL_401_LOGIN:=5}"
mkdir -p "$DIR_LOGS" "$DIR_REPORTES"
readonly LOG_LOCAL="$DIR_LOGS/${SCRIPT_NOMBRE}.log"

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
    echo "analisis_logs.sh: error en la línea $linea (ver $LOG_LOCAL)" >&2
    exit 1
}
trap 'manejar_error "$LINENO" "$BASH_COMMAND"' ERR

DIR_TMP="$(mktemp -d)"
trap 'rm -rf "$DIR_TMP"' EXIT

uso() { awk 'NR > 1 && /^#/ { if ($0 !~ /^# =+$/) { sub(/^# ?/, ""); print }; next } NR > 1 { exit }' "$0"; }

# grep que no falla cuando simplemente no hay coincidencias (código 1),
# pero sí cuando hay un error real (código 2)
buscar() { grep "$@" || [[ $? -eq 1 ]]; }

# ----------------------------------------------------------------------------
obtener_log() {
    if [[ -n "${ARCHIVO_LOCAL:-}" ]]; then
        [[ -r "$ARCHIVO_LOCAL" ]] || { registrar err "No se puede leer $ARCHIVO_LOCAL"; exit 1; }
        LOG_ORIGEN="$ARCHIVO_LOCAL"
        registrar info "Usando archivo local $ARCHIVO_LOCAL"
        return 0
    fi
    LOG_ORIGEN="$DIR_LOGS/access_$(date '+%F_%H%M%S').log"
    registrar info "Copiando access.log desde el Bastion ${BASTION_USUARIO}@${BASTION_HOST}:${BASTION_PUERTO}"
    scp -q -i "$CLAVE_SSH" -P "$BASTION_PUERTO" \
        -o BatchMode=yes -o ConnectTimeout=10 \
        -o UserKnownHostsFile="$KNOWN_HOSTS_NOC" -o StrictHostKeyChecking=accept-new \
        "${BASTION_USUARIO}@${BASTION_HOST}:${BASTION_DIR_WEB}/logs/access.log" "$LOG_ORIGEN"
    registrar info "access.log copiado vía scp a $LOG_ORIGEN ($(wc -l < "$LOG_ORIGEN") líneas)"
}

# sed: [22/Nov/2026:08:40:01 -0600]  ->  [2026-11-22 08:40:01]
normalizar_timestamps() {
    local meses=(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
    local expresiones=() i num
    for i in "${!meses[@]}"; do
        printf -v num '%02d' $((i + 1))
        expresiones+=(-e "s#\[([0-9]{2})/${meses[$i]}/([0-9]{4}):([0-9]{2}:[0-9]{2}:[0-9]{2}) [+-][0-9]{4}\]#[\2-${num}-\1 \3]#")
    done
    LOG_NORMAL="$DIR_TMP/access_normalizado.log"
    sed -E "${expresiones[@]}" "$LOG_ORIGEN" > "$LOG_NORMAL"
    registrar info "Timestamps normalizados con sed (formato AAAA-MM-DD HH:MM:SS)"
}

# BRE (grep sin -E): código de estado 4xx o 5xx justo después de la petición
filtrar_errores_bre() {
    ERRORES="$DIR_TMP/errores.log"
    buscar '" [45][0-9]\{2\} ' "$LOG_NORMAL" > "$ERRORES"
    TOTAL_4XX="$(buscar -c '" 4[0-9]\{2\} ' "$ERRORES")"
    TOTAL_5XX="$(buscar -c '" 5[0-9]\{2\} ' "$ERRORES")"
    registrar info "BRE: ${TOTAL_4XX} errores 4xx y ${TOTAL_5XX} errores 5xx"
}

# ERE (grep -E): patrones sospechosos
detectar_patrones_ere() {
    # 1) 401 en /login agrupados por IP
    FUERZA_BRUTA="$(buscar -E '"(GET|POST) /login(\?[^ ]*)? HTTP/[0-9.]+" 401 ' "$LOG_NORMAL" \
        | awk -v u="$UMBRAL_401_LOGIN" '{ n[$1]++ }
              END { for (ip in n) if (n[ip] >= u) printf "%s %d\n", ip, n[ip] }' \
        | sort -k2,2nr)"

    # 2) accesos a /admin
    ADMIN="$(buscar -E '"[A-Z]+ /admin(/[^ ]*)?(\?[^ ]*)? HTTP/[0-9.]+"' "$LOG_NORMAL" \
        | awk '{ split($0, c, "\""); split(c[3], e, " "); printf "%s %s %s\n", $1, e[1], c[2] }')"

    # 3) IPs fuera de la red corporativa
    EXTERNAS="$(awk '{ print $1 }' "$LOG_NORMAL" | sort -u | buscar -Ev "$RED_CORPORATIVA_ERE")"

    # 4) firmas de ataque frecuentes
    ATAQUES="$(buscar -Ei '(\.\./|/etc/passwd|/\.env|/\.git/|wp-login\.php|phpmyadmin|union[+ ]select|<script|sqlmap|nikto)' "$LOG_NORMAL" \
        | awk '{ split($0, c, "\""); printf "%s %s\n", $1, c[2] }')"

    local n_fb n_ad n_ex n_at
    n_fb="$(printf '%s' "$FUERZA_BRUTA" | buscar -c .)"
    n_ad="$(printf '%s' "$ADMIN"        | buscar -c .)"
    n_ex="$(printf '%s' "$EXTERNAS"     | buscar -c .)"
    n_at="$(printf '%s' "$ATAQUES"      | buscar -c .)"
    registrar info "ERE: ${n_fb} IPs con fuerza bruta en /login, ${n_ad} accesos a /admin, ${n_ex} IPs externas, ${n_at} firmas de ataque"
    if (( n_fb > 0 || n_at > 0 )); then
        registrar warning "Actividad sospechosa detectada en el portal web (revisar reporte)"
    fi
}

# awk: estadísticas generales (se separa por comillas para ser robusto)
estadisticas_awk() {
    awk -F'"' '
        {
            split($1, a, " ");  ip = a[1]
            split($2, r, " ");  ruta = (r[2] == "" ? "-" : r[2]); sub(/\?.*/, "", ruta)
            split($3, e, " ");  cod = e[1]; bytes = (e[2] ~ /^[0-9]+$/) ? e[2] : 0
            total++; por_cod[cod]++; if (!(ip in por_ip)) unicas++; por_ip[ip]++; por_ruta[ruta]++; suma += bytes
            if (NR == 1) { ini = a[4] " " a[5] }
            fin = a[4] " " a[5]
        }
        END {
            gsub(/[\[\]]/, "", ini); gsub(/[\[\]]/, "", fin)
            printf "RESUMEN\n"
            printf "  Periodo analizado     : %s  ->  %s\n", ini, fin
            printf "  Total de peticiones   : %d\n", total
            printf "  Bytes transmitidos    : %d (%.2f MiB)\n", suma, suma / 1048576
            printf "  IPs únicas            : %d\n\n", unicas
            printf "PETICIONES POR CÓDIGO HTTP\n"
            for (c in por_cod) printf "C|%s|%d\n", c, por_cod[c]
            for (i in por_ip)  printf "I|%s|%d\n", i, por_ip[i]
            for (p in por_ruta) printf "R|%s|%d\n", p, por_ruta[p]
        }' "$LOG_NORMAL" > "$DIR_TMP/stats.raw"

    # Se separan las secciones y se ordenan (sort/head) para obtener los top 5
    TXT_RESUMEN="$(buscar -v '^[CIR]|' "$DIR_TMP/stats.raw")"
    TXT_CODIGOS="$(buscar '^C|' "$DIR_TMP/stats.raw" | sort -t'|' -k2,2 \
        | awk -F'|' -v t="$(awk 'END{print NR}' "$LOG_NORMAL")" '{ printf "  %-6s %8d  (%5.1f %%)\n", $2, $3, $3 * 100 / t }')"
    TXT_TOP_IPS="$(buscar '^I|' "$DIR_TMP/stats.raw" | sort -t'|' -k3,3nr | head -n 5 \
        | awk -F'|' '{ printf "  %d. %-18s %8d\n", NR, $2, $3 }')"
    TXT_TOP_RUTAS="$(buscar '^R|' "$DIR_TMP/stats.raw" | sort -t'|' -k3,3nr | head -n 5 \
        | awk -F'|' '{ printf "  %d. %-30s %8d\n", NR, $2, $3 }')"
    registrar info "Estadísticas generadas con awk"
}

generar_reporte() {
    REPORTE="$DIR_REPORTES/reporte_logs_$(date +%F).txt"
    local sin="  (ninguno)"
    {
        echo "======================================================================"
        echo " REPORTE DE ANÁLISIS DE LOGS - PORTAL WEB"
        echo " Generado : $(date '+%F %T')   Host: $(hostname)"
        echo " Origen   : $LOG_ORIGEN"
        echo "======================================================================"
        echo "$TXT_RESUMEN"
        echo "$TXT_CODIGOS"
        echo
        echo "TOP 5 IPs"
        echo "${TXT_TOP_IPS:-$sin}"
        echo
        echo "TOP 5 RUTAS"
        echo "${TXT_TOP_RUTAS:-$sin}"
        echo
        echo "----------------------------------------------------------------------"
        echo "ERRORES (BRE)   4xx: $TOTAL_4XX   5xx: $TOTAL_5XX"
        echo "  Últimos 10 errores:"
        tail -n 10 "$ERRORES" | awk -F'"' '{ split($1,a," "); split($3,e," "); printf "   %s %s %-15s %s %s\n", a[4], a[5], a[1], e[1], $2 }' | tr -d '[]'
        echo
        echo "PATRONES SOSPECHOSOS (ERE)"
        echo " * Posible fuerza bruta: >= ${UMBRAL_401_LOGIN} respuestas 401 en /login (IP  intentos)"
        if [[ -n "$FUERZA_BRUTA" ]]; then echo "$FUERZA_BRUTA" | sed 's/^/    /'; else echo "$sin"; fi
        echo " * Accesos a /admin (IP  código  petición) - primeros 15"
        if [[ -n "$ADMIN" ]]; then echo "$ADMIN" | head -n 15 | sed 's/^/    /'; else echo "$sin"; fi
        echo " * IPs fuera de la red corporativa (ERE: $RED_CORPORATIVA_ERE)"
        if [[ -n "$EXTERNAS" ]]; then echo "$EXTERNAS" | sed 's/^/    /'; else echo "$sin"; fi
        echo " * Firmas de ataque (traversal, .env, wp-login, inyección...)"
        if [[ -n "$ATAQUES" ]]; then echo "$ATAQUES" | head -n 15 | sed 's/^/    /'; else echo "$sin"; fi
        echo "======================================================================"
    } > "$REPORTE"
    registrar info "Reporte exportado a $REPORTE"
}

# ----------------------------------------------------------------------------
main() {
    local opt
    ARCHIVO_LOCAL=""
    while getopts ":f:h" opt; do
        case "$opt" in
            f) ARCHIVO_LOCAL="$OPTARG" ;;
            h) uso; exit 0 ;;
            :) echo "La opción -$OPTARG requiere un valor" >&2; exit 1 ;;
            *) echo "Opción inválida: -$OPTARG" >&2; uso; exit 1 ;;
        esac
    done

    registrar info "Inicio del análisis de logs"
    obtener_log
    if [[ ! -s "$LOG_ORIGEN" ]]; then
        registrar warning "El access.log está vacío: no hay nada que analizar"
        exit 0
    fi
    normalizar_timestamps
    filtrar_errores_bre
    detectar_patrones_ere
    estadisticas_awk
    generar_reporte
    cat "$REPORTE"
    registrar info "Fin del análisis de logs"
}

main "$@"
