"""Persistent Windows VM transport over OpenSSH + scp.

Eliminates per-task UTM cloning, single-threaded AppleScript IPC contention,
and Guest Agent timeouts. Enable by setting AFDATA_WINDOWS_SSH=user@host[:port].
"""

import base64
from contextlib import contextmanager
import gzip
from io import BytesIO
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import time
import uuid

import robust
from robust_results import require

POOL_ROOT = r"C:\afd-pool"
_CONTROL_DIR = tempfile.TemporaryDirectory(prefix="as-", dir="/tmp")


def target():
    raw = os.environ.get("AFDATA_WINDOWS_SSH", "").strip()
    return raw or None


def _parse(spec):
    if ":" in spec and not spec.startswith("["):
        user_host, port = spec.rsplit(":", 1)
        if port.isdigit():
            return user_host, port
    return spec, "22"


def _ssh_opts(spec, *, scp=False):
    _, port = _parse(spec)
    port_flag = "-P" if scp else "-p"
    opts = [
        port_flag, port,
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=15",
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "ControlMaster=no" if scp else "ControlMaster=auto",
        "-o", "ControlPersist=600",
        "-o", f"ControlPath={_CONTROL_DIR.name}/%C",
    ]
    if scp:
        opts.extend(["-q", "-O"])
    return opts


def _dest(spec):
    user_host, _ = _parse(spec)
    return user_host


def _scp_path(remote):
    return remote.replace("\\", "/")


def run_ssh(command, *, data=None, timeout=180, check=True):
    spec = target()
    require(spec, "AFDATA_WINDOWS_SSH is not set")
    proc = subprocess.run(
        ["ssh", *_ssh_opts(spec), _dest(spec), command],
        input=data if data is not None else b"",
        timeout=timeout,
        capture_output=True,
    )
    if proc.returncode and check:
        raise RuntimeError((proc.stderr + proc.stdout).decode(errors="replace")[:1500])
    return proc


def ps(script, *, timeout=180, check=True):
    body = "$ProgressPreference='SilentlyContinue'\n" + script
    encoded = base64.b64encode(body.encode("utf-16-le")).decode("ascii")
    proc = run_ssh(
        f"powershell.exe -NoProfile -NonInteractive -EncodedCommand {encoded}",
        timeout=timeout,
        check=check,
    )
    if not check:
        return proc
    return proc.stdout.decode("utf-8", errors="replace").strip()


def push_file(local_path, remote_path, *, timeout=300):
    spec = target()
    require(spec, "AFDATA_WINDOWS_SSH is not set")
    proc = subprocess.run(
        ["scp", *_ssh_opts(spec, scp=True), str(local_path), f"{_dest(spec)}:{_scp_path(remote_path)}"],
        timeout=timeout,
        capture_output=True,
    )
    require(not proc.returncode, (proc.stderr + proc.stdout).decode(errors="replace")[:500])


def push_bytes(remote_path, data, *, timeout=300):
    with tempfile.NamedTemporaryFile(delete=False) as tmp:
        tmp.write(data)
        tmp_path = Path(tmp.name)
    try:
        push_file(tmp_path, remote_path, timeout=timeout)
    finally:
        tmp_path.unlink(missing_ok=True)


def pull_bytes(remote_path, *, timeout=120, check=True):
    spec = target()
    require(spec, "AFDATA_WINDOWS_SSH is not set")
    with tempfile.NamedTemporaryFile(delete=False) as tmp:
        tmp_path = Path(tmp.name)
    try:
        proc = subprocess.run(
            ["scp", *_ssh_opts(spec, scp=True), f"{_dest(spec)}:{_scp_path(remote_path)}", str(tmp_path)],
            timeout=timeout,
            capture_output=True,
        )
        if proc.returncode:
            if check:
                raise RuntimeError((proc.stderr + proc.stdout).decode(errors="replace")[:500])
            return None
        return tmp_path.read_bytes()
    finally:
        tmp_path.unlink(missing_ok=True)


def rmtree(remote_path):
    ps(f"Remove-Item -LiteralPath '{remote_path}' -Recurse -Force -ErrorAction SilentlyContinue",
       timeout=60, check=False)


def check():
    out = ps(r"""
[ordered]@{
    OS = [Environment]::OSVersion.Version.ToString()
    PowerShell = $PSVersionTable.PSVersion.ToString()
} | ConvertTo-Json -Compress
""", timeout=30)
    return json.loads(out)


class Grader:
    """Drop-in replacement for windows_bench.Grader using a persistent SSH Windows VM."""

    def __init__(self, archive):
        self.lock = threading.Lock()
        self.root = r"C:\Windows\Temp\afd-" + uuid.uuid4().hex
        print("Provisioning SSH Windows grader", len(archive), "bytes", flush=True)
        self.push(".zip", archive)
        self.platform = json.loads(ps(r"""
$d = '%s'
New-Item -Type Directory -Path $d, "$d\py" | Out-Null
Set-Location -LiteralPath $d
tar.exe xf "$d.zip"
if ($LASTEXITCODE) { throw 'Bad test archive' }
Remove-Item -LiteralPath "$d.zip" -Force -ErrorAction SilentlyContinue
tar.exe xf python.zip -C py
if ($LASTEXITCODE) { throw 'Bad Python archive' }
[ordered]@{OS=[Environment]::OSVersion.Version.ToString()
PowerShell=$PSVersionTable.PSVersion.ToString()
Python=(& .\py\python.exe --version)
CLI=(& .\afdata.exe --version)} | ConvertTo-Json -Compress
""" % self.root, timeout=180))
        print(self.platform, flush=True)
        require(self.platform["Python"] == "Python 3.13.9" and self.platform["CLI"], "Grader unavailable")

    def push(self, name, data):
        push_bytes(self.root + name, data, timeout=300)

    def batch(self, items, jobs=1):
        from windows_bench import check_trial
        with self.lock:
            name = uuid.uuid4().hex
            self.push("\\" + name + ".json", json.dumps(items).encode())
            result = run_ssh(
                f'"{self.root}\\py\\python.exe" -I -B "{self.root}\\windows_worker.py" {name}.json {jobs}',
                timeout=1800,
                check=False,
            )
            require(not result.returncode, (result.stdout + result.stderr).decode(errors="replace")[-1800:])
            raw = pull_bytes(self.root + "\\" + name + ".out", timeout=90)
            trials = json.loads(raw)
        require(len(trials) == len(items), "Wrong trial count")
        for trial, item in zip(trials, items):
            check_trial(trial, item)
        return trials

    def close(self):
        rmtree(self.root)


@contextmanager
def grader(archive):
    guest = Grader(archive)
    try:
        yield guest
    finally:
        guest.close()


def ensure_runtime(archive_path):
    digest = robust.sha(Path(archive_path).read_bytes())[:16]
    remote_dir = f"{POOL_ROOT}\\runtime-{digest}"
    exists = ps(f"if (Test-Path -LiteralPath '{remote_dir}\\node.exe') {{ 'OK' }} else {{ 'MISSING' }}", timeout=30)
    if exists == "OK":
        return remote_dir
    print("Uploading SSH Windows runtime once ->", remote_dir, flush=True)
    zip_path = remote_dir + ".zip"
    ps(f"New-Item -ItemType Directory -Path '{POOL_ROOT}' -Force | Out-Null", timeout=30)
    push_file(archive_path, zip_path, timeout=300)
    ps(r"""
$d = '%s'
if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }
New-Item -ItemType Directory -Path $d | Out-Null
Set-Location -LiteralPath $d
tar.exe xf "$d.zip"
if ($LASTEXITCODE) { throw 'Cannot unpack runtime' }
Remove-Item -LiteralPath "$d.zip" -Force
$env:PI_OFFLINE = '1'
$env:PI_CODING_AGENT_DIR = "$d\probe"
& .\node.exe --version
& .\node.exe .\pi\dist\bundle\cli.js --version
if ($LASTEXITCODE) { throw 'Cannot run Windows Pi' }
""" % remote_dir, timeout=180)
    return remote_dir


class SshExchange:
    def __init__(self, remote_root, proc):
        self.root = remote_root
        self.proc = proc
        self.index = 0

    def send(self, **message):
        data = gzip.compress(json.dumps(message).encode(), compresslevel=2)
        push_bytes(f"{self.root}\\io\\in{self.index}", data, timeout=90)
        self.index += 1

    def receive(self, deadline):
        while time.monotonic() < deadline:
            raw = pull_bytes(f"{self.root}\\io\\out{self.index}", timeout=60, check=False)
            if raw:
                with gzip.GzipFile(fileobj=BytesIO(raw)) as body:
                    msg = json.loads(body.read(32 << 20))
                require(not msg.get("error"), str(msg.get("error"))[:1200])
                return msg
            if self.proc.poll() is not None:
                raise RuntimeError("Native Pi exited before sending its response")
            time.sleep(0.2)
        raise TimeoutError("Native Pi did not return a message")


@contextmanager
def windows_agent(args, row, folder):
    from desktop_vm import agent_archive
    runtime_dir = args.cfg.staged
    session_dir = f"{POOL_ROOT}\\s-{uuid.uuid4().hex}"
    plain = row["condition"] == "plain"
    ps(f"""
Copy-Item -LiteralPath '{runtime_dir}' -Destination '{session_dir}' -Recurse
New-Item -ItemType Directory -Path '{session_dir}\\io' -Force | Out-Null
""", timeout=90)
    push_bytes(f"{session_dir}\\agent.zip", agent_archive(args, row), timeout=120)
    remove = "Remove-Item -LiteralPath .\\bin\\afdata.exe -Force" if plain else ""
    ps(f"""
Set-Location -LiteralPath '{session_dir}'
tar.exe xf agent.zip
if ($LASTEXITCODE) {{ throw 'Cannot unpack Pi session' }}
Remove-Item -LiteralPath agent.zip -Force
{remove}
""", timeout=90)
    spec = target()
    with (folder / "pi.stderr").open("ab") as stderr:
        proc = subprocess.Popen(
            ["ssh", *_ssh_opts(spec), _dest(spec),
             f'cmd.exe /c "cd /d {session_dir} && node.exe guest.cjs"'],
            stdin=subprocess.DEVNULL,
            stdout=stderr,
            stderr=stderr,
        )
        try:
            yield SshExchange(session_dir, proc)
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
            rmtree(session_dir)
