# What it takes to start the given processes again, for keeping the applications of a space.
# One record per process: pid, folder, whether it is a terminal, tmux session, when that was
# created, and the command line. Fields end in US (\037), records in RS (\036).

# Prints "<leads a session> <foreground process>" for a child that has a terminal.
terminal_of() {
    child=$1 stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    # shellcheck disable=SC2086
    set -- ${stat##*) } # state, parent, group, session, terminal, foreground group, ...
    [ "$4" = "$child" ] && [ "$5" != 0 ] && echo "$6"
}

clients=
for pid; do
    [ -r "/proc/$pid/cmdline" ] || continue
    folder=$(readlink "/proc/$pid/cwd") terminal='' session='' created=''
    for child in $(cat "/proc/$pid"/task/*/children 2>/dev/null); do
        front=$(terminal_of "$child") || continue
        terminal=1
        # A terminal is where its shell is, and tmux where its current pane is.
        folder=$(readlink "/proc/$child/cwd")
        if [ "$(cat "/proc/$front/comm" 2>/dev/null)" = "tmux: client" ]; then
            # Session names never contain a colon.
            clients=${clients:-$(tmux list-clients -F '#{client_pid}:#{session_created}:#{session_name}:#{pane_current_path}' 2>/dev/null)}
            line=$(printf '%s\n' "$clients" | grep "^$front:" | head -n 1)
            if [ -n "$line" ]; then
                line=${line#*:} created=${line%%:*}
                line=${line#*:} session=${line%%:*}
                folder=${line#*:}
            fi
        fi
        break
    done
    printf '%s\037%s\037%s\037%s\037%s\037' "$pid" "$folder" "$terminal" "$session" "$created"
    tr '\0' '\037' <"/proc/$pid/cmdline"
    printf '\036'
done
