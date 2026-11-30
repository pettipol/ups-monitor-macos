"""Check both languages, in-page navigation and local and project resources."""

from html.parser import HTMLParser
from pathlib import Path
import re
from urllib.parse import unquote, urlsplit


ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "site"
PROJECT = "/pettipol/ups-monitor-macos/"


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
                continue
            target = (path.parent / unquote(url.path)).resolve() if url.path else path
            assert target.is_relative_to(SITE), ref
            if target.is_dir():
                target = target / "index.html"
            assert target.is_file(), f"{path.name}: {ref}"
            if target in pages:
                linked_pages.add(target)
                assert not url.fragment or unquote(url.fragment) in pages[target].ids, ref
        assert set(pages) - {path} <= linked_pages, "missing language switch"
    print("Both languages, project links, assets and navigation verified.")


if __name__ == "__main__":
    main()
