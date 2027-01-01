// Offline Pi smoke test. Only the provider's response stream is simulated.
import assert from "node:assert/strict";

export async function checkContinuation(session, runtime, complete, guidance, cwd, reminder, repair, onReply, routing) {
    const replies = ["length", "stop", "length", "length", "length", "stop"];
    const history = [];
    const provider = session.agent.streamFunction;
    let calls = 0;
    session.agent.streamFunction = async (model, context, options) => {
        calls++;
        const stopReason = replies.shift();
        assert.ok(stopReason, "Unexpected model turn");
        // Check the model-facing definition after Pi converts the tools.
        // A description attached only to a local wrapper would be invisible.
        if (!history.length) {
            // Inspect the actual SDK request before transport. Keep the live
            // reminder hook for the simulated conversation below.
            let ceiling, reasoning, effort, providerRoute;
            const probe = await provider(model, context, {
                ...options, apiKey: "offline", maxRetries: 0,
                fetch: async () => { throw new Error("No network in preflight"); },
                onPayload(body) {
                    providerRoute = body.provider;
                    ceiling = body.max_tokens ?? body.max_completion_tokens;
                    // The local thinking setting need not reach the router.
                    // Record only generation controls, never the request body.
                    reasoning = body.reasoning ?? null;
                    effort = body.reasoning_effort ?? null;
                    throw new Error("End of offline payload check");
                },
            });
            await probe.result();
            assert.deepEqual(providerRoute, routing);
            assert.equal(ceiling, model.maxTokens, "Unexpected provider output ceiling");
            console.error(JSON.stringify({ offlineOutputTokens: ceiling, reasoning, reasoning_effort: effort }));
            const bash = context.messages.flatMap(m => m.toolsAdded ?? []).find(t => t.name === "bash");
            assert.equal(bash?.description, session.getToolDefinition("bash").description);
            const system = context.messages.filter(m => m.role === "system").flatMap(m => [
                typeof m.content === "string" ? m.content : m.content.map(part => part.text).join(""),
                ...Object.values(m.sections ?? {}),
            ]).join("\n");
            assert.equal(system.includes("afdata set "), Boolean(guidance?.includes("afdata set ")));
            assert.ok(system.includes(cwd), "Guest working directory missing from provider request");
            if (guidance) assert.equal(system.split(guidance).length, 2);
        }
        // Exercise the same payload hook as the provider, including a batch
        // of tool replies. The note must never accumulate in later requests.
        const messages = [...context.messages];
        if (history.length === 1) {
            messages.push({ role: "tool", content: "one" }, { role: "tool", content: "two" });
        }
        const before = [...messages];
        const body = await options.onPayload({ messages }, model);
        assert.deepEqual(body.provider, routing);
        const expected = [...before];
        if (reminder && (!history.length || reminder.frequency === "each")) {
            expected.push({ role: "system", content: reminder.text });
        }
        assert.deepEqual(messages, before);
        assert.deepEqual(body.messages, expected);
        if (reminder) assert.ok(!JSON.stringify(context.messages).includes(reminder.text));
        history.push(context.messages.map(m => m.role));
        const content = stopReason === "toolUse"
            ? [{ type: "toolCall", id: "offline", name: "offlineProbe", arguments: {} }]
            : [{ type: "text", text: "offline" }];
        const message = {
            role: "assistant", content,
            api: model.api, provider: model.provider, model: model.id, stopReason,
            usage: { input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2,
                cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } },
            timestamp: Date.now(),
        };
        return {
            async *[Symbol.asyncIterator]() { yield { type: "done", reason: stopReason, message }; },
            result: async () => message,
        };
    };
    // The SDK validates the presence of auth even with an offline response stream.
    await runtime.setRuntimeApiKey(session.model.provider, "offline");
    assert.equal((await complete("Resume once", () => true)).stopReason, "stop");
    assert.deepEqual(history[1].slice(-3), ["user", "assistant", "user"]);
    assert.equal((await complete("Do not loop", () => true)).stopReason, "length");
    assert.equal((await complete("Budget reached", () => false)).stopReason, "length");
    const initial = await complete("Normal completion", () => true);
    assert.equal(initial.stopReason, "stop");
    assert.equal(history.length, 6);
    console.error(JSON.stringify({ offlineContinuationCheck: "passed" }));
    for (const passAt of [0, 2, 11]) {
        const start = history.length;
        const attempts = Math.min(10, passAt);
        replies.push(...Array(attempts).fill("stop"));
        let reviews = 0;
        await repair(initial, 10, async round => {
            assert.equal(round, reviews++);
            return round === passAt ? null : "Try again";
        }, () => false);
        assert.equal(reviews, attempts + 1);
        assert.equal(history.length, start + attempts);
        assert.equal(replies.length, 0);
    }
    await repair(initial, 10, () => assert.fail("Reviewed past budget"), () => true);
    console.error(JSON.stringify({ offlineRepairCheck: "passed" }));

    let paid = 0;
    const unsubscribe = onReply(session.agent, async turn => {
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(turn.roundTokens, 2);
        paid++;
    }, () => paid >= 12);
    replies.push(...Array(12).fill("stop"));
    await repair(initial, null, round => {
        assert.equal(paid, round, "Next repair started before receipt");
        return "Try again";
    }, () => paid >= 12);
    assert.equal(paid, 12);
    assert.equal(replies.length, 0);
    unsubscribe();
    // A tool call normally triggers a second request without a new prompt.
    // No model request can follow an exhausted balance, even on this path.
    let empty = false;
    const unhook = onReply(session.agent, async () => {
        await new Promise(resolve => setImmediate(resolve));
        empty = true;
    }, () => empty);
    const before = calls;
    replies.push("toolUse");
    await complete("Spend the remaining balance", () => false);
    assert.ok(empty);
    assert.equal(calls, before + 1);
    assert.equal(replies.length, 0);
    unhook();
    console.error(JSON.stringify({ offlineSpendCheck: "passed" }));
}
