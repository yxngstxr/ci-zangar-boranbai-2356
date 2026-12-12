"""Build REPORT.pdf (and docs/diagrams/architecture.png) from REPORT.md with Microsoft Edge headless.

pip install markdown
python scripts/build-report.py
"""

import pathlib
import subprocess
import tempfile

import markdown

ROOT = pathlib.Path(__file__).resolve().parent.parent
EDGE = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
CSS = (
    "body{font-family:Segoe UI,Arial,sans-serif;font-size:10.5pt;line-height:1.4}"
    "table{border-collapse:collapse;width:100%;margin:8px 0}"
    "td,th{border:1px solid #999;padding:3px 6px;vertical-align:top;font-size:9.5pt}th{background:#eee}"
    "img{max-width:100%}code{background:#f3f3f3;font-size:9pt}h1,h2,h3{page-break-after:avoid}"
)


def edge(*args):
    # a private profile makes Edge start its own process, so it does not hand over to a running window
    with tempfile.TemporaryDirectory() as profile:
        subprocess.run(  # noqa: S603 (fixed Edge path, arguments built here)
            [EDGE, "--headless=new", "--disable-gpu", "--no-pdf-header-footer", f"--user-data-dir={profile}", *args],
            check=True,
            timeout=120,
        )


def main():
    svg = ROOT / "docs/diagrams/architecture.svg"
    edge(f"--screenshot={ROOT / 'docs/diagrams/architecture.png'}", "--window-size=1400,800", svg.as_uri())
    body = markdown.markdown((ROOT / "REPORT.md").read_text(encoding="utf-8"), extensions=["tables", "fenced_code"])
    head = f"<meta charset='utf-8'><base href='{ROOT.as_uri()}/'><style>{CSS}</style>"
    html = f"<html><head>{head}</head><body>{body}</body></html>"
    with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as f:
        f.write(html)
    edge(f"--print-to-pdf={ROOT / 'REPORT.pdf'}", pathlib.Path(f.name).as_uri())
    print("written REPORT.pdf and docs/diagrams/architecture.png")


if __name__ == "__main__":
    main()
