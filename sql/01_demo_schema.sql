-- =============================================================================
-- 01_demo_schema.sql — Esquema de demostración para IIDR (source y target)
--
-- Idempotente: puede ejecutarse varias veces. Se aplica con configure_cdc.sh
-- (o manualmente:  dbaccess <base> sql/01_demo_schema.sql).
--
-- Decisiones de diseño (pensadas para replicación con IIDR):
--   * Toda tabla tiene PRIMARY KEY: IIDR la usa como clave de replicación.
--   * LOCK MODE ROW: reduce bloqueos entre la aplicación y el motor de apply/refresh.
--   * Sin llaves foráneas: el refresh inicial de IIDR carga tabla por tabla y una FK
--     en el destino lo bloquearía según el orden. Reintrodúzcalas en el destino solo
--     si su diseño de suscripción respeta el orden padre -> hijo.
--   * Se usa DATETIME YEAR TO SECOND (sin fracciones) por compatibilidad entre destinos.
-- =============================================================================

CREATE TABLE IF NOT EXISTS clientes (
    cliente_id   SERIAL        NOT NULL,
    nombre       VARCHAR(60)   NOT NULL,
    apellido     VARCHAR(60)   NOT NULL,
    email        VARCHAR(100)  NOT NULL,
    telefono     VARCHAR(20),
    ciudad       VARCHAR(60),
    rfc          VARCHAR(13),
    activo       SMALLINT      DEFAULT 1,
    fecha_alta   DATETIME YEAR TO SECOND DEFAULT CURRENT YEAR TO SECOND,
    PRIMARY KEY (cliente_id)
) LOCK MODE ROW;

CREATE TABLE IF NOT EXISTS pedidos (
    pedido_id     SERIAL         NOT NULL,
    cliente_id    INTEGER        NOT NULL,
    producto      VARCHAR(80)    NOT NULL,
    cantidad      SMALLINT       NOT NULL,
    precio_unit   DECIMAL(10,2)  NOT NULL,
    total         DECIMAL(12,2)  NOT NULL,
    estado        VARCHAR(20)    DEFAULT 'Pendiente',
    fecha_pedido  DATETIME YEAR TO SECOND DEFAULT CURRENT YEAR TO SECOND,
    fecha_update  DATETIME YEAR TO SECOND DEFAULT CURRENT YEAR TO SECOND,
    PRIMARY KEY (pedido_id)
) LOCK MODE ROW;

CREATE INDEX IF NOT EXISTS ix_pedidos_cliente ON pedidos (cliente_id);
