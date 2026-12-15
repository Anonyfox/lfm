"""Single-product variants of the regression guard fixtures."""
import json
from pathlib import Path
import re
import shutil
import zipfile


def fixtures(paths):
    page, site, form, book, sheet, docs, decks = map(Path, paths.decode().splitlines())
    # The guard's 204-page paperback loses one spread in each of two chapters.
    for i, lines in enumerate([44, 44, 53, 53], 1):
        chapter = book / f"deliverables/book/chapters/{i:02}.md"
        chapter.write_text("".join(chapter.read_text().splitlines(True)[:lines]))

    def configure(d, kind, edit):
        cfg = d / "lfm.json"
        value = json.loads(cfg.read_text())
        edit(value["deliverables"][kind])
        cfg.write_text(json.dumps(value))

    configure(form, "printable", lambda p: p.pop("variants"))
    (form / "deliverables/printable/printable.html").write_text(
        '<section data-part="Log"><h1>Kitchen</h1><p>Log</p></section>')
    configure(docs, "document", lambda p: p.update(papers={"en": ["letter"]}))
    doc = docs / "deliverables/document"
    for filename in ["invoice.md", "program.md"]:
        (doc / "en" / filename).unlink()
    concept = doc / "concept.md"
    concept.write_text(re.sub(r"^\| (invoice|program) .+\n", "", concept.read_text(), flags=re.M))
    deck = decks / "deliverables/deck"
    shutil.rmtree(deck / "de")
    (deck / "listing.de.md").unlink()
    path = sheet / "deliverables/spreadsheet/workbook.json"
    workbook = json.loads(path.read_text())
    workbook.update(editions=workbook["editions"][:1], datasets={})
    path.write_text(json.dumps(workbook))
    return page, site, form, book, sheet, docs, decks


def products(form, book, sheet, docs, decks, *, row, compile_product):
    def measure(d, kind, target, guard, ext):
        def check(_):
            if kind == "book":
                folder = d / "distribution/book"
                if not all((folder / f).is_file() for f in ["harbour.pdf", "harbour.epub"]):
                    raise ValueError("missing edition")
                pdf = folder / "paperback-interior.pdf"
            elif kind == "printable":
                pdf, = (d / "output").rglob("*.pdf")
            else:
                files = list((d / "output").rglob("*" + ext))
                for archive in (d / "output").rglob("*.zip"):
                    with zipfile.ZipFile(archive) as z:
                        files.extend(f for f in z.namelist() if f.endswith(ext))
                if len(files) != 1:
                    raise ValueError(files)
                return
            pages = max(map(int, re.findall(rb"/Count\s+(\d+)", pdf.read_bytes())))
            if pages != (200 if kind == "book" else 1):
                raise ValueError(f"{kind} has {pages} pages")

        row(ext, target, lambda: compile_product(d, kind), check=check, guard=guard, cold=d)

    measure(form, "printable", "~1", "1000*", "printable")
    measure(book, "book", "~200", "2000*", "book")
    measure(sheet, "spreadsheet", "20", "180*", ".xlsx")
    measure(docs, "document", "20", "250*", ".docx")
    measure(decks, "deck", "20", "1000*", ".pptx")
