-- Esquema inicial. La imagen de postgres lo ejecuta una sola vez: cuando
-- arranca con el directorio de datos vacio.
-- Autor: Alvaro Blanco Garay
CREATE TABLE pedidos (
    id        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku       text        NOT NULL,
    unidades  integer     NOT NULL CHECK (unidades > 0),
    creado    timestamptz NOT NULL DEFAULT now()
);
