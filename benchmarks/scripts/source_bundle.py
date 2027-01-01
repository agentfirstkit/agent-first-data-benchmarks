"""Prepare a restricted source archive without user Cargo settings or credentials."""

from pathlib import Path
import re
import subprocess
import sys
import tarfile

if sys.argv[2:3] == ["--assess"]:
    with tarfile.open(sys.argv[1], "w") as archive:
        guest = "benchmarks/scripts/linux_guest.sh"
        archive.add(guest, "src/" + guest, recursive=False)
        for source in Path("benchmarks/scripts").glob("*.py"):
            archive.add(source, "src/" + str(source), recursive=False)
        for i, file in enumerate(sys.argv[3:]):
            path = Path(file)
            if not path.is_file() or path.is_symlink():
                raise ValueError("Expected a regular trial log")
            archive.add(path, f"src/logs/{i}.jsonl", recursive=False)
    sys.exit(0)

registry = Path.home() / ".cargo/registry"
index = registry / "index/index.crates.io-1949cf8c6b5b557f"
files = (
    subprocess.check_output(["git", "ls-files", "--cached", "-z", "."])
    .decode()
    .split("\0")
)
packages = re.findall(
    r'^name = "([^"]+)"\nversion = "([^"]+)"\nsource = "registry',
    Path("Cargo.lock").read_text(),
    re.M,
)
with tarfile.open(sys.argv[1], "w") as archive:
    if len(sys.argv) == 3:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        from tart_vm import add_reviewed

        def add(path, dest):
            if path.is_symlink() or not path.is_file():
                raise ValueError(f"Expected regular file: {path}")
            archive.add(path, "src/" + dest, recursive=False)

        add_reviewed(add, Path(sys.argv[2]))
    for name in files:
        if name and Path(name).is_file() and not name.startswith(".cargo/"):
            archive.add(name, "src/" + name, recursive=False)
    paths = {index / "config.json"}
    for name, version in packages:
        if len(name) <= 2:
            prefix = str(len(name))
        elif len(name) == 3:
            prefix = "3/" + name[0]
        else:
            prefix = name[:2] + "/" + name[2:4]
        paths.add(index / ".cache" / prefix / name)
        paths.add(registry / "cache" / index.name / f"{name}-{version}.crate")
    for path in sorted(paths):
        if path.is_file():
            archive.add(path, Path("cargo/registry") / path.relative_to(registry))
