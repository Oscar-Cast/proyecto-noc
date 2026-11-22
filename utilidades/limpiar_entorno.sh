#!/usr/bin/env bash
# =============================================================================
# limpiar_entorno.sh - Elimina los contenedores del NOC (y opcionalmente red y
# volúmenes) para probar el despliegue desde cero.
#
# Uso: ./utilidades/limpiar_entorno.sh [--todo]
#   --todo  borra también la red red-segura y los volúmenes (¡se pierden datos!)
# =============================================================================
set -euo pipefail

if command -v docker >/dev/null && docker info >/dev/null 2>&1; then RT=docker
elif command -v podman >/dev/null; then RT=podman
else echo "No hay Docker ni Podman" >&2; exit 1; fi

for c in servidor-ssh servidor-web servidor-archivos; do
    $RT rm -f "$c" >/dev/null 2>&1 && echo "Contenedor $c eliminado" || true
done

if [[ "${1:-}" == "--todo" ]]; then
    for v in volumen_web volumen_archivos; do
        $RT volume rm "$v" >/dev/null 2>&1 && echo "Volumen $v eliminado" || true
    done
    $RT network rm red-segura >/dev/null 2>&1 && echo "Red red-segura eliminada" || true
fi
logger -t despliegue_noc "Entorno NOC limpiado (${1:-solo contenedores})" 2>/dev/null || true
