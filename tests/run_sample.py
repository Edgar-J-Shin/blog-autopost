"""키 없이 샘플 소재로 전체 흐름을 돌려 봅니다: python -m tests.run_sample [결과 폴더]

GitHub, Claude, 텔레그램은 가짜 서버가 대신하고, 글은 samples/의 미리 써 둔 답을 씁니다.
"""
import json
import os
import shutil
import sys
import tempfile
from pathlib import Path

import yaml

from src.cli import main
from src.config import ROOT

from .fake_services import SAMPLES, SOURCE_REPO, FakeServices, sample


def run(out: Path) -> None:
    fake = FakeServices()
    os.environ.update(fake.env())
    fake.answers = [sample("outline.json"), sample("draft_bad.json"), sample("draft_good.json")]
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        for name in ("prompts", "style"):
            shutil.copytree(ROOT / name, root / name)
        (root / "memos").mkdir()
        shutil.copy(SAMPLES / "memo.md", root / "memos/news-bot-dedupe.md")
        shutil.copy(ROOT / "naver_rules.yml", root)
        config = yaml.safe_load((ROOT / "config.yml").read_text("utf-8"))
        config["source"]["repo"] = SOURCE_REPO
        (root / "config.yml").write_text(yaml.safe_dump(config, allow_unicode=True), "utf-8")

        def step(*args):
            if main(["--root", str(root), *args]):
                sys.exit("샘플 실행이 실패했습니다.")
        step("draft", "--work", str(root / "work"))
        post = next((root / "posts").iterdir())
        step("package", post.name, "--dist", str(out))
        step("approve", post.name)
        step("notify", "붙여넣기 묶음이 준비됐어요.")
        shutil.copy(root / "work/pr_body.md", out / "pr_body.md")
        print("텔레그램으로 보낸 글:", json.dumps(fake.telegram, ensure_ascii=False))
        print(f"\n완료: {out / post.name / 'paste.html'}")


if __name__ == "__main__":
    run(Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / "dist/sample").resolve())
