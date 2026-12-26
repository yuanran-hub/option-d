"""Build compact, directly searchable Mac dictionaries without changing user data."""
from contextlib import closing
from itertools import zip_longest
from pathlib import Path
import sqlite3
import sys


def build(source, destination, tables):
    # Use a clustered primary key instead of duplicating the spelling in a rowid index.
    # Feed it in key order and compact once at build time, never on first launch.
    if destination.exists():
        raise FileExistsError(destination)
    with closing(sqlite3.connect(destination, uri=True)) as db:
        db.execute("PRAGMA page_size=16384")
        db.execute("ATTACH DATABASE ? AS original", (source.resolve().as_uri() + "?mode=ro",))
        for name, columns, sort in tables:
            db.execute(f"CREATE TABLE {name} {columns}")
            db.execute(f"INSERT INTO {name} SELECT * FROM original.{name} ORDER BY {sort}")
        if source.name == "dictionary.sqlite":
            # Multiple lemmas can share a spelling. Preserve their original ordering.
            db.execute("CREATE INDEX variant_form ON variants(form)")
        db.commit()
        db.execute("VACUUM main")
        if db.execute("PRAGMA main.integrity_check").fetchall() != [("ok",)]:
            raise ValueError(f"Integrity check failed for {source.name}")
        for name, _, sort in tables:
            source_rows = db.execute(f"SELECT * FROM original.{name} ORDER BY {sort}")
            copy_rows = db.execute(f"SELECT * FROM main.{name} ORDER BY {sort}")
            if any(a != b for a, b in zip_longest(source_rows, copy_rows)):
                raise ValueError(f"Content changed while packing {name}")


def pack(data, destination):
    build(data / "dictionary.sqlite", destination / "dictionary.sqlite", [
        ("words", "(word TEXT PRIMARY KEY COLLATE NOCASE, phonetic TEXT, translation TEXT, "
                  "definition TEXT, exchange TEXT) WITHOUT ROWID", "word"),
        ("variants", "(form TEXT COLLATE NOCASE, lemma TEXT)", "rowid"),
    ])
    build(data / "examples.sqlite", destination / "examples.sqlite", [
        ("examples", "(lemma TEXT PRIMARY KEY, payload TEXT NOT NULL) WITHOUT ROWID", "lemma"),
    ])


if __name__ == "__main__":
    pack(Path(sys.argv[1]), Path(sys.argv[2]))
