"""Talks to the door of the test program: the version, the windows, a demo, a public file, a run."""
import hashlib, http.client, json, os, sys, time, urllib.request
meet, project = sys.argv[1:]
for _ in range(1500):
    if os.path.exists(meet + "/door.json"):
        break
    time.sleep(0.2)
address = json.load(open(meet + "/door.json"))
print("door.json has mode %o" % (os.stat(meet + "/door.json").st_mode & 0o777))
number = 0

def send(method, params, key=address["token"]):
    global number
    number += 1
    connection = http.client.HTTPConnection("127.0.0.1", address["port"], timeout=600)
    connection.request("POST", "/mcp", json.dumps({"jsonrpc": "2.0", "id": number, "method": method, "params": params}),
                       {"Authorization": "Bearer " + key, "Content-Type": "application/json", "Accept": "application/json, text/event-stream"})
    answer = connection.getresponse()
    return answer.status, answer.read().decode()

def call(tool, **arguments):
    status, body = send("tools/call", {"name": tool, "arguments": arguments})
    result = json.loads(body).get("result", {})
    text = result.get("content", [{}])[0].get("text", body)
    print("%s %s -> %s%s" % (tool, arguments, "REFUSED " if result.get("isError") else "", text[:600]), flush=True)
    return text

print("a wrong key gets", send("tools/list", {}, "0" * 64)[0])
print(send("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "trial", "version": "1"}})[1][:300])
print(len(json.loads(send("tools/list", {})[1])["result"]["tools"]), "tools")
call("list_windows")

def windows():
    return [w["id"] for w in json.loads(json.loads(send("tools/call", {"name": "list_windows", "arguments": {}})[1])["result"]["content"][0]["text"])["windows"]]

def settle(limit=300):
    end, last, quiet = time.time() + limit, "", 0
    while time.time() < end and quiet < 3:
        time.sleep(1)
        last = json.loads(json.loads(send("tools/call", {"name": "get_window", "arguments": {"window": windows()[-1]}})[1])["result"]["content"][0]["text"])
        busy = last.get("opening") or last.get("busy_rooms") or (last.get("operation") or {}).get("busy")
        quiet = 0 if busy else quiet + 1
    return last

manifest = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "sample.json")))
path = os.path.join(os.environ["RUNNER_TEMP"], manifest["name"])
if not os.path.exists(path):
    request = urllib.request.Request(manifest["url"], headers={"User-Agent": "sample-fetch/1"})
    data = urllib.request.urlopen(request, timeout=300).read()
    assert hashlib.md5(data).hexdigest() == manifest["md5"]
    open(path, "wb").write(data)
if project == "EMStudio":
    call("open_demo", demo="lattice"); settle(); call("list_windows"); call("get_window", window=windows()[-1])
else:
    call("open_demo", confirm=True); settle(); call("list_windows"); call("get_window", window=windows()[-1])
call("open_file", window=windows()[-1], path=os.path.realpath(path).lstrip("/")); settle(); time.sleep(3); window = settle()
print("shows", window.get("shown_file") or window.get("file_name"))
call("list_windows"); call("get_window", window=windows()[-1])
if manifest["name"] not in json.dumps(window):
    sys.exit("the file is not shown")
