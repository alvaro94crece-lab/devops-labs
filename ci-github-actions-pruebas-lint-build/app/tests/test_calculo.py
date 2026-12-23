from decimal import Decimal

import pytest

from precios.calculo import PrecioError, base_linea, redondear, total_pedido


@pytest.mark.parametrize(
    ("importe", "esperado"),
    [
        ("2.675", "2.68"),  # con float y round() sale 2.67
        ("1.005", "1.01"),
        ("0.004", "0.00"),
        ("10", "10.00"),
    ],
)
def test_redondeo_comercial(importe, esperado):
    assert redondear(Decimal(importe)) == Decimal(esperado)


def test_linea_simple():
    assert base_linea("12.50", 3) == Decimal("37.50")


def test_tres_lineas_de_diez_centimos_suman_treinta():
    lineas = [{"precio": "0.10", "unidades": 1, "iva": "general"}] * 3
    assert total_pedido(lineas)["base"] == "0.30"


def test_pedido_con_iva_general():
    resultado = total_pedido([{"precio": "19.99", "unidades": 2}])
    assert resultado == {
        "base": "39.98",
        "descuento": "0.00",
        "iva": "8.40",
        "total": "48.38",
    }


def test_iva_que_cae_en_medio_centimo():
    # 12.50 * 0.21 = 2.625, que tiene que subir a 2.63
    assert total_pedido([{"precio": "12.50", "unidades": 1}])["iva"] == "2.63"


def test_pedido_mixto_con_descuento():
    lineas = [
        {"precio": "24.90", "unidades": 1, "iva": "general"},
        {"precio": "3.35", "unidades": 4, "iva": "superreducido"},
    ]
    assert total_pedido(lineas, "BIENVENIDA10") == {
        "base": "38.30",
        "descuento": "3.83",
        "iva": "5.19",
        "total": "39.66",
    }


@pytest.mark.parametrize(
    ("lineas", "codigo", "mensaje"),
    [
        ([], None, "no tiene lineas"),
        ([{"precio": "-1", "unidades": 1}], None, "negativo"),
        ([{"precio": "abc", "unidades": 1}], None, "no valido"),
        ([{"precio": "1", "unidades": 0}], None, "unidades"),
        ([{"precio": "1", "unidades": 1, "iva": "lujo"}], None, "IVA"),
        ([{"precio": "1", "unidades": 1}], "GRATIS100", "descuento"),
    ],
)
def test_errores(lineas, codigo, mensaje):
    with pytest.raises(PrecioError, match=mensaje):
        total_pedido(lineas, codigo)
