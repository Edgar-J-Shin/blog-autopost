"""설정 파일과 시간대."""
from __future__ import annotations

from pathlib import Path
from zoneinfo import ZoneInfo

import yaml

ROOT = Path(__file__).resolve().parent.parent
KST = ZoneInfo("Asia/Seoul")


def load_config(root: Path = ROOT) -> dict:
    return yaml.safe_load((root / "config.yml").read_text("utf-8"))


def load_rules(root: Path = ROOT) -> dict:
    return yaml.safe_load((root / "naver_rules.yml").read_text("utf-8"))
