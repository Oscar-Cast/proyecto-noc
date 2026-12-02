#!/usr/bin/env bash
# =============================================================================
# preparar_video.sh - Deja la VM lista para grabar el video "desde cero"
#
#  - Elimina SOLO los 3 contenedores de este proyecto (servidor-ssh con usuario
#    noc, servidor-web y servidor-archivos). Los de la semana 8
#    (servidor-*-semana8), la red y los volúmenes NO se tocan.
#  - Borra los datos generados por ejecuciones anteriores: logs/, reportes/,
#    respaldos/, auditoria.log, operaciones.log, alertas.log y .known_hosts.
#  - Borra el par de claves ~/.ssh/noc_bastion para que se vea su generación.
#  - Quita las tareas del NOC del crontab (se vuelven a instalar con -c).
#
# Uso: ./utilidades/preparar_video.sh
# =============================================================================
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATOS="${DIR_PROYECTO:-$HOME/proyecto_final}"
if command -v docker >/dev/null && docker info >/dev/null 2>&1; then RT=docker
elif command -v podman >/dev/null; then RT=podman
else echo "No hay Docker ni Podman" >&2; exit 1; fi

echo "Se eliminarán los contenedores del proyecto y los datos generados en $DATOS."
read -r -p "¿Continuar? [s/N] " r
[[ "$r" =~ ^[sS]$ ]] || { echo "Cancelado."; exit 0; }

# servidor-ssh solo si es el Bastion de este proyecto (usuario noc)
if $RT container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' servidor-ssh 2>/dev/null \
       | grep -qx 'USER_NAME=noc'; then
    $RT rm -f servidor-ssh >/dev/null && echo "Contenedor servidor-ssh eliminado"
fi
for c in servidor-web servidor-archivos; do
    if $RT container inspect "$c" >/dev/null 2>&1; then
        $RT rm -f "$c" >/dev/null && echo "Contenedor $c eliminado"
    fi
done

rm -rf "$DATOS/logs" "$DATOS/reportes" "$DATOS/respaldos"
rm -f  "$DATOS/auditoria.log" "$DATOS/operaciones.log" "$DATOS/alertas.log" "$DATOS/.known_hosts"
rm -f  "$HOME/.ssh/noc_bastion" "$HOME/.ssh/noc_bastion.pub"
echo "Datos generados y claves noc_bastion eliminados"

if command -v crontab >/dev/null && crontab -l >/dev/null 2>&1; then
    crontab -l | sed '/# >>> NOC automatizado/,/# <<< NOC automatizado/d' | crontab -
    echo "Tareas del NOC quitadas del crontab"
fi

echo
echo "Listo para grabar. Contenedores que siguen existiendo:"
$RT ps -a --format '  {{.Names}}  ({{.Status}})'
echo "Siguiente paso: cd $RAIZ && clear"
