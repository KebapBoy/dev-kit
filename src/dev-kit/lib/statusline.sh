# shellcheck shell=bash
# dev-kit statusline: the status line of Claude Code, the same in every devcontainer, Docker Sandbox
# and on the host: model, context window and the usage of the rate limits.

statusline_usage() {
    cat << 'EOF2'
Usage: dev-kit statusline

The command for Claude Code's "statusLine" setting. It reads the session JSON that Claude Code
sends on stdin and prints one line, for example:

  Sonnet | ctx: 12% | 5h used: 34% | 7d used: 8%

Parts the session does not have (the rate limits exist only with a subscription, and only after
the first answer) are left out. It prints nothing and exits 0 when there is no JSON or no jq, so
the status line is never an error.

Set it for every devcontainer or sandbox in the host's managed settings,
~/.config/dev-kit/claude-code/managed-settings.json:

  "statusLine": { "type": "command", "command": "dev-kit statusline" }
EOF2
}

cmd_statusline() {
    case "${1:-}" in
        "") ;;
        -h | --help)
            statusline_usage
            return 0
            ;;
        *)
            statusline_usage >&2
            die "unknown option: $1"
            ;;
    esac
    command -v jq > /dev/null || return 0
    # Numbers only, so no text of the session reaches the terminal but the model's name, which
    # sanitize_ascii cleans like every message
    jq -r '[
        (.model.display_name? | strings),
        (.context_window.used_percentage? | numbers | round | "ctx: \(.)%"),
        (.rate_limits.five_hour.used_percentage? | numbers | round | "5h used: \(.)%"),
        (.rate_limits.seven_day.used_percentage? | numbers | round | "7d used: \(.)%")
    ] | join(" | ")' 2> /dev/null | sanitize_ascii || true
}
