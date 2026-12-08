"""Check both languages, in-page navigation and local and project resources."""

from html.parser import HTMLParser
from pathlib import Path
import re
from urllib.parse import unquote, urlsplit


ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "site"
PROJECT = "/pettipol/ups-monitor-macos/"
PUBLIC_DOWNLOADS = {
    "releases/download/v0.1.0-preview.6/": {
        "UPS-Monitor-0.1.0-preview.6-macOS-arm64.dmg",
        "UPS-Monitor-0.1.0-preview.6-macOS-arm64.dmg.sha256",
        "ups-monitor-macos-0.1.0-preview.6-source.tar.gz",
        "ups-monitor-macos-0.1.0-preview.6-source.tar.gz.sha256",
    },
}


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.language = ""
        self.ids = set()
        self.references = []
        self.headings = 0

    def handle_starttag(self, tag, attrs):
        fields = dict(attrs)
        if tag == "html":
            self.language = fields.get("lang")
        if tag == "h1":
            self.headings += 1
        if "id" in fields:
            assert fields["id"] not in self.ids, f"duplicate id {fields['id']}"
            self.ids.add(fields["id"])
        if tag == "img":
            assert "alt" in fields and fields.get("src"), "image lacks alt or src"
        for key in ("href", "src"):
            if key in fields:
                self.references.append(fields[key])


def main():
    pages = {}
    for language, name in (("en", "index.html"), ("it", "it/index.html")):
        path = SITE / name
        page = Page()
        page.feed(path.read_text(encoding="utf-8"))
        page.close()
        assert page.language == language and page.headings == 1, name
        pages[path] = page
    for path, page in pages.items():
        linked_pages = set()
        asset_counts = {name: 0 for names in PUBLIC_DOWNLOADS.values() for name in names}
        for ref in page.references:
            url = urlsplit(ref)
            if url.scheme or url.netloc:
                assert url.scheme == "https" and url.netloc, ref
                if url.hostname == "github.com" and url.path.startswith(PROJECT):
                    route = unquote(url.path.removeprefix(PROJECT))
                    if route.startswith("blob/main/"):
                        assert (ROOT / route.removeprefix("blob/main/")).is_file(), ref
                    if route.startswith(("releases/tag/", "releases/download/")):
                        tag = route.split("/")[2]
                        assert re.fullmatch(r"v\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?", tag), ref
                    if route.startswith("releases/download/"):
                        matches = [prefix for prefix in PUBLIC_DOWNLOADS if route.startswith(prefix)]
                        assert len(matches) == 1, f"unknown public release download: {ref}"
                        prefix = matches[0]
                        filename = route.removeprefix(prefix)
                        assert filename in PUBLIC_DOWNLOADS[prefix], f"unexpected public release asset: {ref}"
                        asset_counts[filename] += 1
                continue
            target = (path.parent / unquote(url.path)).resolve() if url.path else path
            assert target.is_relative_to(SITE), ref
            if target.is_dir():
                target = target / "index.html"
            assert target.is_file(), f"{path.name}: {ref}"
            if target in pages:
                linked_pages.add(target)
                assert not url.fragment or unquote(url.fragment) in pages[target].ids, ref
        assert all(count == 1 for count in asset_counts.values()), f"{path.name}: expected each public asset link once"
        assert set(pages) - {path} <= linked_pages, "missing language switch"
    print("Both languages, project links, assets and navigation verified.")


if __name__ == "__main__":
    main()
