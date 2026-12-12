"""Password-policy gate for CI: the variant's policy must be the same everywhere it is configured.

Variant ci-zangar-boranbai-2356: minimum length 12, a symbol is NOT required.
The policy lives in three places: the app (ConfigMap), MySQL validate_password (Terraform
variables) and the app's checker. If any of them drifts, this test fails and blocks the pipeline.
"""

import re
from pathlib import Path

from app.db import Item
from app.security import check_password

ROOT = Path(__file__).resolve().parent.parent
MIN_LENGTH = 12
REQUIRE_SYMBOL = False


def _configmap_value(key: str) -> str:
    text = (ROOT / "k8s" / "10-configmap.yaml").read_text(encoding="utf-8")
    match = re.search(rf'^\s*{key}:\s*"([^"]*)"', text, re.MULTILINE)
    assert match, f"{key} missing from k8s/10-configmap.yaml"
    return match.group(1)


def _tfvar(name: str) -> str:
    text = (ROOT / "infra" / "terraform.tfvars").read_text(encoding="utf-8")
    match = re.search(rf"^\s*{name}\s*=\s*(\S+)", text, re.MULTILINE)
    assert match, f"{name} missing from infra/terraform.tfvars"
    return match.group(1).strip('"')


def test_app_policy_matches_variant():
    assert int(_configmap_value("PASSWORD_MIN_LENGTH")) == MIN_LENGTH
    assert _configmap_value("PASSWORD_REQUIRE_SYMBOL") == str(REQUIRE_SYMBOL).lower()


def test_mysql_policy_matches_variant():
    assert int(_tfvar("password_min_length")) == MIN_LENGTH
    assert _tfvar("password_require_symbol") == str(REQUIRE_SYMBOL).lower()


def test_checker_enforces_variant():
    assert check_password("Tournament2026Final", MIN_LENGTH, require_symbol=REQUIRE_SYMBOL)["ok"] is True
    assert check_password("Tourney2026A", MIN_LENGTH, require_symbol=REQUIRE_SYMBOL)["ok"] is True  # exactly 12
    assert check_password("Tourney2026", MIN_LENGTH, require_symbol=REQUIRE_SYMBOL)["ok"] is False  # 11
    assert check_password("tournament2026final", MIN_LENGTH, require_symbol=REQUIRE_SYMBOL)["ok"] is False


def test_generated_passwords_satisfy_variant():
    """Every database password Terraform generates (random_password) must pass the variant's policy."""
    text = (ROOT / "infra" / "modules" / "secrets" / "main.tf").read_text(encoding="utf-8")
    for name in ("db", "clickhouse"):
        block = re.search(rf'resource "random_password" "{name}" \{{(.*?)^\}}', text, re.MULTILINE | re.DOTALL)
        assert block, f"random_password.{name} missing"
        values = dict(re.findall(r"^\s*(\w+)\s*=\s*(\w+)\s*$", block.group(1), re.MULTILINE))
        assert int(values["length"]) >= MIN_LENGTH
        # MySQL policy MEDIUM and the app checker need upper case, lower case and a digit
        assert all(int(values[key]) >= 1 for key in ("min_upper", "min_lower", "min_numeric"))


def test_boot_schema_matches_model():
    """app_rw has no DDL rights, so the boot SQL must create every column the app expects."""
    sql = (ROOT / "app" / "sql" / "mysql_roles.sql").read_text(encoding="utf-8")
    table = re.search(r"CREATE TABLE IF NOT EXISTS tournaments\.items \((.*?)\n\);", sql, re.DOTALL)
    assert table, "tournaments.items is not created by the boot SQL"
    columns = re.findall(r"^\s*([a-z_]+) ", table.group(1), re.MULTILINE)
    assert columns == [column.name for column in Item.__table__.columns]
