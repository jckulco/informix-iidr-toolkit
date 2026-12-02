# Licenciamiento

## Principios

* El toolkit **no incluye, no genera ni modifica** licencias. Aplica el paquete que **usted** obtiene de IBM.
* Debe contar con derechos válidos de Informix y de IIDR/CDC. Verifique con su contrato que la edición cubre
  la API CDC; el toolkit no puede determinarlo.

## Cómo funciona

1. `detect_license_media` busca en `MEDIA_DIR` (patrones `*_edition*.jar`, `*edition*.zip`, `*_LIC_*.zip`) o usa `LIC_MEDIA`.
2. Desempaqueta contenedores anidados (`zip > tar > jar`) en `STAGE_DIR`.
3. Elige el *edition installer* por precedencia (p. ej. `aee` sobre `ee`).
4. Lo ejecuta como el usuario del motor con la JVM embebida o del sistema (la instala si falta).
5. Registra una marca `.toolkit_license_<jar>_<sha256>`: repetir no reaplica salvo `--force`.
6. Lee `onstat -V` y deduce la **edición por el sufijo** de la versión (`12.10.FC15W1AEE` → AEE).

## Modos (`LICENSE_MODE`)

| Modo | Sin paquete | Edición distinta de `EXPECTED_EDITION` |
|---|---|---|
| `required` | Error | Error |
| `auto` | Aviso y continúa | Aviso |
| `skip` | No toca nada | — |

## Uso manual

```bash
sudo ./scripts/apply_license.sh --media /ruta/INFM_LIC.zip --mode required --yes
sudo ./scripts/apply_license.sh --force --yes      # reaplicar: detiene y reinicia el motor
sudo ./scripts/apply_license.sh --no-restart       # lo usa el instalador (motor aún apagado)
```

## ⚠ Limitación conocida

El mecanismo de *edition installer* con `-DLICENSE_ACCEPTED=TRUE -DUSER_INSTALL_DIR=...` está documentado por IBM
para versiones recientes y es el que usa el repo de referencia. **No se pudo validar contra un medio real de 12.10**:
pruébelo primero en un entorno de laboratorio. Si su paquete usa otro procedimiento, use `LICENSE_MODE=skip`
y aplique la licencia manualmente.
