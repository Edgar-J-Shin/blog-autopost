import shutil

import pytest
import yaml

from src import http
from src.config import ROOT

from .fake_services import SOURCE_REPO, FakeServices


@pytest.fixture
def fake(monkeypatch):
    services = FakeServices()
    for key, value in services.env().items():
        monkeypatch.setenv(key, value)
    monkeypatch.setattr(http.time, "sleep", lambda s: None)
    yield services
    services.server.shutdown()


@pytest.fixture
def repo(tmp_path, monkeypatch):
    """설정과 프롬프트만 복사한 빈 저장소."""
    root = tmp_path / "repo"
    for name in ("prompts", "style"):
        shutil.copytree(ROOT / name, root / name)
    for name in ("memos", "posts"):
        (root / name).mkdir()
    shutil.copy(ROOT / "naver_rules.yml", root)
    config = yaml.safe_load((ROOT / "config.yml").read_text("utf-8"))
    config["source"]["repo"] = SOURCE_REPO
    (root / "config.yml").write_text(yaml.safe_dump(config, allow_unicode=True), "utf-8")
    monkeypatch.setenv("GITHUB_OUTPUT", str(tmp_path / "output"))
    return root
