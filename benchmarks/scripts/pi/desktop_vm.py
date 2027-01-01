"""Prepare, isolate and transport native Pi processes in disposable test guests."""

from contextlib import contextmanager
import gzip
from io import BytesIO
import json
from pathlib import Path
import subprocess
import tarfile
import time
import zipfile

import robust
from robust_results import load, require
import tart_vm
import utm_guest
import windows_bench

HERE = Path(__file__).resolve().parent
NODE = "https://nodejs.org/dist/v26.15.1/"
NODES = {
    "windows": ("win-arm64/node.exe", "149eaec8839d431e279706dd85edb1d3405571a1f70b40cea217ee6500929ba4"),
    "mac": ("node-v26.15.1-darwin-arm64.tar.gz", "61736b6519adcc3142aba5a7cffe0763cd750f96b58a27ea4c95f109d9fe6515"),
}
WIN_ROOT = r"C:\afd-pi"
MAC_ROOT = "/private/tmp/afd-pi"


def node(cfg, platform):
    tail, digest = NODES[platform]
    local = cfg.root / Path(tail).name
    if not local.exists():
        tmp = local.with_suffix(".partial")
        subprocess.run(["curl", "-fsSL", "--retry", "3", "--max-time", "180", NODE + tail, "-o", tmp], check=True)
        require(robust.sha(tmp.read_bytes()) == digest, "Unexpected Node download")
        tmp.replace(local)
    require(robust.sha(local.read_bytes()) == digest, "Changed Node package")
    if platform == "windows":
        return local
    with tarfile.open(local, "r:gz") as bundle:
        binary = cfg.root / "node"
        binary.write_bytes(bundle.extractfile(tail.removesuffix(".tar.gz") + "/bin/node").read())
        binary.chmod(0o755)
    return binary


def windows_assets(cfg):
    """Reuse a calibrated pilot, or prepare local assets without running the legacy editor."""
    if cfg.windows == cfg.root / "windows/assets":
        if not (cfg.windows / "controls.json").exists():
            windows_bench.build(cfg.windows)
            windows_bench.calibrate(cfg.windows_base, cfg.windows)
    elif not hasattr(cfg, "builds"):
        original = load(cfg.windows / "model-1/runs/plan.json")["binaries"]
        for name in ("afdata.exe", "audit.exe", "python.zip"):
            require(robust.sha((cfg.windows / name).read_bytes()) == original[name], "Changed Windows build")
    windows_bench.verify_controls(load(cfg.windows / "controls.json")["trials"],
                                  robust.sha((cfg.windows / "afdata.exe").read_bytes()))


def runtime(cfg, platform):
    path = cfg.root / (platform + "-runtime.zip")
    suffix = ".exe" if platform == "windows" else ""
    cli = cfg.windows / "afdata.exe" if suffix else cfg.mac
    if suffix:
        windows_assets(cfg)
    if path.exists():
        with zipfile.ZipFile(path) as z:
            require(z.read("bin/afdata" + suffix) == cli.read_bytes(), "Stale native CLI bundle")
            require(z.read("pi/dist/bundle/cli.js") == (cfg.pkg / "dist/bundle/cli.js").read_bytes(),
                    "Stale native Pi bundle")
        return path
    exe = node(cfg, platform)
    with zipfile.ZipFile(path.with_suffix(".part"), "w", zipfile.ZIP_DEFLATED, compresslevel=4) as z:
        z.write(exe, "node" + suffix)
        z.write(cli, "bin/afdata" + suffix)
        z.write(cfg.pkg / "package.json", "pi/package.json")
        for folder, target in [(cfg.pkg / "dist/bundle", "pi/dist/bundle"),
                               (cfg.sdk / "node_modules/@silvia-odwyer/photon-node", "node_modules/@silvia-odwyer/photon-node"),
                               (cfg.sdk / "node_modules/typebox", "node_modules/typebox")]:
            for file in sorted(folder.rglob("*")):
                if file.is_file() and not file.is_symlink():
                    z.write(file, target + "/" + file.relative_to(folder).as_posix())
    path.with_suffix(".part").replace(path)
    return path


def prepare_windows(cfg):
    import ssh_guest
    archive = cfg.root / "windows-runtime.zip"
    if ssh_guest.target():
        return ssh_guest.ensure_runtime(archive)
    marker = cfg.root / "staging.json"
    if marker.exists():
        item = load(marker)
        require(item["runtime"] == robust.sha(archive.read_bytes())
                and utm_guest.identify(item["name"]) == item["vm"]
                and utm_guest.status(item["vm"]) == "stopped", "Staging VM changed")
        return item["name"]
    with utm_guest.clone(cfg.windows_base, keep=True) as (vm, name):
        with utm_guest.boot(vm, staging_name=name):
            print("Staging Windows runtime", archive.stat().st_size, flush=True)
            utm_guest.ctl("file", "push", vm, WIN_ROOT + ".zip", data=archive.read_bytes(), timeout=900)
            print(utm_guest.ps(vm, r"""
$d = 'C:\afd-pi'
if (Test-Path -LiteralPath $d) { throw 'Guest workspace in use' }
New-Item -Type Directory -Path $d | Out-Null
Set-Location -LiteralPath $d
tar.exe xf "$d.zip"
if ($LASTEXITCODE) { throw 'Cannot unpack runtime' }
Remove-Item -LiteralPath "$d.zip"
$env:PI_OFFLINE = '1'
$env:PI_CODING_AGENT_DIR = "$d\probe"
& .\node.exe --version
& .\node.exe .\pi\dist\bundle\cli.js --version
if ($LASTEXITCODE) { throw 'Cannot run Windows Pi' }
if (Test-Path "$env:ProgramFiles\PowerShell\7\pwsh.exe") { throw 'Need a Windows PowerShell 5.1 template' }
$spice = Get-Service vdservice -ErrorAction SilentlyContinue
if ($spice) {
    Stop-Service -InputObject $spice -Force
    Set-Service -Name vdservice -StartupType Disabled
}
""", timeout=140), flush=True)
        robust.save(marker, dict(vm=vm, name=name, runtime=robust.sha(archive.read_bytes())))
    return name


def cleanup(cfg):
    import ssh_guest
    if ssh_guest.target():
        return
    marker = cfg.root / "staging.json"
    if marker.exists():
        item = load(marker)
        require(item["vm"] != utm_guest.identify(cfg.windows_base), "Template protected")
        utm_guest.remove(item["vm"], item["name"])
        marker.unlink()


def launchers(windows):
    files = {"guest.cjs": HERE / "desktop_guest.cjs"}
    if windows:
        files["windows_console.cjs"] = HERE / "windows_console.cjs"
    return files


def agent_archive(args, row):
    stream = BytesIO()
    with zipfile.ZipFile(stream, "w", zipfile.ZIP_DEFLATED) as bundle:
        for name, path in launchers(args.target.win).items():
            bundle.write(path, name)
        bundle.writestr("config.json", json.dumps(args.target.config(args, row)))
        if row["condition"] == "required":
            for file in sorted(args.skill.rglob("*")):
                if file.is_file():
                    require(not file.is_symlink(), "Unexpected link in Skill")
                    dest = "home/.pi/agent/skills/agent-first-data/" + file.relative_to(args.skill).as_posix()
                    bundle.write(file, dest)
    return stream.getvalue()


def tart_exec(vm, *command, data=None, check=True, timeout=90):
    result = subprocess.run([tart_vm.TART, "exec", *(["-i"] if data is not None else []), vm, *command],
                          input=data if data is not None else b"", timeout=timeout, capture_output=True)
    if result.returncode and check:
        raise RuntimeError((result.stderr + result.stdout).decode(errors="replace")[:1000])
    return result


class Exchange:
    def __init__(self, vm, target):
        self.vm = vm
        self.target = target
        self.index = 0
        self.proc = None

    def send(self, **message):
        data = gzip.compress(json.dumps(message).encode(), compresslevel=2)
        if self.target.win:
            utm_guest.ctl("file", "push", self.vm, WIN_ROOT + "\\io\\in" + str(self.index), data=data, timeout=150)
        else:
            tart_exec(self.vm, "/bin/sh", "-c", f"cat > {self.target.root}/io/in{self.index}", data=data)
        self.index += 1

    def receive(self, deadline):
        while time.monotonic() < deadline:
            if self.target.win:
                result = utm_guest.ctl("file", "pull", self.vm, WIN_ROOT + "\\io\\out" + str(self.index),
                                       timeout=120, check=False)
            else:
                result = tart_exec(self.vm, "/bin/cat", f"{self.target.root}/io/out{self.index}", check=False)
            if result.returncode == 0 and result.stdout:
                with gzip.GzipFile(fileobj=BytesIO(result.stdout)) as body:
                    msg = json.loads(body.read(32 << 20))
                require(not msg.get("error"), str(msg.get("error"))[:1200])
                return msg
            if self.proc and self.proc.poll() is not None:
                raise RuntimeError("Native Pi exited before sending its response")
            time.sleep(0.4)
        raise TimeoutError("Native Pi did not return a message")


@contextmanager
def mac_pool(cfg):
    """The host may only have room for one Tart VM. Isolate Pi workspaces inside it."""
    with tart_vm.disposable(cfg.mac_base) as vm:
        tart_exec(vm, "/bin/mkdir", "-m", "700", MAC_ROOT)
        with (cfg.root / "mac-runtime.zip").open("rb") as runtime_file:
            while block := runtime_file.read(2 << 20):
                tart_exec(vm, "/bin/sh", "-c", f"cat >> {MAC_ROOT}/runtime.zip", data=block)
        tart_exec(vm, "/bin/sh", "-c", f"set -e; cd {MAC_ROOT}; mkdir runtime; cd runtime; "
                  "/usr/bin/tar xf ../runtime.zip; rm ../runtime.zip; chmod +x node bin/afdata")
        cfg.mac_vm = vm
        yield
        cfg.mac_vm = None


@contextmanager
def mac_agent(args, row, folder):
    vm, root = args.cfg.mac_vm, args.target.root
    plain = row["condition"] == "plain"
    tart_exec(vm, "/bin/sh", "-c", f"set -e; cp -cR {MAC_ROOT}/runtime {root}; cd {root}; cat > agent.zip; "
              "/usr/bin/tar xf agent.zip; rm agent.zip" + ("; rm bin/afdata" if plain else ""),
              data=agent_archive(args, row))
    # Only the VM loopback is reachable. Give each Pi its own read/write sandbox.
    policy = (f'(deny file-read* (subpath "/Users") (subpath "{MAC_ROOT}"))'
              f'(allow file-read-metadata (literal "{MAC_ROOT}"))'
              '(allow file-read* (subpath (param "WORKSPACE")))')
    sandbox = tart_vm.SANDBOX.replace("(deny network*)", policy)
    bridge = Exchange(vm, args.target)
    with (folder / "pi.stderr").open("ab") as stderr:
        proc = subprocess.Popen([tart_vm.TART, "exec", vm, "/bin/sh", "-c",
                                 f"cd {root} && export HOME=$PWD TMPDIR=$PWD\n{sandbox} ./node guest.cjs"],
                                stdin=subprocess.DEVNULL, stdout=stderr, stderr=stderr)
        bridge.proc = proc
        try:
            yield bridge
        finally:
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=15)


@contextmanager
def windows_agent(args, row, folder):
    import ssh_guest
    if ssh_guest.target():
        with ssh_guest.windows_agent(args, row, folder) as bridge:
            yield bridge
        return
    with utm_guest.clone(args.cfg.staged, journal=args.cfg.journal) as vm, utm_guest.boot(vm):
        utm_guest.ctl("file", "push", vm, WIN_ROOT + r"\agent.zip", data=agent_archive(args, row))
        remove = "Remove-Item -LiteralPath .\\bin\\afdata.exe" if row["condition"] == "plain" else ""
        # A cold guest can take longer than a normal command to prepare the workspace
        # and start Task Scheduler. Pi's task clock starts after its ready message.
        result = utm_guest.ps(vm, r"""
$d = 'C:\afd-pi'
Set-Location -LiteralPath $d
tar.exe xf agent.zip
if ($LASTEXITCODE) { throw 'Cannot unpack Pi session' }
Remove-Item agent.zip
%s
icacls.exe $d /grant '*S-1-5-19:(OI)(CI)M' /T /Q | Out-Null
if ($LASTEXITCODE) { throw 'Cannot grant workspace' }
$action = New-ScheduledTaskAction -Execute "$d\node.exe" -Argument 'guest.cjs' -WorkingDirectory $d
$user = New-ScheduledTaskPrincipal -UserId 'S-1-5-19' -LogonType ServiceAccount -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 40) -AllowStartIfOnBatteries
Register-ScheduledTask -TaskName 'TemporaryPi' -Action $action -Principal $user -Settings $settings | Out-Null
Start-ScheduledTask -TaskName 'TemporaryPi'
Start-Sleep -Seconds 2
(Get-ScheduledTask -TaskName 'TemporaryPi').State
(Get-ScheduledTaskInfo -TaskName 'TemporaryPi').LastTaskResult
""" % remove, timeout=180)
        (folder / "launch.txt").write_text(result)
        require("Running" in result or "267009" in result, "Windows Pi startup: " + result)
        yield Exchange(vm, args.target)
