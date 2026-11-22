# Guion sugerido para el video demostrativo (5–8 min)

Consejo: antes de grabar, ejecuten `./utilidades/limpiar_entorno.sh --todo` y
`rm -rf ~/proyecto_final/{logs,reportes,respaldos,*.log}` para mostrar todo desde cero.
Usen una terminal con letra grande (≥ 16 pt).

| Min. | Quién | Qué mostrar | Comandos |
|---|---|---|---|
| 0:00–0:40 | Integrante 1 | Presentación, problema de la empresa y arquitectura (diagrama del README) | — |
| 0:40–1:50 | Integrante 1 | Despliegue desde cero y luego idempotencia | `./desplegar_entorno.sh` · `./desplegar_entorno.sh` · `docker ps` |
| 1:50–2:20 | Integrante 1 | Acceso al Bastion sin contraseña y volúmenes compartidos | `ssh -i ~/.ssh/noc_bastion -p 2222 noc@localhost` → `ls ~/web/logs ~/archivos` |
| 2:20–3:00 | Integrante 2 | Monitoreo normal y con alertas forzadas | `./monitoreo.sh` · `./monitoreo.sh -d 1 -m 1 -c 0` · `cat alertas.log` · `column -s, -t reportes/monitoreo.csv` |
| 3:00–4:10 | Integrante 2 | Tráfico de prueba y análisis de logs: explicar sed, BRE, ERE y awk en el código | `./utilidades/generar_trafico.sh` · `./analisis_logs.sh` |
| 4:10–5:10 | Integrante 1 | Respaldo dos veces, historial Git e integridad | `./respaldo_versionado.sh` (×2) · `git -C respaldos log --oneline --decorate` · `cat reportes/auditoria_respaldo_*.txt` |
| 5:10–6:00 | Integrante 2 | Auditoría global y de un usuario; archivo 777 detectado en el volumen | `./auditoria_seguridad.sh` · `./auditoria_seguridad.sh $USER` · `./auditoria_seguridad.sh nadie; echo $?` |
| 6:00–7:00 | Integrante 1 | Orquestador: ayuda, `-t`, fallo controlado y cron | `./orquestador.sh -h` · `./orquestador.sh -t` · `chmod -x monitoreo.sh; ./orquestador.sh -m; echo $?` · `./orquestador.sh -c` |
| 7:00–7:40 | Integrante 2 | Logging centralizado | `tail auditoria.log` · `cat operaciones.log` · `journalctl -t monitoreo --since today` |
| 7:40–8:00 | Ambos | Cierre y repositorio Git del proyecto | `git log --oneline` |
