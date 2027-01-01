"""Fixed-route OpenRouter gateway. Only this host-side code can spend money."""

from collections import defaultdict
from decimal import Decimal
import json
import os
import threading
import urllib.error
import urllib.request

import native_pi
from robust import save, sha
from robust_costs import (NoRedirect, billed_turn, check_inference_key, dollars,
                          metadata_request, receipt_reader)
from robust_results import load, records, require


def client():
    return urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())


def preflight(args, key):
    try:
        check_inference_key(key)
    except urllib.error.HTTPError as error:
        if error.code == 401:
            error.close()
            raise ValueError("OpenRouter rejected the configured inference key (HTTP 401). "
                             "Update the key file and resume the same directory.") from None
        raise
    req = metadata_request("models/" + args.model + "/endpoints", key)
    with client().open(req, timeout=30) as stream:
        endpoints = json.load(stream)["data"]["endpoints"]
    choices = [e for e in endpoints if e["tag"] == args.upstream and e.get("status") == 0
               and "tools" in e["supported_parameters"]
               and (e.get("max_completion_tokens") or 0) >= args.limits["max_output_tokens"]]
    require(len(choices) == 1, "Registered endpoint unavailable or unsupported")
    endpoint = {k: choices[0][k] for k in ("tag", "provider_name", "pricing")}
    path = args.runs / "endpoint.json"
    if path.exists():
        require(load(path) == endpoint, "Endpoint or prices changed")
    else:
        save(path, endpoint)
    return endpoint["provider_name"]


def request_body(payload, args):
    require(payload["model"] == args.model and payload["stream"] is True, "Unexpected inference endpoint")
    shell = getattr(getattr(args, "target", None), "tool", "bash")
    require({t["function"]["name"] for t in payload["tools"]} == {"read", "write", "edit", shell},
            "Unexpected Pi tools")
    # Never forward URLs, credentials, plugins, fallback models or a routing
    # decision supplied by the guest.
    body = {k: payload[k] for k in ("messages", "tools", "tool_choice", "temperature",
                                    "top_p", "parallel_tool_calls", "reasoning_effort") if k in payload}
    route = [args.upstream]
    return dict(body, model=args.model, provider=dict(only=route, order=route, allow_fallbacks=False),
                stream=True, stream_options=dict(include_usage=True), max_tokens=args.limits["max_output_tokens"])


def parse_reply(wire, model):
    identity = usage = finish = None
    for line in wire.splitlines():
        if not line.startswith("data:") or line[5:].strip() == "[DONE]":
            continue
        chunk = json.loads(line[5:])
        require(not chunk.get("error"), "Upstream stream error")
        if chunk.get("id"):
            require(identity is None or identity == chunk["id"], "Response identity changed")
            identity = chunk["id"]
        usage = chunk.get("usage") or usage
        for choice in chunk.get("choices", []):
            finish = choice.get("finish_reason") or finish
    require(identity and usage and finish in ("tool_calls", "stop", "length"), "Incomplete response")
    prompt, output = usage["prompt_tokens"], usage["completion_tokens"]
    details = usage.get("prompt_tokens_details") or {}
    cached, written = details.get("cached_tokens") or 0, details.get("cache_write_tokens") or 0
    require(0 <= cached + written <= prompt and output >= 0, "Invalid token accounting")
    turn = dict(model=model, provider="openrouter", responseId=identity, output=output,
                input=prompt - cached - written, cached=cached, cacheWrite=written,
                roundTokens=prompt + output, stopReason="toolUse" if finish == "tool_calls" else finish)
    if usage.get("cost") is not None and isinstance(usage.get("is_byok"), bool):
        price = dollars(usage["cost"])
        if usage["is_byok"]:
            upstream = (usage.get("cost_details") or {}).get("upstream_inference_cost")
            if upstream is None:
                return turn
            price += dollars(upstream)
        turn["reportedUsd"] = float(price)
    return turn


class Ledger:
    """One ledger per model, shared across concurrent pairs. Charge every attempt."""

    def __init__(self, args, key, provider):
        self.args = args
        self.key = key
        self.provider = provider
        self.read = receipt_reader(args.runs, key)
        self.limit = Decimal(args.slot_budget_usd)
        self.total_limit = self.limit * len(args.slots)
        self.paid = defaultdict(Decimal)
        self.ids = set()
        self.lock = threading.Lock()
        self.restore()

    def verify(self, turn):
        row = billed_turn(turn, self.read, set())
        path = self.args.runs / "receipts" / (sha(turn["responseId"].encode()) + ".json")
        require(load(path)["provider_name"] == self.provider, "Receipt provider changed")
        return row["total_usd"]

    def restore(self):
        for log in sorted(self.args.runs.rglob("slot-*.log")):
            for turn in records(log):
                if "roundTokens" in turn:
                    self.record(log.stem, turn, self.verify(turn))
        for path in self.args.runs.glob("slot-*/pending.json"):
            pending = load(path)
            require("turn" in pending, f"Unresolved in-flight request at {path}. Reconcile before resuming.")
            turn = pending["turn"]
            if turn["responseId"] not in self.ids:
                self.record(path.parent.name, turn, self.verify(turn))
                native_pi.append(path.parent.with_suffix(".log"), turn)
            path.unlink()

    def status(self, slot):
        with self.lock:
            amount = self.paid[slot]
            total = sum(self.paid.values())
            return dict(session_usd=str(amount), model_usd=str(total),
                        exhausted=amount >= self.limit or total >= self.total_limit,
                        over=amount > self.limit or total > self.total_limit)

    def record(self, slot, turn, price):
        with self.lock:
            require(turn["responseId"] not in self.ids, "Duplicate paid response")
            self.ids.add(turn["responseId"])
            self.paid[slot] += price


class Gateway:
    def __init__(self, ledger, folder, row, transport=None):
        self.ledger = ledger
        self.args = ledger.args
        self.folder = folder
        self.log = folder.with_suffix(".log")
        self.row = row
        self.turns = []
        self.tokens = 0
        self.transport = transport or self.send
        self.last = ledger.status(folder.name)

    def status(self):
        return self.last

    def send(self, body):
        req = metadata_request("chat/completions", self.ledger.key)
        req.add_header("Content-Type", "application/json")
        req.data = json.dumps(body).encode()
        with client().open(req, timeout=600) as stream:
            return stream.read().decode()

    def respond(self, payload):
        if self.ledger.status(self.folder.name)["exhausted"]:
            return None
        body = request_body(payload, self.args)
        if not self.turns:
            content = body["messages"][0]["content"]
            system = (content if isinstance(content, str)
                      else "\n".join(p["text"] for p in content if isinstance(p, dict) and isinstance(p.get("text"), str))
                      if isinstance(content, list) else str(content))
            skill = self.row["condition"] == "required"
            target = getattr(self.args, "target", native_pi.Bash)
            card = str(getattr(target, "card", native_pi.CARD)).replace("\\", "/")
            if os.environ.get("AFDATA_WINDOWS_SSH") and getattr(target, "win", False):
                card = "home/.pi/agent/skills/agent-first-data/SKILL.md"
            require(target.availability in system
                    and (card in system.replace("\\", "/")) == skill
                    and (target.required in system) == skill
                    and (skill or "afdata" not in system.lower()), "Incorrect treatment")
            (self.folder / "system.txt").write_text(system, encoding="utf8")
            native_pi.append(self.log, dict(visible=["agent-first-data"] if skill else []))
        # No automatic retry of POST. A power loss before we know the generation
        # ID must not silently grant another paid attempt.
        pending = self.folder / "pending.json"
        save(pending, dict(slot=self.row["slot"], request=len(self.turns) + 1))
        native_pi.append(self.log, dict(upstream=self.args.upstream))
        try:
            wire = self.transport(body)
        except urllib.error.HTTPError as exc:
            # Explicit pre-generation refusals have no billable completion.
            if exc.code in (400, 401, 402, 403, 404, 422, 429):
                native_pi.append(self.log, dict(rejected_http_status=exc.code))
                pending.unlink()
            raise
        turn = parse_reply(wire, self.args.model)
        self.tokens += turn["roundTokens"]
        turn.update(turns=len(self.turns) + 1, tokens=self.tokens)
        save(pending, dict(turn=turn))
        amount = (dollars(turn["reportedUsd"]) if "reportedUsd" in turn else self.ledger.verify(turn))
        self.ledger.record(self.folder.name, turn, amount)
        self.last = self.ledger.status(self.folder.name)
        native_pi.append(self.log, dict(turn, spend=dict(self.last, reply_usd=str(amount))))
        pending.unlink()
        self.turns.append(turn)
        if len(self.turns) == 1:
            self.ledger.verify(turn)
        return None if self.last["over"] else wire

    def reconcile(self):
        for turn in self.turns:
            self.ledger.verify(turn)
