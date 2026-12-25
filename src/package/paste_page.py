"""붙여넣기 페이지(paste.html)와 zip. 페이지는 내 컴퓨터에서 여는 파일이고 어디에도 자료를 보내지 않습니다."""
from __future__ import annotations

import json
import shutil
import zipfile
from datetime import datetime
from html import escape
from html.parser import HTMLParser
from pathlib import Path

from ..config import KST
from ..convert.naver_html import convert
from .app_data import write_app_data
from .images import prepare_images

WEEKDAYS = "월화수목금토일"
TEMPLATE = Path(__file__).with_name("paste_page.html")


class _Text(HTMLParser):
    """서식 없는 복사용 글자."""
    def __init__(self):
        super().__init__()
        self.out: list[str] = []

    def handle_starttag(self, tag, attrs):
        if tag == "br":
            self.out.append("\n")
        elif tag == "li":
            self.out.append("\n• ")
        elif tag == "td":
            self.out.append(" | ")

    def handle_endtag(self, tag):
        if tag in {"p", "h2", "h3", "h4", "pre", "tr", "ul", "ol", "blockquote"}:
            self.out.append("\n")

    def handle_data(self, data):
        self.out.append(data)


def to_text(html: str) -> str:
    parser = _Text()
    parser.feed("".join(html.split("\n")) if "<pre>" not in html else html)
    lines = "".join(parser.out).split("\n")
    kept = [line.rstrip() for i, line in enumerate(lines) if line.strip() or (i and lines[i - 1].strip())]
    return "\n".join(kept).strip()


def _script_json(value) -> str:
    """</script>나 <!--로 스크립트가 끊기지 않게 합니다."""
    return json.dumps(value, ensure_ascii=False).replace("<", "\\u003c").replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")


def build_package(path: Path, post: dict, issues: list[dict], cfg: dict, rules: dict, dist: Path) -> tuple[Path, Path]:
    out = dist / path.name
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    images = prepare_images(path, post["images"], out / "images", cfg["images"])
    body = convert(post["body_markdown"], rules)
    text = to_text(body)
    write_app_data(path, post, body, text, images, issues, out / "images")
    when = datetime.fromisoformat(post["schedule_at"]).astimezone(KST)

    blog = cfg["blog"].get("naver_id")
    fills = {
        "TITLE": escape(post["title"]),
        "WHEN": f"{when.month}월 {when.day}일({WEEKDAYS[when.weekday()]}) {when:%H:%M}",
        "BLOG_URL": escape(f"https://blog.naver.com/{blog}" if blog else "https://blog.naver.com/"),
        "TAGS": escape(" ".join(f"#{t}" for t in post["tags"])),
        "ISSUES": "" if not issues else '<section class="warn"><h2>올리기 전에 확인할 것</h2><ul>'
                  + "".join(f"<li>{escape(i['message'])}</li>" for i in issues) + "</ul></section>",
        "IMAGES": _image_step(images),
        "BODY": body,
        "DATA": _script_json({"title": post["title"], "tags": " ".join(f"#{t}" for t in post["tags"]),
                              "html": body, "text": text}),
    }
    page = TEMPLATE.read_text("utf-8")
    head, *rest = page.split("{{")
    for piece in rest:          # 채운 글 안의 {{ }}를 다시 해석하지 않도록 한 번만 훑습니다.
        key, _, tail = piece.partition("}}")
        head += fills[key] + tail
    (out / "paste.html").write_text(head, "utf-8")
    shutil.copy(path / "post.md", out / "post.md")

    archive = dist / f"{path.name}.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(out.rglob("*")):
            if f.is_file():
                z.write(f, f"{path.name}/{f.relative_to(out).as_posix()}")
    return out, archive


def _image_step(images: list[dict]) -> str:
    if not images:
        return "<p>이 글에는 사진이 없습니다. 넣고 싶은 사진이 있으면 에디터에서 바로 올리세요.</p>"
    cards = []
    for i in images:
        picture = f'<img src="{escape(i["file"])}" alt="">' if i["file"] else '<div class="missing">파일 없음</div>'
        cards.append(f'<figure>{picture}<figcaption><b>사진 {i["no"]:02d}</b> {escape(i["alt"])}</figcaption></figure>')
    return ("<p>본문의 사진 표시 줄마다 <code>images</code> 폴더의 같은 번호 사진을 올리고, 그 줄을 지우세요.</p>"
            f'<div class="photos">{"".join(cards)}</div>')
