# Guion de grabación – Video demostrativo (≈ 7:30 min)

**Integrantes:** Oscar Alberto Castillo Dorantes (**OSCAR**) · Fatima Pardiñas Ordoñez (**FATIMA**)

Se graba la pantalla **sin voz**. Después se monta la narración de cada escena sobre su
clip. Cada escena trae: duración aproximada, quién narra, qué hacer en pantalla y el
texto a leer (≈ 140 palabras por minuto).

---

## 0. Preparación (no se graba)

1. **Dejar la VM lista desde cero.** No toca los contenedores de la semana 8 ni los volúmenes:
   ```bash
   cd ~/proyecto_final && git pull && chmod +x *.sh utilidades/*.sh
   ./utilidades/preparar_video.sh        # responde "s"
   clear
   ```
2. **Terminal legible:** maximizada y con letra grande (**Ctrl + +** dos o tres veces en
   la terminal de GNOME). Tema oscuro.
3. **Cómo grabar.** Usa una de estas dos opciones:
   - **VirtualBox:** con la VM encendida, menú **Ver → Grabación**. El archivo `.webm`
     queda en la carpeta de la VM (`C:\Users\keita\VirtualBox VMs\Debian\`). Antes, en
     Configuración → Pantalla → Grabación, elige 1920×1080 y desactiva el audio.
   - **OBS Studio en Windows:** "Captura de ventana" de la VM, salida `.mp4`, 1080p, 30 fps.
4. **Ritmo:** después de cada comando, espera **3 segundos** antes del siguiente, para que
   haya tiempo de narrar. Si te equivocas, sigue: luego se corta.
5. **Sugerencia:** graba un clip por escena (es más fácil montar las voces).

---

## Escena 1 · Presentación y problema · 0:00–0:40 · OSCAR

**Pantalla:** el `README.md` abierto en GitHub (repo `proyecto-noc`), bajando lentamente
hasta el diagrama de arquitectura.

> Hola, somos Oscar Castillo y Fatima Pardiñas, y este es nuestro proyecto final: un
> Centro de Operaciones de TI automatizado. La empresa del caso tenía varios problemas:
> logs del servidor web que crecían sin control, respaldos manuales, nada de monitoreo,
> scripts sin manejo de errores y archivos con permisos incorrectos. Para resolverlo
> construimos seis scripts en Bash que trabajan juntos. El entorno tiene tres
> contenedores en una red interna llamada red-segura: un Bastion Host por SSH, un
> servidor web con Nginx y un servidor de archivos.

---

## Escena 2 · Despliegue desde cero · 0:40–1:50 · OSCAR

**Pantalla:**
```bash
./desplegar_entorno.sh
```
Esperar a que termine. Luego, sin limpiar:
```bash
./desplegar_entorno.sh
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Ports}}'
```

> Empezamos con desplegar_entorno.sh. El script detecta si el sistema tiene Docker o
> Podman y verifica la red red-segura y los volúmenes volumen_web y volumen_archivos.
> Solo los crea si no existen. Luego levanta los tres contenedores con docker run, genera
> un par de claves SSH y copia la pública al Bastion con ssh-copy-id. Al final verifica
> que todo responda. Si lo ejecutamos otra vez, no duplica nada: cada recurso aparece
> como "sin cambios". A eso nos referimos con idempotente. Cada paso queda registrado en
> syslog con logger.

---

## Escena 3 · Bastion sin contraseña · 1:50–2:20 · OSCAR

**Pantalla:**
```bash
ssh -i ~/.ssh/noc_bastion -p 2222 -o UserKnownHostsFile=~/proyecto_final/.known_hosts noc@localhost
ls ~/web ~/archivos/contratos
exit
```

> Ahora entramos al Bastion. No nos pide contraseña, porque la autenticación es por
> clave. Desde aquí se ven los dos volúmenes compartidos: en "web" están los logs y la
> configuración de Nginx, y en "archivos" los documentos de clientes. Por este acceso se
> conectan los demás scripts para copiar información con scp.

---

## Escena 4 · Monitoreo · 2:20–3:00 · FATIMA

**Pantalla:**
```bash
./monitoreo.sh
./monitoreo.sh -d 1 -m 1 -c 0
cat alertas.log
column -s, -t reportes/monitoreo.csv
```

> Sigue monitoreo.sh. Captura el CPU con top y ps, la memoria con free y el disco con df.
> Luego compara cada valor con umbrales configurables: disco arriba de 80 por ciento,
> memoria arriba de 85 y carga mayor a 2. En la primera ejecución todo está bien. Si
> bajamos los umbrales a propósito, salta el estado de alerta. Como no hay correo
> configurado, las alertas se guardan en alertas.log. Además, cada ejecución agrega una
> fila al CSV acumulativo.

---

## Escena 5 · Análisis de logs · 3:00–4:10 · FATIMA

**Pantalla:**
```bash
./utilidades/generar_trafico.sh
./analisis_logs.sh
```
Al terminar, subir con la rueda del ratón para mostrar el reporte completo. Después:
```bash
grep -n "sed -E\|buscar '\|buscar -E" analisis_logs.sh | head
```

> Primero generamos tráfico de prueba contra el portal: visitas normales, errores 404,
> intentos fallidos en /login y accesos a /admin. Después, analisis_logs.sh copia el
> access.log desde el Bastion con scp. Con sed normaliza las fechas a un formato
> año-mes-día. Con una expresión regular básica filtra los errores 4xx y 5xx, y con
> expresiones extendidas detecta patrones sospechosos. En el reporte se ven dos IPs con
> posible fuerza bruta contra /login, los accesos a /admin y las IPs que no son de la red
> corporativa. Las estadísticas las calcula awk: total de peticiones, peticiones por
> código, top 5 de IPs y de rutas, y bytes transmitidos.

---

## Escena 6 · Respaldo versionado · 4:10–5:10 · OSCAR

**Pantalla:**
```bash
./respaldo_versionado.sh
./utilidades/generar_trafico.sh 20 >/dev/null
./respaldo_versionado.sh
git -C respaldos log --oneline --decorate
cat reportes/auditoria_respaldo_*.txt | tail -12
```

> El respaldo se conecta al Bastion con la clave SSH y crea ahí una copia de logs y
> configuraciones con su hash sha256. Después la trae con scp y verifica que los hashes
> coincidan. Los archivos se guardan en un repositorio Git con configuración local, y
> cada respaldo queda como un commit con fecha, hora y una etiqueta. En el segundo
> respaldo, diff detecta que el access.log cambió. En el historial se ven los dos
> commits, y el archivo de auditoría registra cada paso.

---

## Escena 7 · Auditoría de seguridad · 5:10–6:00 · FATIMA

**Pantalla:**
```bash
./auditoria_seguridad.sh
./auditoria_seguridad.sh $USER
./auditoria_seguridad.sh usuario_fantasma; echo "código: $?"
```

> La auditoría revisa todos los usuarios, o solo el que le pasemos como parámetro. Valida
> que el usuario exista con id y getent, y con un case lo clasifica según su UID: root,
> de sistema o regular. Busca anomalías como home inexistente, shell no estándar, UID
> duplicado o usuarios sin grupos secundarios. También encuentra archivos con permisos
> 777: aquí detectó el contrato confidencial dentro del volumen de archivos. Todo se
> exporta a CSV. Si el usuario no existe, el script termina con código de error 1.

---

## Escena 8 · Orquestador y cron · 6:00–7:00 · OSCAR

**Pantalla:**
```bash
./orquestador.sh -h
./orquestador.sh -t
chmod -x monitoreo.sh; ./orquestador.sh -m; echo "código: $?"; chmod +x monitoreo.sh
./orquestador.sh -c
```

> El orquestador coordina todo. Acepta opciones con getopts: -m para monitoreo, -l para
> logs, -r para respaldo, -a para auditoría y -t para todas. Antes de ejecutar cada
> script verifica que exista y que tenga permiso de ejecución. Con -t corren las cuatro
> operaciones y el resumen muestra que todas fueron exitosas. Si le quitamos el permiso
> de ejecución a un script, el orquestador lo detecta, lo marca como fallido y devuelve
> código 1. Con -c se instalan las tareas en cron: monitoreo cada 15 minutos, análisis
> cada hora y la batería completa en la madrugada.

---

## Escena 9 · Logging centralizado · 7:00–7:30 · FATIMA

**Pantalla:**
```bash
tail -n 15 auditoria.log
tail -n 10 operaciones.log
journalctl -t monitoreo -t respaldo -t orquestador_noc --since today --no-pager | tail -n 10
```

> Por último, el logging. Todos los scripts usan set -euo pipefail y un trap ERR que llama
> a la función manejar_error. Cada paso queda en syslog, que vemos con journalctl, y en
> una bitácora común, auditoria.log, con fecha, script y mensaje. El orquestador además
> anota el inicio y el fin de cada operación en operaciones.log. Así queda la
> trazabilidad de quién hizo qué y cuándo.

---

## Escena 10 · Cierre · 7:30–7:45 · OSCAR y FATIMA

**Pantalla:** `git log --oneline` del repositorio del proyecto.

> **OSCAR:** Todo el proyecto está versionado en Git y lo probamos en Debian 13 y en Fedora 44.
> **FATIMA:** Gracias por su atención.

---

### Checklist antes de entregar
- [ ] Duración total entre 5 y 8 minutos.
- [ ] La letra de la terminal se lee bien en 1080p.
- [ ] No aparece ningún token ni contraseña en pantalla.
- [ ] Las voces coinciden con lo que se ve (si no, recorta la pausa o el clip).
