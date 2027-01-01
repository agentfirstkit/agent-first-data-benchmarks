"""Guest-only adapter. Pi owns tools, context, retries of public checks and history.
Only model traffic leaves this networkless guest through the controller's pipes.
"""

from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import subprocess
import sys
import threading


class Gateway(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        size = int(self.headers.get("Content-Length", "0"))
        if self.path != "/v1/chat/completions" or not 0 < size <= 16 << 20:
            self.send_error(400)
            return
        payload = json.loads(self.rfile.read(size))
        print(json.dumps({"completion": payload}), flush=True)
        line = sys.stdin.buffer.readline()
        if not line:
            self.send_error(503)
            return
        wire = json.loads(line)
        body = wire["data"].encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main():
    config = json.load(open("/opt/pi/task.json", encoding="utf8"))
    with HTTPServer(("127.0.0.1", 8080), Gateway) as http:
        threading.Thread(target=http.serve_forever, daemon=True).start()
        # The controller's stdin and stdout must never be inherited by a tool.
        with subprocess.Popen([*config["command"], sys.argv[1]], cwd=config["workspace"],
                              user=65534, group=65534, extra_groups=[], env=config["env"],
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as child:
            for line in child.stdout:
                event = json.loads(line)
                if event["type"] in ("tool_execution_start", "tool_execution_end", "agent_end"):
                    if event["type"] == "agent_end":
                        messages = event["messages"]
                        last = messages[-1] if messages else {}
                        answer = "".join(c["text"] for c in last.get("content", []) if c["type"] == "text")
                        event = dict(type="agent_end", stop=last.get("stopReason"), answer=answer)
                    print(json.dumps(dict(event=event)), flush=True)
            sys.exit(child.wait())


if __name__ == "__main__":
    main()
