#!/bin/sh
# setup.sh — install Siri -> Hermes over localhost HTTP (default) or shell.
# POSIX sh. macOS only: signing uses /usr/bin/shortcuts.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BRIDGE_SRC="$SCRIPT_DIR/siri-hermes.sh"
SERVER_SRC="$SCRIPT_DIR/siri-hermes-server.py"
NAME="Frag Hermes"
MODE="http"
PORT="8765"
HERMES_HOME_DIR="${HERMES_HOME:-$HOME/.hermes}"
PREFIX="$HERMES_HOME_DIR/bin"
OUT_DIR="$SCRIPT_DIR/dist"
CONFIG_DIR="$HERMES_HOME_DIR/siri-hermes"
CONFIG_FILE="$CONFIG_DIR/config"
SERVER_TARGET="$CONFIG_DIR/server.py"
AGENT_LABEL="local.siri-hermes"
AGENT_PLIST="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
PORT_GIVEN=0
VOICE=""
SPEAK=1
DRY_RUN=0
NO_OPEN=0
UNINSTALL=0

usage() {
    cat <<EOF
Usage: ${0##*/} [options]

  --mode http|shell      transport for the Shortcut (default: http)
  --port N               localhost port for http mode (default: 8765)
  --agent-plist PATH     LaunchAgent plist path (default: ~/Library/LaunchAgents/local.siri-hermes.plist)
  --name NAME            Shortcut name / Siri phrase (default: "$NAME")
  --prefix DIR           bridge install dir in shell mode (default: ~/.hermes/bin)
  --out DIR              write signed .shortcut here (default: ./dist)
  --voice NAME           voice for spoken answers (default: system voice)
  --no-speak             do not speak answers aloud
  --dry-run              generate + lint the Shortcut, write/sign nothing
  --no-open              do not open the signed .shortcut for import
  --uninstall            remove installed pieces (agent needs manual bootout)
  -h, --help             show this help

http mode installs a token-protected localhost server and a LaunchAgent;
the signed Shortcut POSTs to http://127.0.0.1:PORT/ask.
shell mode installs a POSIX-sh bridge and a Run Shell Script Shortcut.
EOF
}

die() {
    echo "${0##*/}: $*" >&2
    exit 1
}

while [ "$#" -gt 0 ]; do
    case $1 in
        --mode)
            [ "$#" -ge 2 ] || die "--mode needs a value"
            MODE=$2
            shift 2
            ;;
        --port)
            [ "$#" -ge 2 ] || die "--port needs a value"
            PORT=$2
            PORT_GIVEN=1
            shift 2
            ;;
        --agent-plist)
            [ "$#" -ge 2 ] || die "--agent-plist needs a value"
            AGENT_PLIST=$2
            shift 2
            ;;
        --name)
            [ "$#" -ge 2 ] || die "--name needs a value"
            NAME=$2
            shift 2
            ;;
        --prefix)
            [ "$#" -ge 2 ] || die "--prefix needs a value"
            PREFIX=$2
            shift 2
            ;;
        --out)
            [ "$#" -ge 2 ] || die "--out needs a value"
            OUT_DIR=$2
            shift 2
            ;;
        --voice)
            [ "$#" -ge 2 ] || die "--voice needs a value"
            VOICE=$2
            shift 2
            ;;
        --no-speak)
            SPEAK=0
            shift
            ;;
        --speak)
            SPEAK=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --no-open)
            NO_OPEN=1
            shift
            ;;
        --uninstall)
            UNINSTALL=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1 (try --help)"
            ;;
    esac
done

case $MODE in
    http|shell) ;;
    *) die "unknown mode: $MODE (use http or shell)" ;;
esac
case $PORT in
    ''|*[!0-9]*) die "--port must be a number" ;;
esac
[ "$PORT" -ge 1 ] 2>/dev/null && [ "$PORT" -le 65535 ] 2>/dev/null || die "--port out of range"

[ "$(uname -s)" = "Darwin" ] || die "this setup needs macOS (shortcuts / say / plutil)"

if [ "$UNINSTALL" -eq 1 ]; then
    rm -f "$PREFIX/siri-hermes" "$PREFIX/siri-hermes.bak"
    rm -f "$SERVER_TARGET" "$CONFIG_FILE" "$AGENT_PLIST" "$OUT_DIR/$NAME.shortcut"
    echo "Removed local files. If the agent was loaded, run:"
    echo "  launchctl bootout gui/$(id -u)/$AGENT_LABEL"
    echo "Delete the '$NAME' entry in the Shortcuts app manually."
    exit 0
fi

for cmd in python3 plutil; do
    command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"
done
if [ "$MODE" = "http" ]; then
    [ -r "$SERVER_SRC" ] || die "missing server script: $SERVER_SRC"
else
    [ -r "$BRIDGE_SRC" ] || die "missing bridge script: $BRIDGE_SRC"
fi
if [ "$DRY_RUN" -eq 0 ]; then
    command -v shortcuts >/dev/null 2>&1 || die "required command not found: shortcuts"
fi

TOKEN="DRY_RUN_TOKEN"
PYTHON_BIN=$(python3 -c 'import sys; print(sys.executable)')
if [ "$MODE" = "http" ] && [ "$DRY_RUN" -eq 0 ]; then
    mkdir -p "$CONFIG_DIR"
    if [ -f "$CONFIG_FILE" ]; then
        TOKEN=$(sed -n 's/^TOKEN=//p' "$CONFIG_FILE" | head -1)
        [ -n "$TOKEN" ] || die "existing config has no TOKEN: $CONFIG_FILE"
        # Keep an existing port unless --port was given explicitly.
        CURRENT_PORT=$(sed -n 's/^PORT=//p' "$CONFIG_FILE" | head -1)
        [ -n "$CURRENT_PORT" ] || CURRENT_PORT=$PORT
        if [ "$PORT_GIVEN" -eq 1 ]; then
            CURRENT_PORT=$PORT
        fi
    else
        TOKEN=$(python3 -c 'import secrets; print(secrets.token_hex(32))')
        CURRENT_PORT=$PORT
    fi
    umask 077
    cat > "$CONFIG_FILE" <<EOF
# siri-hermes localhost endpoint — keep this file private
PORT=$CURRENT_PORT
TOKEN=$TOKEN
TIMEOUT=240
EOF
    umask 022
    install -m 0755 "$SERVER_SRC" "$SERVER_TARGET"
    mkdir -p "$HERMES_HOME_DIR/logs"
    mkdir -p "$HOME/Library/LaunchAgents"
    cat > "$AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$AGENT_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$PYTHON_BIN</string>
    <string>$SERVER_TARGET</string>
    <string>--config</string>
    <string>$CONFIG_FILE</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HERMES_HOME_DIR/logs/siri-hermes.out.log</string>
  <key>StandardErrorPath</key><string>$HERMES_HOME_DIR/logs/siri-hermes.err.log</string>
</dict>
</plist>
EOF
    echo "Installed server: $SERVER_TARGET"
    echo "Installed LaunchAgent plist: $AGENT_PLIST (not loaded)"
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/siri-hermes.XXXXXX")
trap 'rm -rf "$WORK_DIR"' EXIT HUP INT TERM
UNSIGNED="$WORK_DIR/$NAME.shortcut"

# Build the Shortcut plist. Action identifiers/parameter names match macOS
# Shortcuts; the dictated question is either POSTed as JSON or piped to sh.
python3 - "$NAME" "$UNSIGNED" "$MODE" "$PREFIX" "$HOME" "$SPEAK" "$VOICE" "$PORT" "$TOKEN" <<'PY'
import plistlib
import shlex
import sys
import uuid

name, out, mode, prefix, home, speak, voice, port, token = sys.argv[1:10]
OBJ = "\ufffc"  # magic variable marker in Shortcuts text fields
SHORTCUT_INPUT = {"Type": "ExtensionInput"}


def new_id():
    return str(uuid.uuid4()).upper()


def token_string(value, *variables):
    positions = [i for i, char in enumerate(value) if char == OBJ]
    assert len(positions) == len(variables)
    return {
        "Value": {
            "string": value,
            "attachmentsByRange": {
                "{%d, 1}" % pos: var for pos, var in zip(positions, variables)
            },
        },
        "WFSerializationType": "WFTextTokenString",
    }


def attachment(ref, output_name=None):
    value = dict(ref)
    if output_name:
        value["OutputName"] = output_name
    return {"Value": value, "WFSerializationType": "WFTextTokenAttachment"}


def dictionary(items):
    return {
        "Value": {
            "WFDictionaryFieldValueItems": [
                {"WFItemType": 0, "WFKey": token_string(key), "WFValue": value}
                for key, value in items.items()
            ]
        },
        "WFSerializationType": "WFDictionaryFieldValue",
    }


def action(identifier, **params):
    return {
        "WFWorkflowActionIdentifier": "is.workflow.actions." + identifier,
        "WFWorkflowActionParameters": params,
    }


text_id, group_id, dictate_id, if_id = (new_id() for _ in range(4))
question = attachment({"Type": "ActionOutput", "OutputUUID": if_id}, "If Result")
answer_ref = None

actions = [
    # Shortcut input from Siri / another Shortcut, if present.
    action(
        "conditional",
        GroupingIdentifier=group_id,
        WFControlFlowMode=0,
        WFCondition=100,
        WFInput={"Type": "Variable", "Variable": attachment(SHORTCUT_INPUT)},
    ),
    action("gettext", UUID=text_id, WFTextActionText=token_string(OBJ, SHORTCUT_INPUT)),
    action("conditional", GroupingIdentifier=group_id, WFControlFlowMode=1),
    # Otherwise dictate now ("Hey Siri, Frag Hermes" -> speak the question).
    action("dictatetext", UUID=dictate_id),
    action("conditional", GroupingIdentifier=group_id, WFControlFlowMode=2, UUID=if_id),
]

if mode == "http":
    http_id, value_id = new_id(), new_id()
    actions.append(
        action(
            "downloadurl",
            UUID=http_id,
            WFURL=token_string("http://127.0.0.1:%s/ask" % port),
            WFHTTPMethod="POST",
            ShowHeaders=True,
            WFHTTPHeaders=dictionary(
                {
                    "Authorization": token_string("Bearer " + token),
                    "Content-Type": token_string("application/json"),
                }
            ),
            WFHTTPBodyType="JSON",
            WFJSONValues=dictionary({"query": token_string(OBJ, question)}),
        )
    )
    actions.append(
        action(
            "getvalueforkey",
            UUID=value_id,
            WFInput=attachment({"Type": "ActionOutput", "OutputUUID": http_id}, "Contents of URL"),
            WFGetDictionaryValueType="Value",
            WFDictionaryKey="answer",
        )
    )
    answer_ref = attachment({"Type": "ActionOutput", "OutputUUID": value_id}, "Dictionary Value")
else:
    if prefix.startswith(home.rstrip("/") + "/"):
        bridge = '"$HOME/' + prefix[len(home.rstrip("/")) + 1:] + '/siri-hermes"'
    else:
        bridge = shlex.quote(prefix.rstrip("/") + "/siri-hermes")
    args = ["--speak" if speak == "1" else "--no-speak"]
    if voice.strip():
        args += ["--voice", shlex.quote(voice)]
    actions.append(
        action(
            "runshellscript",
            UUID=new_id(),
            Script="exec %s %s" % (bridge, " ".join(args)),
            WFShellScriptActionShell="/bin/sh",
            WFShellScriptActionInputMode="Text",
            WFInput=question,
        )
    )

if answer_ref is not None:
    if speak == "1":
        actions.append(
            action("speaktext", WFText=token_string(OBJ, answer_ref), WFSpeakTextWait=True)
        )
    actions.append(action("showresult", WFInput=token_string(OBJ, answer_ref)))

workflow = {
    "WFWorkflowActions": actions,
    "WFWorkflowClientVersion": "2700.0.4",
    "WFWorkflowHasOutputFallback": False,
    "WFWorkflowIcon": {
        "WFWorkflowIconGlyphNumber": 59511,
        "WFWorkflowIconStartColor": 946986751,
    },
    "WFWorkflowImportQuestions": [],
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowName": name,
    "WFWorkflowOutputContentItemClasses": ["WFStringContentItem"],
    "WFWorkflowInputContentItemClasses": ["WFStringContentItem"],
    "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowTypes": [],
}

with open(out, "wb") as handle:
    plistlib.dump(workflow, handle, fmt=plistlib.FMT_XML)
PY

plutil -lint "$UNSIGNED" >/dev/null

if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] plist generated and linted ($MODE mode): $UNSIGNED"
    if [ "$MODE" = "http" ]; then
        echo "[dry-run] would install server/agent to $CONFIG_DIR and $AGENT_PLIST"
    else
        echo "[dry-run] would install bridge to $PREFIX/siri-hermes"
    fi
    echo "[dry-run] would sign -> $OUT_DIR/$NAME.shortcut"
    exit 0
fi

if [ "$MODE" = "shell" ]; then
    mkdir -p "$PREFIX"
    if [ -e "$PREFIX/siri-hermes" ]; then
        cp -p "$PREFIX/siri-hermes" "$PREFIX/siri-hermes.bak"
        echo "Backed up existing bridge to $PREFIX/siri-hermes.bak"
    fi
    install -m 0755 "$BRIDGE_SRC" "$PREFIX/siri-hermes"
    echo "Installed bridge: $PREFIX/siri-hermes"
fi

mkdir -p "$OUT_DIR"
SIGNED="$OUT_DIR/$NAME.shortcut"
shortcuts sign --mode anyone --input "$UNSIGNED" --output "$SIGNED"
echo "Signed Shortcut: $SIGNED"

if [ "$NO_OPEN" -eq 0 ]; then
    open "$SIGNED" || echo "Could not open $SIGNED; double-click it to import." >&2
fi

if [ "$MODE" = "http" ]; then
    cat <<EOF

Next:
  1. Start the localhost agent (required once):
       launchctl bootstrap gui/$(id -u) $AGENT_PLIST
  2. Check: curl -s http://127.0.0.1:$PORT/health
  3. In Shortcuts, add "$NAME" to Siri with the phrase "$NAME".
  4. Say "Hey Siri, $NAME" and dictate your question.
  5. Manual server run: $PYTHON_BIN $SERVER_TARGET --config $CONFIG_FILE
EOF
else
    cat <<EOF

Next:
  1. In Shortcuts, add "$NAME" to Siri with the phrase "$NAME".
  2. Allow shell/file permissions when macOS asks.
  3. Say "Hey Siri, $NAME" and dictate your question.
  4. Check with: $PREFIX/siri-hermes --query "Sag nur OK"
EOF
fi
