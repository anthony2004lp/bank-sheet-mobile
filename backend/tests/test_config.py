import pytest
from pydantic import ValidationError

from app.config import Settings


def settings(**values):
    return Settings(_env_file=None, spreadsheet_id="fixture-spreadsheet", **values)


def test_test_mode_derives_only_test_destinations():
    configured = settings(bsm_mode="test", sheet_name="", operations_sheet_name="")

    assert configured.sheet_name == "BSM_Pruebas"
    assert configured.operations_sheet_name == "BSM_Operaciones_Pruebas"


def test_production_mode_keeps_exact_current_destinations():
    configured = settings(bsm_mode="production", sheet_name="", operations_sheet_name="")

    assert configured.sheet_name == "Movimientos"
    assert configured.operations_sheet_name == "BSM_Operaciones"


@pytest.mark.parametrize(
    ("mode", "movement", "operations"),
    [
        ("test", "Movimientos", ""),
        ("test", "", "BSM_Operaciones"),
        ("production", "BSM_Pruebas", ""),
        ("production", "", "BSM_Operaciones_Pruebas"),
    ],
)
def test_mode_rejects_cross_environment_destinations(mode, movement, operations):
    with pytest.raises(ValidationError):
        settings(
            bsm_mode=mode,
            sheet_name=movement,
            operations_sheet_name=operations,
        )


def test_book_scope_separates_mode_and_destinations():
    test = settings(bsm_mode="test", sheet_name="", operations_sheet_name="")
    production = settings(bsm_mode="production", sheet_name="", operations_sheet_name="")

    assert test.book_scope != production.book_scope
    assert test.book_scope == settings(
        bsm_mode="test",
        sheet_name="BSM_Pruebas",
        operations_sheet_name="BSM_Operaciones_Pruebas",
    ).book_scope
