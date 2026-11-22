#!/usr/bin/env bash
# =============================================================================
# auditoria_seguridad.sh - Auditoría de usuarios y permisos
#
#  - Audita el usuario recibido como parámetro, o TODOS si no se pasa ninguno
#  - Valida la existencia del usuario con id y getent
#  - Clasifica con case según el UID: root (0), sistema (1-999, 65534), regular
#  - Detecta anomalías: home inexistente, shell no estándar, UID duplicado,
#    grupos secundarios vacíos (usuario regular sin grupos secundarios) y
#    cuentas con UID 0 distintas de root
#  - Detecta archivos/directorios con permisos 777 en /home y en el volumen
#    de archivos (volumen_archivos, revisado a través del Bastion por SSH)
#  - Genera un reporte estructurado con awk y lo exporta a CSV
#
# Uso:  ./auditoria_seguridad.sh [-h] [usuario]
# Salida: 0 = auditoría completada (con o sin hallazgos)
#         1 = error (p. ej. el usuario no existe)
# =============================================================================
set -euo pipefail
set -o errtrace
export LC_ALL=C

readonly SCRIPT_NOMBRE="auditoria_seguridad"
readonly ETIQUETA="auditoria_seguridad"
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
: "${BASTION_DIR_ARCHIVOS:=/config/archivos}"
: "${DIR_HOME_AUDITAR:=/home}"
mkdir -p "$DIR_LOGS" "$DIR_REPORTES"
readonly LOG_LOCAL="$DIR_LOGS/${SCRIPT_NOMBRE}.log"
MARCA="$(date '+%F_%H%M%S')"
readonly MARCA
readonly CSV_USUARIOS="$DIR_REPORTES/auditoria_usuarios_${MARCA}.csv"
readonly CSV_777="$DIR_REPORTES/auditoria_permisos777_${MARCA}.csv"
readonly TXT_REPORTE="$DIR_REPORTES/auditoria_seguridad_${MARCA}.txt"

registrar() {
    local nivel="$1"; shift
    local mensaje="$*"
    local fecha; fecha="$(date '+%F %T')"
    logger -t "$ETIQUETA" -p "auth.${nivel}" -- "$mensaje" 2>/dev/null || true
    printf '%s | %s | %s: %s\n' "$fecha" "$SCRIPT_NOMBRE" "${nivel^^}" "$mensaje" >> "$LOG_LOCAL"
    printf '%s | %s | %s\n' "$fecha" "$SCRIPT_NOMBRE" "$mensaje" >> "$AUDITORIA"
}

manejar_error() {
    local codigo=$?
    local linea="$1" comando="$2"
    registrar err "ERROR código=$codigo línea=$linea comando='$comando'"
    echo "auditoria_seguridad.sh: error en la línea $linea (ver $LOG_LOCAL)" >&2
    exit 1
}
trap 'manejar_error "$LINENO" "$BASH_COMMAND"' ERR

DIR_TMP="$(mktemp -d)"
trap 'rm -rf "$DIR_TMP"' EXIT

uso() { awk 'NR > 1 && /^#/ { if ($0 !~ /^# =+$/) { sub(/^# ?/, ""); print }; next } NR > 1 { exit }' "$0"; }

# ----------------------------------------------------------------------------
validar_usuario() {
    local u="$1"
    if id "$u" >/dev/null 2>&1 && getent passwd "$u" >/dev/null; then
        registrar info "Usuario '$u' validado con id y getent"
        return 0
    fi
    registrar err "El usuario '$u' no existe (id/getent sin resultado)"
    return 1
}

clasificar_uid() {
    case "$1" in
        0)                                              echo "root" ;;
        [1-9]|[1-9][0-9]|[1-9][0-9][0-9]|65534)         echo "sistema" ;;
        *)                                              echo "regular" ;;
    esac
}

preparar_referencias() {
    # Shells estándar: /etc/shells + shells de "no login"
    SHELLS_VALIDOS="$(grep -v '^[[:space:]]*#' /etc/shells 2>/dev/null || true)"
    SHELLS_VALIDOS+=$'\n/usr/sbin/nologin\n/sbin/nologin\n/bin/false\n/usr/bin/false\n/bin/sync\n/sbin/shutdown\n/sbin/halt'
    # UIDs que aparecen más de una vez en la base de usuarios
    UIDS_DUPLICADOS=" $(getent passwd | awk -F: '{ c[$3]++ } END { for (u in c) if (c[u] > 1) printf "%s ", u }')"
    registrar info "Referencias preparadas (UIDs duplicados:${UIDS_DUPLICADOS:- ninguno})"
}

# Escribe una línea "campo|campo|..." por usuario en $DIR_TMP/usuarios.raw
auditar_usuario() {
    local u="$1"
    local nombre _x uid gid _gecos home shell
    IFS=: read -r nombre _x uid gid _gecos home shell < <(getent passwd "$u")
    local tipo; tipo="$(clasificar_uid "$uid")"
    local grupo_primario; grupo_primario="$(id -gn "$u" 2>/dev/null || echo "$gid")"
    local secundarios; secundarios="$(id -Gn "$u" 2>/dev/null | tr ' ' '\n' | grep -vx "$grupo_primario" | paste -sd' ' - || true)"
    local anomalias=()

    [[ -d "$home" ]] || anomalias+=("home_inexistente")
    grep -qxF -- "$shell" <<< "$SHELLS_VALIDOS" || anomalias+=("shell_no_estandar")
    [[ "$UIDS_DUPLICADOS" == *" $uid "* ]] && anomalias+=("uid_duplicado")
    if [[ "$tipo" == "regular" && -z "$secundarios" ]]; then anomalias+=("grupos_secundarios_vacios"); fi
    if [[ "$uid" == "0" && "$nombre" != "root" ]]; then anomalias+=("uid0_no_root"); fi

    local lista_anom; lista_anom="$(IFS=';'; echo "${anomalias[*]:-}")"
    printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$nombre" "$uid" "$gid" "$tipo" "$home" "$shell" \
        "${secundarios:-}" "${lista_anom:-ninguna}" >> "$DIR_TMP/usuarios.raw"
    if (( ${#anomalias[@]} > 0 )) && [[ "$tipo" != "sistema" ]]; then
        registrar warning "Usuario $nombre (uid $uid, $tipo): ${lista_anom}"
    fi
}

buscar_777() {
    : > "$DIR_TMP/777.raw"
    # /home local (los errores de permiso se ignoran; ! -type l: los enlaces siempre son 777)
    if [[ -d "$DIR_HOME_AUDITAR" ]]; then
        { find "$DIR_HOME_AUDITAR" -xdev -perm -0777 ! -type l -printf 'host|%p|%M|%u\n' 2>/dev/null || true; } \
            >> "$DIR_TMP/777.raw"
    fi
    # volumen_archivos visto desde el Bastion
    if [[ -f "$CLAVE_SSH" ]] && ssh -i "$CLAVE_SSH" -p "$BASTION_PUERTO" -o BatchMode=yes -o ConnectTimeout=5 \
            -o UserKnownHostsFile="$KNOWN_HOSTS_NOC" -o StrictHostKeyChecking=accept-new \
            "${BASTION_USUARIO}@${BASTION_HOST}" \
            "find '$BASTION_DIR_ARCHIVOS' -perm -0777 ! -type l -exec stat -c 'volumen_archivos|%n|%A|%U' {} + 2>/dev/null; true" \
            >> "$DIR_TMP/777.raw"; then
        registrar info "Volumen de archivos revisado vía Bastion ($BASTION_DIR_ARCHIVOS)"
        VOLUMEN_REVISADO="sí"
    else
        registrar warning "No se pudo revisar el volumen de archivos (¿Bastion caído o sin clave SSH?)"
        VOLUMEN_REVISADO="no (Bastion inaccesible)"
    fi
    local n; n="$(wc -l < "$DIR_TMP/777.raw")"
    if (( n > 0 )); then
        registrar warning "Se encontraron $n elementos con permisos 777"
    else
        registrar info "Sin elementos con permisos 777"
    fi
}

# awk: CSV de usuarios, CSV de permisos y resumen legible
generar_reportes() {
    awk -F'|' 'BEGIN { OFS = ","; print "usuario,uid,gid,tipo,home,shell,grupos_secundarios,anomalias" }
               { for (i = 1; i <= NF; i++) { gsub(/"/, "\"\"", $i); $i = "\"" $i "\"" }; print }' \
        "$DIR_TMP/usuarios.raw" > "$CSV_USUARIOS"
    awk -F'|' 'BEGIN { OFS = ","; print "ubicacion,ruta,permisos,propietario" }
               { for (i = 1; i <= NF; i++) { gsub(/"/, "\"\"", $i); $i = "\"" $i "\"" }; print }' \
        "$DIR_TMP/777.raw" > "$CSV_777"

    {
        echo "======================================================================"
        echo " AUDITORÍA DE SEGURIDAD - $(hostname) - $(date '+%F %T')"
        echo " Alcance: ${OBJETIVO}   |   Volumen de archivos revisado: ${VOLUMEN_REVISADO}"
        echo "======================================================================"
        awk -F'|' '
            { tipos[$4]++; total++
              if ($8 != "ninguna") {
                  con++; n = split($8, a, ";")
                  for (i = 1; i <= n; i++) anom[a[i]]++
                  if ($4 != "sistema") detalle = detalle sprintf("  %-18s %-6s %-8s %s\n", $1, $2, $4, $8)
              }
            }
            END {
                printf "USUARIOS AUDITADOS: %d  (root: %d, sistema: %d, regular: %d)\n", total, tipos["root"], tipos["sistema"], tipos["regular"]
                printf "Usuarios con alguna anomalía: %d\n\n", con
                printf "ANOMALÍAS POR TIPO\n"
                for (k in anom) printf "  %-28s %d\n", k, anom[k]
                printf "\nDETALLE (root y regulares con anomalías)\n"
                printf "  %-18s %-6s %-8s %s\n", "USUARIO", "UID", "TIPO", "ANOMALÍAS"
                printf "%s", (detalle == "" ? "  (ninguno)\n" : detalle)
            }' "$DIR_TMP/usuarios.raw"
        echo
        echo "ARCHIVOS / DIRECTORIOS CON PERMISOS 777"
        if [[ -s "$DIR_TMP/777.raw" ]]; then
            awk -F'|' '{ printf "  [%s] %s %s (%s)\n", $1, $3, $2, $4 }' "$DIR_TMP/777.raw"
        else
            echo "  (ninguno)"
        fi
        echo
        echo "CSV usuarios : $CSV_USUARIOS"
        echo "CSV permisos : $CSV_777"
        echo "======================================================================"
    } > "$TXT_REPORTE"
    registrar info "Reportes exportados: $CSV_USUARIOS, $CSV_777, $TXT_REPORTE"
}

# ----------------------------------------------------------------------------
main() {
    case "${1:-}" in
        -h|--help) uso; exit 0 ;;
        -*)        echo "Opción inválida: $1" >&2; uso; exit 1 ;;
    esac

    local usuarios=()
    if [[ -n "${1:-}" ]]; then
        validar_usuario "$1" || exit 1
        usuarios=("$1")
        OBJETIVO="usuario '$1'"
    else
        mapfile -t usuarios < <(getent passwd | cut -d: -f1)
        OBJETIVO="todos los usuarios (${#usuarios[@]})"
    fi
    registrar notice "Inicio de la auditoría de seguridad: $OBJETIVO"

    preparar_referencias
    : > "$DIR_TMP/usuarios.raw"
    local u
    for u in "${usuarios[@]}"; do
        auditar_usuario "$u"
    done
    buscar_777
    generar_reportes
    cat "$TXT_REPORTE"
    registrar notice "Fin de la auditoría de seguridad: $OBJETIVO"
}

main "$@"
