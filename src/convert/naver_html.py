"""마크다운을 스마트에디터에 붙여 넣기 좋은 단순 HTML로 바꿉니다.

어떤 모양으로 바꿀지는 naver_rules.yml이 정합니다. 여기서는 규칙마다 가능한 모양만 구현합니다.
"""
from __future__ import annotations

from html import escape

from markdown_it.tree import SyntaxTreeNode

from .. import md

CHOICES = {
    "heading": {"bold", "tag"}, "code_block": {"lines", "pre", "table"}, "inline_code": {"code", "bold", "plain"},
    "table": {"table", "list"}, "blockquote": {"tag", "plain"}, "list": {"tag", "text"}, "link": {"anchor", "text_url"},
}
CODE_STYLE = "font-family:Consolas,Menlo,monospace;font-size:14px;background-color:#f5f5f5"
CELL_STYLE = "border:1px solid #cccccc;padding:6px"
NBSP = "\u00a0"


def convert(markdown: str, rules: dict) -> str:
    for key, allowed in CHOICES.items():
        if rules.get(key) not in allowed:
            raise ValueError(f"naver_rules.yml의 {key} 값은 {', '.join(sorted(allowed))} 중 하나여야 합니다.")
    blocks = _Converter(rules).blocks(SyntaxTreeNode(md.parse(markdown)))
    gap = "\n<p><br></p>\n" if rules["blank_line_between_blocks"] else "\n"
    return gap.join(blocks)


class _Converter:
    def __init__(self, rules: dict):
        self.rules, self.image_no = rules, 0

    # 블록 -----------------------------------------------------------------
    def blocks(self, node) -> list[str]:
        return [b for child in node.children for b in self.block(child)]

    def block(self, n) -> list[str]:
        if n.type == "paragraph":
            return self.paragraph(n)
        if n.type == "heading":
            text = self.inline(n)
            level = int(n.tag[1])
            if self.rules["heading"] == "tag":
                return [f"<h{level}>{text}</h{level}>"]
            size = self.rules["heading_sizes"].get(level, 16)
            return [f'<p><strong><span style="font-size:{size}px">{text}</span></strong></p>']
        if n.type in ("fence", "code_block"):
            return [self.code(n.content.rstrip("\n"))]
        if n.type == "blockquote":
            inner = self.blocks(n)
            return ["<blockquote>" + "".join(inner) + "</blockquote>"] if self.rules["blockquote"] == "tag" \
                else [b.replace("<p>", "<p>“ ", 1) for b in inner]
        if n.type in ("bullet_list", "ordered_list"):
            return [self.list_tag(n)] if self.rules["list"] == "tag" else ["\n".join(self.list_text(n, 0))]
        if n.type == "table":
            return [self.table(n)]
        if n.type == "hr":
            return ["<hr>"]
        return [f"<p>{escape(n.content)}</p>"] if getattr(n, "content", "") else self.blocks(n)

    def paragraph(self, n) -> list[str]:
        """사진은 문장과 떨어진 자기 줄로 내보냅니다."""
        out, buffer = [], []

        def flush():
            text = "".join(buffer).strip()
            if text.replace("<br>", ""):
                out.append(f"<p>{text}</p>")
            buffer.clear()

        for child in n.children[0].children if n.children else []:
            if child.type == "image":
                flush()
                self.image_no += 1
                marker = self.rules["image_marker"].format(no=f"{self.image_no:02d}", alt=child.content or "설명 없음")
                out.append(f"<p><strong>{escape(marker)}</strong></p>")
            else:
                buffer.append(self.span(child))
        flush()
        return out

    def code(self, text: str) -> str:
        text = text.expandtabs(4)
        if self.rules["code_block"] == "pre":
            return f"<pre><code>{escape(text, quote=False)}</code></pre>"
        lines = []
        for line in text.split("\n"):
            body = line.lstrip(" ")
            lines.append(NBSP * (len(line) - len(body)) + escape(body, quote=False).replace("  ", NBSP * 2))
        joined = "<br>".join(lines)
        if self.rules["code_block"] == "table":
            return f'<table><tbody><tr><td style="{CELL_STYLE};{CODE_STYLE}">{joined}</td></tr></tbody></table>'
        return f'<p style="{CODE_STYLE}">{joined}</p>'

    def list_tag(self, n) -> str:
        tag = "ul" if n.type == "bullet_list" else "ol"
        start = f' start="{n.attrs["start"]}"' if n.attrs.get("start") else ""
        items = []
        for li in n.children:
            parts = [self.inline(c) if c.type == "paragraph" else "".join(self.block(c)) for c in li.children]
            text = "".join(("<br>" if i and c.type == "paragraph" else "") + part
                           for i, (c, part) in enumerate(zip(li.children, parts)))
            items.append(f"<li>{text}</li>")
        return f"<{tag}{start}>{''.join(items)}</{tag}>"

    def list_text(self, n, depth: int) -> list[str]:
        out, number = [], int(n.attrs.get("start", 1))
        for li in n.children:
            bullet = "•" if n.type == "bullet_list" else f"{number}."
            number += 1
            for i, c in enumerate(li.children):
                if c.type in ("bullet_list", "ordered_list"):
                    out += self.list_text(c, depth + 1)
                elif c.type == "paragraph":
                    lead = f"{bullet} " if i == 0 else ""
                    out.append(f"<p>{NBSP * 4 * depth}{lead}{self.inline(c)}</p>")
                else:
                    out += self.block(c)
        return out

    def table(self, n) -> str:
        rows = [[self.inline(cell) for cell in row.children] for part in n.children for row in part.children]
        head, body = rows[0], rows[1:]
        if self.rules["table"] == "table" and len(head) <= self.rules["table_max_columns"]:
            def tr(cells, bold=False):
                return "<tr>" + "".join(
                    f'<td style="{CELL_STYLE}">{f"<strong>{c}</strong>" if bold and c else c}</td>' for c in cells) + "</tr>"
            return f"<table><tbody>{tr(head, True)}{''.join(tr(r) for r in body)}</tbody></table>"
        return "\n".join(f"<p><strong>{r[0]}</strong><br>" +
                         "<br>".join(f"• {h}: {c}" for h, c in zip(head[1:], r[1:])) + "</p>" for r in body)

    # 문장 안 ---------------------------------------------------------------
    def inline(self, n) -> str:
        return "".join(self.span(c) for wrapper in n.children for c in wrapper.children)

    def span(self, n) -> str:
        if n.type == "text":
            return escape(n.content, quote=False)
        if n.type == "softbreak":
            return " "
        if n.type == "hardbreak":
            return "<br>"
        if n.type in ("strong", "em", "s"):
            return f"<{n.type}>{self.children(n)}</{n.type}>"
        if n.type == "code_inline":
            text = escape(n.content, quote=False)
            return {"code": f"<code>{text}</code>", "bold": f"<strong>{text}</strong>", "plain": text}[self.rules["inline_code"]]
        if n.type == "link":
            href, text = escape(str(n.attrs["href"])), self.children(n)
            if self.rules["link"] == "anchor":
                return f'<a href="{href}">{text}</a>'
            return text if text == href else f"{text} ({href})"
        if n.type == "image":      # 목록이나 표 안의 사진
            self.image_no += 1
            return escape(self.rules["image_marker"].format(no=f"{self.image_no:02d}", alt=n.content or "설명 없음"))
        return escape(n.content or "", quote=False)

    def children(self, n) -> str:
        return "".join(self.span(c) for c in n.children)
