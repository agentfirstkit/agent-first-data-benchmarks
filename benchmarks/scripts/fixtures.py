from __future__ import annotations

from dataclasses import dataclass

Tree = dict[str, bytes]


@dataclass(frozen=True)
class Step:
    name: str
    changes: Tree
    # Changes to the expected tree. None means failure with no changes.
    writes: Tree | None


@dataclass(frozen=True)
class Case:
    name: str
    before: Tree
    # None means the script must fail and leave every file untouched.
    after: Tree | None = None
    args: tuple[str, ...] = ()
    # Compare this output as JSON. All other files must match byte for byte.
    json_output: str | None = None
    steps: tuple[Step, ...] = ()
    relative: bool = False
    directories: tuple[str, ...] = ()
