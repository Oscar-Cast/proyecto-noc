# Reporte de pruebas – NOC Automatizado

Requisito: evidencia de ejecución en **Fedora 44** y **Debian 12+**.

## Cómo generar las evidencias

En cada distribución, con el repositorio en `~/proyecto_final`:

```bash
cd ~/proyecto_final
./utilidades/recolectar_evidencias.sh
```

El script ejecuta las pruebas P01–P21 y guarda una salida por prueba en
`evidencias/<distro>-<versión>/`, por ejemplo `evidencias/fedora-44/P10.txt`, junto con una
copia de `auditoria.log`. Después, completar las tablas con los resultados y agregar
capturas de pantalla donde se indique (📷).

## Entorno de prueba

| | Fedora | Debian |
|---|---|---|
| Versión | Fedora 44 | Debian 13.7 (trixie) |
| Kernel (`uname -r`) | | 6.12.111+deb13-amd64 |
| Bash | | 5.2.37 |
| Motor de contenedores | Podman x.y / Docker x.y | Docker 26.1.5 (docker.io) |
| Ejecutado por | | |
| Fecha | | 2026-11-22 |

## Casos de prueba

Resultado: ✅ cumple · ❌ falla (describir) · ⚠️ cumple con observaciones

| ID | Prueba | Resultado esperado | Fedora 44 | Debian 13 |
|---|---|---|---|---|
| P02 | Despliegue desde cero | Crea red, 2 volúmenes y 3 contenedores; clave copiada; "Entorno NOC operativo"; código 0 | | ✅ código 0, "Entorno NOC operativo" ⚠️ ver nota 1 |
| P03 | Despliegue repetido | Todo "ya existe / sin cambios", sin duplicados; código 0 | | ✅ todo "sin cambios"; código 0 |
| P04 | Contenedor detenido | "estaba detenido: iniciado con docker start"; código 0 | | ✅ servidor-web "iniciado con docker start"; código 0 |
| P05 | Recursos | 3 contenedores `Up`, red `red-segura`, `volumen_web` y `volumen_archivos` | | ✅ 3 contenedores Up, red y 2 volúmenes |
| P06 | SSH por clave | Entra al Bastion sin pedir contraseña y lista `/config/web` y `/config/archivos` | | ✅ entra sin contraseña; lista /config/web y /config/archivos |
| P08 | Monitoreo | Reporte TXT, fila nueva en `monitoreo.csv`, estado OK; código 0 | | ✅ estado OK (mem 28.5 %, disco 60 %, carga 0.38) |
| P09 | Alertas | Estado ALERTA y 3 líneas en `alertas.log`, o correo si hay `mailx` | | ✅ estado ALERTA; 3 líneas en alertas.log |
| P10 | Análisis de logs | `reporte_logs_<fecha>.txt` con totales, códigos, top 5, bytes, BRE y ERE; detecta las 2 IPs de fuerza bruta, `/admin` e IPs externas | | ✅ 183 peticiones, 10 IPs, 79 errores 4xx; fuerza bruta 45.33.32.156 (12) y 89.248.165.12 (7) |
| P11 | Respaldo 1 | Pasos 01–09, sha256 verificado, commit "Respaldo <fecha hora>" | | ✅ pasos 01–09, commit c48c8db |
| P12 | Respaldo 2 | diff detecta el access.log modificado; `git log` muestra 2 commits con etiquetas | | ✅ commit 9012d38; 2 etiquetas respaldo-* |
| P13 | Auditoría global | CSV de usuarios y de permisos 777; detecta `contrato_2026.txt` (777) en el volumen | | ✅ 46 usuarios; 777 en contrato_2026.txt (volumen) y /home/cosa/cosa.txt |
| P14 | Auditoría de 1 usuario | Clasificación correcta (regular) | | ✅ 1 usuario, tipo regular |
| P15 | Usuario inexistente | Mensaje de error; **código 1** (esperado) | | ✅ código 1 (error registrado en el log) ⚠️ ver nota 2 |
| P16 | `-h` | Muestra la ayuda | | ✅ ayuda mostrada |
| P17 | `-t` | 4 operaciones exitosas; `operaciones.log` con INICIO/FIN; código 0 | | ✅ 4 exitosas, 0 fallidas; código 0 |
| P18 | Script sin `+x` | Detecta "no es ejecutable"; **código 1** (esperado) | | ✅ monitoreo marcado como fallida; código 1 |
| P19 | Opción inválida | "Opción inválida"; **código 1** (esperado) | | ✅ "Opción inválida: -z"; código 1 |
| P20 | Syslog | Entradas de todas las etiquetas en `journalctl` | | ✅ en las últimas 40 líneas aparecen analisis_logs, respaldo, auditoria_seguridad y orquestador_noc |
| P21 | Bitácoras | `auditoria.log` con formato `fecha \| script \| mensaje` | | ✅ auditoria.log con 321 líneas en formato `fecha \| script \| mensaje` |
| — | Cron (`./orquestador.sh -c`) | `crontab -l` muestra el bloque NOC; a los 15 min aparece una fila nueva en `monitoreo.csv` | | |

## Evidencias

### Fedora 44
📷 Captura del despliegue (P02), del reporte de logs (P10), de `git log` de respaldos (P12) y de `-t` (P17).

```
(pegar aquí extractos relevantes de evidencias/fedora-44/*.txt)
```

### Debian 13
Salidas completas en [`evidencias/debian-13/`](evidencias/debian-13/) y bitácora en
[`evidencias/debian-13/auditoria.log`](evidencias/debian-13/auditoria.log).
📷 Agregar capturas de P02, P10, P12 y P17.

```
P10 - Análisis de logs
  Total de peticiones   : 183
  IPs únicas            : 10
ERRORES (BRE)   4xx: 79   5xx: 0
 * Posible fuerza bruta: >= 5 respuestas 401 en /login (IP  intentos)
    45.33.32.156 12
    89.248.165.12 7

P12 - Respaldo versionado
  9012d38 (HEAD -> master, tag: respaldo-20261122124814) Respaldo 2026-11-22 12:48:15
  c48c8db (tag: respaldo-20261122124812) Respaldo 2026-11-22 12:48:13

P13 - Auditoría
  [host] -rwxrwxrwx /home/cosa/cosa.txt (cosa)
  [volumen_archivos] -rwxrwxrwx /config/archivos/contratos/contrato_2026.txt (noc)

P17 - Orquestador -t
 Exitosas: monitoreo analisis_logs respaldo auditoria_seguridad
 Fallidas: ninguna
```

**Notas de Debian 13**

1. La primera ejecución del despliegue falló: en la VM ya existían `servidor-ssh` y
   `servidor-web` de la práctica de la semana 8, con el usuario `alumno`, y el script los
   reutilizó. Además, `ssh-copy-id` se intentaba antes de que el Bastion terminara de
   crear su usuario. Solución: renombrar los contenedores viejos a `*-semana8` y corregir
   `desplegar_entorno.sh` (commit `04cd89d`) para que reintente `ssh-copy-id` y avise si
   encuentra un Bastion de otra práctica. Por eso P02 de esta batería ya muestra los
   recursos existentes ("sin cambios").
2. Con un usuario inexistente, el script devuelve 1 y registra el error en syslog y en
   `logs/auditoria_seguridad.log`, sin imprimir el mensaje en la terminal.

## Diferencias observadas entre distribuciones

| Aspecto | Fedora 44 | Debian 12 | Cómo lo resuelven los scripts |
|---|---|---|---|
| Motor de contenedores | Podman por defecto | Docker (`docker.io` 26.1.5) | `detectar_runtime()` usa el que esté disponible |
| SELinux | Activo (enforcing) | No | Volúmenes montados con `:z` / `:Z` |
| `awk` por defecto | gawk | mawk | Solo se usan funciones POSIX de awk |
| Cliente SSH | `openssh-clients` | `openssh-client` | — |
| Cron | `cronie` (`crond`) | `cron` | `orquestador.sh -c` usa `crontab` en ambas |
| Rango de UIDs de sistema | 1–999 | 1–999 (65534 = nobody) | `case` de `clasificar_uid()` |

## Conclusiones

_(Redactar: qué funcionó, qué problemas aparecieron y cómo se resolvieron.)_
