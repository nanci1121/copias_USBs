# Scripts de Copia de Discos USB

Sistema de backup automático entre discos USB, optimizado para **Proxmox Backup Server (PBS)** y grandes volúmenes de datos.

## 📋 Requisitos

- Linux (bash)
- `rsync` (para la versión secuencial)
- `rclone` (para la versión paralela, recomendada)
- `curl` (para notificaciones móviles)
- `bc` (para cálculos de espacio)

## ⚙️ Configuración

1. Copia el archivo de ejemplo:

   ```bash
   cp .env.example .env
   ```

2. Edita el archivo `.env` con los UUIDs de tus discos y el tema de notificaciones (ntfy):

   ```bash
   UUID_ORIGEN="..."
   UUID_ORIGEN_ALT="..."   # (Opcional) Segundo disco de origen
   UUID_ORIGEN_ALT2="..."  # (Opcional) Tercer disco de origen
   UUID_DESTINO="..."

   # Puntos de montaje
   MOUNT_ORIGEN="/media/huayi/origen_backup"
   MOUNT_DESTINO="/media/huayi/tu_uuid_destino"
    
    # Para recibir notificaciones en tu móvil (ntfy.sh)
    NTFY_TOPIC="tu_tema_secreto_aqui"
   ```

3. Si trabajas con múltiples discos de origen (por ejemplo, rotación de varios SSDs en PBS), define los UUIDs necesarios:

   - `UUID_ORIGEN`: disco principal (se intenta primero)
   - `UUID_ORIGEN_ALT`, `UUID_ORIGEN_ALT2`: discos alternativos (se intentan en secuencia)

## 🚀 Uso

Tienes dos versiones disponibles según tus necesidades:

**Opción A: Rclone Paralelo (Recomendado para PBS)**
Ideal para millones de archivos pequeños ("chunks" de Proxmox Backup Server). Utiliza 16 hilos en paralelo para maximizar la velocidad del USB.

```bash
sudo ./copiaHuayi_v2.sh
```

**Opción B: Rsync Secuencial**
La versión clásica de sincronización. Ideal para copias donde la estructura de archivos es más estándar.

```bash
sudo ./copiaHuayi.sh
```

## ✨ Características

- **Gestión automática de espacio**: Verifica el espacio y limpia copias obsoletas (las más antiguas) cuando es necesario antes de empezar.
- **Notificaciones Push**: Integración con **ntfy.sh** para avisarte al móvil cuando empieza la copia, cuando termina con éxito o si hay algún error (con alerta prioritaria).
- **Optimizado para PBS**: Maneja eficientemente grandes volúmenes de backups.
- **Logs automáticos**: Genera registros detallados en la carpeta `logs/` local (excluida de git).
- **Montaje inteligente**: Verifica y monta los discos automáticamente. Soporta orígenes secundarios/terciarios (`UUID_ORIGEN_ALT`, `UUID_ORIGEN_ALT2`) si los anteriores no están conectados.
- **Métrica de rendimiento**: Informa del tiempo total de ejecución al finalizar.

## 🛠 Registro de cambios

- **2026-09-10**: Soporte para tercer disco de origen (`UUID_ORIGEN_ALT2`) SSD 2TB en `.env` y scripts.
  - Se añade `UUID_ORIGEN_ALT2="1995b7d3-cbf9-49f2-84ae-ce24526dd96a"` a `.env`.
  - Se amplía el bucle de búsqueda y verificación en `copiaHuayi.sh`, `copiaHuayi_v2.sh` y `comprobarUsb.sh`.
  - Motivo: Añadir un segundo SSD alternativo de 2 TB para rotación de backups.

- **2026-06-16**: Ajuste de configuración para operación con dos discos de origen en `.env`.
  - Se documenta el uso de `UUID_ORIGEN` + `UUID_ORIGEN_ALT` para rotación de discos PBS.
  - Se documenta `MOUNT_ORIGEN` como punto de montaje neutro (`/media/huayi/origen_backup`).
  - Motivo: soportar copias semanales alternando entre dos discos de producción sin tocar el script.

- **2026-05-19**: Ajuste en [copiaHuayi_v2.sh](copiaHuayi_v2.sh) para evitar la falsa sensación de bloqueo al inicio.
  - Se añadió trazabilidad explícita del montaje del disco de destino.
  - El cálculo del tamaño de origen pasa a usar `df --output=used` (rápido) y deja `du` solo como fallback.
  - Motivo: en discos grandes, `du` podía tardar mucho y parecía que el script se quedaba colgado en el montaje.

## 📄 Documentación adicional

- [comandos_linux.md](comandos_linux.md): Comandos útiles de Linux para gestión de discos y transferencias.
- [checklist_restore_produccion.md](checklist_restore_produccion.md): Pasos para restaurar los backups en un entorno de pruebas.
- [migracion_pbs_proxmox.md](migracion_pbs_proxmox.md): Guía de buenas prácticas para migrar un PBS.

## 🔒 Seguridad

El archivo `.env` contiene información sensible y los puntos de montaje de tu infraestructura. **Está excluido del control de versiones (`.gitignore`) y no debe compartirse.**
