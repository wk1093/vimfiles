#!/usr/bin/env bash

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)" || exit 1
IS_SOURCED=false
if [[ "${BASH_SOURCE[0]}" != "${0}" ]]; then
    IS_SOURCED=true
fi

DRY_RUN="${DRY_RUN:-false}"

if ! declare -f is_dry_run >/dev/null; then
    is_dry_run() { [[ "${DRY_RUN:-false}" == true ]]; }
fi

if ! declare -f init_gum >/dev/null; then
    init_gum() {
        if ! command -v gum &>/dev/null; then
            if is_dry_run; then
                echo "[DRY-RUN] gum is not installed; would install via pacman."
                return 1
            fi
            if command -v pacman &>/dev/null; then
                sudo pacman -Sy --needed --noconfirm gum || {
                    echo "Failed to install gum."
                    return 1
                }
            else
                echo "gum is required but not installed. Please install gum first."
                return 1
            fi
        fi
    }
fi

if ! declare -f header >/dev/null; then
    header()  { gum style --border rounded --padding "0 2" --border-foreground 212 --bold "$1"; }
    step()    { gum style --foreground 39 --bold "==> $1"; }
    ok()      { gum style --foreground 82 "OK $1"; }
    warn()    { gum style --foreground 214 "WARN $1"; }
    error()   { gum style --foreground 196 "ERROR $1"; }
    dry_msg() { gum style --foreground 214 "[DRY-RUN] $*"; }
fi

usage() {
    echo "Usage: $0 [-n|--dry-run] [-h|--help]"
}

if [[ "$IS_SOURCED" == false ]]; then
    for arg in "$@"; do
        case "$arg" in
            -n|--dry-run)
                DRY_RUN=true
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                echo "Unknown option: $arg" >&2
                usage >&2
                exit 1
                ;;
        esac
    done
fi

if ! init_gum; then
    [[ "$IS_SOURCED" == true ]] && return 1 || exit 1
fi

if [[ "$IS_SOURCED" == false ]]; then
    header "Vimfiles Setup"
    if is_dry_run; then
        dry_msg "Dry-run mode enabled. No changes will be made."
    fi
fi

# --- Step 1: Detect User Changes & Sync Repo ---

handle_local_changes() {
    local status_out
    if ! status_out=$(git -C "$SCRIPT_DIR" status --short); then
        error "Failed to check git status in $SCRIPT_DIR."
        return 1
    fi
    [[ -n "$status_out" ]] || return 0

    echo ""
    gum style --border normal --padding "0 2" --border-foreground 214 \
        "Uncommitted Vimfile changes detected:" \
        "" \
        "$status_out"

    if is_dry_run; then
        dry_msg "Would prompt to commit, view diff, discard, or skip changes in $SCRIPT_DIR"
        return 0
    fi

    while true; do
        local choice
        choice=$(gum choose --header "How would you like to handle these changes?" \
            "Commit & push" \
            "View diff" \
            "Discard changes" \
            "Skip for now") || return 0

        case "$choice" in
            "Commit & push")
                local default_msg commit_msg
                default_msg="Sync vimfiles: $(date '+%Y-%m-%d %H:%M:%S')"
                commit_msg=$(gum input --value "$default_msg" --header "Commit message:") || continue
                [[ -z "$commit_msg" ]] && commit_msg="$default_msg"

                if ! git -C "$SCRIPT_DIR" add -A; then
                    error "Failed to stage changes."
                    return 1
                fi
                if ! git -C "$SCRIPT_DIR" commit -m "$commit_msg"; then
                    error "Failed to commit changes."
                    return 1
                fi
                ok "Committed changes."
                break
                ;;
            "View diff")
                local diff_out
                diff_out=$(git -C "$SCRIPT_DIR" diff HEAD)
                [[ -z "$diff_out" ]] && diff_out="$status_out"
                if [[ -t 1 ]]; then
                    printf '%s\n' "$diff_out" | gum pager
                else
                    printf '%s\n' "$diff_out"
                fi
                ;;
            "Discard changes")
                if gum confirm "Discard all uncommitted changes in $SCRIPT_DIR?"; then
                    if ! git -C "$SCRIPT_DIR" checkout -- . || ! git -C "$SCRIPT_DIR" clean -fd; then
                        error "Failed to discard local changes."
                        return 1
                    fi
                    ok "Discarded local changes."
                    break
                fi
                ;;
            "Skip for now")
                warn "Keeping uncommitted changes."
                break
                ;;
        esac
    done
}

sync_repo() {
    if [[ ! -d "$SCRIPT_DIR/.git" ]]; then
        warn "Not a git repository: $SCRIPT_DIR"
        return 0
    fi

    handle_local_changes || return 1

    if ! git -C "$SCRIPT_DIR" rev-parse --abbrev-ref --symbolic-full-name '@{u}' &>/dev/null; then
        warn "No upstream branch configured for $SCRIPT_DIR."
        return 0
    fi

    step "Checking repository for remote updates..."
    if is_dry_run; then
        dry_msg "Would fetch and sync with remote in $SCRIPT_DIR"
        return 0
    fi

    if ! git -C "$SCRIPT_DIR" fetch --quiet; then
        warn "Could not fetch from remote (offline?). Continuing with local repo."
        return 0
    fi

    local local_rev remote_rev
    if ! local_rev=$(git -C "$SCRIPT_DIR" rev-parse HEAD); then
        error "Failed to resolve local HEAD."
        return 1
    fi
    if ! remote_rev=$(git -C "$SCRIPT_DIR" rev-parse '@{u}'); then
        error "Failed to resolve upstream branch."
        return 1
    fi

    if [[ "$local_rev" == "$remote_rev" ]]; then
        ok "Repository is up to date."
        return 0
    fi

    if git -C "$SCRIPT_DIR" merge-base --is-ancestor "$local_rev" "$remote_rev"; then
        if [[ -n "$(git -C "$SCRIPT_DIR" status --porcelain)" ]]; then
            warn "Remote has updates, but $SCRIPT_DIR has uncommitted changes."
            local choice
            choice=$(gum choose --header "How should we handle the remote update?" \
                "Stash local changes, pull, and re-apply" \
                "Skip remote pull for now" \
                "Abort") || return 1

            case "$choice" in
                "Stash local changes, pull, and re-apply")
                    if ! git -C "$SCRIPT_DIR" stash push -u -m "vimfiles-setup auto-stash"; then
                        error "Failed to stash local changes."
                        return 1
                    fi
                    if ! git -C "$SCRIPT_DIR" pull --ff-only --quiet; then
                        error "Failed to pull remote updates."
                        return 1
                    fi
                    if ! git -C "$SCRIPT_DIR" stash pop; then
                        error "Conflict while re-applying stashed changes in $SCRIPT_DIR. Resolve manually."
                        return 1
                    fi
                    ok "Pulled remote updates and re-applied local changes."
                    ;;
                "Skip remote pull for now")
                    warn "Skipping remote pull."
                    ;;
                "Abort")
                    return 1
                    ;;
            esac
        else
            step "Pulling remote updates..."
            local old_hash new_hash
            old_hash=$(sha256sum "${BASH_SOURCE[0]}" | awk '{print $1}')
            if ! git -C "$SCRIPT_DIR" pull --ff-only --quiet; then
                error "Failed to pull remote updates."
                return 1
            fi
            new_hash=$(sha256sum "${BASH_SOURCE[0]}" | awk '{print $1}')
            ok "Pulled latest changes."

            if [[ "$IS_SOURCED" == false && "$old_hash" != "$new_hash" ]]; then
                step "setup.sh updated; restarting..."
                exec "${BASH_SOURCE[0]}" "$@"
            fi
        fi
    elif git -C "$SCRIPT_DIR" merge-base --is-ancestor "$remote_rev" "$local_rev"; then
        if git -C "$SCRIPT_DIR" push; then
            ok "Pushed local commits to GitHub!"
        else
            error "Failed to push commits to GitHub."
        fi
    else
        warn "Local repository and remote have diverged."
        local choice
        choice=$(gum choose --header "Repository branches have diverged:" \
            "Rebase local commits onto remote (git pull --rebase)" \
            "Skip pull and continue" \
            "Abort") || return 1

        case "$choice" in
            "Rebase local commits onto remote (git pull --rebase)")
                if ! git -C "$SCRIPT_DIR" pull --rebase --autostash; then
                    error "Rebase failed. Resolve conflicts in $SCRIPT_DIR."
                    return 1
                fi
                if gum confirm "Push rebased commits to GitHub?"; then
                    git -C "$SCRIPT_DIR" push || error "Failed to push."
                fi
                ;;
            "Skip pull and continue")
                warn "Skipping remote pull."
                ;;
            "Abort")
                return 1
                ;;
        esac
    fi
}

# --- Step 2: Symlink Vim Configs ---

prune_stale_symlinks() {
    local -a search_dirs=("$HOME")
    local dir rel link target_path

    if [[ -d "$SCRIPT_DIR/.vim" ]]; then
        while IFS= read -r -d '' dir; do
            rel=".vim/${dir#"$SCRIPT_DIR/.vim/"}"
            [[ -d "$HOME/$rel" ]] && search_dirs+=("$HOME/$rel")
        done < <(find "$SCRIPT_DIR/.vim" -mindepth 1 -type d -print0)
        [[ -d "$HOME/.vim" ]] && search_dirs+=("$HOME/.vim")
    fi

    while IFS= read -r -d '' link; do
        [[ -e "$link" ]] && continue
        target_path=$(readlink "$link" 2>/dev/null || true)
        if [[ "$target_path" == "$SCRIPT_DIR/"* ]]; then
            if is_dry_run; then
                dry_msg "Would remove broken symlink $link -> $target_path"
            else
                rm -f "$link"
                warn "Removed broken symlink: $link"
            fi
        fi
    done < <(find "${search_dirs[@]}" -maxdepth 1 -type l -print0 2>/dev/null)
}

link_entry() {
    local src="$1"
    local dst="$2"
    local rel="${dst#"$HOME"/}"

    if [[ -L "$dst" ]]; then
        local current
        current=$(readlink "$dst" 2>/dev/null || true)
        if [[ "$current" == "$src" ]]; then
            return 0
        fi
        if is_dry_run; then
            dry_msg "Would update symlink ~/$rel -> $src"
        else
            if ! ln -sfn "$src" "$dst"; then
                error "Failed to update symlink ~/$rel"
                return 1
            fi
            ok "Updated symlink ~/$rel"
        fi
    elif [[ -e "$dst" ]]; then
        if is_dry_run; then
            dry_msg "Would overwrite ~/$rel with symlink -> $src"
        else
            if ! rm -rf "$dst" || ! mkdir -p "$(dirname "$dst")" || ! ln -s "$src" "$dst"; then
                error "Failed to overwrite ~/$rel with symlink"
                return 1
            fi
            ok "Linked ~/$rel (overwrote existing config)"
        fi
    else
        if is_dry_run; then
            dry_msg "Would symlink ~/$rel -> $src"
        else
            if ! mkdir -p "$(dirname "$dst")" || ! ln -s "$src" "$dst"; then
                error "Failed to symlink ~/$rel"
                return 1
            fi
            ok "Linked ~/$rel"
        fi
    fi
}

link_configs() {
    step "Linking Vim configuration..."
    if ! is_dry_run; then
        if ! mkdir -p "$HOME/.vim/pack/plugins/start"; then
            error "Failed to create $HOME/.vim/pack/plugins/start"
            return 1
        fi
    fi

    prune_stale_symlinks

    if [[ -e "$SCRIPT_DIR/.vimrc" || -L "$SCRIPT_DIR/.vimrc" ]]; then
        link_entry "$SCRIPT_DIR/.vimrc" "$HOME/.vimrc" || return 1
    fi

    if [[ -d "$SCRIPT_DIR/.vim" ]]; then
        local src rel
        while IFS= read -r -d '' src; do
            rel=".vim/${src#"$SCRIPT_DIR/.vim/"}"
            link_entry "$src" "$HOME/$rel" || return 1
        done < <(find "$SCRIPT_DIR/.vim" -path "$SCRIPT_DIR/.vim/pack" -prune -o \( -type f -o -type l \) -print0 | sort -z)
    fi

    ok "Vim configuration linked."
}

# --- Step 3: Sync Vim Plugins ---

sync_plugin() {
    local repo="$1"
    local dest="$2"
    local name
    name="$(basename "$dest")"

    if is_dry_run; then
        if [[ -d "$dest/.git" ]]; then
            dry_msg "Would update plugin $name"
        else
            dry_msg "Would install plugin $name ($repo)"
        fi
        return 0
    fi

    if [[ -d "$dest/.git" ]]; then
        step "Updating $name..."
        if ! git -C "$dest" pull --ff-only --quiet; then
            warn "Failed to update $name"
        fi
    else
        step "Installing $name..."
        mkdir -p "$(dirname "$dest")"
        if ! git clone --depth 1 --quiet "$repo" "$dest"; then
            warn "Failed to install $name"
        fi
    fi
}

sync_plugins() {
    local PACK_DIR="$HOME/.vim/pack/plugins/start"
    local VENDOR_DIR="$HOME/.vim/pack/vendor/start"

    sync_plugin "https://github.com/lambdalisue/vim-fern" "$PACK_DIR/fern"
    sync_plugin "https://github.com/junegunn/fzf.git" "$PACK_DIR/fzf"
    sync_plugin "https://github.com/junegunn/fzf.vim.git" "$PACK_DIR/fzf.vim"
    sync_plugin "https://github.com/dense-analysis/ale.git" "$PACK_DIR/ale"
    sync_plugin "https://github.com/lifepillar/vim-solarized8.git" "$VENDOR_DIR/solarized8"
    sync_plugin "https://github.com/lambdalisue/vim-nerdfont" "$PACK_DIR/nerdfont.vim"
    sync_plugin "https://github.com/lambdalisue/vim-fern-renderer-nerdfont" "$PACK_DIR/fern-renderer-nerdfont.vim"
    sync_plugin "https://github.com/preservim/nerdcommenter.git" "$VENDOR_DIR/nerdcommenter"
    sync_plugin "https://github.com/ap/vim-buftabline.git" "$PACK_DIR/vim-buftabline"
    sync_plugin "https://github.com/tpope/vim-surround.git" "$PACK_DIR/vim-surround"
    sync_plugin "https://github.com/tmsvg/pear-tree.git" "$PACK_DIR/pear-tree"
    sync_plugin "https://github.com/airblade/vim-gitgutter.git" "$PACK_DIR/vim-gitgutter"
    sync_plugin "https://github.com/itchyny/lightline.vim" "$PACK_DIR/lightline.vim"
    sync_plugin "https://github.com/lervag/vimtex" "$PACK_DIR/vimtex"
    sync_plugin "https://github.com/SirVer/ultisnips" "$PACK_DIR/ultisnips"
}

# --- Main ---

if ! sync_repo || ! link_configs || ! sync_plugins; then
    [[ "$IS_SOURCED" == true ]] && return 1 || exit 1
fi

if [[ "$IS_SOURCED" == false ]]; then
    echo ""
    ok "Vim setup complete!"
fi
