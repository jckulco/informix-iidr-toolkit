# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/); versionado semántico.

## [1.0.0] — 2026-12-02

### Añadido
- Instalador automático de Informix 12.10 en 12 fases, idempotente, con `--plan`.
- Detección y aplicación de licencia/edición con verificación por sufijo de versión.
- Configuración para IIDR 11.4 como source, target o ambos (`syscdcv1`, sbspace, usuario DBSA/DBA, full-row logging).
- `verify_cdc_readiness.sh`, `iidr_connection_info.sh`, `demo_workload.sh`, `uninstall_informix.sh`.
- Simulador de Informix y 204 pruebas automatizadas (68 unitarias, 136 de integración).
- Documentación completa en español.

### Limitaciones conocidas
- No validado contra medios reales de IBM ni contra IIDR real (ver `docs/ARQUITECTURA.md`).
