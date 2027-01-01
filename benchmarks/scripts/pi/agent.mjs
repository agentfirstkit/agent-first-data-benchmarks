// Pi owns the agent loop. The bridge accepts only guest operations on stdout.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, relative, sep } from "node:path";
import { createInterface } from "node:readline";
import { pathToFileURL } from "node:url";

const [, , sdk, keyFile] = process.argv;
const pi = await import(pathToFileURL(join(sdk, "node_modules/@earendil-works/pi-coding-agent/dist/index.js")));
const lines = createInterface({ input: process.stdin });
const input = lines[Symbol.asyncIterator]();
const { prompt, workspace: cwd, singleWorkspace, tokenLimit, maxOutputTokens, discovery, description, continueOnLength,
    turnLimit, callLimit, timeoutSeconds, programs, modelId: id, upstream, guidance, reminder, repairLimit = 0, spend } =
    JSON.parse((await input.next()).value);
// Pi resolves tool paths and advertises cwd to the model. Keep SDK files
// on the controller and resolve work files against the shared guest path.
const home = process.cwd();
const agentDir = join(home, "agent");
mkdirSync(agentDir, { recursive: true });
const routing = upstream ? { only: [upstream], order: [upstream], allow_fallbacks: false } : undefined;
const modelsPath = join(agentDir, "models.json");
writeFileSync(modelsPath, JSON.stringify({
    providers: {
        openrouter: {
            api: "openai-completions",
            // Pin the wire format on the model as well. Pi's catalog can otherwise
            // preserve a provider-specific messages endpoint for an existing ID.
            models: [{ id, name: id, api: "openai-completions", baseUrl: "https://openrouter.ai/api/v1",
                       compat: routing ? { openRouterRouting: routing } : undefined,
                       input: ["text"], reasoning: false,
                       contextWindow: 262144, maxTokens: maxOutputTokens }],
        },
    },
}));
const runtime = await pi.ModelRuntime.create({
    modelsPath, authPath: join(agentDir, "auth.json"), allowModelNetwork: false,
});
let queue = Promise.resolve();
function request(data) {
    // A single ordered stream for potentially concurrent tool calls.
    const next = queue.then(async () => {
        process.stdout.write(JSON.stringify(data) + "\n");
        const reply = JSON.parse((await input.next()).value);
        if (reply.error) throw new Error(reply.error);
        return reply.result;
    });
    queue = next.catch(() => {});
    return next;
}
function file(op, absolute, content) {
    const installed = absolute.startsWith(join(agentDir, "skills") + sep);
    const path = relative(installed ? home : cwd, absolute);
    if (path.split(sep).includes("..")) throw new Error("Use paths inside the workspace");
    return request({ op, path, content });
}
const operations = {
    access: (path) => file("access", path),
    readFile: async (path) => Buffer.from(await file("read", path)),
    writeFile: (path, content) => file("write", path, content),
    mkdir: (path) => file("mkdir", path),
    exec: async (command, _cwd, { onData, timeout, signal }) => {
        signal?.throwIfAborted();
        const results = await request({ op: "bash", command, timeout });
        let exitCode = 0;
        for (const [os, { code, text }] of Object.entries(results)) {
            onData(Buffer.from("[" + os + " exit " + code + "]\n" + text + "\n"));
            exitCode ||= code;
        }
        return { exitCode };
    },
};
const tools = [
    pi.createReadToolDefinition, pi.createEditToolDefinition,
    pi.createWriteToolDefinition, pi.createBashToolDefinition,
].map(make => make(cwd, { operations }));
const bash = tools.find(tool => tool.name === "bash");
const location = singleWorkspace ? "this workspace" : "both workspaces";
const inventory = programs && " PATH in " + location + " includes " + programs.join(", ") + ".";
if (inventory) bash.description += inventory;
const settingsManager = pi.SettingsManager.inMemory({
    retry: { enabled: false }, compaction: { enabled: false },
});
const resourceLoader = new pi.DefaultResourceLoader({
    cwd: home, agentDir, settingsManager, noExtensions: true, noSkills: !discovery,
    noPromptTemplates: true, noThemes: true, noContextFiles: true,
    appendSystemPrompt: guidance ? [guidance] : [],
});
let session;
let timer;
async function complete(text, canContinue) {
    await session.prompt(text);
    const last = session.messages.at(-1);
    if (last?.role !== "assistant" || last.stopReason !== "length" || !canContinue()) return last;
    // A truncated response may include incomplete tool arguments. Leave them
    // to Pi. Only the model can issue a new call after checking its workspace.
    console.error(JSON.stringify({ continuation: "length" }));
    await session.prompt("Your last response reached its output limit. Check what has actually " +
        "completed in the workspace, then continue the same task in smaller steps. Keep tool calls short.");
    return session.messages.at(-1);
}
// An agent can use tools and test freely before each submission.
async function repair(end, maximum, review, limited) {
    for (let round = 0; maximum !== 0 && !limited(); round++) {
        if (end.role !== "assistant" || end.stopReason !== "stop") break;
        const feedback = await review(round);
        if (feedback === null || round === maximum || limited()) break;
        end = await complete("Public check after submission " + round + " failed. " +
            "Inspect the workspace, test and repair solution.sh. Preserve all other requirements. " +
            (maximum === null ? "" : "This is repair " + (round + 1) + " of " + maximum + ".\n") + feedback,
            () => continueOnLength && !limited());
    }
    return end;
}
// Pi awaits core agent listeners before it can send the next model request.
// Session UI listeners alone do not provide this ordering.
function onReply(agent, receive, limited) {
    const finish = agent.finishTurn;
    agent.finishTurn = async (...args) => {
        const decision = await finish?.(...args);
        return limited() ? { action: "end" } : decision;
    };
    const unsubscribe = agent.subscribe(async event => {
        if (event.type !== "message_end" || event.message.role !== "assistant") return;
        const { usage, stopReason, model, provider, responseId } = event.message;
        // Pi marks only complete OpenRouter accounting as provider-reported.
        // Its catalog estimate must never decide whether to make another call.
        const reportedUsd = usage.cost?.totalFromProvider === true ? usage.cost.total : undefined;
        await receive({ model, provider, responseId, stopReason, reportedUsd,
            input: usage.input, output: usage.output, cached: usage.cacheRead,
            cacheWrite: usage.cacheWrite, roundTokens: usage.totalTokens });
    });
    return () => { unsubscribe(); agent.finishTurn = finish; };
}
try {
    await resourceLoader.reload();
    if (keyFile) await runtime.setRuntimeApiKey("openrouter", readFileSync(keyFile, "utf8").trim());
    const model = runtime.getModel("openrouter", id);
    if (model?.baseUrl !== "https://openrouter.ai/api/v1" || model.id !== id) {
        throw new Error("OpenRouter model unavailable");
    }
    ({ session } = await pi.createAgentSession({
        cwd, agentDir, modelRuntime: runtime, model, thinkingLevel: "off",
        sessionManager: pi.SessionManager.inMemory(cwd), settingsManager, resourceLoader,
        tools: tools.map(tool => tool.name), customTools: tools,
    }));
    const active = session.getActiveToolNames();
    if (!session.systemPrompt.includes("<cwd>\n" + cwd + "\n</cwd>")) {
        throw new Error("Pi does not advertise the guest workspace");
    }
    if (session.model?.id !== id || session.model.provider !== "openrouter"
        || session.model.maxTokens !== maxOutputTokens
        || active.length !== tools.length
        || tools.some(t => !active.includes(t.name) || session.getToolDefinition(t.name) !== t)) {
        throw new Error("Unexpected Pi model or tool binding");
    }
    console.error(JSON.stringify({ pi: pi.VERSION, model: model.id, api: model.api, active,
        tokenLimit, maxOutputTokens, turnLimit, callLimit, timeoutSeconds }));
    if (reminder) {
        if (model.api !== "openai-completions" || !["once", "each"].includes(reminder.frequency)) {
            throw new Error("Unsupported reminder configuration");
        }
        // Append to this outbound request only. Leave Pi's history, the user
        // task and the sequence of tool calls and replies untouched.
        const previous = session.agent.onPayload;
        let requests = 0;
        session.agent.onPayload = async (payload, model) => {
            const body = await previous?.(payload, model) ?? payload;
            const reminded = ++requests === 1 || reminder.frequency === "each";
            console.error(JSON.stringify({ requests, reminded }));
            if (!reminded) return body;
            return { ...body, messages: [...body.messages, { role: "system", content: reminder.text }] };
        };
    }
    if (upstream !== undefined) {
        const previous = session.agent.onPayload;
        session.agent.onPayload = async (payload, model) => {
            const body = await previous?.(payload, model) ?? payload;
            if (!routing && body.provider !== undefined) {
                throw new Error("Unexpected provider policy on an automatic route");
            }
            console.error(JSON.stringify({ upstream }));
            return routing ? { ...body, provider: routing } : body;
        };
    }
    if (inventory) {
        if (!session.getToolDefinition("bash").description.endsWith(inventory)) {
            throw new Error("Bash inventory was lost");
        }
        console.error(JSON.stringify({ programs }));
    }
    if (discovery) {
        const { skills } = resourceLoader.getSkills();
        const system = session.systemPrompt;
        const base = guidance ? system.replace(guidance, "") : system;
        const skill = skills[0];
        if (skills.length !== (description ? 1 : 0) ||
            (description && (skill.name !== "agent-first-data" || skill.description !== description ||
                !system.includes(description) || !system.includes(skill.filePath))) ||
            (!description && /afdata|agent-first-data|<available_skills>/i.test(base)) ||
            /afdata|agent-first-data/i.test(prompt ?? "") ||
            (guidance && system.split(guidance).length !== 2) ||
            base.includes("afdata-reliability") || base.includes("afdata set ")) {
            throw new Error("Unexpected skill exposure in Pi");
        }
        writeFileSync(join(home, "system.txt"), system);
        // Exercise the real Pi reader in preflight only. A live session must
        // decide whether to read the skill without any prior tool interactions.
        if (!prompt && skill) {
            const result = await session.getToolDefinition("read").execute("probe", { path: skill.filePath });
            if (!result.content.some(c => c.type === "text" && c.text.includes("afdata set "))) {
                throw new Error("Pi could not read the installed skill");
            }
        }
        console.error(JSON.stringify({ visible: skills.map(s => s.name), description }));
    }
    if (!prompt && !keyFile && (continueOnLength || reminder)) {
        const { checkContinuation } = await import("./preflight.mjs");
        await checkContinuation(session, runtime, complete, guidance, cwd, reminder, repair, onReply, routing);
    }
    if (prompt) {
        let calls = 0, turns = 0, tokens = 0;
        let limit, account = spend;
        if (Boolean(spend) !== (repairLimit === null)) throw new Error("Missing spend or repair policy");
        function stop(reason) {
            if (limit) return;
            limit = reason;
            void session.abort();
        }
        session.subscribe(event => {
            if (event.type === "tool_execution_start") {
                ++calls;
                console.error(JSON.stringify({ calls, tool: event.toolName }));
            }
            if (event.type === "tool_execution_end") {
                console.error(JSON.stringify({ toolEnd: event.toolName, failed: Boolean(event.isError) }));
            }
            if (!spend && calls > callLimit) stop("calls");
        });
        onReply(session.agent, async turn => {
            tokens += turn.roundTokens;
            // Record the response ID before waiting for its private receipt.
            console.error(JSON.stringify({ turns: ++turns, ...turn, tokens }));
            if (spend) {
                account = await request({ op: "settle", turn });
                // A final submission exactly on the boundary can still be graded.
                if (account.over || (account.exhausted && turn.stopReason !== "stop")) stop("usd");
            } else {
                if (turns > turnLimit) stop("turns");
                if (tokens > tokenLimit) stop("tokens");
            }
        }, () => limit);
        timer = setTimeout(() => stop("time"), timeoutSeconds * 1000);
        if (account?.exhausted) stop("usd");
        const initial = limit ? null : await complete(prompt, () => continueOnLength && !limit);
        const end = await repair(initial, repairLimit, async round => {
            const feedback = await request({ op: "review", round });
            console.error(JSON.stringify({ submission: round, tokens, turns, calls,
                passed: feedback === null }));
            if (feedback !== null && account?.exhausted) stop("usd");
            return feedback;
        }, () => limit);
        if (limit) {
            console.error(JSON.stringify({ limit, calls, turns, tokens }));
            process.exitCode = 3;
        } else if (repairLimit !== 0 && end.role === "assistant" && end.stopReason === "length") {
            // One continuation already ran. An output limit is a measured
            // non-delivery, so the sampler can keep working on later slots.
            process.exitCode = 4;
        } else if (end.role !== "assistant" || end.stopReason !== "stop") {
            const reason = (end.errorMessage ?? end.stopReason ?? "incomplete").replace(/sk-\S+/g, "[redacted]");
            throw new Error("No final submission: " + reason.slice(0, 500));
        } else {
            console.error(JSON.stringify({ final: end.content.filter(c => c.type === "text").map(c => c.text) }));
        }
    }
} finally {
    clearTimeout(timer);
    session?.dispose();
    await runtime.dispose();
    lines.close();
    process.stdin.unref();
}
