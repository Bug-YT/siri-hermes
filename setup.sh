#!/bin/sh
# setup.sh — install the Siri -> Hermes bridge and build a signed Shortcut.
# POSIX sh. macOS only: signing uses /usr/bin/shortcuts.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BRIDGE_SRC="$SCRIPT_DIR/siri-hermes.sh"
NAME="Frag Hermes"
PREFIX="${HERMES_HOME:-$HOME/.hermes}/bin"
OUT_DIR="$SCRIPT_DIR/dist"
VOICE=""
SPEAK=1
DRY_RUN=0
NO_OPEN=0
UNINSTALL=0

usage() {
    cat <<EOF
Usage: ${0##*/} [options]

  --name NAME        Shortcut name / Siri phrase (default: "$NAME")
  --prefix DIR       install bridge here (default: \$HERMES_HOME/bin or ~/.hermes/bin)
  --out DIR          write signed .shortcut here (default: ./dist)
  --voice NAME       \`say\` voice for spoken answers (default: system voice)
  --no-speak         do not speak answers aloud
  --dry-run          generate + lint the Shortcut, install/sign nothing
  --no-open          do not open the signed .shortcut for import
  --uninstall        remove bridge and signed file (Shortcut in app stays)
  -h, --help         show this help

After running: open Shortcuts, add "Frag Hermes" to Siri, allow shell access.
Then say: "Hey Siri, Frag Hermes" and dictate the question.
EOF
}

die() {
    echo "${0##*/}: $*" >&2
    exit 1
}

while [ "$#" -gt 0 ]; do
    case $1 in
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

[ "$(uname -s)" = "Darwin" ] || die "this setup needs macOS (shortcuts / say / plutil)"

if [ "$UNINSTALL" -eq 1 ]; then
    rm -f "$PREFIX/siri-hermes" "$OUT_DIR/$NAME.shortcut"
    echo "Removed bridge and signed file. Delete the '$NAME' entry in the Shortcuts app manually."
    exit 0
fi

[ -r "$BRIDGE_SRC" ] || die "missing bridge script: $BRIDGE_SRC"
for cmd in python3 plutil; do
    command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"
done
if [ "$DRY_RUN" -eq 0 ]; then
    command -v shortcuts >/dev/null 2>&1 || die "required command not found: shortcuts"
    command -v hermes >/dev/null 2>&1 || {
        command -v "$HOME/.hermes/hermes-agent/.hermes/bin/hermes" >/dev/null 2>&1 ||
        [ -x "$HOME/.hermes/hermes-agent/.hermes/bin/hermes" ] ||
        die "hermes not found; install Hermes Agent or set up PATH first"
    }
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/siri-hermes.XXXXXX")
trap 'rm -rf "$WORK_DIR"' EXIT HUP INT TERM
UNSIGNED="$WORK_DIR/$NAME.shortcut"

# Build the Shortcut plist. Uses real action identifiers/parameter names from
# macOS Shortcuts; the shell action receives the dictated question on stdin.
python3 - "$NAME" "$UNSIGNED" "$PREFIX" "$HOME" "$SPEAK" "$VOICE" <<'PY'
import plistlib
import shlex
import sys
import uuid

name, out, prefix, home, speak, voice = sys.argv[1:7]
OBJ = "\ufffc"  # magic variable marker in Shortcuts text fields
SHORTCUT_INPUT = {"Type": "ExtensionInput"}


def new_id():
    return str(uuid.uuid4()).upper()


def token(value, *variables):
    """A Shortcuts text field with variables substituted at OBJ positions."""
    positions = [i for i, char in enumerate(value) if char == OBJ]
    assert len(positions) == len(variables)
    attachments = {
        "{%d, 1}" % pos: var
        for pos, var in zip(positions, variables)
    }
    return {
        "Value": {"string": value, "attachmentsByRange": attachments},
        "WFSerializationType": "WFTextTokenString",
    }


def attachment(ref, output_name=None):
    value = dict(ref)
    if output_name:
        value["OutputName"] = output_name
    return {"Value": value, "WFSerializationType": "WFTextTokenAttachment"}


def action(identifier, **params):
    return {
        "WFWorkflowActionIdentifier": "is.workflow.actions." + identifier,
        "WFWorkflowActionParameters": params,
    }


text_id = new_id()
group_id = new_id()
dictate_id = new_id()
if_id = new_id()
shell_id = new_id()

if prefix.startswith(home.rstrip("/") + "/"):
    bridge = '"$HOME/' + prefix[len(home.rstrip("/")) + 1:] + '/siri-hermes"'
else:
    bridge = shlex.quote(prefix.rstrip("/") + "/siri-hermes")

args = ["--speak" if speak == "1" else "--no-speak"]
if voice.strip():
    args += ["--voice", shlex.quote(voice)]
script = "exec %s %s" % (bridge, " ".join(args))

actions = [
    # Text passed to the Shortcut by Siri (e.g. via "Run Shortcut"), if any.
    action(
        "conditional",
        GroupingIdentifier=group_id,
        WFControlFlowMode=0,
        WFCondition=100,
        WFInput={"Type": "Variable", "Variable": attachment(SHORTCUT_INPUT)},
    ),
    action(
        "gettext",
        UUID=text_id,
        WFTextActionText=token(OBJ, SHORTCUT_INPUT),
    ),
    action("conditional", GroupingIdentifier=group_id, WFControlFlowMode=1),
    # Otherwise: listen now ("Hey Siri, Frag Hermes" -> dictate question).
    action("dictatetext", UUID=dictate_id),
    action("conditional", GroupingIdentifier=group_id, WFControlFlowMode=2, UUID=if_id),
    # Ask Hermes; the "If Result" text arrives on stdin.
    action(
        "runshellscript",
        UUID=shell_id,
        Script=script,
        WFShellScriptActionShell="/bin/sh",
        WFShellScriptActionInputMode="Text",
        WFInput=attachment(
            {"Type": "ActionOutput", "OutputUUID": if_id}, "If Result"
        ),
    ),
]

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
    echo "[dry-run] plist generated and linted: $UNSIGNED"
    echo "[dry-run] would install $BRIDGE_SRC -> $PREFIX/siri-hermes"
    echo "[dry-run] would sign -> $OUT_DIR/$NAME.shortcut"
    exit 0
fi

mkdir -p "$PREFIX"
if [ -e "$PREFIX/siri-hermes" ]; then
    cp -p "$PREFIX/siri-hermes" "$PREFIX/siri-hermes.bak"
    echo "Backed up existing bridge to $PREFIX/siri-hermes.bak"
fi
install -m 0755 "$BRIDGE_SRC" "$PREFIX/siri-hermes"
echo "Installed bridge: $PREFIX/siri-hermes"

mkdir -p "$OUT_DIR"
SIGNED="$OUT_DIR/$NAME.shortcut"
shortcuts sign --mode anyone --input "$UNSIGNED" --output "$SIGNED"
echo "Signed Shortcut: $SIGNED"

if [ "$NO_OPEN" -eq 0 ]; then
    open "$SIGNED" || echo "Could not open $SIGNED; double-click it to import." >&2
fi

cat <<EOF

Next:
  1. In Shortcuts, add the imported "$NAME" shortcut to Siri with the phrase "$NAME".
  2. Allow Shortcuts to run shell scripts / access files when macOS asks.
  3. Say "Hey Siri, $NAME", then dictate your question.
  4. Check with: $PREFIX/siri-hermes --query "Sag nur OK"
EOF
