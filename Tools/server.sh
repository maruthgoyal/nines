#!/bin/bash
# Runs the coach's server on this Mac, for the app on your phone, over Tailscale.
#   Tools/server.sh install              builds it, asks for the Claude key, starts it at login and shares it on your tailnet. Also updates it
#   Tools/server.sh status               whether it's running and reachable, and what's set up
#   Tools/server.sh set-push FILE.p8     lets it text you with the app closed, with a push key from Apple
#   Tools/server.sh set-tokens           gives out short-lived Claude tokens instead of using a key
#   Tools/server.sh set-key              changes the Claude key
#   Tools/server.sh rehearse             shows what it would text you right now, without sending it
#   Tools/server.sh test-push            sends a test text to your phone
#   Tools/server.sh uninstall            stops it and removes everything it kept
set -euo pipefail
cd "$(dirname "$0")/.."
stop() { echo "$1" >&2; exit 1; }

label=com.maruthgoyal.nines-server
folder="$HOME/Library/Application Support/Nines Server"
program="$folder/nines-server"
agent="$HOME/Library/LaunchAgents/$label.plist"
port=8377

tailscale=$(command -v tailscale || true)
[ -n "$tailscale" ] || tailscale=/Applications/Tailscale.app/Contents/MacOS/Tailscale
network() {
  [ -x "$tailscale" ] || stop "Tailscale isn't installed on this Mac."
  local id
  json=$("$tailscale" status --json) || stop "Tailscale isn't running."
  host=$(plutil -extract Self.DNSName raw - <<< "$json" 2> /dev/null) && [ -n "$host" ] || stop "Tailscale isn't connected."
  host=${host%.}
  id=$(plutil -extract Self.UserID raw - <<< "$json")
  login=$(plutil -extract "User.$id.LoginName" raw - <<< "$json") || stop "Can't tell who this Mac is signed in to Tailscale as."
}
# Read whole first: grep -q leaves at the first match, and with pipefail Tailscale's broken pipe would count as "no".
https_taken() { local s; s=$("$tailscale" serve status --json) && grep -Eq '"([^"]*:)?443"' <<< "$s"; }
running() { launchctl print "gui/$UID/$label" > /dev/null 2>&1; }
ready() { curl --silent --output /dev/null --max-time 10 --write-out '%{http_code}' "https://$host/ready" || true; }
shared() { local s; s=$("$tailscale" serve status 2> /dev/null) && grep -q "http://127.0.0.1:$port" <<< "$s"; }

case "${1:-}" in
  install)
    network
    [ -n "$(plutil -extract CertDomains.0 raw - <<< "$json" 2> /dev/null || true)" ] || stop "Turn on HTTPS certificates first, at https://login.tailscale.com/admin/dns"
    # Whatever this Mac shares on other ports stays as it is.
    shared || ! https_taken || stop "Tailscale is already sharing something else on this Mac's port 443. Look at: tailscale serve status"
    echo "Building."
    swift build --package-path Server --configuration release --quiet
    mkdir -p "$folder" "$(dirname "$agent")"
    rm -f "$program"   # macOS remembers a signature by file, and stops a program that was changed in place
    cp "$(swift build --package-path Server --configuration release --show-bin-path)/nines-server" "$program"
    # What it keeps can be read by the next version too, so this only asks the first time.
    "$program" set-key --keep
    rm -f "$agent"
    plutil -create xml1 "$agent"
    plutil -insert Label -string "$label" "$agent"
    plutil -insert ProgramArguments -json '[]' "$agent"
    for a in "$program" run --login "$login" --host "$host" --port "$port"; do plutil -insert ProgramArguments -string "$a" -append "$agent"; done
    plutil -insert RunAtLoad -bool true "$agent"
    plutil -insert KeepAlive -bool true "$agent"
    # The old one answers until here. Stopping takes a moment, and starting before it's gone fails.
    if running; then launchctl bootout "gui/$UID/$label"; for _ in 1 2 3 4 5 6 7 8 9 10; do running || break; sleep 1; done; fi
    launchctl bootstrap "gui/$UID" "$agent"
    "$tailscale" serve --bg "http://127.0.0.1:$port"
    for _ in 1 2 3 4 5 6; do code=$(ready); [ "$code" = 204 ] && break; sleep 5; done
    [ "$code" = 204 ] || stop "It's installed, but https://$host answered $code instead of 204."
    echo "It's running. In the app, open Settings > Coach on your Mac and enter: $host"
    ;;
  status)
    network
    running && echo "The server is running." || echo "The server isn't running."
    shared && echo "Tailscale is sharing it as $host." || echo "Tailscale isn't sharing it."
    code=$(ready); [ "$code" = 204 ] && echo "It answers and has a key." || echo "It answered $code instead of 204."
    [ ! -x "$program" ] || "$program" status
    ;;
  set-key | set-push | set-tokens)
    [ -x "$program" ] || stop "Run Tools/server.sh install first."
    case "$1" in
      set-key) "$program" set-key ;;
      set-tokens) network; "$program" set-tokens --host "$host" ;;
      set-push)
        [ $# = 2 ] || stop "Give it the file from Apple: Tools/server.sh set-push ~/Downloads/AuthKey_XXXXXXXXXX.p8"
        team=$(sed -nE 's/^ *DEVELOPMENT_TEAM *= *([A-Z0-9]{10}).*/\1/p' Config/Local.xcconfig 2> /dev/null || true)
        "$program" set-push "$2" ${team:+--team "$team"} ;;
    esac
    if running; then launchctl kickstart -k "gui/$UID/$label"; fi
    ;;
  rehearse | test-push)
    [ -x "$program" ] || stop "Run Tools/server.sh install first."
    "$program" "$1"
    ;;
  uninstall)
    running && launchctl bootout "gui/$UID/$label"
    [ -x "$tailscale" ] && shared && "$tailscale" serve --https=443 off
    [ -x "$program" ] && "$program" forget
    rm -f "$agent" "$program"
    [ ! -d "$folder" ] || rmdir "$folder"
    echo "It's gone from this Mac."
    ;;
  *) sed -n '2,10s/^# \{0,1\}//p' "$0"; exit 1 ;;
esac
