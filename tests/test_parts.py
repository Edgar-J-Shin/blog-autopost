import json
import os
import shutil
import subprocess
from datetime import datetime

import pytest
from PIL import Image

from src.check import secrets
from src.check.lint import lint
from src.config import KST, load_config, load_rules
from src.convert.naver_html import convert
from src.package.images import prepare_images
from src.package.paste_page import to_text
from src.post import next_slot

RULES = load_rules()
MD = """## 제목 & 기호

첫 문단 `a<b` **굵게** [링크](https://example.com/?a=1&b=2)
둘째 줄

![사진 설명](images/a%20b.jpg)

```kotlin
fun main() {
    if (a  <  b) return
}
```

| 가 | 나 | 다 |
|---|---|---|
| 1 | 2 | 3 |

> 인용

- 하나
  - 둘
- 셋

3. 삼
4. 사

<script>alert(1)</script>
"""


def rules(**changes):
    return {**RULES, "blank_line_between_blocks": False, **changes}


def test_convert_default():
    html = convert(MD, rules())
    assert "제목 &amp; 기호" in html and "<code>a&lt;b</code>" in html
    assert 'href="https://example.com/?a=1&amp;b=2"' in html
    assert "\u00a0\u00a0\u00a0\u00a0if (a\u00a0\u00a0&lt;\u00a0\u00a0b) return<br>}" in html
    assert "사진 01 넣기: 사진 설명" in html and "<img" not in html
    assert "<ul><li>하나<ul><li>둘</li></ul></li><li>셋</li></ul>" in html and '<ol start="3">' in html
    assert "<script>" not in html and "&lt;script&gt;" in html
    assert "3. 삼" not in to_text(html) and "    if (a  <  b)" in to_text(html).replace("\u00a0", " ")


@pytest.mark.parametrize("change,expected", [
    ({"heading": "tag"}, "<h2>제목 &amp; 기호</h2>"),
    ({"code_block": "pre"}, "<pre><code>fun main() {\n    if"),
    ({"code_block": "table"}, "monospace;font-size:14px;background-color:#f5f5f5\">fun main()"),
    ({"inline_code": "bold"}, "<strong>a&lt;b</strong>"),
    ({"table": "list"}, "<p><strong>1</strong><br>• 나: 2<br>• 다: 3</p>"),
    ({"table_max_columns": 2}, "• 다: 3"),
    ({"blockquote": "plain"}, "<p>“ 인용</p>"),
    ({"list": "text"}, "<p>\u00a0\u00a0\u00a0\u00a0• 둘</p>\n<p>• 셋</p>"),
    ({"link": "text_url"}, "링크 (https://example.com/?a=1&amp;b=2)"),
])
def test_each_rule(change, expected):
    assert expected in convert(MD, rules(**change))


def test_wrong_rule_is_reported():
    with pytest.raises(ValueError, match="heading"):
        convert("x", rules(heading="h9"))


@pytest.mark.parametrize("text", [
    "ghp_" + "a" * 36, "AIza" + "b" * 35, "123456789:" + "C" * 35, 'password = "abcd1234efgh5678"',
    "me@company.co.kr", "010-1234-5678", "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----"])
def test_secret_found_and_hidden(text):
    assert secrets.find(text) and not secrets.find(secrets.redact(text))


@pytest.mark.parametrize("text", [
    "git@github.com", "user@example.com", 'api_key = os.environ["ANTHROPIC_API_KEY"]', "2026-12-24 커밋 3f9a1c7e5b2d",
    "`max_tokens: 16000`", "TOKEN=${{ secrets.TELEGRAM_BOT_TOKEN }}"])
def test_ordinary_text_is_not_secret(text):
    assert not secrets.find(text)


def check(body, **kw):
    cfg = {**load_config()["lint"], "min_chars": 0, "min_sections": 0}
    post = {"title": "새 글 제목", "summary": "", "tags": [], "body_markdown": body}
    now = datetime(2026, 12, 28, 7, tzinfo=KST)
    return {i["code"] for i in lint(post, cfg, sources=kw.get("sources", []), past=kw.get("past", []), now=now)}


def test_lint():
    src = [{"text": "참고 https://a.com/x."}]
    assert check("[a](https://a.com/x/) 그리고 https://a.com/x", sources=src) == set()
    assert check("[a](https://b.com)", sources=src) == {"link"}
    assert check("```\ncurl https://b.com\n```", sources=src) == set()
    assert check("이건 대외비 [확인 필요: 수치]") == {"banned", "todo"}
    assert check("# 큰 제목\n\n<b>x</b>\n\n![a](images/1.jpg)") == {"h1", "html", "image"}
    old = {"title": "새 글 제목!", "created_at": "2026-12-20T07:00:00+09:00"}
    assert check("x", past=[old]) == {"duplicate"}
    assert check("x", past=[{**old, "created_at": "2026-10-01T07:00:00+09:00"}]) == set()


def test_next_slot_keeps_one_post_a_day():
    at = lambda h, m=0: datetime(2026, 12, 28, h, m, tzinfo=KST)
    assert next_slot(at(7), "09:00", set()).day == 28
    assert next_slot(at(8, 30), "09:00", set()).day == 29
    assert next_slot(at(7), "09:00", {"2026-12-28", "2026-12-29"}).day == 30


def test_images_lose_location_and_get_numbered(tmp_path):
    exif = Image.Exif()
    exif[0x010F] = "PhoneMaker"
    exif.get_ifd(0x8825)[1] = "N"
    (tmp_path / "images").mkdir()
    Image.new("RGB", (2400, 1000), "red").save(tmp_path / "images/IMG 1.jpg", exif=exif)
    Image.new("RGBA", (50, 50), (0, 0, 0, 0)).save(tmp_path / "images/b.png")
    images = [{"file": f, "alt": "a"} for f in ("images/IMG 1.jpg", "images/b.png", "images/없음.jpg", "../../etc/passwd")]
    done = prepare_images(tmp_path, images, tmp_path / "out", load_config()["images"])
    assert [d["file"] for d in done] == ["images/01.jpg", "images/02.png", None, None]
    with Image.open(tmp_path / "out/01.jpg") as i:
        assert i.size == (1200, 500) and not i.getexif()
    with Image.open(tmp_path / "out/02.png") as i:
        assert i.convert("RGBA").getpixel((0, 0))[3] == 0


def test_open_pr_script_is_repeatable(tmp_path):
    """진짜 git과 가짜 gh로 PR 스크립트를 두 번 돌립니다."""
    from src.config import ROOT
    run = lambda *a, cwd=None, env=None: subprocess.run(a, cwd=cwd, env=env, check=True, capture_output=True, text=True)
    remote, bin_ = tmp_path / "remote.git", tmp_path / "bin"
    run("git", "init", "-q", "--bare", "-b", "main", str(remote))

    def fresh_clone(name):
        work = tmp_path / name
        run("git", "clone", "-q", str(remote), str(work))
        (work / "posts/p").mkdir(parents=True)
        (work / "posts/p/post.md").write_text("글", "utf-8")
        return work
    bin_.mkdir()
    (bin_ / "gh").write_text('#!/bin/sh\necho "$@" >> "$GH_LOG"\ncase "$2" in\nlist) cat "$GH_PR" 2>/dev/null || true;;\n'
                             'create) echo https://github.com/x/pull/1 | tee "$GH_PR";;\nesac\n')
    (bin_ / "gh").chmod(0o755)
    env = {**os.environ, "PATH": f"{bin_}:{os.environ['PATH']}", "GH_LOG": str(tmp_path / "log"), "GH_PR": str(tmp_path / "pr"),
           "POST": "p", "BRANCH": "draft/p", "TITLE": '제목 "$(touch hacked)"', "BASE": "main", "GITHUB_OUTPUT": str(tmp_path / "o")}
    for name in ("first", "rerun"):
        work = fresh_clone(name)
        run("bash", str(ROOT / "scripts/open_pr.sh"), cwd=work, env=env)
        assert not (work / "hacked").exists()
    assert (tmp_path / "o").read_text() == "url=https://github.com/x/pull/1\n" * 2
    assert (tmp_path / "log").read_text().count("pr create") == 1
    assert run("git", "show", "draft/p:posts/p/post.md", cwd=remote).stdout == "글"


def test_late_approval_moves_the_slot(tmp_path):
    from src.cli import main
    from src.config import ROOT
    for name in ("config.yml", "naver_rules.yml"):
        shutil.copy(ROOT / name, tmp_path)
    folder = tmp_path / "posts/2026-01-01-old"
    folder.mkdir(parents=True)
    (folder / "post.md").write_text("# 제목\r\n\r\n본문 ![그림](images/x.png)", "utf-8")
    meta = {"title": "예전 제목", "tags": [], "summary": "", "created_at": "2026-01-01T07:00:00+09:00",
            "schedule_at": "2026-01-02T09:00:00+09:00", "sources": [], "status": "draft"}
    (folder / "meta.json").write_text(json.dumps(meta), "utf-8")
    assert main(["--root", str(tmp_path), "package", folder.name, "--dist", str(tmp_path / "dist")]) == 0
    saved = json.loads((folder / "meta.json").read_text("utf-8"))
    assert datetime.fromisoformat(saved["schedule_at"]) > datetime.now(KST)
    page = (tmp_path / "dist" / folder.name / "paste.html").read_text("utf-8")
    assert "사진 파일이 없습니다: images/x.png" in page and "파일 없음" in page
