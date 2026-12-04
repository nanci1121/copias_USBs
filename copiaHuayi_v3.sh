#!/bin/bash
# =============================================================
#  COPIA USB → USB (RCLONE + LIMPIEZA AUTOMÁTICA)
#  Optimizado para backups de PBS (600GB - 1TB)
# =============================================================

# === CARGAR CONFIGURACIÓN ===
# Intentar obtener el directorio del script de forma compatible con bash y sh
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [ -f "$SCRIPT_DIR/.env" ]; then
    . "$SCRIPT_DIR/.env"
else
    echo "❌ ERROR: Archivo .env no encontrado en $SCRIPT_DIR"
    exit 1
fi

START_TIME=$SECONDS
TIMESTAMP=$(date +%Y-%m-%d_%H-%M-%S)

# Crear directorio de logs si no existe
LOG_DIR="$SCRIPT_DIR/logs"
mkdir -p "$LOG_DIR"
LOGFILE="$LOG_DIR/backup_$TIMESTAMP.log"

# Redirigir toda la salida al log y a la pantalla
exec > >(tee -a "$LOGFILE") 2>&1

echo "== Iniciando proceso (MODO PARALELO CON RCLONE) =="
echo "📝 Log guardado en: $LOGFILE"
curl -d "Iniciando copia de seguridad (rclone) 🚀" ntfy.sh/"$NTFY_TOPIC" >/dev/null 2>&1

# === 1. MONTAJE ===
sudo mkdir -p "$MOUNT_ORIGEN" "$MOUNT_DESTINO"

mount_disco() {
    local punto=$1
    local uuid=$2
    if ! mountpoint -q "$punto"; then
        sudo mount -o noatime,nodiratime -U "$uuid" "$punto" || return 1
    fi
}

# Intentar montar el origen (probar con el principal y luego alternativos si existen)
ORIGEN_MONTADO=false
for uuid in "$UUID_ORIGEN" "$UUID_ORIGEN_ALT" "$UUID_ORIGEN_ALT2" "$UUID_ORIGEN_ALT3"; do
    if [ -n "$uuid" ]; then
        echo "🔄 Intentando montar origen con UUID: $uuid"
        if mount_disco "$MOUNT_ORIGEN" "$uuid"; then
            ORIGEN_MONTADO=true
            break
        fi
    fi
done

if [ "$ORIGEN_MONTADO" = false ]; then
    echo "❌ ERROR: No se pudo montar ningún disco de origen."
    exit 1
fi
echo "🔄 Intentando montar destino con UUID: $UUID_DESTINO"
mount_disco "$MOUNT_DESTINO" "$UUID_DESTINO" || { echo "❌ Error montando destino"; exit 1; }
echo "✅ Discos montados correctamente."

# === 2. CÁLCULO DE ESPACIO (INSTANTÁNEO) ===
# Usamos el espacio usado del filesystem con df (mucho más rápido que du en discos grandes)
TAMANO_ORIGEN=$(df -k --output=used "$MOUNT_ORIGEN" | tail -n 1 | tr -d ' ')

# Fallback por compatibilidad por si --output no estuviera disponible
if ! [[ "$TAMANO_ORIGEN" =~ ^[0-9]+$ ]]; then
    echo "⚠️ No se pudo leer tamaño con df --output. Fallback a du (más lento)..."
    TAMANO_ORIGEN=$(sudo du -sk "$MOUNT_ORIGEN" | awk '{print $1}')
fi

ESPACIO_DISPONIBLE=$(df -k "$MOUNT_DESTINO" | awk 'NR==2 {print $4}')

# Margen de seguridad del 5% para que el disco no se bloquee al llenarse
UMBRAL_SEGURIDAD=$(echo "$TAMANO_ORIGEN * 1.05" | bc | cut -d. -f1)

echo "🔍 Tamaño origen: $((TAMANO_ORIGEN/1024/1024)) GB"
echo "🔍 Espacio libre: $((ESPACIO_DISPONIBLE/1024/1024)) GB"

# === 3. BUCLE DE LIMPIEZA ===
while [ "$UMBRAL_SEGURIDAD" -gt "$ESPACIO_DISPONIBLE" ]; do
    echo "⚠️ Espacio insuficiente. Buscando copias antiguas para borrar..."
    
    # Buscamos directorios que empiecen por 'backup_' ordenados por fecha (el más viejo primero)
    OLDEST_BACKUP=$(find "$MOUNT_DESTINO" -maxdepth 1 -type d -name "backup_*" | sort | head -n 1)

    if [ -z "$OLDEST_BACKUP" ]; then
        echo "❌ ERROR: No hay más copias que borrar y sigue sin haber espacio."
        exit 1
    fi

    echo "🗑️ Borrando copia antigua: $(basename "$OLDEST_BACKUP")"
    sudo rm -rf "$OLDEST_BACKUP"

    # Recalcular espacio
    ESPACIO_DISPONIBLE=$(df -k "$MOUNT_DESTINO" | awk 'NR==2 {print $4}')
    echo "💾 Nuevo espacio disponible: $((ESPACIO_DISPONIBLE/1024/1024)) GB"
done

# === 4. EJECUCIÓN DE COPIA CON RCLONE ===
DESTINO_UNICO="$MOUNT_DESTINO/backup_$TIMESTAMP"
sudo mkdir -p "$DESTINO_UNICO"

echo "🚀 Lanzando rclone (16 hilos en paralelo)..."

# Explicación de flags:
# --transfers: archivos simultáneos.
# --checkers: hilos verificando metadatos.
# --metadata: para que PBS reconozca las fechas originales.
# --stats 30s + --stats-log-level NOTICE: emite estadísticas sin -P (sin ralentizar ni ensuciar el log).
# El bloque awk resume cada bloque de estadísticas en una única línea con tiempo transcurrido y restante.
sudo rclone copy "$MOUNT_ORIGEN/" "$DESTINO_UNICO/" \
    --transfers 16 \
    --checkers 32 \
    --metadata \
    --buffer-size 128M \
    --stats 30s \
    --stats-log-level NOTICE 2>&1 | LC_NUMERIC=C awk -v origen_kib="$TAMANO_ORIGEN" '
function to_kib(val_str,    n, arr, num, unit) {
    gsub(/^[ \t]+|[ \t]+$/, "", val_str)
    n = split(val_str, arr, /[ \t]+/)
    if (n < 2) return -1
    num = arr[1] + 0
    unit = arr[2]
    if (unit == "B")   return num / 1024
    if (unit == "KiB") return num
    if (unit == "MiB") return num * 1024
    if (unit == "GiB") return num * 1048576
    if (unit == "TiB") return num * 1073741824
    if (unit == "PiB") return num * 1099511627776
    if (unit == "KB" || unit == "kB") return num * 1000 / 1024
    if (unit == "MB") return num * 1000000 / 1024
    if (unit == "GB") return num * 1000000000 / 1024
    if (unit == "TB") return num * 1000000000000 / 1024
    return -1
}

function reset_stats() {
    bytes_info = ""
    rclone_pct = "-"
    pct_disk = ""
    speed = "-"
    eta = "-"
    files_info = ""
    elapsed = ""
    errors = ""
}

function flush_stats(    disk_txt, files_txt, err_txt) {
    if (bytes_info == "" && elapsed == "") return
    disk_txt = (pct_disk != "" ? ", disco " pct_disk : "")
    files_txt = (files_info != "" ? " | " files_info " arch" : "")
    err_txt = (errors != "" ? " | ⚠️ Errores: " errors : "")
    printf "📊 [%s] Lleva: %s | %s (%s%s)%s | %s | Falta: %s%s\n", \
        ts, (elapsed != "" ? elapsed : "0s"), bytes_info, rclone_pct, \
        disk_txt, files_txt, speed, eta, err_txt
    fflush()
}

{
    gsub(/\r/, "")
    if ($0 ~ /^[0-9][0-9][0-9][0-9]\/[0-9][0-9]\/[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] NOTICE:[ \t]*$/) {
        if (in_stats) flush_stats()
        in_stats = 1
        ts = $2
        reset_stats()
        next
    }

    if (in_stats) {
        if ($0 ~ /^[ \t]*$/) {
            flush_stats()
            in_stats = 0
            next
        }
        if ($0 ~ /^[0-9][0-9][0-9][0-9]\/[0-9][0-9]\/[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] /) {
            flush_stats()
            in_stats = 0
        } else {
            if ($0 ~ /^Transferred:.*ETA /) {
                line = $0
                sub(/^Transferred:[ \t]*/, "", line)
                n = split(line, parts, /,[ \t]*/)
                if (n >= 1) {
                    bytes_info = parts[1]
                    gsub(/[ \t]+/, " ", bytes_info)
                    m = split(bytes_info, bp, /[ \t]*\/[ \t]*/)
                    if (m >= 1 && origen_kib > 0) {
                        copied_kib = to_kib(bp[1])
                        if (copied_kib >= 0) {
                            rp = (copied_kib / origen_kib) * 100
                            if (rp > 100) rp = 100
                            pct_disk = sprintf("%.1f%%", rp)
                        }
                    }
                }
                if (n >= 2) rclone_pct = parts[2]
                if (n >= 3) speed = parts[3]
                if (n >= 4) {
                    eta = parts[4]
                    sub(/^ETA[ \t]*/, "", eta)
                }
            } else if ($0 ~ /^Transferred:/) {
                line = $0
                sub(/^Transferred:[ \t]*/, "", line)
                split(line, parts, /,[ \t]*/)
                files_info = parts[1]
                gsub(/[ \t]*\/[ \t]*/, "/", files_info)
            } else if ($0 ~ /^Elapsed time:/) {
                elapsed = $0
                sub(/^Elapsed time:[ \t]*/, "", elapsed)
            } else if ($0 ~ /^Errors:/) {
                err_val = $0
                sub(/^Errors:[ \t]*/, "", err_val)
                if (err_val !~ /^0([^0-9]|$)/) errors = err_val
            }
            next
        }
    }

    print $0
    fflush()
}

END {
    if (in_stats) flush_stats()
}
'

RCLONE_EXIT=${PIPESTATUS[0]}

# === 5. FINALIZACIÓN ===
if [ $RCLONE_EXIT -eq 0 ]; then
    echo "🎉 Backup completado con éxito."
    curl -H "Tags: white_check_mark,backup" -d "Backup rclone completado con éxito 🎉" ntfy.sh/"$NTFY_TOPIC" >/dev/null 2>&1
else
    echo "❌ Error en la copia con rclone. Código: $RCLONE_EXIT"
    curl -H "Priority: 5" -H "Tags: warning,backup" -d "Error en la copia rclone ❌ Código: $RCLONE_EXIT" ntfy.sh/"$NTFY_TOPIC" >/dev/null 2>&1
fi

echo "💾 Desmontando discos..."
sudo umount "$MOUNT_ORIGEN"
sudo umount "$MOUNT_DESTINO"

# === 6. RESUMEN FINAL ===
END_TIME=$SECONDS
DURATION=$((END_TIME - START_TIME))
H=$((DURATION / 3600))
M=$(( (DURATION % 3600) / 60 ))
S=$((DURATION % 60))

echo "------------------------------------------"
printf "⏱️ Tiempo total de ejecución: %02d:%02d:%02d\n" $H $M $S
echo "📂 Log final disponible en: $LOGFILE"
echo "------------------------------------------"
