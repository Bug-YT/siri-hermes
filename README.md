# siri-hermes

Siri → Hermes Agent, in two POSIX `sh` scripts.

- `setup.sh` installs `siri-hermes.sh` into `$HERMES_HOME/bin` (default `~/.hermes/bin`),
  builds a Shortcut plist, signs it with `shortcuts sign`, and optionally opens it
  for import into the Shortcuts app.
- `siri-hermes.sh` takes the dictated question (argument, `--query`, or stdin),
  runs one `hermes chat --oneshot -Q --format text` turn, prints the answer and
  speaks it with macOS `say`.

## Requirements

macOS with Shortcuts, `python3`, `plutil`, `shortcuts`, and a working
`hermes` on PATH (or under `~/.hermes/hermes-agent/.hermes/bin`).

## Install

```sh
./setup.sh                 # sign + open "Frag Hermes.shortcut" for import
./setup.sh --dry-run       # only generate and lint the plist
./setup.sh --voice "Evan"  # pick a `say` voice
./setup.sh --no-speak      # text result only
./setup.sh --uninstall     # remove bridge and signed file
```

Then in the Shortcuts app: add the imported shortcut to Siri with the phrase
**"Frag Hermes"** and approve the shell/file permissions macOS asks for.
Say "Hey Siri, Frag Hermes", dictate the question, and Siri speaks the answer.

## Direct use

```sh
~/.hermes/bin/siri-hermes --query "Sag nur OK"
printf '%s' "Sag nur OK" | ~/.hermes/bin/siri-hermes --no-speak
HERMES_BIN=/path/to/hermes ~/.hermes/bin/siri-hermes "Sag nur OK"
```

Environment: `HERMES_BIN`, `HERMES_HOME`, `SIRI_HERMES_MAX_SPEECH`
(max spoken characters, default 1200).

## Notes

- The signed Shortcut uses an absolute (or `$HOME`-relative) path to the
  bridge, so re-run `setup.sh` after moving your home directory or changing
  `--prefix`.
- The bridge does **not** pass `--yolo`; any Hermes approval prompts still
  apply to tool calls triggered by a voice request.
- The Shortcut is deliberately not auto-added to Siri: macOS requires the
  user to confirm the import and the Siri phrase.
