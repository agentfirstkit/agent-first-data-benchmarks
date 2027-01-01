"""Unpaid Pi CLI acceptance test. The fake provider never reads a credential."""

import json
import uuid

import native_pi
from robust import save, sha
from robust_results import require
from robust_review import controls


def reply(payload, number, tool, arguments, response_id):
    delta = dict(role="assistant", content="Submitted.")
    if tool:
        call = dict(index=0, id=f"call_{number}", type="function",
                    function=dict(name=tool, arguments=json.dumps(arguments)))
        delta = dict(role="assistant", content="", tool_calls=[call])
    choice = dict(index=0, delta=delta, finish_reason="tool_calls" if tool else "stop")
    usage = dict(prompt_tokens=1000, completion_tokens=100, total_tokens=1100,
                 prompt_tokens_details=dict(cached_tokens=400), cost=0.001, is_byok=False)
    data = dict(id=response_id, model=payload["model"], object="chat.completion.chunk", created=1,
                choices=[choice], usage=usage)
    return "data: " + json.dumps(data) + "\n\ndata: [DONE]\n\n"


def provider(args, row):
    """Submit a small Unix solution and require a repair of a help-only treatment."""
    plain = """set -eo pipefail
cd -- "$1/in"
for f in *.json; do
    grep -q '"ok":true' "$f" || exit 1
done
sed -n 's/.*"id":"\\([^"]*\\)".*/["\\1"]/p' -- *.json > ../result.json
"""
    calls = [("write", dict(path="solution.sh", content=plain)), (None, {})]
    if row["condition"] == "required":
        source = (args.reference if hasattr(args, "reference") else
                  next(t[-1] for t in controls() if t[1] == row["task"]))
        calls = [("read", dict(path=str(native_pi.CARD))), ("bash", dict(command="afdata --help")),
                 ("write", dict(path="solution.sh", content="afdata --help >/dev/null\n" + plain)),
                 (None, {}), ("write", dict(path="solution.sh", content=source.decode())), (None, {})]

    def respond(payload):
        require(bool(calls), "Unexpected retry in smoke test")
        if len(calls) == 2 and row["condition"] == "required":
            require("No successful afdata" in str(payload["messages"])
                    and "afdata --help" in str(payload["messages"]), "Repair lost the original session")
        tool, arguments = calls.pop(0)
        identity = "smoke-" + uuid.uuid4().hex
        save(args.runs / "receipts" / (sha(identity.encode()) + ".json"),
             dict(provider_name="offline", native_tokens_prompt=1000, native_tokens_completion=100,
                  native_tokens_reasoning=0, total_cost=0.001, is_byok=False))
        return reply(payload, len(calls), tool, arguments, identity)
    return respond
