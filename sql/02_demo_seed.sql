-- =============================================================================
-- 02_demo_seed.sql — Datos mínimos de arranque para la BD SOURCE
--
-- Solo se aplica si la tabla clientes está vacía (lo decide configure_cdc.sh).
-- Sirve para tener filas que replicar en el primer "refresh" de IIDR.
-- =============================================================================
INSERT INTO clientes (nombre, apellido, email, telefono, ciudad, rfc, activo)
    VALUES ('Carlos', 'Garcia',   'carlos.garcia@demo.local', '5512345678', 'Mexico',      'GACA800101AB1', 1);
INSERT INTO clientes (nombre, apellido, email, telefono, ciudad, rfc, activo)
    VALUES ('Maria',  'Martinez', 'maria.martinez@demo.local', '5523456789', 'Guadalajara', 'MAMA850202CD2', 1);
INSERT INTO clientes (nombre, apellido, email, telefono, ciudad, rfc, activo)
    VALUES ('Juan',   'Lopez',    'juan.lopez@demo.local',    '5534567890', 'Monterrey',   'LOJU900303EF3', 1);

INSERT INTO pedidos (cliente_id, producto, cantidad, precio_unit, total, estado)
    VALUES (1, 'Laptop',  1, 18500.00, 18500.00, 'Pendiente');
INSERT INTO pedidos (cliente_id, producto, cantidad, precio_unit, total, estado)
    VALUES (2, 'Monitor', 2,  4200.00,  8400.00, 'Procesando');
INSERT INTO pedidos (cliente_id, producto, cantidad, precio_unit, total, estado)
    VALUES (3, 'Teclado', 3,   650.00,  1950.00, 'Enviado');
