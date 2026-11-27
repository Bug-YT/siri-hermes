#!/bin/sh
# siri-hermes — bridge from a Siri Shortcut to Hermes Agent.
# POSIX sh. Reads the question from arguments or stdin, asks Hermes once,
# prints the answer and (optionally) speaks it with macOS `say`.
set -eu

PROG=${0##*/}
NO_SPEAK=0
VOICE=""
QUERY=""
HAS_QUERY=0

usage() {
    cat <<EOF
Usage: $PROG [-h] [--no-speak] [--speak] [--voice VOICE] [--query TEXT] [TEXT ...]

  --query TEXT   question to send (wins over stdin)
  TEXT ...       question as positional arguments
  (no args)      question is read from stdin
  --speak        speak the answer with \`say\` (default)
  --no-speak     only print the answer, do not speak
  --voice NAME   \`say\` voice name (default: system voice)

Environment:
  HERMES_BIN              path to the hermes executable (override)
  HERMES_HOME             Hermes home directory (default: \$HOME/.hermes)
  SIRI_HERMES_MAX_SPEECH  max spoken characters (default: 1200)
EOF
}

while [ "$#" -gt 0 ]; do
    case $1 in
        -h|--help)
            usage
            exit 0
            ;;
        --no-speak)
            NO_SPEAK=1
            shift
            ;;
        --speak)
            NO_SPEAK=0
            shift
            ;;
        --voice)
            if [ "$#" -lt 2 ]; then
                echo "$PROG: --voice needs a value" >&2
                exit 2
            fi
            VOICE=$2
            shift 2
            ;;
        --query)
            if [ "$#" -lt 2 ]; then
                echo "$PROG: --query needs a value" >&2
                exit 2
            fi
            QUERY=$2
            HAS_QUERY=1
            shift 2
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "$PROG: unknown option: $1" >&2
            exit 2
            ;;
        *)
            break
            ;;
    esac
done

if [ "$HAS_QUERY" -eq 0 ] && [ "$#" -gt 0 ]; then
    QUERY=$*
    HAS_QUERY=1
fi

if [ "$HAS_QUERY" -eq 0 ] && [ ! -t 0 ]; then
    QUERY=$(cat)
    HAS_QUERY=1
fi

# Normalise whitespace: Siri dictation and Shortcuts like to add newlines.
QUERY=$(printf '%s' "$QUERY" | tr '\015\012' '  ' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')

if [ -z "$QUERY" ]; then
    echo "$PROG: no question received (argument, --query or stdin)" >&2
    exit 2
fi

HERMES_BIN=${HERMES_BIN:-}
if [ -z "$HERMES_BIN" ]; then
    HERMES_BIN=$(command -v hermes 2>/dev/null || true)
fi
if [ -z "$HERMES_BIN" ]; then
    for candidate in \
        "${HERMES_HOME:-$HOME/.hermes}/hermes-agent/.hermes/bin/hermes" \
        "$HOME/.hermes/hermes-agent/.hermes/bin/hermes" \
        "${HERMES_HOME:-$HOME/.hermes}/bin/hermes" \
        "$HOME/.hermes/bin/hermes" \
        "$HOME/.local/bin/hermes" \
        /opt/homebrew/bin/hermes \
        /usr/local/bin/hermes
    do
        if [ -x "$candidate" ]; then
            HERMES_BIN=$candidate
            break
        fi
    done
fi
if [ -z "$HERMES_BIN" ]; then
    echo "$PROG: hermes not found; set HERMES_BIN or install Hermes Agent" >&2
    exit 127
fi

# Shortcuts starts shells with a tiny PATH; add the usual Hermes locations.
PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:${HERMES_HOME:-$HOME/.hermes}/hermes-agent/.hermes/bin"
export PATH

set +e
ANSWER=$("$HERMES_BIN" chat --in "$HOME" -q "$QUERY" --oneshot -Q --format text 2>&1)
RC=$?
set -e

ANSWER=$(printf '%s' "$ANSWER" | tr -d '\015' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')

if [ "$RC" -ne 0 ]; then
    printf '%s\n' "$ANSWER" >&2
    echo "$PROG: hermes exited with status $RC" >&2
    exit "$RC"
fi

printf '%s\n' "$ANSWER"

if [ "$NO_SPEAK" -eq 0 ] && [ -n "$ANSWER" ] && command -v say >/dev/null 2>&1; then
    MAX=${SIRI_HERMES_MAX_SPEECH:-1200}
    case $MAX in
        ''|*[!0-9]*) MAX=1200 ;;
    esac
    SPOKEN=$(printf '%s' "$ANSWER" | cut -c 1-"$MAX")
    if [ -n "$VOICE" ]; then
        printf '%s' "$SPOKEN" | say -v "$VOICE"
    else
        printf '%s' "$SPOKEN" | say
    fi
fi

exit 0
