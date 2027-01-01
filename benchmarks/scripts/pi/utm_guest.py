"""Manage an isolated UTM QEMU test clone. Never change or start the template."""

import base64
from contextlib import contextmanager
import json
import subprocess
import threading
import time
import uuid

# UTM mutates one shared library. Serialize its edits, not guest work or billing.
LIBRARY = threading.RLock()
POWERSHELL = r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
ISOLATE = """
on run argv
  set guestID to item 1 of argv
  set cloneName to item 2 of argv
  tell application "UTM"
    set vmRef to virtual machine id guestID
    if name of vmRef is not cloneName or status of vmRef is not stopped then error "Wrong clone or state"
    set cfg to configuration of vmRef
    set extras to qemu additional arguments of cfg
    if (count extras) > 0 then error "Expected a test image without extra QEMU arguments"
    update configuration of vmRef with {class:qemu configuration, network interfaces:{}, directory share mode:«constant QeSmSmOf», «class SrPt»:{}}
    set cfg to configuration of vmRef
    set nics to network interfaces of cfg
    set ports to «class SrPt» of cfg
    if (count nics) > 0 or (count ports) > 0 or directory share mode of cfg is not «constant QeSmSmOf» then error "Isolation failed"
  end tell
end run
"""


def ctl(*args, timeout=60, data=None, check=True):
    return subprocess.run(["utmctl", *args], input=data if data is not None else b"",
                          capture_output=True, timeout=timeout, check=check)


def status(vm):
    # A concurrent start can briefly make the application's status query
    # unavailable. Retry only reads, never an ambiguous clone/start command.
    with LIBRARY:
        for delay in (0, 1, 2, 4):
            if delay:
                time.sleep(delay)
            result = ctl("status", vm, check=False)
            if result.returncode == 0 and result.stdout.strip():
                return result.stdout.decode().strip()
        raise RuntimeError("UTM status unavailable: " + result.stderr.decode(errors="replace")[:400])


def ps(vm, script, timeout=60):
    source = ("$ErrorActionPreference='Stop';$ProgressPreference='SilentlyContinue';"
              "[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);" + script)
    result = ctl("exec", vm, "--cmd", POWERSHELL, "-NonInteractive", "-NoProfile", "-EncodedCommand",
                 base64.b64encode(source.encode("utf-16le")).decode(), timeout=timeout, check=False)
    if result.returncode:
        raise RuntimeError((result.stdout + result.stderr).decode(errors="replace")[:1300])
    return result.stdout.decode("utf-8-sig").strip()


def identify(name):
    # Use the same UTM inventory for names and UUIDs. The AppleScript name
    # lookup can transiently lose its connection during parallel guest starts.
    with LIBRARY:
        for delay in (0, 1, 2, 4):
            if delay:
                time.sleep(delay)
            result = ctl("list", check=False)
            if result.returncode:
                continue
            rows = (line.split(None, 2) for line in result.stdout.decode().splitlines())
            ids = [row[0] for row in rows if len(row) == 3 and row[2] == name]
            if len(ids) > 1:
                raise RuntimeError("Multiple UTM guests match the name")
            if ids:
                return str(uuid.UUID(ids[0])).upper()
        raise RuntimeError("Cannot identify UTM guest " + name)


def isolate(vm, name):
    # This operation only sets and verifies the same isolation properties on
    # the named stopped clone. Retrying it cannot clone or start another VM.
    for delay in (0, 1, 2, 4):
        if delay:
            time.sleep(delay)
        try:
            subprocess.run(["osascript", "-e", ISOLATE, vm, name], capture_output=True, check=True, timeout=120)
            return
        except subprocess.CalledProcessError as error:
            if delay == 4 or not any(tag in (error.stderr or b"") for tag in (b"(-600)", b"(-609)")):
                raise RuntimeError((error.stderr or b"").decode(errors="replace")[:500]) from error


@contextmanager
def clone(base, *, keep=False, journal=None):
    name = "afdata-" + uuid.uuid4().hex
    vm = None
    record = None
    try:
        with LIBRARY:
            if status(base) != "stopped":
                raise RuntimeError("Select a stopped Windows test template")
            origin = identify(base)
            print(f"Creating UTM test clone {name}", flush=True)
            result = ctl("clone", origin, "--name", name, timeout=600, check=False)
            if result.returncode:
                raise RuntimeError(result.stderr.decode(errors="replace")[:500])
            clone_id = identify(name)
            if clone_id == origin:
                raise RuntimeError("Clone identity matches the template")
            vm = clone_id
            if journal is not None:
                journal.mkdir(exist_ok=True)
                record = journal / (name + ".json")
                record.write_text(json.dumps(dict(vm=vm, name=name)))
            isolate(vm, name)
        yield (vm, name) if keep else vm
        if keep and status(vm) == "stopped":
            vm = None
    finally:
        if vm:
            remove(vm, name)
        if record:
            record.unlink(missing_ok=True)


def recover(journal, protected):
    """Called under the controller lock. Never power off a running machine."""
    for record in sorted(journal.glob("*.json")):
        item = json.loads(record.read_bytes())
        name = item["name"]
        if (record.stem != name or name != "afdata-" + uuid.UUID(name[7:]).hex
                or item["vm"] in protected):
            raise RuntimeError("Invalid test clone record")
        remove(item["vm"], name)
        record.unlink()


def remove(vm, name):
    with LIBRARY:
        if not name.startswith("afdata-") or identify(name) != vm or status(vm) != "stopped":
            raise RuntimeError(f"Check test clone {name} before cleanup")
        ctl("delete", vm, timeout=180)
        print(f"Removed UTM test clone {name}", flush=True)


@contextmanager
def boot(vm, *, staging_name=None):
    if status(vm) != "stopped":
        raise RuntimeError("Expected a stopped clone")
    try:
        flags = ["--disposable"]
        if staging_name:
            if not staging_name.startswith("afdata-") or identify(staging_name) != vm:
                raise RuntimeError("Refusing to stage outside the temporary clone")
            flags = []
        with LIBRARY:
            result = ctl("start", vm, *flags, check=False, timeout=120)
        if result.returncode:
            raise RuntimeError(result.stderr.decode(errors="replace")[:500])
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline:
            if status(vm) == "stopped":
                raise RuntimeError("UTM guest stopped at boot")
            try:
                if ps(vm, "$PSVersionTable.PSVersion.ToString()", timeout=12).startswith("5.1."):
                    break
            except (RuntimeError, subprocess.TimeoutExpired):
                pass
            time.sleep(3)
        else:
            raise RuntimeError("Windows PowerShell 5.1 or QEMU Guest Agent unavailable")
        yield vm
    finally:
        if status(vm) != "stopped":
            with LIBRARY:
                ctl("stop", vm, "--request", check=False)
            for _ in range(25):
                if status(vm) == "stopped":
                    break
                time.sleep(1)
            else:
                ctl("stop", vm, "--force")
                for _ in range(15):
                    if status(vm) == "stopped":
                        break
                    time.sleep(1)


def check(base):
    with clone(base) as vm, boot(vm):
        print(ps(vm, r"""
[ordered]@{
  OS=[Environment]::OSVersion.Version.ToString()
  PowerShell=$PSVersionTable.PSVersion.ToString()
  Arch=$env:PROCESSOR_ARCHITECTURE
  Tools=@(Get-Command -ErrorAction SilentlyContinue tar.exe,python.exe,node.exe,cargo.exe | ForEach-Object Name)
  Agent=(Get-Service QEMU-GA).Status.ToString()
} | ConvertTo-Json -Compress
"""), flush=True)
