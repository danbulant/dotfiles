# Starts a saved application: resume.sh <folder> <tmux session> <when it was created> <command...>
# A terminal goes back to its tmux session while that is still the same one, not one that got its
# name later.
cd "$1" 2>/dev/null || cd || exit
session=$2 created=$3
shift 3
if [ -n "$session" ] && [ "$(tmux display-message -p -t "=$session:" '#{session_created}' 2>/dev/null)" = "$created" ]; then
    exec "$1" -e tmux attach-session -t "=$session"
fi
exec "$@"
