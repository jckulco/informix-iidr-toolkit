# Laboratorio extremo a extremo con IIDR 11.4

Objetivo: replicar `clientes` y `pedidos` de `cdcsrc` (source) a `cdctgt` (target) y comprobarlo.

## 1. Preparar Informix

```bash
# Un solo servidor (laboratorio): ROLE=both
sudo ./scripts/install_informix_1210.sh --yes
sudo ./scripts/verify_cdc_readiness.sh --strict
sudo ./scripts/iidr_connection_info.sh --test
```

Para dos servidores: `ROLE=source` en uno y `ROLE=target` en otro.

## 2. Configurar IIDR

Siga [`IIDR-SOURCE-TARGET.md`](IIDR-SOURCE-TARGET.md): instancias con `dmconfigurets`, *datastores* en Management Console,
suscripción con `clientes` y `pedidos`.

## 3. Generar carga

```bash
sudo ./scripts/demo_workload.sh initial-load        # 1000 clientes y 2000 pedidos
sudo ./scripts/demo_workload.sh insert-pedidos 50
sudo ./scripts/demo_workload.sh update-pedidos 20
sudo ./scripts/demo_workload.sh delete-pedidos 10
sudo ./scripts/demo_workload.sh trickle             # flujo continuo (Ctrl+C para parar)
sudo ./scripts/demo_workload.sh                     # menú interactivo
```

## 4. Comprobar

```bash
sudo ./scripts/demo_workload.sh counts              # conteos source vs target
sudo ./scripts/demo_workload.sh tail                # últimos pedidos
```

Los conteos deben converger cuando la suscripción esté en *Mirroring*.

## 5. Limpieza

`demo_workload.sh delete-all --yes` vacía las tablas con `DELETE` (no `TRUNCATE`: se evita para que cada borrado quede como operación fila a fila en el log).
