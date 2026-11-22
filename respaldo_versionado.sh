#!/usr/bin/env bash
# =============================================================================
# respaldo_versionado.sh - Respaldo versionado (Git) de logs y configuraciones
#
#  1. Se conecta al Bastion Host con clave SSH (sin contraseña)
#  2. En el Bastion crea una instantánea de logs y configuraciones y calcula
#     su sha256sum (así el log que sigue creciendo no rompe la verificación)
#  3. Copia la instantánea al host local con scp
#  4. Verifica integridad con sha256sum -c y muestra cambios con diff
#  5. Guarda el respaldo en un repositorio Git (configuración LOCAL, no global)
#     y registra cada respaldo como un commit con fecha y hora (+ etiqueta)
#  6. Genera un archivo de auditoría con los pasos ejecutados
#
# Uso:  ./respaldo_versionado.sh [-h]
# Salida: 0 = respaldo correcto y verificado, 1 = error
# =============================================================================
set -euo pipefail
set -o errtrace
export LC_ALL=C

readonly SCRIPT_NOMBRE="respaldo_versionado"
readonly ETIQUETA="respaldo"
DIR_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly DIR_SCRIPTS
# shellcheck source=config/noc.conf
[[ -f "$DIR_SCRIPTS/config/noc.conf" ]] && source "$DIR_SCRIPTS/config/noc.conf"
: "${DIR_PROYECTO:=$HOME/proyecto_final}"
: "${AUDITORIA:=$DIR_PROYECTO/auditoria.log}"
: "${DIR_LOGS:=$DIR_PROYECTO/logs}"
: "${DIR_REPORTES:=$DIR_PROYECTO/reportes}"
: "${DIR_RESPALDOS:=$DIR_PROYECTO/respaldos}"
: "${BASTION_HOST:=localhost}" "${BASTION_PUERTO:=2222}" "${BASTION_USUARIO:=noc}"
: "${CLAVE_SSH:=$HOME/.ssh/noc_bastion}" "${KNOWN_HOSTS_NOC:=$DIR_PROYECTO/.known_hosts}"
: "${BASTION_DIR_WEB:=/config/web}"
mkdir -p "$DIR_LOGS" "$DIR_REPORTES" "$DIR_RESPALDOS"
readonly LOG_LOCAL="$DIR_LOGS/${SCRIPT_NOMBRE}.log"
MARCA="$(date '+%F_%H%M%S')"
readonly MARCA
readonly ARCHIVO_AUDITORIA_RESPALDO="$DIR_REPORTES/auditoria_respaldo_${MARCA}.txt"
readonly SNAP_REMOTO="/tmp/noc_respaldo_${MARCA}"

registrar() {
    local nivel="$1"; shift
    local mensaje="$*"
    local fecha; fecha="$(date '+%F %T')"
    logger -t "$ETIQUETA" -p "user.${nivel}" -- "$mensaje" 2>/dev/null || true
    printf '%s | %s | %s: %s\n' "$fecha" "$SCRIPT_NOMBRE" "${nivel^^}" "$mensaje" >> "$LOG_LOCAL"
    printf '%s | %s | %s\n' "$fecha" "$SCRIPT_NOMBRE" "$mensaje" >> "$AUDITORIA"
}

# paso N DESCRIPCIÓN -> además de registrar, lo anota en el archivo de auditoría del respaldo
NUM_PASO=0
paso() {
    NUM_PASO=$((NUM_PASO + 1))
    registrar info "Paso ${NUM_PASO}: $*"
    printf '[%s] Paso %02d: %s\n' "$(date '+%F %T')" "$NUM_PASO" "$*" >> "$ARCHIVO_AUDITORIA_RESPALDO"
    printf '  [%02d] %s\n' "$NUM_PASO" "$*"
}

manejar_error() {
    local codigo=$?
    local linea="$1" comando="$2"
    registrar err "ERROR código=$codigo línea=$linea comando='$comando'"
    printf '[%s] FALLO: código=%s línea=%s comando=%s\n' "$(date '+%F %T')" "$codigo" "$linea" "$comando" \
        >> "$ARCHIVO_AUDITORIA_RESPALDO"
    echo "respaldo_versionado.sh: error en la línea $linea (ver $ARCHIVO_AUDITORIA_RESPALDO)" >&2
    exit 1
}
trap 'manejar_error "$LINENO" "$BASH_COMMAND"' ERR

DIR_TMP="$(mktemp -d)"
limpiar() {
    rm -rf "$DIR_TMP"
    # borra la instantánea remota aunque el script falle (mejor esfuerzo)
    ssh "${SSH_OPTS[@]}" -p "$BASTION_PUERTO" "$DESTINO" "rm -rf '$SNAP_REMOTO'" >/dev/null 2>&1 || true
}
trap limpiar EXIT

uso() { awk 'NR > 1 && /^#/ { if ($0 !~ /^# =+$/) { sub(/^# ?/, ""); print }; next } NR > 1 { exit }' "$0"; }

SSH_OPTS=(-i "$CLAVE_SSH" -o BatchMode=yes -o ConnectTimeout=10
          -o UserKnownHostsFile="$KNOWN_HOSTS_NOC" -o StrictHostKeyChecking=accept-new)
readonly DESTINO="${BASTION_USUARIO}@${BASTION_HOST}"

# ----------------------------------------------------------------------------
verificar_conexion() {
    [[ -f "$CLAVE_SSH" ]] || { registrar err "No existe la clave $CLAVE_SSH (ejecuta desplegar_entorno.sh)"; exit 1; }
    ssh "${SSH_OPTS[@]}" -p "$BASTION_PUERTO" "$DESTINO" true
    paso "Conexión al Bastion ${DESTINO}:${BASTION_PUERTO} con clave SSH verificada"
}

crear_instantanea_remota() {
    # Se copia a /tmp del Bastion y se calcula el sha256 de la COPIA congelada
    ssh "${SSH_OPTS[@]}" -p "$BASTION_PUERTO" "$DESTINO" "
        set -e
        mkdir -p '$SNAP_REMOTO/web' '$SNAP_REMOTO/bastion'
        cp -r '$BASTION_DIR_WEB/logs' '$BASTION_DIR_WEB/conf' '$SNAP_REMOTO/web/'
        if [ -f /config/sshd/sshd_config ]; then cp /config/sshd/sshd_config '$SNAP_REMOTO/bastion/'; fi
        cd '$SNAP_REMOTO' && find . -type f -exec sha256sum {} + | sort -k2
    " > "$DIR_TMP/SHA256SUMS.remoto"
    paso "Instantánea creada en el Bastion ($SNAP_REMOTO) con $(wc -l < "$DIR_TMP/SHA256SUMS.remoto") archivos y sus sha256"
}

copiar_con_scp() {
    scp -q -r -p "${SSH_OPTS[@]}" -P "$BASTION_PUERTO" "${DESTINO}:${SNAP_REMOTO}" "$DIR_TMP/snap"
    paso "Archivos copiados al host local con scp ($(du -sh "$DIR_TMP/snap" | cut -f1))"
}

verificar_integridad_transferencia() {
    ( cd "$DIR_TMP/snap" && sha256sum --quiet -c "$DIR_TMP/SHA256SUMS.remoto" )
    paso "Integridad de la transferencia verificada: sha256 local == sha256 remoto"
}

inicializar_repositorio() {
    if [[ -d "$DIR_RESPALDOS/.git" ]]; then
        paso "Repositorio Git existente en $DIR_RESPALDOS"
    else
        git -C "$DIR_RESPALDOS" init -q
        paso "Repositorio Git inicializado en $DIR_RESPALDOS"
    fi
    # Configuración LOCAL del repositorio (no toca ~/.gitconfig)
    git -C "$DIR_RESPALDOS" config --local user.name  "NOC Respaldo Automático"
    git -C "$DIR_RESPALDOS" config --local user.email "respaldo@noc.local"
    git -C "$DIR_RESPALDOS" config --local commit.gpgsign false
}

actualizar_respaldo() {
    # diff -rq: qué cambió respecto al último respaldo (código 1 = hay diferencias)
    local cambios=""
    if [[ -d "$DIR_RESPALDOS/web" ]]; then
        cambios="$(diff -rq "$DIR_RESPALDOS/web" "$DIR_TMP/snap/web" || [[ $? -eq 1 ]])"
    fi
    if [[ -n "$cambios" ]]; then
        paso "diff -rq: $(printf '%s\n' "$cambios" | wc -l) archivo(s) cambiaron desde el respaldo anterior"
        printf '%s\n' "$cambios" | sed 's/^/      /' >> "$ARCHIVO_AUDITORIA_RESPALDO"
    else
        paso "diff -rq: sin cambios respecto al respaldo anterior (o primer respaldo)"
    fi

    rm -rf "$DIR_RESPALDOS/web" "$DIR_RESPALDOS/bastion"
    cp -rp "$DIR_TMP/snap/web" "$DIR_TMP/snap/bastion" "$DIR_RESPALDOS/"
    cp "$DIR_TMP/SHA256SUMS.remoto" "$DIR_RESPALDOS/SHA256SUMS"
    ( cd "$DIR_RESPALDOS" && sha256sum --quiet -c SHA256SUMS )
    paso "Respaldo actualizado en el repositorio y verificado de nuevo con sha256sum -c"
}

registrar_commit() {
    local fecha; fecha="$(date '+%F %T')"
    local etiqueta="respaldo-${MARCA//[-_]/}"
    git -C "$DIR_RESPALDOS" add -A
    local estadisticas; estadisticas="$(git -C "$DIR_RESPALDOS" diff --cached --stat | tail -n 1)"
    git -C "$DIR_RESPALDOS" commit -q --allow-empty \
        -m "Respaldo ${fecha}" \
        -m "Origen: ${DESTINO}:${BASTION_PUERTO}
Archivos: $(wc -l < "$DIR_RESPALDOS/SHA256SUMS")
Cambios: ${estadisticas:-sin cambios}
Integridad: sha256sum verificado"
    git -C "$DIR_RESPALDOS" tag "$etiqueta"
    local hash; hash="$(git -C "$DIR_RESPALDOS" rev-parse --short HEAD)"
    paso "Commit $hash registrado ('Respaldo ${fecha}') con etiqueta $etiqueta"
}

# ----------------------------------------------------------------------------
main() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then uso; exit 0; fi
    {
        echo "AUDITORÍA DE RESPALDO - $(date '+%F %T') - host $(hostname) - usuario $(id -un)"
        echo "----------------------------------------------------------------------"
    } > "$ARCHIVO_AUDITORIA_RESPALDO"

    registrar info "Inicio del respaldo versionado"
    echo "Respaldo versionado $MARCA"
    verificar_conexion
    crear_instantanea_remota
    copiar_con_scp
    verificar_integridad_transferencia
    inicializar_repositorio
    actualizar_respaldo
    registrar_commit
    paso "Respaldo finalizado correctamente"

    echo
    echo "Últimos respaldos:"
    git -C "$DIR_RESPALDOS" log --oneline --decorate -n 5 | sed 's/^/  /'
    echo "Auditoría del respaldo: $ARCHIVO_AUDITORIA_RESPALDO"
    registrar info "Fin del respaldo versionado"
}

main "$@"
