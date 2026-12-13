"""Reproducible, build-time-only assets. Folio never downloads fonts at runtime."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote
import subprocess

from namespace_fonts import namespace_font


ROOT = Path(__file__).resolve().parents[1]
ORIGINALS = ROOT / "Tools" / "Typography"
DESTINATION = ROOT / "Folio" / "Typography"
REVISION = "97b86ff6f36da243cc5de16185f9e82eebec2970"
# The two large CJK originals are fetched from one immutable revision, then cached
# locally. Other assets and all four original SIL OFL notices live in the checkout.
REMOTE = {
    "NotoSansSC.ttf": ("notosanssc", "NotoSansSC[wght].ttf"),
    "NotoSerifSC.ttf": ("notoserifsc", "NotoSerifSC[wght].ttf"),
}
ORIGINAL_HASHES = {
    "DMSans.ttf": "8cd08d97e89c24d0aa92edd2f0f4c8ee6195eee9b7c9f154865a58b02f0c1c0d",
    "Newsreader.ttf": "8a08d13f8a6c0d51be379a60af84f945f65369a67e509ee3c3bdcc421254d7c1",
    "NotoSansSC.ttf": "a3041811a78c361b1de50f953c805e0244951c21c5bd412f7232ef0d899af0da",
    "NotoSerifSC.ttf": "050080d9255a86808f2945bffac582b31ef32bc36411ce29563b4961670c66f9",
}
ASSETS = {
    "FolioUIDMSans.ttf": "d6f4ce5325cc4e89f6144197bf27e11871b52973b601f679445b2e212743f09d",
    "FolioUINewsreader.ttf": "9c92d2092f1d61ec9c5eaf13740dc5db1aced044a6325a6b0f2d0e4a2ef42783",
    "FolioUINotoSansSC.ttf": "51bc0cc135f3720489708ff41aac394dd810f1079e6e97f7f61d9fd59c6c0852",
    "FolioUINotoSerifSC.ttf": "a523e8e4ca66f5aefcb95fc0e14971b12499f53f9a08d8d9a83338d5a78265f6",
    "dmsans-OFL.txt": "9af36190332437f5ecd09974de43c1f7c77a310a996cdd8ceb25628b458840e1",
    "newsreader-OFL.txt": "fdfad38143ec470553cae82a1e45320bdd1b9ec70415d37bd0171051d8a4ded8",
    "notosanssc-OFL.txt": "1c05c68c34f9708415aada51f17e1b0092d2cea709bf4a94cd38114f9e73d7d9",
    "notoserifsc-OFL.txt": "5e0da210fb04058a8c0087985d2d456b931c2579811a49655721d3cf0c36b6d6",
}


def verify(path, name, hashes=ASSETS):
    if sha256(path.read_bytes()).hexdigest() != hashes[name]:
        raise ValueError("Unexpected contents in " + str(path) + "; restore the pinned original before building.")


def fetch_original(name):
    path = ORIGINALS / name
    if path.exists() or name not in REMOTE:
        verify(path, name, ORIGINAL_HASHES)
        return
    folder, filename = REMOTE[name]
    url = f"https://raw.githubusercontent.com/google/fonts/{REVISION}/ofl/{folder}/{quote(filename)}"
    with TemporaryDirectory(dir=ORIGINALS, prefix=".folio-font-") as directory:
        temp = Path(directory) / filename
        subprocess.run(["curl", "--fail", "--silent", "--show-error", "--location",
                        "--proto", "=https", "--proto-redir", "=https", "--retry", "3",
                        "--max-time", "150", "--output", str(temp), url], check=True)
        verify(temp, name, ORIGINAL_HASHES)
        if not path.exists():
            temp.replace(path)
        verify(path, name, ORIGINAL_HASHES)


def prepare(name):
    path = DESTINATION / name
    if not name.endswith(".ttf"):
        verify(path, name)
        return
    original = name.removeprefix("FolioUI")
    fetch_original(original)
    if not path.exists():
        with TemporaryDirectory(dir=DESTINATION, prefix=".folio-build-") as directory:
            font = Path(directory) / name
            font.write_bytes(namespace_font((ORIGINALS / original).read_bytes()))
            verify(font, name)
            if not path.exists():
                font.replace(path)
    verify(path, name)


if __name__ == "__main__":
    with ThreadPoolExecutor(max_workers=2) as pool:
        list(pool.map(prepare, ASSETS))
    print("Verified Folio typefaces and original OFL notices")
