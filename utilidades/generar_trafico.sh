#!/usr/bin/env bash
# =============================================================================
# generar_trafico.sh - Genera tráfico de PRUEBA contra el portal web
# Simula usuarios internos y externos (cabecera X-Forwarded-For), errores 404,
# intentos fallidos en /login, accesos a /admin y firmas de ataque, para que
# analisis_logs.sh tenga datos realistas que reportar.
#
# Uso: ./utilidades/generar_trafico.sh [n_peticiones_normales]   (def. 150)
# =============================================================================
set -euo pipefail

DIR_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/noc.conf
[[ -f "$DIR_SCRIPTS/config/noc.conf" ]] && source "$DIR_SCRIPTS/config/noc.conf"
: "${WEB_PUERTO:=8080}"
URL="http://localhost:${WEB_PUERTO}"
N="${1:-150}"

pedir() {  # pedir IP MÉTODO RUTA
    curl -s --path-as-is -o /dev/null -X "$2" -H "X-Forwarded-For: $1" -A "Mozilla/5.0 (NOC-prueba)" "${URL}$3" || true
}

internas=(10.10.1.15 10.10.1.22 10.10.2.40 192.168.1.10 192.168.1.33)
externas=(201.141.22.7 187.190.5.66 45.33.32.156 89.248.165.12)
rutas=(/ /index.html /api/estado /api/clientes /login /favicon.ico /docs/manual.pdf /inexistente)

echo "Generando $N peticiones normales..."
for ((i = 0; i < N; i++)); do
    if (( RANDOM % 5 == 0 )); then ip=${externas[RANDOM % ${#externas[@]}]}; else ip=${internas[RANDOM % ${#internas[@]}]}; fi
    pedir "$ip" GET "${rutas[RANDOM % ${#rutas[@]}]}"
done

echo "Simulando fuerza bruta contra /login (2 IPs)..."
for _ in $(seq 1 12); do pedir 45.33.32.156 POST /login; done
for _ in $(seq 1 7);  do pedir 89.248.165.12 POST /login; done
for _ in $(seq 1 2);  do pedir 10.10.1.15 POST /login; done   # usuario interno que se equivocó

echo "Simulando accesos a /admin y firmas de ataque..."
for r in /admin /admin/usuarios /admin/config?debug=1; do pedir 187.190.5.66 GET "$r"; done
pedir 10.10.2.40 GET /admin
for r in "/../../etc/passwd" "/.env" "/wp-login.php" "/.git/config" "/phpmyadmin/"; do
    pedir 89.248.165.12 GET "$r"
done
echo "Listo. Revisa el log con: ./analisis_logs.sh"
