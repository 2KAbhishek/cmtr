#!/usr/bin/env bats

load test_helper

@test "ensure_git_repo fails outside a git repository" {
    cd "$TEST_TMPDIR"
    run ensure_git_repo
    [ "$status" -ne 0 ]
    [[ "$output" == *"Not inside a git repository"* ]]
}

@test "list_changed_files reports modified, untracked, and renamed files" {
    cd "$REPO_DIR"
    echo "modified" >>a.txt
    echo "new file" >b.txt
    git mv a.txt renamed.txt
    echo "space content" >"with space.txt"

    run list_changed_files
    [ "$status" -eq 0 ]
    [[ "$output" == *$'renamed.txt'* ]]
    [[ "$output" == *$'b.txt'* ]]
    [[ "$output" == *$'with space.txt'* ]]
}

@test "stage_file and unstage_file handle valid files and empty args safely" {
    cd "$REPO_DIR"
    echo "change" >>a.txt

    run stage_file a.txt
    [ "$status" -eq 0 ]
    run git diff --cached --name-only
    [ "$output" = "a.txt" ]

    # Empty arg must be a no-op and leave a.txt staged
    run unstage_file ""
    [ "$status" -eq 0 ]
    run git diff --cached --name-only
    [ "$output" = "a.txt" ]

    run unstage_file a.txt
    [ "$status" -eq 0 ]
    run git diff --cached --name-only
    [ -z "$output" ]
}

@test "preview_unstaged handles untracked files and caps huge diffs at 400 lines" {
    cd "$REPO_DIR"
    echo "untracked content" >new.txt
    run preview_unstaged new.txt
    [ "$status" -eq 0 ]
    [[ "$output" == *"untracked content"* ]]

    seq 1 600 >a.txt
    run preview_unstaged a.txt
    [ "$status" -eq 0 ]
    local line_count
    line_count="$(printf '%s\n' "$output" | wc -l | tr -d ' ')"
    [ "$line_count" -le 450 ]
}

@test "preview_staged shows message when nothing staged and shows staged diff when staged" {
    cd "$REPO_DIR"
    run preview_staged a.txt
    [ "$status" -eq 0 ]
    [[ "$output" == *"No staged changes"* ]]

    echo "staged line" >>a.txt
    git add a.txt
    run preview_staged a.txt
    [ "$status" -eq 0 ]
    [[ "$output" == *"staged line"* ]]
}

@test "fzf_at_least and fzf_has_user_color work as expected" {
    FZF_VERSION="0.77.0"
    run fzf_at_least "0.77.0"
    [ "$status" -eq 0 ]
    run fzf_at_least "0.78.0"
    [ "$status" -ne 0 ]

    run fzf_has_user_color
    [ "$status" -ne 0 ]
    FZF_DEFAULT_OPTS="--color=hl:148"
    run fzf_has_user_color
    [ "$status" -eq 0 ]
}

@test "select_commit exits cleanly when repo has no changes" {
    cd "$REPO_DIR"
    run select_commit
    [ "$status" -eq 0 ]
    [[ "$output" == *"No changed or untracked files"* ]]
}

@test "backup_commit stages and commits all changes with timestamp message" {
    cd "$REPO_DIR"
    echo "backup data" >backup.txt
    run backup_commit
    [ "$status" -eq 0 ]
    run git status --short
    [ -z "$output" ]
    run git log -1 --pretty=%s
    [ -n "$output" ]
}

@test "batch_commit creates separate commits for files" {
    cd "$REPO_DIR"
    echo "one" >file1.txt
    echo "two" >file2.txt
    local before after
    before="$(git rev-list --count HEAD)"
    run batch_commit
    [ "$status" -eq 0 ]
    after="$(git rev-list --count HEAD)"
    [ "$((after - before))" -ge 2 ]
    run git log -n 3 --pretty=%s
    [[ "$output" == *"feat: add file1.txt"* ]]
    [[ "$output" == *"feat: add file2.txt"* ]]
}

@test "sync_commit pulls, commits backup, and pushes to remote" {
    local bare="$TEST_TMPDIR/remote.git"
    git init --bare -q "$bare"
    git -C "$REPO_DIR" remote add origin "$bare"
    local branch
    branch="$(git -C "$REPO_DIR" branch --show-current)"
    git -C "$REPO_DIR" push -qu origin "$branch"

    cd "$REPO_DIR"
    echo "sync data" >synced.txt
    run sync_commit
    [ "$status" -eq 0 ]
    run git --git-dir="$bare" log -1 --stat
    [[ "$output" == *"synced.txt"* ]]
}

@test "select_commit auto-stages selection and uses default or custom message with stub fzf" {
    mkdir -p "$TEST_TMPDIR/bin"
    cat >"$TEST_TMPDIR/bin/fzf" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
    echo "0.77.0 (stub)"
    exit 0
fi
cat >/dev/null
echo "auto.txt"
EOF
    chmod +x "$TEST_TMPDIR/bin/fzf"
    export PATH="$TEST_TMPDIR/bin:$PATH"

    cd "$REPO_DIR"
    echo "auto content" >auto.txt
    run bash -c 'source "$1"; printf "\n" | select_commit' _ "$CMTR_SCRIPT"
    [ "$status" -eq 0 ]
    run git log -1 --pretty=%s
    [ "$output" = "feat: add auto.txt" ]

    echo "custom content" >auto.txt
    run bash -c 'source "$1"; printf "fix: custom msg\n" | select_commit' _ "$CMTR_SCRIPT"
    [ "$status" -eq 0 ]
    run git log -1 --pretty=%s
    [ "$output" = "fix: custom msg" ]
}

@test "select_commit commits only pre-staged files when something is already staged" {
    mkdir -p "$TEST_TMPDIR/bin"
    cat >"$TEST_TMPDIR/bin/fzf" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
    echo "0.77.0 (stub)"
    exit 0
fi
cat >/dev/null
echo "unstaged.txt"
EOF
    chmod +x "$TEST_TMPDIR/bin/fzf"
    export PATH="$TEST_TMPDIR/bin:$PATH"

    cd "$REPO_DIR"
    echo "staged" >staged.txt
    echo "unstaged" >unstaged.txt
    git add staged.txt

    run bash -c 'source "$1"; printf "chore: staged only\n" | select_commit' _ "$CMTR_SCRIPT"
    [ "$status" -eq 0 ]
    run git log -1 --pretty=%s
    [ "$output" = "chore: staged only" ]
    run git show --name-only --pretty="" HEAD
    [ "$output" = "staged.txt" ]
    run git status --short
    [[ "$output" == *"unstaged.txt"* ]]
}

@test "select_commit cancels cleanly when fzf returns empty" {
    mkdir -p "$TEST_TMPDIR/bin"
    cat >"$TEST_TMPDIR/bin/fzf" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
    echo "0.77.0 (stub)"
    exit 0
fi
cat >/dev/null
exit 130
EOF
    chmod +x "$TEST_TMPDIR/bin/fzf"
    export PATH="$TEST_TMPDIR/bin:$PATH"

    cd "$REPO_DIR"
    echo "dirty" >>a.txt
    local before after
    before="$(git rev-list --count HEAD)"
    run select_commit
    [ "$status" -eq 0 ]
    after="$(git rev-list --count HEAD)"
    [ "$before" = "$after" ]
}

@test "select_commit_fallback stages and commits via bash select" {
    cd "$REPO_DIR"
    echo "fallback change" >>a.txt
    run bash -c 'source "$1"; printf "1\ny\nfix: fallback\nn\n" | select_commit_fallback' _ "$CMTR_SCRIPT"
    [ "$status" -eq 0 ]
    run git log -1 --pretty=%s
    [ "$output" = "fix: fallback" ]
}

@test "-h and --help display usage and keybindings" {
    run bash "$CMTR_SCRIPT" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"USAGE:"* ]]
    [[ "$output" == *"Ctrl-v"* ]]

    run bash "$CMTR_SCRIPT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"USAGE:"* ]]
}

@test "list_changed_files outputs unescaped non-ASCII filenames" {
    cd "$REPO_DIR"
    echo "bonjour" >"café.txt"
    run list_changed_files
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\tcafé.txt'* ]]
    [[ "$output" != *'\\303'* ]]
}

@test "select_commit omits --highlight-line on fzf < 0.77" {
    local args_log="$TEST_TMPDIR/cmtr_args.txt"
    mkdir -p "$TEST_TMPDIR/bin"
    cat >"$TEST_TMPDIR/bin/fzf" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
    echo "0.50.0 (stub)"
    exit 0
fi
printf '%s\n' "\$@" >"$args_log"
cat >/dev/null
exit 130
EOF
    chmod +x "$TEST_TMPDIR/bin/fzf"
    export PATH="$TEST_TMPDIR/bin:$PATH"

    cd "$REPO_DIR"
    echo "change" >>a.txt
    run select_commit
    [ "$status" -eq 0 ]
    ! grep -q -- '--highlight-line' "$args_log"
}

