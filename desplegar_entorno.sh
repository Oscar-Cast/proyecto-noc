#!/usr/bin/env bash
# =============================================================================
# desplegar_entorno.sh - Despliegue del entorno del NOC con contenedores
#
# Crea (solo si no existen) la red "red-segura", los volúmenes "volumen_web" y
# "volumen_archivos" y los 3 contenedores:
#     servidor-ssh       linuxserver/openssh-server   2222 -> 2222  (Bastion)
#     servidor-web       nginx:alpine                 8080 -> 80    (Portal)
#     servidor-archivos  alpine + openssh-server      2223 -> 22    (Archivos)
# Después genera un par de claves SSH y copia la pública al Bastion con
# ssh-copy-id, de modo que el resto de scripts se autentican SIN contraseña.
#
# Es idempotente: se puede ejecutar N veces; lo que existe no se duplica y los
# contenedores detenidos se inician con "docker start".
#
# Uso:    ./desplegar_entorno.sh [-h]
# Salida: 0 = entorno operativo, 1 = error
# =============================================================================
set -euo pipefail
set -o errtrace            # el trap ERR también se hereda dentro de funciones
export LC_ALL=C            # salida de comandos predecible (punto decimal, inglés)

# ----------------------------------------------------------------------------
# Configuración y logging común
# ----------------------------------------------------------------------------
readonly SCRIPT_NOMBRE="desplegar_entorno"
readonly ETIQUETA="despliegue_noc"
DIR_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly DIR_SCRIPTS
# shellcheck source=config/noc.conf
[[ -f "$DIR_SCRIPTS/config/noc.conf" ]] && source "$DIR_SCRIPTS/config/noc.conf"
: "${DIR_PROYECTO:=$HOME/proyecto_final}"
: "${AUDITORIA:=$DIR_PROYECTO/auditoria.log}"
: "${DIR_LOGS:=$DIR_PROYECTO/logs}"
mkdir -p "$DIR_PROYECTO" "$DIR_LOGS"
readonly LOG_LOCAL="$DIR_LOGS/${SCRIPT_NOMBRE}.log"

# registrar NIVEL MENSAJE -> syslog (logger) + log local + auditoria.log común
registrar() {
    local nivel="$1"; shift
    local mensaje="$*"
    local fecha; fecha="$(date '+%F %T')"
    logger -t "$ETIQUETA" -p "user.${nivel}" -- "$mensaje" 2>/dev/null || true
    printf '%s | %s | %s: %s\n' "$fecha" "$SCRIPT_NOMBRE" "${nivel^^}" "$mensaje" >> "$LOG_LOCAL"
    printf '%s | %s | %s\n' "$fecha" "$SCRIPT_NOMBRE" "$mensaje" >> "$AUDITORIA"
    printf '[%s] %s\n' "${nivel^^}" "$mensaje"
}

# manejar_error LINEA COMANDO -> se dispara con trap ERR
manejar_error() {
    local codigo=$?
    local linea="$1" comando="$2"
    registrar err "ERROR código=$codigo línea=$linea comando='$comando'"
    registrar err "El despliegue NO quedó operativo"
    exit 1
}
trap 'manejar_error "$LINENO" "$BASH_COMMAND"' ERR

uso() { awk 'NR > 1 && /^#/ { if ($0 !~ /^# =+$/) { sub(/^# ?/, ""); print }; next } NR > 1 { exit }' "$0"; }

# ----------------------------------------------------------------------------
# Imágenes (nombres completos para que Podman no pregunte el registro)
# ----------------------------------------------------------------------------
readonly IMG_SSH="docker.io/linuxserver/openssh-server:latest"
readonly IMG_WEB="docker.io/library/nginx:alpine"
readonly IMG_ARCHIVOS="docker.io/library/alpine:latest"
: "${ARCHIVOS_PASSWORD:=Archivos.2026}"

# ----------------------------------------------------------------------------
# Funciones
# ----------------------------------------------------------------------------

# Detecta Docker o Podman (se puede forzar con RUNTIME=podman)
detectar_runtime() {
    if [[ -n "${RUNTIME:-}" ]]; then
        command -v "$RUNTIME" >/dev/null || { registrar err "RUNTIME=$RUNTIME no está instalado"; return 1; }
    elif command -v docker >/dev/null && docker info >/dev/null 2>&1; then
        RUNTIME=docker
    elif command -v podman >/dev/null; then
        RUNTIME=podman
    elif command -v docker >/dev/null; then
        registrar err "Docker está instalado pero el demonio no responde (¿systemctl start docker? ¿usuario en grupo docker?)"
        return 1
    else
        registrar err "No se encontró Docker ni Podman"
        return 1
    fi
    readonly RUNTIME
    registrar info "Motor de contenedores detectado: $RUNTIME ($($RUNTIME --version))"
}

verificar_dependencias() {
    local faltan=()
    local cmd
    for cmd in ssh ssh-keygen ssh-copy-id ssh-keyscan curl logger; do
        command -v "$cmd" >/dev/null || faltan+=("$cmd")
    done
    if (( ${#faltan[@]} > 0 )); then
        registrar err "Faltan comandos: ${faltan[*]} (instala openssh-clients/openssh-client y curl)"
        return 1
    fi
    registrar info "Dependencias del host verificadas"
}

asegurar_red() {
    if $RUNTIME network inspect "$RED_NOC" >/dev/null 2>&1; then
        registrar info "La red $RED_NOC ya existe (sin cambios)"
    else
        $RUNTIME network create "$RED_NOC" >/dev/null
        registrar notice "Red $RED_NOC creada"
    fi
}

asegurar_volumen() {
    local vol="$1"
    if $RUNTIME volume inspect "$vol" >/dev/null 2>&1; then
        registrar info "El volumen $vol ya existe (sin cambios)"
    else
        $RUNTIME volume create "$vol" >/dev/null
        registrar notice "Volumen $vol creado"
    fi
}

# asegurar_contenedor NOMBRE ARGUMENTOS_DE_RUN...
#   - no existe         -> docker run
#   - existe y detenido -> docker start
#   - existe y corriendo-> nada
asegurar_contenedor() {
    local nombre="$1"; shift
    local estado
    if estado="$($RUNTIME container inspect -f '{{.State.Running}}' "$nombre" 2>/dev/null)"; then
        # Un Bastion con el mismo nombre pero de otra práctica (otro usuario) no
        # sirve: se avisa en lugar de reutilizarlo en silencio
        if [[ "$nombre" == "servidor-ssh" ]] && ! $RUNTIME container inspect \
               -f '{{range .Config.Env}}{{println .}}{{end}}' "$nombre" | grep -qx "USER_NAME=${BASTION_USUARIO}"; then
            registrar err "Ya existe un contenedor '$nombre' de otra práctica (su usuario no es '$BASTION_USUARIO')."
            registrar err "Renómbralo y vuelve a ejecutar:  $RUNTIME stop $nombre && $RUNTIME rename $nombre ${nombre}-anterior"
            return 1
        fi
        if [[ "$estado" == "true" ]]; then
            registrar info "Contenedor $nombre ya está en ejecución (sin cambios)"
        else
            $RUNTIME start "$nombre" >/dev/null
            registrar notice "Contenedor $nombre estaba detenido: iniciado con $RUNTIME start"
        fi
    else
        $RUNTIME run -d --name "$nombre" "$@" >/dev/null
        registrar notice "Contenedor $nombre creado con $RUNTIME run"
        CONTENEDOR_NUEVO=1
    fi
}

desplegar_bastion() {
    asegurar_contenedor servidor-ssh \
        --hostname servidor-ssh \
        --network "$RED_NOC" \
        -p "${BASTION_PUERTO}:2222" \
        -v "${VOL_WEB}:${BASTION_DIR_WEB}:z" \
        -v "${VOL_ARCHIVOS}:${BASTION_DIR_ARCHIVOS}:z" \
        -e PUID=1000 -e PGID=1000 \
        -e TZ="$TZ_CONTENEDORES" \
        -e USER_NAME="$BASTION_USUARIO" \
        -e PASSWORD_ACCESS=true \
        -e USER_PASSWORD="$BASTION_PASSWORD" \
        -e SUDO_ACCESS=false \
        --restart unless-stopped \
        "$IMG_SSH"
}

desplegar_web() {
    asegurar_contenedor servidor-web \
        --hostname servidor-web \
        --network "$RED_NOC" \
        -p "${WEB_PUERTO}:80" \
        -v "${VOL_WEB}:/srv/web:z" \
        -v "$DIR_SCRIPTS/config/nginx/default.conf:/etc/nginx/conf.d/default.conf:ro,Z" \
        -e TZ="$TZ_CONTENEDORES" \
        --restart unless-stopped \
        "$IMG_WEB" \
        sh -c 'mkdir -p /srv/web/logs /srv/web/conf \
               && cp /etc/nginx/nginx.conf /etc/nginx/conf.d/default.conf /srv/web/conf/ \
               && exec nginx -g "daemon off;"'
}

desplegar_archivos() {
    # Alpine + openssh-server. El comando es idempotente para que "docker start"
    # vuelva a levantar sshd sin fallar. Se siembran documentos de ejemplo
    # (uno con permisos 777 a propósito, para que la auditoría lo detecte).
    asegurar_contenedor servidor-archivos \
        --hostname servidor-archivos \
        --network "$RED_NOC" \
        -p "${ARCHIVOS_PUERTO}:22" \
        -v "${VOL_ARCHIVOS}:/srv/archivos:z" \
        -e TZ="$TZ_CONTENEDORES" \
        -e ARCHIVOS_PASSWORD="$ARCHIVOS_PASSWORD" \
        --restart unless-stopped \
        "$IMG_ARCHIVOS" \
        sh -c 'apk add --no-cache openssh-server >/dev/null \
               && ssh-keygen -A \
               && (id archivos >/dev/null 2>&1 || adduser -D -s /bin/sh archivos) \
               && echo "archivos:$ARCHIVOS_PASSWORD" | chpasswd \
               && mkdir -p /srv/archivos/clientes /srv/archivos/contratos \
               && if [ ! -f /srv/archivos/LEEME.txt ]; then \
                    echo "Repositorio de documentos de clientes" > /srv/archivos/LEEME.txt; \
                    echo "Cliente ACME - factura 001" > /srv/archivos/clientes/acme_factura_001.txt; \
                    echo "Contrato confidencial"      > /srv/archivos/contratos/contrato_2026.txt; \
                    chmod 777 /srv/archivos/contratos/contrato_2026.txt; \
                  fi \
               && chown -R archivos:archivos /srv/archivos \
               && exec /usr/sbin/sshd -D -e'
}

# Espera a que un puerto SSH responda (máx. 90 s)
esperar_ssh() {
    local host="$1" puerto="$2" i
    for i in $(seq 1 45); do
        if ssh-keyscan -p "$puerto" "$host" >/dev/null 2>&1; then
            registrar info "SSH disponible en $host:$puerto (intento $i)"
            return 0
        fi
        sleep 2
    done
    registrar err "SSH no respondió en $host:$puerto tras 90 s"
    return 1
}

# Opciones SSH comunes (known_hosts dedicado del proyecto)
SSH_OPTS=()
preparar_opciones_ssh() {
    SSH_OPTS=(-i "$CLAVE_SSH" -p "$BASTION_PUERTO"
              -o UserKnownHostsFile="$KNOWN_HOSTS_NOC"
              -o StrictHostKeyChecking=accept-new
              -o ConnectTimeout=10)
}

login_con_clave_funciona() {
    ssh "${SSH_OPTS[@]}" -o BatchMode=yes -o PasswordAuthentication=no \
        "${BASTION_USUARIO}@${BASTION_HOST}" true >/dev/null 2>&1
}

configurar_claves_ssh() {
    mkdir -p "$(dirname "$CLAVE_SSH")"
    chmod 700 "$(dirname "$CLAVE_SSH")"
    if [[ -f "$CLAVE_SSH" ]]; then
        registrar info "Par de claves $CLAVE_SSH ya existe (se reutiliza)"
    else
        ssh-keygen -t ed25519 -N "" -C "noc@$(hostname)" -f "$CLAVE_SSH" >/dev/null
        registrar notice "Par de claves ed25519 generado en $CLAVE_SSH"
    fi

    # Si el Bastion se recreó, su huella cambió: se limpia la entrada antigua
    if [[ "${CONTENEDOR_NUEVO:-0}" == "1" && -f "$KNOWN_HOSTS_NOC" ]]; then
        ssh-keygen -R "[${BASTION_HOST}]:${BASTION_PUERTO}" -f "$KNOWN_HOSTS_NOC" >/dev/null 2>&1 || true
        registrar info "Huella anterior del Bastion eliminada de $KNOWN_HOSTS_NOC"
    fi

    preparar_opciones_ssh
    if login_con_clave_funciona; then
        registrar info "La autenticación por clave con el Bastion ya funciona (sin cambios)"
        return 0
    fi

    registrar info "Copiando clave pública al Bastion con ssh-copy-id"
    local copy_args=(-i "${CLAVE_SSH}.pub" -p "$BASTION_PUERTO"
                     -o UserKnownHostsFile="$KNOWN_HOSTS_NOC"
                     -o StrictHostKeyChecking=accept-new
                     "${BASTION_USUARIO}@${BASTION_HOST}")
    if command -v sshpass >/dev/null; then
        # sshd del Bastion responde antes de que su init termine de crear el
        # usuario y su contraseña: se reintenta durante ~60 s
        local intento
        for intento in $(seq 1 20); do
            if SSHPASS="$BASTION_PASSWORD" sshpass -e ssh-copy-id "${copy_args[@]}" >/dev/null 2>&1; then
                registrar info "ssh-copy-id completado (intento $intento)"
                break
            fi
            if (( intento == 20 )); then
                registrar err "ssh-copy-id falló 20 veces (¿usuario/contraseña del Bastion distintos a config/noc.conf?)"
                return 1
            fi
            sleep 3
        done
    elif [[ -t 0 ]]; then
        echo ">>> Escribe la contraseña del Bastion cuando se solicite (está en config/noc.conf: BASTION_PASSWORD)"
        ssh-copy-id "${copy_args[@]}"
    else
        registrar err "Sin terminal interactiva y sin sshpass: instala sshpass o ejecuta el script en una terminal"
        return 1
    fi

    if login_con_clave_funciona; then
        registrar notice "Clave pública instalada: acceso al Bastion SIN contraseña verificado"
    else
        registrar err "La autenticación por clave con el Bastion no funciona tras ssh-copy-id"
        return 1
    fi
}

verificar_entorno() {
    local c fallo=0
    for c in servidor-ssh servidor-web servidor-archivos; do
        if [[ "$($RUNTIME container inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" == "true" ]]; then
            registrar info "Verificación: $c en ejecución"
        else
            registrar err "Verificación: $c NO está en ejecución"; fallo=1
        fi
    done

    local codigo_http=""
    for _ in $(seq 1 15); do
        codigo_http="$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${WEB_PUERTO}/" || true)"
        [[ "$codigo_http" == "200" ]] && break
        sleep 1
    done
    if [[ "$codigo_http" == "200" ]]; then
        registrar info "Verificación: portal web responde HTTP 200 en el puerto $WEB_PUERTO"
    else
        registrar err "Verificación: portal web respondió '$codigo_http'"; fallo=1
    fi

    if ssh "${SSH_OPTS[@]}" -o BatchMode=yes "${BASTION_USUARIO}@${BASTION_HOST}" \
           "test -d ${BASTION_DIR_WEB} && test -d ${BASTION_DIR_ARCHIVOS}"; then
        registrar info "Verificación: volúmenes compartidos visibles desde el Bastion"
    else
        registrar err "Verificación: el Bastion no ve los volúmenes compartidos"; fallo=1
    fi
    return "$fallo"
}

# ----------------------------------------------------------------------------
# Principal
# ----------------------------------------------------------------------------
main() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then uso; exit 0; fi

    registrar info "===== Inicio del despliegue del entorno NOC ====="
    CONTENEDOR_NUEVO=0
    verificar_dependencias
    detectar_runtime
    asegurar_red
    asegurar_volumen "$VOL_WEB"
    asegurar_volumen "$VOL_ARCHIVOS"
    desplegar_bastion
    desplegar_web
    desplegar_archivos
    esperar_ssh "$BASTION_HOST" "$BASTION_PUERTO"
    esperar_ssh localhost "$ARCHIVOS_PUERTO"
    configurar_claves_ssh

    if verificar_entorno; then
        registrar notice "===== Entorno NOC operativo ====="
        echo
        echo "  Bastion : ssh -i $CLAVE_SSH -p $BASTION_PUERTO ${BASTION_USUARIO}@${BASTION_HOST}"
        echo "  Portal  : http://localhost:${WEB_PUERTO}/"
        echo "  Archivos: ssh -p $ARCHIVOS_PUERTO archivos@localhost"
        exit 0
    else
        registrar err "===== El entorno NO quedó operativo ====="
        exit 1
    fi
}

main "$@"
