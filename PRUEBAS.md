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
| Versión | Fedora 44 | Debian 12.x |
| Kernel (`uname -r`) | | |
| Bash | | |
| Motor de contenedores | Podman x.y / Docker x.y | Docker x.y |
| Ejecutado por | | |
| Fecha | | |

## Casos de prueba

Resultado: ✅ cumple · ❌ falla (describir) · ⚠️ cumple con observaciones

| ID | Prueba | Resultado esperado | Fedora 44 | Debian 12 |
|---|---|---|---|---|
| P02 | Despliegue desde cero | Crea red, 2 volúmenes y 3 contenedores; clave copiada; "Entorno NOC operativo"; código 0 | | |
| P03 | Despliegue repetido | Todo "ya existe / sin cambios", sin duplicados; código 0 | | |
| P04 | Contenedor detenido | "estaba detenido: iniciado con docker start"; código 0 | | |
| P05 | Recursos | 3 contenedores `Up`, red `red-segura`, `volumen_web` y `volumen_archivos` | | |
| P06 | SSH por clave | Entra al Bastion sin pedir contraseña y lista `/config/web` y `/config/archivos` | | |
| P08 | Monitoreo | Reporte TXT, fila nueva en `monitoreo.csv`, estado OK; código 0 | | |
| P09 | Alertas | Estado ALERTA y 3 líneas en `alertas.log`, o correo si hay `mailx` | | |
| P10 | Análisis de logs | `reporte_logs_<fecha>.txt` con totales, códigos, top 5, bytes, BRE y ERE; detecta las 2 IPs de fuerza bruta, `/admin` e IPs externas | | |
| P11 | Respaldo 1 | Pasos 01–09, sha256 verificado, commit "Respaldo <fecha hora>" | | |
| P12 | Respaldo 2 | diff detecta el access.log modificado; `git log` muestra 2 commits con etiquetas | | |
| P13 | Auditoría global | CSV de usuarios y de permisos 777; detecta `contrato_2026.txt` (777) en el volumen | | |
| P14 | Auditoría de 1 usuario | Clasificación correcta (regular) | | |
| P15 | Usuario inexistente | Mensaje de error; **código 1** (esperado) | | |
| P16 | `-h` | Muestra la ayuda | | |
| P17 | `-t` | 4 operaciones exitosas; `operaciones.log` con INICIO/FIN; código 0 | | |
| P18 | Script sin `+x` | Detecta "no es ejecutable"; **código 1** (esperado) | | |
| P19 | Opción inválida | "Opción inválida"; **código 1** (esperado) | | |
| P20 | Syslog | Entradas de todas las etiquetas en `journalctl` | | |
| P21 | Bitácoras | `auditoria.log` con formato `fecha \| script \| mensaje` | | |
| — | Cron (`./orquestador.sh -c`) | `crontab -l` muestra el bloque NOC; a los 15 min aparece una fila nueva en `monitoreo.csv` | | |

## Evidencias

### Fedora 44
📷 Captura del despliegue (P02), del reporte de logs (P10), de `git log` de respaldos (P12) y de `-t` (P17).

```
(pegar aquí extractos relevantes de evidencias/fedora-44/*.txt)
```

### Debian 12
📷 Las mismas capturas.

```
(pegar aquí extractos relevantes de evidencias/debian-12/*.txt)
```

## Diferencias observadas entre distribuciones

| Aspecto | Fedora 44 | Debian 12 | Cómo lo resuelven los scripts |
|---|---|---|---|
| Motor de contenedores | Podman por defecto | Docker (`docker.io`) | `detectar_runtime()` usa el que esté disponible |
| SELinux | Activo (enforcing) | No | Volúmenes montados con `:z` / `:Z` |
| `awk` por defecto | gawk | mawk | Solo se usan funciones POSIX de awk |
| Cliente SSH | `openssh-clients` | `openssh-client` | — |
| Cron | `cronie` (`crond`) | `cron` | `orquestador.sh -c` usa `crontab` en ambas |
| Rango de UIDs de sistema | 1–999 | 1–999 (65534 = nobody) | `case` de `clasificar_uid()` |

## Conclusiones

_(Redactar: qué funcionó, qué problemas aparecieron y cómo se resolvieron.)_
