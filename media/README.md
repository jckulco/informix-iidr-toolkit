# Carpeta de medios

Coloque en `MEDIA_DIR` (default `/opt/ifx_media`) los archivos que usted obtiene legítimamente de IBM:

| Archivo | Obligatorio | Ejemplo de nombre |
|---|---|---|
| Servidor Informix 12.10 para Linux x86-64 | Sí | `iif.12.10.FC15W1.linux-x86_64.tar` |
| Paquete de licencia / edición (si su contrato lo incluye) | Según `LICENSE_MODE` | `INFM_LIC_12.10_AEE.zip` o `aee_edition.jar` |

El toolkit **no incluye ni genera** instaladores ni licencias. Detecta automáticamente los archivos
(también desempaqueta contenedores anidados `zip > tar > jar`). Si hay más de un candidato, defina `IDS_MEDIA` / `LIC_MEDIA`.

El contenido de esta carpeta está excluido de git (`.gitignore`).
