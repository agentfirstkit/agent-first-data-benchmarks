// Runs inside one offline disposable VM. Pi owns its shell, files and history.
// Exchange only inference messages, tool events, submitted files and feedback.
const fs = require("node:fs");
const path = require("node:path");
const { spawn, execFileSync } = require("node:child_process");
const http = require("node:http");
const readline = require("node:readline");
const { gzipSync, gunzipSync } = require("node:zlib");
const { setTimeout: sleep } = require("node:timers/promises");

const root = __dirname;
const win = process.platform === "win32";
const box = path.join(root, "io");
const work = path.join(root, "work");
const home = path.join(root, "home");
const agent = path.join(home, ".pi", "agent");
let serial = 0;
let events = [];
let filename;

function submission() {
    const file = path.join(work, filename);
    const stat = fs.lstatSync(file, { throwIfNoEntry: false });
    if (!stat?.isFile() || stat.size > 65536) return "";
    return fs.readFileSync(file).toString("base64");
}

async function exchange(value) {
    const id = serial++;
    const output = path.join(box, "out" + id);
    const pending = output + ".tmp";
    const reply = path.join(box, "in" + id);
    fs.writeFileSync(pending, gzipSync(JSON.stringify({ ...value, events, source: submission() })));
    events = [];
    fs.renameSync(pending, output);
    for (;;) {
        if (fs.existsSync(reply)) {
            try {
                const message = JSON.parse(gunzipSync(fs.readFileSync(reply)));
                fs.unlinkSync(reply);
                fs.unlinkSync(output);
                return message;
            } catch { /* Guest-agent file writes can span multiple blocks. */ }
        }
        await sleep(70);
    }
}

async function run() {
    const config = JSON.parse(fs.readFileSync(path.join(root, "config.json"), "utf8"));
    filename = config.filename;
    for (const folder of [work, agent, box, path.join(home, "temp")]) {
        fs.mkdirSync(folder, {recursive: true});
    }
    const dirs = [path.join(root, "bin")];
    if (win) dirs.push("C:\\Windows\\System32", "C:\\Windows\\System32\\WindowsPowerShell\\v1.0");
    const env = {
        HOME: home, USERPROFILE: home, PATH: dirs.join(path.delimiter),
        TMPDIR: path.join(home, "temp"), TMP: path.join(home, "temp"), TEMP: path.join(home, "temp"),
        OPENROUTER_API_KEY: "guest-only", PI_CODING_AGENT_DIR: agent, PI_OFFLINE: "1",
        LANG: config.lang, NO_COLOR: "1"
    };
    if (win) {
        for (const name of ["SystemRoot", "WINDIR", "COMSPEC", "PATHEXT", "ProgramFiles", "ProgramData", "OS"]) {
            if (process.env[name]) env[name] = process.env[name];
        }
        env.LOCALAPPDATA = env.APPDATA = home;
    } else {
        env.SHELL = "/bin/zsh";
        // Zsh uses TMPPREFIX, independently of TMPDIR, for here documents.
        env.TMPPREFIX = path.join(env.TMPDIR, "zsh");
        for (const program of config.utilities) {
            const location = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"].map(d => path.join(d, program)).find(fs.existsSync);
            if (!location) throw Error("Missing program " + program);
            fs.symlinkSync(location, path.join(root, "bin", program));
        }
    }
    const shell = win ? "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" : "/bin/zsh";
    const probe = args => execFileSync(shell, args, {env, cwd:work, encoding:"utf8"}).trim();
    let version;
    if (win) {
        const ps = ["-NoProfile", "-NonInteractive", "-Command"];
        // Set the console code pages in a separate invocation before parsing
        // any agent command. Verify inheritance in the next process.
        probe([...ps, "[Console]::InputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)"]);
        version = probe([...ps, "if ([Console]::OutputEncoding.CodePage -ne 65001 -or " +
            "[Console]::InputEncoding.CodePage -ne 65001) { exit 1 }; $PSVersionTable.PSVersion.ToString()"]);
    } else {
        version = probe(["-c", "print -r -- $ZSH_VERSION"]);
    }
    const preload = win ? ["--require", path.join(root, "windows_console.cjs")] : [];
    fs.writeFileSync(path.join(agent, "settings.json"), JSON.stringify({
        retry: {enabled: false}, compaction: {enabled: false}, ...(win ? {} : {shellPath: shell})
    }));
    const server = http.createServer(async (req, res) => {
        if (req.method !== "POST" || req.url !== "/v1/chat/completions" || Number(req.headers["content-length"]) > 16*1024*1024) {
            res.writeHead(400).end();
            return;
        }
        let text = "";
        req.setEncoding("utf8");
        for await (const chunk of req) text += chunk;
        const reply = await exchange({completion:JSON.parse(text)});
        if (!reply.data) process.exit(0);
        res.writeHead(200, {"Content-Type":"text/event-stream"}).end(reply.data);
    });
    await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
    const provider = {api:"openai-completions", baseUrl:"http://127.0.0.1:" + server.address().port + "/v1",
        models:[{id:config.model, name:config.model, api:"openai-completions", reasoning:false,
                 input:["text"], contextWindow:262144, maxTokens:config.maxOutput}]};
    fs.writeFileSync(path.join(agent, "models.json"), JSON.stringify({providers:{openrouter:provider}}));
    let next = await exchange({ready:{os:process.platform, shell, version, node:process.version, arch:process.arch}});
    while (next.prompt) {
        const cli = path.join(root, "pi", "dist", "bundle", "cli.js");
        const child = spawn(process.execPath, [...preload, cli, ...config.args, next.prompt],
                            {env, cwd:work, stdio:["ignore","pipe","pipe"]});
        child.stderr.setEncoding("utf8");
        let stderr = "";
        child.stderr.on("data", b => { stderr = (stderr + b).slice(-2000); });
        const closed = new Promise((resolve,reject) => {
            child.on("error", reject);
            child.on("close", resolve);
        });
        let stop;
        for await (const line of readline.createInterface({input:child.stdout})) {
            if (!line.trim()) continue;
            const event = JSON.parse(line);
            if (event.type === "tool_execution_start" || event.type === "tool_execution_end") {
                events.push(event);
            } else if (event.type === "agent_end") {
                const last = event.messages.at(-1) ?? {};
                stop = last.stopReason;
                const answer = (last.content || []).filter(c => c.type === "text").map(c=>c.text).join("");
                events.push({type:event.type,stop,answer});
                if (last.errorMessage) stderr += "\n" + last.errorMessage;
            }
        }
        const exit = await closed;
        next = await exchange({stop,exit,stderr});
    }
    server.close();
}
run().then(()=>process.exit(0)).catch(error => {
    fs.mkdirSync(box,{recursive:true});
    fs.writeFileSync(path.join(box, "out"+serial), gzipSync(JSON.stringify({error:String(error.stack)})));
    process.exit(1);
});
