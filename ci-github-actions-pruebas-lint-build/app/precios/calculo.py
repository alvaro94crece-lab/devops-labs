"""Reglas de precio de la tienda.

Todo se calcula con Decimal. Con float, 2.675 se guarda como
2.67499999... y round() lo deja en 2.67: un centimo menos en la factura.
"""

from decimal import ROUND_HALF_UP, Decimal

CENTIMO = Decimal("0.01")

# Tipos de IVA en Espana (general, reducido y superreducido)
TIPOS_IVA = {
    "general": Decimal("0.21"),
    "reducido": Decimal("0.10"),
    "superreducido": Decimal("0.04"),
}

# Codigos de descuento en vigor: porcentaje sobre la base imponible
DESCUENTOS = {
    "BIENVENIDA10": Decimal("0.10"),
    "EMPLEADO25": Decimal("0.25"),
}


class PrecioError(ValueError):
    """Datos de entrada que no tienen sentido para calcular un precio."""


def redondear(importe: Decimal) -> Decimal:
    """Redondeo comercial a centimos: 0,005 sube."""
    return importe.quantize(CENTIMO, rounding=ROUND_HALF_UP)


def base_linea(precio_unitario: str, unidades: int) -> Decimal:
    """Precio sin IVA de una linea. El precio llega como texto ("12.50")."""
    try:
        precio = Decimal(precio_unitario)
    except ArithmeticError as exc:
        raise PrecioError(f"precio no valido: {precio_unitario!r}") from exc
    if precio < 0:
        raise PrecioError("el precio no puede ser negativo")
    if not isinstance(unidades, int) or unidades < 1:
        raise PrecioError("las unidades tienen que ser un entero mayor que 0")
    return precio * unidades


def total_pedido(lineas: list[dict], codigo: str | None = None) -> dict:
    """Calcula base, descuento, IVA y total de un pedido.

    Cada linea es {"precio": "12.50", "unidades": 2, "iva": "general"}.
    El descuento se aplica a la base antes del IVA, linea a linea, para que
    cada tipo de IVA se calcule sobre su parte.
    """
    if not lineas:
        raise PrecioError("el pedido no tiene lineas")
    if codigo is not None and codigo not in DESCUENTOS:
        raise PrecioError(f"codigo de descuento desconocido: {codigo}")
    porcentaje = DESCUENTOS.get(codigo, Decimal("0"))

    base = descuento = iva = Decimal("0")
    for linea in lineas:
        tipo = linea.get("iva", "general")
        if tipo not in TIPOS_IVA:
            raise PrecioError(f"tipo de IVA desconocido: {tipo}")
        bruto = base_linea(linea["precio"], linea["unidades"])
        rebaja = redondear(bruto * porcentaje)
        neto = bruto - rebaja
        base += bruto
        descuento += rebaja
        iva += redondear(neto * TIPOS_IVA[tipo])

    base = redondear(base)
    total = base - descuento + iva
    return {
        "base": str(base),
        "descuento": str(descuento),
        "iva": str(iva),
        "total": str(total),
    }
