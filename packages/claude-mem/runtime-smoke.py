"""Isolated smoke test: server-only capture, no local store, MCP, and smart parsing.

Usage: python3 packages/claude-mem/runtime-smoke.py /nix/store/...-claude-mem-17.18.1
Hooks talk to a stub HTTP server on a temporary port; no login/external calls.
"""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import queue
import socket
import subprocess
import sys
import tempfile
import threading


root = Path(sys.argv[1])
SECRET = 'ghp_' + 'a1B2c3D4e5F6' * 3
received = []


class Stub(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0))).decode()
        received.append((self.path, self.headers.get('Authorization'), body))
        reply = b'{}'
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)

    def log_message(self, *args):
        pass


def free_port():
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        return listener.getsockname()[1]


with tempfile.TemporaryDirectory(prefix='claude-mem-smoke-', dir=os.environ.get('TMPDIR')) as tmp:
    home = Path(tmp)
    server = ThreadingHTTPServer(('127.0.0.1', 0), Stub)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    worker_port = free_port()
    env = {
        'HOME': tmp, 'PATH': os.environ['PATH'], 'TMPDIR': tmp,
        'CLAUDE_CONFIG_DIR': str(home / '.claude'),
        'CODEX_HOME': str(home / '.codex'),
        'CLAUDE_MEM_DATA_DIR': str(home / '.claude-mem'),
        'CLAUDE_MEM_WORKER_PORT': str(worker_port),
        'CLAUDE_MEM_SERVER_URL': f'http://127.0.0.1:{server.server_port}',
        'CLAUDE_MEM_SERVER_API_KEY': 'smoke-key',
        'CLAUDE_MEM_SERVER_PROJECT_ID': '00000000-0000-4000-8000-000000000000',
        'DO_NOT_TRACK': '1', 'CI': '1',
    }
    data = home / '.claude-mem'
    data.mkdir()
    # The wrappers' policy must win over an old local-worker settings.json.
    (data / 'settings.json').write_text(json.dumps({
        'CLAUDE_MEM_RUNTIME': 'worker', 'CLAUDE_MEM_WORKER_AUTOSTART': 'true',
        'CLAUDE_MEM_REDACT_ENABLED': 'false',
    }))
    # State a local worker left behind must not reach SessionStart.
    (data / 'oauth-stale.marker').write_text('smoke-stale-login')
    # Config overlays must leave existing mutable files byte-for-byte intact.
    (home / '.codex').mkdir()
    config = home / '.codex/config.toml'
    config.write_text('[features]\n')
    hooks = home / '.codex/hooks.json'
    hooks.write_text('{"hooks":{}}\n')
    # A higher-version mutable cache must not supersede the Nix runtime.
    cache = home / '.claude/plugins/cache/thedotmack/claude-mem/99999.0.0'
    (cache / 'scripts').mkdir(parents=True)
    (cache / 'package.json').write_text('{"version":"99999.0.0","dependencies":{}}')
    (cache / 'scripts/worker-service.cjs').write_text('throw new Error("stale cache selected");')
    listed = subprocess.run([str(root / 'bin/claude-mem-codex'), 'mcp', 'list', '--json'],
                            env=env, cwd=tmp, text=True, capture_output=True, check=True)
    assert 'claude-mem-mcp' in listed.stdout, listed
    assert config.read_text() == '[features]\n'
    assert hooks.read_text() == '{"hooks":{}}\n'

    def hook(event, payload, **overrides):
        result = subprocess.run([str(root / 'bin/claude-mem'), 'hook', 'claude-code', event],
                                input=json.dumps({'session_id': 'smoke', 'cwd': tmp} | payload),
                                env=env | overrides, cwd=tmp, text=True,
                                capture_output=True, timeout=60)
        assert result.returncode == 0, result
        return result.stdout

    def assert_no_local_store():
        for path in data.rglob('*'):
            assert path.suffix not in ('.db', '.sqlite', '.sqlite3'), path
        assert not (data / 'worker.pid').exists()
        with socket.socket() as probe:
            assert probe.connect_ex(('127.0.0.1', worker_port)) != 0, 'local worker started'

    tool = {'hook_event_name': 'PostToolUse', 'tool_name': 'Bash',
            'tool_input': {'command': f'echo {SECRET}'}, 'tool_response': {'stdout': SECRET}}
    subprocess.run([str(root / 'bin/claude-mem'), 'start'], env=env, cwd=tmp,
                   capture_output=True, timeout=60, check=True)
    context = hook('context', {'hook_event_name': 'SessionStart', 'source': 'startup'})
    assert 'smoke-stale-login' not in context, context
    hook('session-init', {'hook_event_name': 'UserPromptSubmit', 'prompt': 'smoke prompt'})
    hook('observation', tool)
    paths = [path for path, _, _ in received]
    assert '/v1/sessions/start' in paths and '/v1/events' in paths, paths
    assert all(auth == 'Bearer smoke-key' for _, auth, _ in received), received
    assert not any(SECRET in body for _, _, body in received), 'secret was sent unredacted'
    assert_no_local_store()
    # Neither a missing key nor an unreachable server may start a local store.
    for broken in ({'CLAUDE_MEM_SERVER_API_KEY': ''},
                   {'CLAUDE_MEM_SERVER_URL': f'http://127.0.0.1:{free_port()}'}):
        subprocess.run([str(root / 'bin/claude-mem'), 'start'], env=env | broken, cwd=tmp,
                       capture_output=True, timeout=60)
        hook('session-init', {'hook_event_name': 'UserPromptSubmit', 'prompt': 'x'}, **broken)
        hook('observation', tool, **broken)
        assert_no_local_store()

    # Upstream turns the file tools off when the workspace is the home directory.
    project = home / 'project'
    project.mkdir()
    source = project / 'sample.py'
    source.write_text('def nix_memory_example():\n    return 42\n')
    messages = queue.Queue()
    with (home / 'mcp-stderr.log').open('w+') as stderr:
        process = subprocess.Popen([str(root / 'bin/claude-mem-mcp')], cwd=project, env=env,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=stderr, text=True, bufsize=1)

        def read_messages():
            for line in process.stdout:
                try:
                    messages.put(json.loads(line))
                except json.JSONDecodeError:
                    messages.put({'invalid_stdout': line})
            messages.put({'eof': process.poll()})

        threading.Thread(target=read_messages, daemon=True).start()
        request_id = 0

        def request(method, params):
            global request_id
            request_id += 1
            process.stdin.write(json.dumps({'jsonrpc': '2.0', 'id': request_id,
                                            'method': method, 'params': params}) + '\n')
            process.stdin.flush()
            while True:
                message = messages.get(timeout=90)
                assert 'invalid_stdout' not in message and 'eof' not in message, message
                if message.get('id') == request_id:
                    assert 'error' not in message, message
                    return message['result']

        try:
            request('initialize', {'protocolVersion': '2024-11-05', 'capabilities': {},
                                   'clientInfo': {'name': 'nix-smoke', 'version': '1'}})
            process.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
            process.stdin.flush()
            tools = {t['name'] for t in request('tools/list', {})['tools']}
            assert {'search', 'timeline', 'get_observations', 'smart_outline'} <= tools, tools
            result = request('tools/call', {'name': 'smart_outline',
                                            'arguments': {'file_path': str(source)}})
            outline = json.dumps(result)
            assert not result.get('isError') and 'nix_memory_example' in outline, outline
            assert 'Could not parse' not in outline, outline
            assert not (data / 'tree-sitter-libs').exists()
            assert_no_local_store()
            print('Codex preservation, server-only capture, redaction, MCP, and smart_outline passed')
        except BaseException:
            stderr.flush()
            stderr.seek(0)
            print(stderr.read(), file=sys.stderr)
            for log in (data / 'logs').glob('*.log'):
                print(log.read_text()[-12000:], file=sys.stderr)
            raise
        finally:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
            server.shutdown()
