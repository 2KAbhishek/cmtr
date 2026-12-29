#!/usr/bin/env bash

backup_commit() {
    folder="$(pwd | awk -F "/" '{print $NF}')"
    timestamp=$(date +'%d %b %H:%M')
    echo -e "\u001b[34;1mComitting Backup for $folder: \u001b[0m"
    git add .
    git commit -m "$timestamp"
}

batch_commit() {
    echo -e "\u001b[34;1mBatch Comitting: $(pwd | awk -F "/" '{print $NF}') \u001b[0m"
    for file in *; do
        git add "$file"
        echo -e "\u001b[32;1mAdded $file\u001b[0m"
        git commit -m "feat: add $file"
    done
}

FZF_VERSION=""

detect_fzf_version() {
    [ -n "$FZF_VERSION" ] && return 0
    FZF_VERSION="$(fzf --version 2>/dev/null | awk '{print $1}')"
    [ -n "$FZF_VERSION" ] || FZF_VERSION="0.0.0"
}

fzf_at_least() {
    local required="$1"
    detect_fzf_version
    [[ "$(printf '%s\n%s\n' "$required" "$FZF_VERSION" | sort -V | head -n1)" == "$required" ]]
}

fzf_has_user_color() {
    if [[ "${FZF_DEFAULT_OPTS:-}" == *--color* ]]; then
        return 0
    fi
    if [[ -n "${FZF_DEFAULT_OPTS_FILE:-}" && -f "$FZF_DEFAULT_OPTS_FILE" ]] && grep -q -- '--color' "$FZF_DEFAULT_OPTS_FILE" 2>/dev/null; then
        return 0
    fi
    return 1
}

ensure_git_repo() {
    if ! git rev-parse --is-inside-work-tree &>/dev/null; then
        echo -e "\u001b[31;1mError: Not inside a git repository.\u001b[0m" >&2
        exit 1
    fi
}

list_changed_files() {
    git status --short --untracked-files=all | while IFS= read -r line; do
        [ -z "$line" ] && continue
        local status="${line:0:2}"
        local path="${line:3}"
        # Handle rename format "old -> new"
        if [[ "$path" == *" -> "* ]]; then
            path="${path##* -> }"
        fi
        # Strip surrounding quotes git may emit
        path="${path#\"}"
        path="${path%\"}"
        printf '%s\t%s\n' "$status" "$path"
    done
}

preview_unstaged() {
    local file="$1"
    [ -z "$file" ] && exit 0
    local diff_out
    if command -v delta &>/dev/null; then
        diff_out="$(git diff --color=always -- "$file" 2>/dev/null | head -n 400 | delta --paging=never --width "${FZF_PREVIEW_COLUMNS:-80}")"
    else
        diff_out="$(git diff --color=always -- "$file" 2>/dev/null | head -n 400)"
    fi
    if [ -n "$diff_out" ]; then
        printf '%s\n' "$diff_out"
    elif git ls-files --others --exclude-standard --error-unmatch -- "$file" &>/dev/null; then
        if command -v bat &>/dev/null; then
            bat --style=numbers --color=always --line-range=:300 "$file" 2>/dev/null || cat "$file"
        else
            head -n 300 "$file"
        fi
    else
        echo "No unstaged changes."
    fi
}

preview_staged() {
    local file="$1"
    [ -z "$file" ] && exit 0
    local diff_out
    if command -v delta &>/dev/null; then
        diff_out="$(git diff --cached --color=always -- "$file" 2>/dev/null | head -n 400 | delta --paging=never --width "${FZF_PREVIEW_COLUMNS:-80}")"
    else
        diff_out="$(git diff --cached --color=always -- "$file" 2>/dev/null | head -n 400)"
    fi
    if [ -n "$diff_out" ]; then
        printf '%s\n' "$diff_out"
    else
        echo "No staged changes."
    fi
}

stage_file() {
    local file="$1"
    [ -n "$file" ] && git add -- "$file"
}

unstage_file() {
    local file="$1"
    [ -n "$file" ] || return 0
    git restore --staged -- "$file" 2>/dev/null || git reset -q HEAD -- "$file" 2>/dev/null || true
}

select_commit_fallback() {
    local more="Y"
    while [[ "$more" == "Y" || "$more" == "y" ]]; do
        PS3=$(echo -en "\u001b[34;1m=> Enter file number: \u001b[0m")
        echo -en "\u001b[29;1m"
        select file in $(git diff --name-only); do
            echo -en "\u001b[31;1mAdd $file? (y/n) \u001b[0m"
            read -r input
            if [[ "$input" == "Y" || "$input" == "y" ]]; then
                git add "$file"
                echo -e "\u001b[32;1mAdded $file \u001b[0m"
            else
                break
            fi

            echo -en "\u001b[32;1m=> Enter commit message: \u001b[0m"
            read -r msg
            if [ -z "$msg" ]; then
                git commit -m "feat: add $file"
                break
            else
                git commit -m "$msg"
                break
            fi
        done
        echo -en "\u001b[36;1mAdd more? (y/n) \u001b[0m"
        read -r more
    done
}

select_commit() {
    ensure_git_repo

    if ! command -v fzf &>/dev/null; then
        select_commit_fallback
        return
    fi

    local changes
    changes="$(list_changed_files)"
    if [ -z "$changes" ]; then
        echo -e "\u001b[33;1mNo changed or untracked files to commit.\u001b[0m"
        return 0
    fi

    local script_path
    script_path="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || realpath "${BASH_SOURCE[0]}" 2>/dev/null || echo "$0")"
    local reload_cmd="'$script_path' --list-helper"

    local tab_bind="tab:execute-silent('$script_path' --stage {2})+reload($reload_cmd)+down"
    local btab_bind="btab:execute-silent('$script_path' --unstage {2})+reload($reload_cmd)+up"
    if fzf_at_least "0.77.0"; then
        tab_bind="tab:execute-silent('$script_path' --stage {2})+reload($reload_cmd)+refresh-preview+refresh-preview2+down"
        btab_bind="btab:execute-silent('$script_path' --unstage {2})+reload($reload_cmd)+refresh-preview+refresh-preview2+up"
    fi

    local -a fzf_args=(
        --ansi
        --multi
        --layout=reverse
        --delimiter=$'\t'
        --highlight-line
        --prompt='󰊢 cmtr ❯ '
        --preview="'$script_path' --preview-unstaged {2}"
        --preview-window='right:60%:wrap:border-rounded'
        --bind="$tab_bind"
        --bind="$btab_bind"
        --bind="ctrl-r:reload($reload_cmd)"
    )

    if fzf_at_least "0.35.0"; then
        fzf_args+=(--preview-label='  Unstaged ')
    fi

    if ! fzf_has_user_color; then
        if fzf_at_least "0.52.0"; then
            fzf_args+=(--color='hl:reverse,hl+:bold:reverse,selected-hl:reverse')
        else
            fzf_args+=(--color='hl:reverse,hl+:bold:reverse')
        fi
    fi

    if fzf_at_least "0.60.0"; then
        fzf_args+=(--accept-nth=2)
    fi

    if fzf_at_least "0.61.0"; then
        fzf_args+=(--ghost='Filter changed files...')
    fi

    if fzf_at_least "0.63.0"; then
        if fzf_at_least "0.72.0"; then
            fzf_args+=(--footer-border=inline)
        else
            fzf_args+=(--footer-border=line)
        fi
        if fzf_at_least "0.77.0"; then
            fzf_args+=(--footer=' tab stage · S-tab unstage · ^v staged preview · ^r refresh · 󰌑 commit ')
        else
            fzf_args+=(--footer=' tab stage · S-tab unstage · ^r refresh · 󰌑 commit ')
        fi
    else
        fzf_args+=(--header='tab: stage · shift-tab: unstage · ctrl-r: refresh · enter: commit')
    fi

    if fzf_at_least "0.71.0"; then
        fzf_args+=(--track --id-nth=2)
    fi

    if fzf_at_least "0.77.0"; then
        fzf_args+=(
            --preview2="'$script_path' --preview-staged {2}"
            --preview2-window='40%:wrap:border-top'
            --preview2-label='  Staged '
            --bind="ctrl-v:toggle-preview2"
        )
    fi

    local selected
    selected="$(printf '%s\n' "$changes" | fzf "${fzf_args[@]}")" || return 0
    [ -z "$selected" ] && return 0

    local staged_now
    staged_now="$(git diff --cached --name-only)"

    local first_file=""
    local -a chosen_files=()
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        local file="${line##*$'\t'}"
        [ -z "$file" ] && continue
        chosen_files+=("$file")
        [ -z "$first_file" ] && first_file="$file"
    done <<<"$selected"

    if [ -z "$staged_now" ] && [ ${#chosen_files[@]} -gt 0 ]; then
        for file in "${chosen_files[@]}"; do
            git add -- "$file"
            echo -e "\u001b[32;1mStaged $file\u001b[0m"
        done
        staged_now="$(git diff --cached --name-only)"
    fi

    if [ -z "$staged_now" ]; then
        echo -e "\u001b[33;1mNothing staged to commit.\u001b[0m"
        return 0
    fi

    echo -e "\u001b[36;1mStaged files:\u001b[0m"
    printf '  %s\n' "$staged_now"

    local default_msg="feat: add ${first_file:-changes}"
    echo -en "\u001b[32;1m=> Enter commit message [${default_msg}]: \u001b[0m"
    read -r msg
    if [ -z "$msg" ]; then
        git commit -m "$default_msg"
    else
        git commit -m "$msg"
    fi
}

sync_commit() {
    echo -e "\u001b[34;1mSyncing... \u001b[0m"
    git pull --rebase --autostash
    backup_commit
    git push
}

case "${1:-}" in
--list-helper)
    list_changed_files
    ;;
--preview-unstaged)
    preview_unstaged "${2:-}"
    ;;
--preview-staged)
    preview_staged "${2:-}"
    ;;
--stage)
    stage_file "${2:-}"
    ;;
--unstage)
    unstage_file "${2:-}"
    ;;
-a)
    batch_commit
    ;;
-b)
    backup_commit
    ;;
-s)
    sync_commit
    ;;
-h | --help)
    echo "cmtr: Quickly commit files in git"
    echo
    echo "USAGE:"
    echo "    cmtr [FLAG]"
    echo
    echo "FLAGS:"
    echo "    (none)      Interactive fzf staging & commit picker (falls back to bash select)"
    echo "    -a          Commit all files in separate commits"
    echo "    -b          Commit all files in a backup commit"
    echo "    -s          Backup and sync commit"
    echo "    -h, --help  Show this help"
    echo
    echo "KEYBINDINGS (in fzf mode):"
    echo "    Tab         Stage highlighted file"
    echo "    Shift-Tab   Unstage highlighted file"
    echo "    Ctrl-v      Toggle staged diff preview (fzf 0.77+)"
    echo "    Ctrl-r      Refresh changed file list"
    echo "    Enter       Commit staged files (auto-stages selection if nothing is staged)"
    ;;
*)
    select_commit
    ;;
esac
