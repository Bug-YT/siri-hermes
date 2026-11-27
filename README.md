# siri-hermes

Siri → Hermes Agent. Default: a small token-protected **localhost HTTP endpoint**;
optional: a POSIX-sh bridge that a Shortcut runs directly.

- `setup.sh` (POSIX sh) installs the pieces, builds a Shortcut plist, signs it
  with `shortcuts sign`, and optionally opens it for import.
- `siri-hermes-server.py` (Python stdlib) serves `POST /ask` on `127.0.0.1`
  only, calls one `hermes chat --oneshot -Q --format text` turn, and returns
  JSON `{"answer": "..."}`. No query or answer is logged.
- `siri-hermes.sh` is the legacy shell bridge for `--mode shell` and direct CLI
  use.

## Requirements

macOS with Shortcuts, `python3`, `plutil`, `shortcuts`, and a working
`hermes` on PATH (or under `~/.hermes/hermes-agent/.hermes/bin`).

## Install (HTTP, default)

```sh
./setup.sh                        # install server + agent plist, sign Shortcut
./setup.sh --port 8766            # different localhost port
./setup.sh --agent-plist /path/to/plist  # custom LaunchAgent location
./setup.sh --dry-run              # only generate and lint the plist
./setup.sh --no-speak             # Shortcut shows text instead of speaking
./setup.sh --uninstall            # remove files (bootout agent manually)
```

Then:

```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.siri-hermes.plist
curl -s http://127.0.0.1:8765/health
```

In the Shortcuts app, add the imported **„Frag Hermes“** to Siri with that
phrase. Say „Hey Siri, Frag Hermes“, dictate the question; the Shortcut POSTs
it to the endpoint and speaks the answer.

Manual server run for debugging:

```sh
python3 ~/.hermes/siri-hermes/server.py --config ~/.hermes/siri-hermes/config
TOKEN=$(sed -n 's/^TOKEN=//p' ~/.hermes/siri-hermes/config)
curl -s -X POST http://127.0.0.1:8765/ask \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"query":"Sag nur OK"}'
```

## Legacy shell mode

```sh
./setup.sh --mode shell
~/.hermes/bin/siri-hermes --query "Sag nur OK"
printf '%s' "Sag nur OK" | ~/.hermes/bin/siri-hermes --no-speak
HERMES_BIN=/path/to/hermes ~/.hermes/bin/siri-hermes "Sag nur OK"
```

Bridge env: `HERMES_BIN`, `HERMES_HOME`, `SIRI_HERMES_MAX_SPEECH`.

## Notes

- The endpoint binds to `127.0.0.1` only and requires `Authorization: Bearer
  <token>`. The token lives in `~/.hermes/siri-hermes/config` (mode 0600) and
  is embedded in the signed Shortcut — keep both private.
- Siri on an iPhone will hit the *iPhone's* localhost, not the Mac's. This
  setup targets Siri on the Mac. For other devices, put the endpoint behind
  an authenticated tunnel instead of exposing the port.
- Hermes approval prompts still apply; neither transport passes `--yolo`.
- The Shortcut is deliberately not auto-added to Siri: macOS requires the
  user to confirm import and the Siri phrase.
