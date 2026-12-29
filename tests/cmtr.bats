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
