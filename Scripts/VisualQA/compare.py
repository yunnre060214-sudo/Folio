#!/usr/bin/env python3
"""Compare verified Folio XCTest PNGs with a local/private Figma export."""
import argparse
from collections import defaultdict
from hashlib import sha256
from html import escape
import json
import os
from pathlib import Path
import sys
from urllib.parse import quote

from PIL import Image, ImageChops, ImageStat
from capture import choose_states, write_json


def rgb_image(path):
    with Image.open(path) as image:
        return image.convert("RGB")


def pixel_differences(reference, actual):
    """Preserve the original evidence files. Normalize scale for metrics only."""
    sample = actual.resize(reference.size, Image.Resampling.LANCZOS)
    pixels = ImageChops.difference(reference, sample)

    def mean_diff(image):
        return round(sum(ImageStat.Stat(image).mean) / (3 * 255) * 100, 3)

    width, height = reference.size
    return {
        "whole_rgb_mean_difference_percent": mean_diff(pixels),
        # Ignore the status bar and home indicator regions, not dynamic content.
        "content_rgb_mean_difference_percent": mean_diff(pixels.crop((0, 51, width, height - 25))),
    }


def collect(evidence, references):
    boards = choose_states("figma")
    groups = defaultdict(dict)
    for root in evidence:
        if not root.is_dir():
            raise ValueError(f"Evidence directory not found: {root}")
        for index_path in root.rglob("index.json"):
            run = json.loads(index_path.read_text(encoding="utf-8"))
            if run.get("suite") != "figma" or "screenshots" not in run:
                continue
            key = (run["device"], run["runtime"], run["appearance"], run["source_commit"])
            group = groups[key]
            for shot in run["screenshots"]:
                board = shot["state"]
                if board in group:
                    raise ValueError(f"Duplicate evidence for {board} in {key}. Select one run per matrix cell.")
                plan = boards[board]
                if shot["figma_node_id"] != plan["figma_node_id"]:
                    raise ValueError(f"Figma node does not match the checked-in board mapping: {board}")
                candidate = index_path.parent / shot["file"]
                if candidate.resolve() != (index_path.parent / "screenshots" / f"{board}.png").resolve():
                    raise ValueError(f"Unexpected evidence path for {board}: {candidate}")
                if sha256(candidate.read_bytes()).hexdigest() != shot["sha256"]:
                    raise ValueError(f"Evidence hash failed for {candidate}")
                frame = references / f"{board}.png"
                image, reference = rgb_image(candidate), rgb_image(frame)
                actual_size = image.size
                if actual_size != (shot["width"], shot["height"]):
                    raise ValueError(f"Evidence dimensions failed for {candidate}")
                if reference.size != (402, 874):
                    raise ValueError(f"Expected a 402×874 Figma reference: {frame}")
                aspect_ok = abs((image.width / image.height) / (reference.width / reference.height) - 1) <= 0.006
                appearance_ok = shot["effective_appearance"] == plan["reference_appearance"]
                size_ok = (image.width % reference.width == 0 and image.height % reference.height == 0
                           and image.width // reference.width == image.height // reference.height)
                group[board] = {
                    **plan, "board": board, "reference": str(frame), "actual": str(candidate),
                    "evidence_sha256": shot["sha256"], "dimensions": list(actual_size),
                    "reference_dimensions": list(reference.size), "same_aspect_ratio": aspect_ok,
                    "same_logical_size": size_ok, "same_appearance": appearance_ok,
                    "fixture_appearance": shot["effective_appearance"], "review_status": "unreviewed",
                    "originating_capture_complete": run["capture_complete"],
                    "pixel_differences": pixel_differences(reference, image) if aspect_ok and appearance_ok else None,
                }
    if not groups:
        raise ValueError("No Folio Figma screenshot test indexes found.")
    return [{"device": key[0], "runtime": key[1], "requested_appearance": key[2], "source_commit": key[3],
             "captured_count": len(rows), "missing_boards": sorted(boards.keys() - rows.keys()),
             "visual_reviews": [rows[board] for board in boards if board in rows]}
            for key, rows in sorted(groups.items())]


def save_html(path, groups):
    def url(target):
        return quote(os.path.relpath(target, start=path.parent))
    cards = ['''<!doctype html><html lang="zh-Hans"><meta charset="UTF-8">
<title>Folio 逐页对照</title><style>
body{font:16px system-ui;background:#f7f6f1;color:#1b2928;max-width:1120px;margin:32px auto;padding:0 18px}
h1,h2,h3{font-family:serif} nav{display:flex;flex-wrap:wrap;gap:12px} a{color:#00584f}
article{border-top:1px solid #bfc9c4;padding:18px 0}.pair{display:grid;grid-template-columns:1fr 1fr;gap:16px}
figure{margin:0}img{display:block;width:auto;max-width:100%;max-height:760px;object-fit:contain}figcaption{margin:.5rem 0}
</style><h1>Folio 逐页对照</h1><p>左为本地 Figma 导出，右为真实模拟器 XCTest。
待逐页人工核对。数值差异仅供定位，不能代替设计验收。</p>''']
    for i, group in enumerate(groups):
        title = " · ".join([group["device"], group["runtime"].split(".")[-1], group["requested_appearance"]])
        cards.append(f'<h2>{escape(title)}</h2><p>截图 {group["captured_count"]}/78，版本 '
                     f'{escape(group["source_commit"][:12])}。</p><nav>')
        for row in group["visual_reviews"]:
            board = row["board"]
            cards.append(f'<a href="#{i}-{board}">{board}</a>')
        cards.append("</nav>")
        if group["missing_boards"]:
            cards.append("<p>缺图：" + ", ".join(group["missing_boards"]) + "。</p>")
        for row in group["visual_reviews"]:
            board = row["board"]
            title = f'{board} {row["description"]} · Figma {row["figma_node_id"]} · PDF {row["reference_pdf_page"]}'
            metric = row["pixel_differences"]
            note = (f'全屏平均 RGB 差异 {metric["whole_rgb_mean_difference_percent"]}%，'
                    f'去除系统栏后 {metric["content_rgb_mean_difference_percent"]}%'
                    if metric else "主题或宽高比不同，仅供并排检查，不作像素比较")
            if not row["originating_capture_complete"]:
                note += "。来源分片有失败"
            cards.append(f'<article id="{i}-{board}"><h3>{escape(title)}</h3><p>{escape(note)}。</p><div class="pair">')
            for key, label in (("reference", "Figma 参考"), ("actual", "模拟器实拍")):
                target = url(row[key])
                cards.append(f'<figure><figcaption>{label}</figcaption><a href="{target}">'
                             f'<img src="{target}" loading="lazy" alt="{board} {label}"></a></figure>')
            cards.append("</div></article>")
    path.write_text("\n".join(cards), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--evidence", action="append", type=Path, required=True, help="Capture output root, repeatable")
    parser.add_argument("--references", type=Path, required=True, help="Local/private 402×874 A1.png … M6.png references")
    parser.add_argument("--output", type=Path, required=True, help="New review directory (no images are copied)")
    parser.add_argument("--require-complete", action="store_true", help="Exit nonzero for missing boards or failed shards")
    args = parser.parse_args()
    try:
        groups = collect([path.resolve() for path in args.evidence], args.references.resolve())
        args.output.mkdir(parents=True, exist_ok=False)
        write_json(args.output / "review-index.json", {"automated_verdict": None, "groups": groups})
        save_html((args.output / "review.html").resolve(), groups)
        for group in groups:
            print(group["device"], group["requested_appearance"], f'{group["captured_count"]}/78')
        if args.require_complete and any(group["missing_boards"]
                or any(not row["originating_capture_complete"] for row in group["visual_reviews"]) for group in groups):
            return 1
        return 0
    except (ValueError, OSError, KeyError) as error:
        print(f"Unable to build comparison index: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
