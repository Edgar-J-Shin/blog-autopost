"""PR에 직접 넣은 사진 정리: 위치 정보 등 EXIF 제거, 가로 1,200px 이하, 본문 순서대로 01, 02 이름."""
from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageOps


def prepare_images(post_dir: Path, images: list[dict], out: Path, cfg: dict) -> list[dict]:
    result = []
    for no, image in enumerate(images, 1):
        source = (post_dir / image["file"]).resolve()
        if not source.is_relative_to(post_dir.resolve()) or not source.is_file():
            result.append({"no": no, "file": None, "alt": image["alt"], "original": image["file"]})
            continue
        out.mkdir(parents=True, exist_ok=True)
        with Image.open(source) as opened:
            picture = ImageOps.exif_transpose(opened)
            keep_png = opened.format == "PNG"
            if picture.width > cfg["max_width"]:
                picture = picture.resize((cfg["max_width"], round(picture.height * cfg["max_width"] / picture.width)))
            # 새 이미지에 픽셀만 옮겨 원본의 부가 정보를 모두 버립니다.
            mode = "RGBA" if keep_png else "RGB"
            clean = Image.new(mode, picture.size)
            clean.paste(picture.convert(mode))
            name = f"{no:02d}.{'png' if keep_png else 'jpg'}"
            if keep_png:
                clean.save(out / name, optimize=True)
            else:
                clean.save(out / name, quality=cfg["jpeg_quality"], optimize=True)
        result.append({"no": no, "file": f"images/{name}", "alt": image["alt"], "original": image["file"]})
    return result
