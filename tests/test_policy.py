"""Password-policy gate for CI: the variant's policy must be the same everywhere it is configured.

Variant ci-zangar-boranbai-2356: minimum length 12, a symbol is NOT required.
The policy lives in three places: the app (ConfigMap), MySQL validate_password (Terraform
variables) and the app's checker. If any of them drifts, this test fails and blocks the pipeline.
"""

import re
from pathlib import Path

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
