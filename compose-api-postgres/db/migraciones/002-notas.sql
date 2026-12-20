-- Anade una columna de notas a los pedidos. Se puede lanzar dos veces.
-- Autor: Alvaro Blanco Garay
ALTER TABLE pedidos ADD COLUMN IF NOT EXISTS notas text NOT NULL DEFAULT '';
