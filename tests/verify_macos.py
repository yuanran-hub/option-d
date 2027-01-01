"""Verify the release after a real DMG copy. All writes use a temporary profile."""
import argparse
import json
import os
from pathlib import Path
import platform
import plistlib
import subprocess
import tempfile
from zipfile import ZipFile


def check_bundle(app):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    source = Path(__file__).resolve().parents[1]
    for bundle, info in ((app, source / "Info.plist"),
                         (app / "Contents/Helpers/阅读生词本.app", source / "book/Info.plist")):
        meta = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
        assert meta == plistlib.loads(info.read_bytes())
        binary = bundle / "Contents/MacOS" / meta["CFBundleExecutable"]
        arch = subprocess.check_output(["xcrun", "lipo", "-archs", binary], text=True)
        assert set(arch.split()) == {"arm64", "x86_64"}
    rt = app / "Contents/Resources/runtime"
    graph = app / "Contents/Helpers/阅读生词本.app/Contents/Resources/WordMap.html"
    assert graph.read_bytes() == (source / "book/WordMap.html").read_bytes()
    assert not any(app.rglob("MapSeeds.json"))
    assert not any(app.rglob("查词自动收录.*"))
    assert {p.name for p in (rt / "data").iterdir()} == {"dictionary.sqlite", "examples.sqlite"}
    assert not any(app.rglob("records.sqlite"))
    for arch in ("aarch64", "x86_64"):
        assert (rt / arch / "bin/python3.12").is_file()
    return rt


def check_worker(rt, cpu, profile):
    profile.mkdir()
    # No dependencies or dictionary from the build computer's environment.
    env = dict(PATH="/usr/bin:/bin", HOME=str(profile), PYTHONNOUSERSITE="1",
               SSL_CERT_FILE="/etc/ssl/cert.pem", IELTS_LOOKUP_TEST_ROOT=str(profile))

    def run(*args, request=None):
        return subprocess.check_output([rt / cpu / "bin/python3.12", "-B", *args],
                                       text=True, input=request, env=env, timeout=60)

    def lookup(**kw):
        payload = json.dumps(dict(kw, id="check")) + "\n"
        return [json.loads(s) for s in run(rt / "backend.py", "--serve", request=payload).splitlines()]

    result, saved = lookup(term="policies", context="The new policies took effect today.")
    assert result["lemma"] == "policy" and result["translation"] and saved["document_updated"]
    text = "She turned the offer down after reading the contract."
    scan, = lookup(action="scan", text=text)
    assert any(c.get("parts") == [1, 4] and c["lemma"] == "turn down" for c in scan["choices"])
    result, saved = lookup(term="turned down", context=text, parts=[1, 4])
    assert result["lemma"] == "turn down" and "拒绝" in result["translation"] and saved["document_updated"]

    def entries():
        data = json.loads((profile / "Reading/查词自动收录.json").read_text(encoding="utf-8"))
        return {word["lemma"]: word for word in data["entries"]}

    assert entries()["turn down"]["contexts"][0]["text"] == text
    sentence = "The court validated the claim."
    for hint in ("validate", "validated", "validate"):
        result, saved = lookup(term="validated", context=sentence, parts=[2], lemma_hint=hint)
        assert result["lemma"] == hint and saved["lemma"] == "validate"
        assert saved["document_updated"]
    assert "validated" not in entries()
    assert len(entries()["validate"]["contexts"]) == 1
    assert entries()["validate"]["contexts"][0]["occurrences"] == [{"parts": [2]}]
    assert entries()["validate"]["translation"].count("经过验证的") == 1
    for action in ("delete", "undo"):
        run(rt / "book/book_edit.py", profile, action, "turn down", "test-token")
        assert ("turn down" in entries()) == (action == "undo")
    with ZipFile(profile / "Reading/查词自动收录.docx") as doc:
        assert doc.testzip() is None and b"turn down" in doc.read("word/document.xml")
    run(rt / "book/book_backup.py", profile, profile / "backup.zip")
    with ZipFile(profile / "backup.zip") as archive:
        assert archive.testzip() is None
        assert "Reading/.查词数据/records.sqlite" in archive.namelist()
        for ext in ("docx", "json", "html"):
            assert f"Reading/查词自动收录.{ext}" in archive.namelist()
    print(cpu, "lookup, phrase selection, collection, delete, undo, exports and backup passed")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("image", type=Path)
    parser.add_argument("--both", action="store_true", help="Run both workers on Apple silicon with Rosetta")
    args = parser.parse_args()
    subprocess.run(["hdiutil", "verify", "-quiet", args.image], check=True)
    with tempfile.TemporaryDirectory() as d:
        base = Path(d)
        mount = base / "volume"
        mount.mkdir()
        app = base / "Mac #1 100% 测试" / "查词.app"
        app.parent.mkdir()
        subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint",
                        mount, args.image], check=True, stdout=subprocess.DEVNULL)
        try:
            assert os.readlink(mount / "Applications") == "/Applications"
            subprocess.run(["ditto", mount / "查词.app", app], check=True)
        finally:
            subprocess.run(["hdiutil", "detach", mount, "-quiet"], check=True)
        rt = check_bundle(app)
        native = "aarch64" if platform.machine() == "arm64" else "x86_64"
        for cpu in (("aarch64", "x86_64") if args.both else (native,)):
            check_worker(rt, cpu, base / cpu)
        check_bundle(app)


if __name__ == "__main__":
    main()
