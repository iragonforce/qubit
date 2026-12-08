# Clipboard capture for Bash and Zsh.
# Local macOS: HTML code blocks for ChatGPT.
# SSH/tmux: original plain-text clipboard transport.
# Capture files are temporary and removed after copying.

_capture_osc52() {
    local encoded
    encoded="$(base64 < "$1" | tr -d '\r\n')" || return 1
    printf '\033]52;c;%s\a' "$encoded" > /dev/tty
}

_capture_copy_file() {
    local file="$1" bytes
    bytes="$(wc -c < "$file" | tr -d '[:space:]')"
    if [ "$bytes" -gt "${CAPTURE_MAX_CLIP_BYTES:-262144}" ]; then
        printf 'Clipboard limit exceeded (%s bytes).\n' "$bytes" >&2
        return 1
    fi

    if [ -n "${TMUX:-}" ]; then
        tmux load-buffer -w "$file"
    elif [ -n "${SSH_CONNECTION:-}${SSH_TTY:-}" ]; then
        _capture_osc52 "$file"
    elif [ "$(uname -s)" = "Darwin" ]; then
        pbcopy < "$file"
    elif [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-copy >/dev/null 2>&1; then
        wl-copy < "$file"
    elif [ -n "${DISPLAY:-}" ] && command -v xclip >/dev/null 2>&1; then
        xclip -selection clipboard < "$file"
    else
        _capture_osc52 "$file"
    fi
}

clip() {
    local tmp rc
    tmp="$(mktemp "${TMPDIR:-/tmp}/capture-clip.XXXXXX")" || return 1
    cat > "$tmp"
    _capture_copy_file "$tmp"
    rc=$?
    rm -f "$tmp"
    return "$rc"
}

_capture_copy_html() {
    local file="$1" bytes
    bytes="$(wc -c < "$file" | tr -d '[:space:]')"
    if [ "$bytes" -gt "${CAPTURE_MAX_CLIP_BYTES:-262144}" ]; then
        printf 'Clipboard limit exceeded (%s bytes).\n' "$bytes" >&2
        return 1
    fi

    /usr/bin/osascript -l JavaScript - "$file" <<'JXA'
ObjC.import("Foundation");
ObjC.import("AppKit");

function run(argv) {
    var source = $.NSString.stringWithContentsOfFileEncodingError(
        $(argv[0]),
        $.NSUTF8StringEncoding,
        null
    );
    if (!source) {
        throw new Error("Cannot read capture file");
    }

    var raw = ObjC.unwrap(source);
    var escaped = raw
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;");
    var rich = "<pre><code>" + escaped + "</code></pre>";

    var board = $.NSPasteboard.generalPasteboard;
    board.clearContents;

    var htmlOK = board.setStringForType(
        $(rich),
        $.NSPasteboardTypeHTML
    );
    var textOK = board.setStringForType(
        $(raw),
        $.NSPasteboardTypeString
    );
    if (!htmlOK || !textOK) {
        throw new Error("Clipboard write failed");
    }
}
JXA
}

capture() {
    local dir logfile rc copy_rc

    dir="${TMPDIR:-/tmp}/capture"
    mkdir -p -m 700 "$dir" || return 1
    logfile="$(mktemp "$dir/$(hostname)-$(date +%Y%m%d-%H%M%S).XXXXXX")" || return 1

    if [ "$#" -eq 0 ]; then
        (
            set -o pipefail
            cat | tee "$logfile"
        )
    else
        (
            set -o pipefail
            "$@" 2>&1 | tee "$logfile"
        )
    fi
    rc=$?

    # The native clipboard on the Mac supports HTML; remote sessions use
    # the original OSC52/tmux forwarding to the SSH client.
    if [ -n "${SSH_CONNECTION:-}${SSH_TTY:-}" ]; then
        _capture_copy_file "$logfile"
        copy_rc=$?
    else
        _capture_copy_html "$logfile"
        copy_rc=$?
    fi

    if [ "$copy_rc" -eq 0 ]; then
        printf '\nClipboard transfer requested.\n' >&2
    else
        printf '\nClipboard unavailable.\n' >&2
    fi

    rm -f "$logfile"
    return "$rc"
}
