#!/bin/bash
# saintctl ai (Ollama) against a fake GitHub on localhost: install, checksum refusal, update, newest-already,
# status, remove. A stand-in systemctl records what the user service would do; the "Ollama" is a small script.
set -u
. "$(dirname "$0")/lib.sh"
for c in curl zstd python3 tar; do command -v "$c" >/dev/null || skip "no $c"; done

H="$T/home"; W="$T/web"; mkdir -p "$H" "$T/bin" "$W"
A="$T/cmd-ai"
copy_tool "$ROOTFS/usr/libexec/saintos/cmd/ai" "$A" -e "s|/usr/libexec/saintos/lib.sh|$ROOTFS/usr/libexec/saintos/lib.sh|"

# A fake release: bin/ollama prints its version, as the real one does.
release() {   # VERSION
    local v="$1" d="$T/rel-$1"
    mkdir -p "$d/bin" "$d/lib/ollama" "$W/download/v$v"
    printf '#!/bin/sh\n[ "$1" = --version ] && { echo "ollama version is %s"; exit 0; }\n[ "$1" = pull ] && { echo "pulled $2"; exit 0; }\n[ "$1" = ps ] && { echo "NAME ID SIZE PROCESSOR"; exit 0; }\nexit 0\n' "$v" > "$d/bin/ollama"
    chmod +x "$d/bin/ollama"; echo cuda > "$d/lib/ollama/libggml-cuda.so"
    tar -C "$d" -cf - bin lib | zstd -q -o "$W/download/v$v/ollama-linux-amd64.tar.zst"
    (cd "$W/download/v$v" && sha256sum ollama-linux-amd64.tar.zst | sed 's|  |  ./|' > sha256sum.txt)
}
release 0.40.25
echo v0.40.25 > "$W/latest"

# A web server that answers /latest with a redirect to /tag/<version>, like GitHub.
cat > "$T/server.py" <<'EOF'
import http.server, os, sys
root = sys.argv[2]
class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=root, **k)
    def log_message(self, *a): pass
    def do_HEAD(self): self.route(head=True)
    def do_GET(self): self.route(head=False)
    def route(self, head):
        if self.path == "/latest":
            tag = open(os.path.join(root, "latest")).read().strip()
            self.send_response(302); self.send_header("Location", "/tag/" + tag); self.end_headers(); return
        if self.path.startswith("/tag/"):
            self.send_response(200); self.send_header("Content-Length", "2"); self.end_headers()
            if not head: self.wfile.write(b"ok")
            return
        return super().do_HEAD() if head else super().do_GET()
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
EOF
port=$((20000 + RANDOM % 20000))
python3 "$T/server.py" "$port" "$W" & web=$!
trap 'kill $web 2>/dev/null' EXIT
wait_for "curl -s -o /dev/null http://127.0.0.1:$port/latest" 200

printf '#!/bin/sh\necho "$*" >> "%s/systemctl.log"\ncase "$*" in *is-active*) [ -e "%s/active" ] ;; esac\n' "$T" "$T" > "$T/bin/systemctl"
chmod +x "$T/bin/systemctl"
run() { HOME="$H" XDG_DATA_HOME= XDG_CONFIG_HOME= XDG_CACHE_HOME= PATH="$T/bin:$PATH" SAINTOS_OLLAMA_BASE="http://127.0.0.1:$port" SAINTOS_OLLAMA_MIN_GB="${MIN:-0}" "$A" "$@"; }
D="$H/.local/share/saintos/ollama"

echo "== status before"
out="$(run 2>&1)"; ok not-installed 'echo "$out" | grep -q "Ollama isn.t installed. Install it with: saintctl ai install"'
run update >/dev/null 2>&1; ok update-needs-install '[ $? = 1 ]'

echo "== install"
out="$(MIN=999999 run install 2>&1)"; ok space-checked 'echo "$out" | grep -q "needs about 999999 GB free" && ! [ -e "$D" ]'
out="$(run install 2>&1)"; echo "$out" | tail -3 | sed 's/^/  | /'
ok installed '[ -x "$D/bin/ollama" ] && [ -f "$D/lib/ollama/libggml-cuda.so" ] && [ "$(readlink "$H/.local/bin/ollama")" = "$D/bin/ollama" ]'
ok unit-written 'grep -qx "ExecStart=$D/bin/ollama serve" "$H/.config/systemd/user/ollama.service" && grep -qx "Environment=OLLAMA_HOST=127.0.0.1:11434" "$H/.config/systemd/user/ollama.service"'
ok service-enabled 'grep -q -- "--user enable --now ollama.service" "$T/systemctl.log"'
ok says-next 'echo "$out" | grep -q "Ollama 0.40.25 is installed" && echo "$out" | grep -q "saintctl ai pull"'
ok no-temp-left '[ -z "$(ls -A "$H/.cache/saintos" 2>/dev/null)" ] && ! [ -e "$D.new" ] && ! [ -e "$D.old" ]'
out="$(run install 2>&1)"; ok newest-already 'echo "$out" | grep -qx "Ollama 0.40.25 is the newest release."'

echo "== update"
release 0.41.0; echo v0.41.0 > "$W/latest"; : > "$T/systemctl.log"
out="$(run update 2>&1)"
ok updated '"$D/bin/ollama" --version | grep -q 0.41.0 && echo "$out" | grep -q "Ollama 0.41.0 is installed" && ! echo "$out" | grep -q "saintctl ai pull"'
ok stopped-before-swap 'grep -q -- "--user stop ollama.service" "$T/systemctl.log"'

echo "== refuses a bad download"
release 0.42.0; echo v0.42.0 > "$W/latest"
echo "0000000000000000000000000000000000000000000000000000000000000000  ./ollama-linux-amd64.tar.zst" > "$W/download/v0.42.0/sha256sum.txt"
out="$(run update 2>&1)"; rc=$?
ok checksum-refused '[ $rc != 0 ] && echo "$out" | grep -q "doesn.t match Ollama.s published SHA-256" && "$D/bin/ollama" --version | grep -q 0.41.0'
printf 'abc  ./other-file\n' > "$W/download/v0.42.0/sha256sum.txt"
out="$(run update 2>&1)"; ok no-entry-refused 'echo "$out" | grep -q "has no entry for ollama-linux-amd64.tar.zst" && "$D/bin/ollama" --version | grep -q 0.41.0'
echo "not-a-version" > "$W/latest"; out="$(run update 2>&1)"; ok bad-tag-refused 'echo "$out" | grep -q "couldn.t read Ollama.s newest release"'

echo "== status, pull"
touch "$T/active"; out="$(run 2>&1)"
ok status-shows 'echo "$out" | grep -q "^Ollama 0.41.0" && echo "$out" | grep -q "^Service: running" && echo "$out" | grep -q "^GPU: "'
out="$(run pull qwen3:8b 2>&1)"; ok pull-runs 'echo "$out" | grep -qx "pulled qwen3:8b"'
run pull >/dev/null 2>&1; ok pull-needs-name '[ $? != 0 ]'

echo "== live session, remove"
ok live-refused 'grep -q "live-session" "$A"'
mkdir -p "$H/.ollama/models"; out="$(run remove 2>&1)"
ok removed '! [ -e "$D" ] && ! [ -e "$H/.local/bin/ollama" ] && ! [ -e "$H/.config/systemd/user/ollama.service" ] && [ -d "$H/.ollama/models" ] && echo "$out" | grep -q "still in ~/.ollama"'
run remove --models >/dev/null 2>&1; ok removed-models '! [ -e "$H/.ollama" ]'
out="$(run --help)"; ok help 'echo "$out" | grep -q "saintctl ai pull MODEL"'

finish
