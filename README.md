# Centro de Operaciones de TI (NOC) Automatizado

Proyecto final: un conjunto de scripts en Bash que despliegan y operan el NOC de una
empresa mediana. Monitorean recursos, analizan los logs del portal web, respaldan
logs y configuraciones con control de versiones, auditan usuarios y permisos, y lo
coordinan todo desde un orquestador con logging centralizado.

| Integrantes | |
|---|---|
| Oscar Alberto Castillo Dorantes | zS24013043 |
| Fatima Pardiñas Ordoñez | zS24013050 |

---

## 1. Arquitectura

```
                         HOST (Fedora 44 / Debian 12+)
   ┌──────────────────────────────────────────────────────────────────────┐
   │  orquestador.sh ─┬─ monitoreo.sh          (CPU / memoria / disco)    │
   │                  ├─ analisis_logs.sh  ──scp──┐                       │
   │                  ├─ respaldo_versionado.sh ──┤  clave SSH ed25519    │
   │                  └─ auditoria_seguridad.sh ──┤  (sin contraseña)     │
   │                                              ▼                       │
   │   ┌─────────────────────── red-segura ────────────────────────────┐  │
   │   │  servidor-ssh (Bastion)        servidor-web       servidor-   │  │
   │   │  linuxserver/openssh-server    nginx:alpine       archivos    │  │
   │   │  :2222                         :8080→80           alpine+sshd │  │
   │   │   /config/web ◄─ volumen_web ─► /srv/web          :2223→22    │  │
   │   │   /config/archivos ◄───── volumen_archivos ─────► /srv/archivos│ │
   │   └───────────────────────────────────────────────────────────────┘  │
   │  ~/proyecto_final/auditoria.log  ← bitácora común de TODOS los scripts│
   └──────────────────────────────────────────────────────────────────────┘
```

| Componente | Imagen | Puerto | Función |
|---|---|---|---|
| servidor-ssh | `linuxserver/openssh-server` | 2222 | Bastion Host (usuario `noc`) |
| servidor-web | `nginx:alpine` | 8080 | Portal corporativo; escribe sus logs en `volumen_web` |
| servidor-archivos | `alpine` + `openssh-server` | 2223 | Documentos de clientes en `volumen_archivos` |

## 2. Estructura del repositorio

```
proyecto_final/
├── desplegar_entorno.sh      # 1. red + volúmenes + 3 contenedores + claves SSH (idempotente)
├── monitoreo.sh              # 2. CPU, memoria, disco, umbrales, TXT + CSV, alertas
├── analisis_logs.sh          # 3. scp del access.log, sed, BRE, ERE, awk
├── respaldo_versionado.sh    # 4. scp + sha256sum + diff + Git (commit y tag por respaldo)
├── auditoria_seguridad.sh    # 5. usuarios (id/getent/case), anomalías, permisos 777, CSV
├── orquestador.sh            # 6. getopts -m -l -r -a -t -h (+ -u usuario, -c cron)
├── config/
│   ├── noc.conf              # configuración común (rutas, puertos, umbrales, red corporativa)
│   └── nginx/default.conf    # configuración del portal (logs hacia volumen_web)
├── utilidades/
│   ├── generar_trafico.sh    # tráfico de prueba (404, fuerza bruta, /admin, ataques)
│   ├── limpiar_entorno.sh    # borra contenedores (y con --todo, red y volúmenes)
│   ├── recolectar_evidencias.sh # ejecuta las pruebas P01–P21 y guarda las salidas
│   └── preparar_video.sh     # deja la VM lista para grabar el video desde cero
├── datos_ejemplo/access.log  # log de ejemplo para probar el análisis sin contenedores
├── PRUEBAS.md                # reporte de pruebas (plantilla + evidencias)
└── GUION_VIDEO.md            # guion de grabación y narración del video (≈ 7:30 min)
```

Datos generados en ejecución (ignorados por Git, ver `.gitignore`):

```
~/proyecto_final/auditoria.log     # bitácora común:  fecha | script | mensaje
~/proyecto_final/operaciones.log   # inicio/fin de cada operación del orquestador
~/proyecto_final/alertas.log       # alertas de monitoreo (si no hay mailx)
~/proyecto_final/logs/             # log local de cada script + access.log copiados
~/proyecto_final/reportes/         # reportes TXT y CSV
~/proyecto_final/respaldos/        # repositorio Git de respaldos (independiente)
```

## 3. Requisitos previos

El repositorio debe quedar en `~/proyecto_final`. Todos los scripts usan esa ruta por
defecto; se puede cambiar con la variable `DIR_PROYECTO`.

**Fedora 44**

```bash
sudo dnf install -y podman openssh-clients sshpass git curl procps-ng util-linux cronie s-nail
sudo systemctl enable --now crond
# (opcional, si se prefiere Docker) sudo dnf install -y moby-engine && sudo systemctl enable --now docker
```

**Debian 12+**

```bash
sudo apt update
sudo apt install -y docker.io openssh-client sshpass git curl procps cron bsd-mailx
sudo usermod -aG docker "$USER"     # cerrar sesión y volver a entrar
```

`sshpass` es opcional. Sin él, `ssh-copy-id` pide la contraseña del Bastion una sola vez
(`BASTION_PASSWORD` en `config/noc.conf`).

## 4. Despliegue

```bash
git clone <url-del-repo> ~/proyecto_final      # o copiar la carpeta
cd ~/proyecto_final
chmod +x *.sh utilidades/*.sh
./desplegar_entorno.sh                          # se puede ejecutar todas las veces que se quiera
./utilidades/generar_trafico.sh                 # genera datos realistas en el access.log
```

`desplegar_entorno.sh`:

1. Detecta Docker o Podman (se puede forzar con `RUNTIME=podman ./desplegar_entorno.sh`).
2. Crea `red-segura`, `volumen_web` y `volumen_archivos` solo si no existen.
3. Para cada contenedor: si no existe, `docker run`; si está detenido, `docker start`;
   si ya corre, no hace nada.
4. Genera `~/.ssh/noc_bastion` (ed25519) y lo copia con `ssh-copy-id`. Si la clave ya
   funciona, no repite el paso.
5. Verifica los 3 contenedores, que el portal responda HTTP 200 y que el Bastion vea los volúmenes.
6. Cada paso queda en syslog con `logger -t despliegue_noc`. Devuelve 0 si todo quedó
   operativo y 1 si hubo error.

Acceso manual:

```bash
ssh -i ~/.ssh/noc_bastion -p 2222 noc@localhost      # Bastion, sin contraseña
curl -I http://localhost:8080/                       # Portal
ssh -p 2223 archivos@localhost                        # Servidor de archivos
```

## 5. Uso

### Orquestador (punto de entrada recomendado)

```bash
./orquestador.sh -h            # ayuda
./orquestador.sh -t            # todas las operaciones
./orquestador.sh -m -l         # monitoreo + análisis de logs
./orquestador.sh -r            # respaldo
./orquestador.sh -a            # auditoría de todos los usuarios
./orquestador.sh -a -u alumno  # auditoría de un usuario
./orquestador.sh -c            # instala las tareas en crontab (idempotente)
```

Antes de invocar cada script, el orquestador valida que exista y sea ejecutable. Registra
INICIO y FIN, con su duración, en `operaciones.log`. Devuelve 1 si alguna operación falló.

**Líneas de crontab** (las instala `-c`; también se pueden pegar con `crontab -e`):

```cron
*/15 * * * * /home/USUARIO/proyecto_final/orquestador.sh -m >/dev/null 2>&1
0 * * * *    /home/USUARIO/proyecto_final/orquestador.sh -l >/dev/null 2>&1
30 2 * * *   /home/USUARIO/proyecto_final/orquestador.sh -t >/dev/null 2>&1
```

### Scripts individuales

| Script | Ejemplos | Salidas |
|---|---|---|
| `monitoreo.sh` | `./monitoreo.sh` · `./monitoreo.sh -d 70 -m 80 -c 1.5` | `reportes/monitoreo_<fecha>.txt`, `reportes/monitoreo.csv` (acumulativo), `alertas.log` |
| `analisis_logs.sh` | `./analisis_logs.sh` · `./analisis_logs.sh -f datos_ejemplo/access.log` | `reportes/reporte_logs_AAAA-MM-DD.txt` |
| `respaldo_versionado.sh` | `./respaldo_versionado.sh` | `respaldos/` (repositorio Git), `reportes/auditoria_respaldo_<fecha>.txt` |
| `auditoria_seguridad.sh` | `./auditoria_seguridad.sh` · `./auditoria_seguridad.sh alumno` | `reportes/auditoria_usuarios_<fecha>.csv`, `reportes/auditoria_permisos777_<fecha>.csv`, `.txt` |

Los umbrales, la red corporativa (ERE), el correo de alertas y otras opciones están en
`config/noc.conf`. También se pueden pasar como variables de entorno:

```bash
CORREO_ALERTAS=noc@empresa.com ./monitoreo.sh
RED_CORPORATIVA_ERE='^10\.' ./analisis_logs.sh
```

## 6. Logging y manejo de errores (todos los scripts)

- `set -euo pipefail` y además `set -o errtrace`, para que el `trap ERR` también actúe
  dentro de las funciones.
- `trap 'manejar_error "$LINENO" "$BASH_COMMAND"' ERR`. La función `manejar_error`
  registra el código, la línea y el comando en syslog y en el log local, y termina con 1.
- `logger -t <etiqueta>` en cada paso. Etiquetas: `despliegue_noc`, `monitoreo`,
  `analisis_logs`, `respaldo`, `auditoria_seguridad`, `orquestador_noc`.
- Bitácora común `~/proyecto_final/auditoria.log` con el formato `fecha | script | mensaje`.

Consultar syslog:

```bash
journalctl -t monitoreo -t analisis_logs -t respaldo -t auditoria_seguridad -t orquestador_noc -t despliegue_noc --since today
```

## 7. Cómo se cumple cada requisito

| Requisito | Dónde / cómo |
|---|---|
| Detección Docker/Podman | `detectar_runtime()` en `desplegar_entorno.sh` |
| Idempotencia | `asegurar_red`, `asegurar_volumen`, `asegurar_contenedor` (inspect → run / start / nada) |
| Clave SSH + `ssh-copy-id` | `configurar_claves_ssh()`; los demás scripts usan `-o BatchMode=yes` (nunca contraseña) |
| CPU `top -bn1`, `ps -eo` · `free -m` · `df -h /` | `capturar_cpu`, `capturar_memoria`, `capturar_disco` |
| Umbrales configurables | `config/noc.conf` u opciones `-d -m -c` |
| TXT + CSV acumulativo | `generar_reportes()` en `monitoreo.sh` |
| `mailx` o `alertas.log` | `enviar_alertas()` |
| scp del access.log desde el Bastion | `obtener_log()` en `analisis_logs.sh` |
| sed (timestamps) | `normalizar_timestamps()`: `[22/Nov/2026:08:40:01 -0600]` → `[2026-11-22 08:40:01]` |
| BRE 4xx/5xx | `grep '" [45][0-9]\{2\} '` |
| ERE: 401 en /login, /admin, IPs externas | `detectar_patrones_ere()` (más firmas de ataque como extra) |
| awk: total, por código, top 5 IPs y rutas, bytes | `estadisticas_awk()` |
| Git con configuración local | `git config --local user.name/email` en `inicializar_repositorio()` |
| Commit con fecha y hora por respaldo | `Respaldo AAAA-MM-DD HH:MM:SS` y etiqueta `respaldo-AAAAMMDDHHMMSS` |
| Integridad `sha256sum` / `diff` | sha256 calculado en el Bastion, verificado con `sha256sum -c` (2 veces) y `diff -rq` |
| Archivo de auditoría del respaldo | `reportes/auditoria_respaldo_<fecha>.txt` |
| `id` + `getent`, `case` por UID | `validar_usuario()`, `clasificar_uid()` |
| Anomalías | home inexistente, shell no estándar, UID duplicado, grupos secundarios vacíos, UID 0 no root |
| Permisos 777 | `find /home` local y `find` del volumen de archivos a través del Bastion |
| getopts, funciones, validación `-f`/`-x` | `orquestador.sh` |

## 8. Pruebas rápidas

```bash
# Sin contenedores (solo el análisis con el log de ejemplo)
./analisis_logs.sh -f datos_ejemplo/access.log

# Forzar alertas de monitoreo
./monitoreo.sh -d 1 -m 1 -c 0 && tail alertas.log

# Idempotencia del despliegue
./desplegar_entorno.sh && ./desplegar_entorno.sh            # la 2.ª vez: "sin cambios"
docker stop servidor-web && ./desplegar_entorno.sh          # "iniciado con docker start"

# Manejo de errores del orquestador
chmod -x monitoreo.sh && ./orquestador.sh -m; echo "código: $?"; chmod +x monitoreo.sh
./auditoria_seguridad.sh usuario_que_no_existe; echo "código: $?"

# Historial de respaldos
git -C ~/proyecto_final/respaldos log --oneline --decorate
```

El procedimiento completo y las evidencias están en [PRUEBAS.md](PRUEBAS.md).

## 9. Solución de problemas

| Síntoma | Causa / solución |
|---|---|
| `Docker está instalado pero el demonio no responde` | `sudo systemctl start docker` o agregar el usuario al grupo `docker` |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | Se recreó el Bastion: `rm ~/proyecto_final/.known_hosts` y volver a desplegar |
| `Permission denied (publickey)` en los scripts | Ejecutar de nuevo `./desplegar_entorno.sh` (vuelve a copiar la clave) |
| access.log vacío | Generar tráfico: `./utilidades/generar_trafico.sh` |
| Podman en Fedora pide elegir registro | Las imágenes ya usan nombre completo (`docker.io/...`); actualizar Podman |
| Empezar de cero | `./utilidades/limpiar_entorno.sh --todo` |

> Seguridad: las contraseñas de `config/noc.conf` son de laboratorio. Solo se usan para
> instalar la clave pública; después, todo el acceso al Bastion es por clave.
