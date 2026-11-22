#!/usr/bin/env bash
# =============================================================================
# recolectar_evidencias.sh - Ejecuta la batería de pruebas de PRUEBAS.md y
# guarda la salida de cada una en evidencias/<distro>/ para el reporte.
# Ejecutar con el entorno ya desplegado:  ./utilidades/recolectar_evidencias.sh
# =============================================================================
set -uo pipefail          # sin -e: queremos registrar también las pruebas que fallan

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. /etc/os-release
DESTINO="$RAIZ/evidencias/${ID}-${VERSION_ID:-x}"
mkdir -p "$DESTINO"
cd "$RAIZ" || exit 1
RT=docker; { command -v docker >/dev/null && docker info >/dev/null 2>&1; } || RT=podman

prueba() {   # prueba ID DESCRIPCIÓN COMANDO...
    local id="$1" desc="$2"; shift 2
    local f="$DESTINO/${id}.txt"
    {
        echo "### $id - $desc"
        echo "### $(date '+%F %T') | $PRETTY_NAME | $(uname -r)"
        echo "\$ $*"
        echo
        bash -c "$*" 2>&1
        local rc=$?
        echo
        echo "### código de salida: $rc"
    } > "$f"
    printf '%-6s %-55s -> %s\n' "$id" "$desc" "$(tail -n 1 "$f" | awk '{print $NF}')"
}

prueba P01 "Información del sistema"            "cat /etc/os-release; bash --version | head -1; $RT --version"
prueba P02 "Despliegue (1.ª ejecución)"          "./desplegar_entorno.sh"
prueba P03 "Despliegue idempotente (2.ª)"        "./desplegar_entorno.sh"
prueba P04 "Contenedor detenido -> start"        "$RT stop servidor-web && ./desplegar_entorno.sh"
prueba P05 "Recursos creados"                    "$RT ps --filter name=servidor- ; $RT network ls | grep red-segura; $RT volume ls | grep volumen_"
prueba P06 "Acceso al Bastion sin contraseña"    "ssh -i ~/.ssh/noc_bastion -p 2222 -o BatchMode=yes -o UserKnownHostsFile=\$HOME/proyecto_final/.known_hosts noc@localhost 'hostname; ls /config/web /config/archivos'"
prueba P07 "Generar tráfico de prueba"           "./utilidades/generar_trafico.sh 150"
prueba P08 "Monitoreo"                           "./monitoreo.sh"
prueba P09 "Monitoreo con alertas forzadas"      "./monitoreo.sh -d 1 -m 1 -c 0; tail -n 3 \$HOME/proyecto_final/alertas.log"
prueba P10 "Análisis de logs"                    "./analisis_logs.sh"
prueba P11 "Respaldo versionado (1)"             "./respaldo_versionado.sh"
prueba P12 "Respaldo versionado (2) + historial" "./utilidades/generar_trafico.sh 10 >/dev/null; ./respaldo_versionado.sh; git -C \$HOME/proyecto_final/respaldos log --oneline --decorate"
prueba P13 "Auditoría de todos los usuarios"     "./auditoria_seguridad.sh"
prueba P14 "Auditoría de un usuario"             "./auditoria_seguridad.sh \$(id -un)"
prueba P15 "Auditoría de usuario inexistente"    "./auditoria_seguridad.sh usuario_fantasma"
prueba P16 "Orquestador -h"                      "./orquestador.sh -h"
prueba P17 "Orquestador -t"                      "./orquestador.sh -t"
prueba P18 "Orquestador con script no ejecutable" "chmod -x monitoreo.sh; ./orquestador.sh -m; r=\$?; chmod +x monitoreo.sh; exit \$r"
prueba P19 "Orquestador opción inválida"         "./orquestador.sh -z"
prueba P20 "Syslog (journalctl)"                 "journalctl -t despliegue_noc -t monitoreo -t analisis_logs -t respaldo -t auditoria_seguridad -t orquestador_noc --since today --no-pager | tail -n 40"
prueba P21 "Bitácoras comunes"                   "tail -n 25 \$HOME/proyecto_final/auditoria.log; echo; cat \$HOME/proyecto_final/operaciones.log | tail -n 15"

cp "$HOME/proyecto_final/auditoria.log" "$DESTINO/auditoria.log" 2>/dev/null || true
echo
echo "Evidencias guardadas en $DESTINO"
