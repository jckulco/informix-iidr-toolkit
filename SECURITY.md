# Seguridad

## Reporte de vulnerabilidades
Informe de forma privada (no en un issue público) a los mantenedores del repositorio. Incluya versión, pasos y efecto.

## Modelo y buenas prácticas del toolkit
- Debe ejecutarse como root; revise el código antes de ejecutarlo en producción.
- Contraseñas aleatorias, guardadas en `CREDENTIALS_FILE` (600). No aparecen en bitácoras ni en la salida salvo `--show-password`.
- `config/toolkit.conf` se carga con `source`: solo root debe poder escribirlo (se rechaza si no).
- `--force-reinit`, `delete-all` y `uninstall --all` requieren confirmación explícita; `safe_rm_tree` rechaza rutas cortas.
- Sin `hosts.equiv` ni confianza por host.
- `LISTEN_ADDR=auto` escucha en la IP del host: limite el acceso con firewall y segmentación de red; considere TLS/SSL de Informix para producción (fuera del alcance del toolkit).
- Las bases demo y el usuario IIDR tienen privilegios DBA: use contraseñas propias y rótelas tras el laboratorio.
- Los medios y licencias de IBM nunca deben subirse al repositorio (`.gitignore` los excluye).
