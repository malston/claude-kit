#!/usr/bin/env bats
# ABOUTME: Tests for claude-kit, which starts Claude Code with a named config profile.
# ABOUTME: A stand-in claude binary records the args and env it receives.

# Bats runs each test in its own subshell, so env changes inside a test are
# meant to stay local to it.
# shellcheck disable=SC2030,SC2031

setup() {
    KIT="$BATS_TEST_DIRNAME/../claude-kit"
    WORK="$(mktemp -d)"
    export HOME="$WORK/home"
    export CLAUDE_KITS_DIR="$WORK/kits"
    mkdir -p "$HOME" "$CLAUDE_KITS_DIR"
    cat >"$CLAUDE_KITS_DIR/kits.conf" <<'CONF'
# kit   config dir       extra claude args
main    ~/.claude

work    ~/.claude-work
auto    ~/.claude-auto   --permission-mode acceptEdits
CONF

    export CLAUDE_BIN="$WORK/fake-claude"
    cat >"$CLAUDE_BIN" <<'SH'
#!/usr/bin/env bash
echo "CLAUDE_CONFIG_DIR=${CLAUDE_CONFIG_DIR-<unset>}"
echo "ADDITIONAL_DIRS_CLAUDE_MD=${CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD-<unset>}"
for a in "$@"; do echo "ARG=$a"; done
SH
    chmod +x "$CLAUDE_BIN"

    REPO="$WORK/code/acme-app"
    mkdir -p "$REPO"
    git -C "$REPO" init -q
    unset CLAUDE_CONFIG_DIR CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD CLAUDE_KIT_PROJECTS_DIR CLAUDE_KIT_MEMORY_DIR
}

teardown() {
    cd /
    rm -rf "$WORK"
}

# --- launching ---

@test "help describes launching and link, and lists the configured kits" {
    run "$KIT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"usage: claude-kit <kit>"* ]]
    [[ "$output" == *"claude-kit link [<kit>...]"* ]]
    [[ "$output" == *"main work auto"* ]]
}

@test "help still works without a kits.conf" {
    rm "$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"usage: claude-kit <kit>"* ]]
}

@test "no arguments prints usage and fails" {
    run "$KIT"
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage: claude-kit <kit>"* ]]
}

@test "unknown kit fails and names the known kits" {
    run "$KIT" nope
    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown kit 'nope' (known: main work auto)"* ]]
}

@test "a missing kits.conf fails and says where it looked" {
    rm "$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"no kits defined: $CLAUDE_KITS_DIR/kits.conf not found"* ]]
}

@test "the kits folder defaults to ~/.claude/kits" {
    unset CLAUDE_KITS_DIR
    mkdir -p "$HOME/.claude/kits"
    echo "home ~/.claude-home" >"$HOME/.claude/kits/kits.conf"
    cd "$REPO"
    run "$KIT" home
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$HOME/.claude-home"* ]]
}

@test "a kit sets its config dir, with ~ meaning home" {
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$HOME/.claude-work"* ]]
}

@test "a kit can use an absolute config dir" {
    echo "abs $WORK/elsewhere" >>"$CLAUDE_KITS_DIR/kits.conf"
    cd "$REPO"
    run "$KIT" abs
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$WORK/elsewhere"* ]]
}

@test "a kit whose config dir is ~/.claude leaves CLAUDE_CONFIG_DIR unset even if the caller set it" {
    cd "$REPO"
    CLAUDE_CONFIG_DIR="$HOME/.claude-work" run "$KIT" main
    [[ "$output" == *"CLAUDE_CONFIG_DIR=<unset>"* ]]
}

@test "a kit's extra args come before the caller's" {
    cd "$REPO"
    run "$KIT" auto --resume
    [[ "$output" == *$'ARG=--permission-mode\nARG=acceptEdits\nARG=--resume'* ]]
}

@test "caller args pass through to claude in order" {
    cd "$REPO"
    run "$KIT" work --resume "two words"
    [[ "$output" == *$'ARG=--resume\nARG=two words'* ]]
}

@test "kits.conf rejects a line without a config dir" {
    echo "broken" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: expected '<kit> <config dir> [extra claude args...]'"* ]]
}

@test "kits.conf rejects a kit defined twice" {
    echo "work ~/.claude-other" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: kit 'work' is already defined"* ]]
}

@test "kits.conf rejects a kit named like a subcommand" {
    echo "link ~/.claude-link" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: 'link' is a claude-kit command and can't be a kit name"* ]]
}

@test "kits.conf rejects a relative config dir" {
    echo "rel claude-rel" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: config dir 'claude-rel' must start with / or ~/"* ]]
}

@test "kits.conf drops every trailing slash from a config dir" {
    echo "slashy ~/.claude-slashy//" >>"$CLAUDE_KITS_DIR/kits.conf"
    cd "$REPO"
    run "$KIT" slashy
    [ "$status" -eq 0 ]
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$HOME/.claude-slashy"$'\n'* ]]
}

@test "kits.conf rejects a kit name with odd characters" {
    echo "we/rd ~/.claude-weird" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: kit name 'we/rd' may only use letters, digits, - and _"* ]]
}

# --- per-project folders ---

@test "without CLAUDE_KIT_PROJECTS_DIR there is no --add-dir" {
    mkdir -p "$WORK/projects/acme-app/work"
    cd "$REPO"
    run "$KIT" work
    [[ "$output" != *"--add-dir"* ]]
    [[ "$output" == *"ADDITIONAL_DIRS_CLAUDE_MD=<unset>"* ]]
}

@test "with a project folder for the kit it adds the dir and loads its CLAUDE.md" {
    export CLAUDE_KIT_PROJECTS_DIR="$WORK/projects"
    mkdir -p "$WORK/projects/acme-app/work"
    cd "$REPO"
    run "$KIT" work
    [[ "$output" == *$'ARG=--add-dir\nARG='"$WORK/projects/acme-app/work"* ]]
    [[ "$output" == *"ADDITIONAL_DIRS_CLAUDE_MD=1"* ]]
}

@test "a project folder for another kit is ignored" {
    export CLAUDE_KIT_PROJECTS_DIR="$WORK/projects"
    mkdir -p "$WORK/projects/acme-app/auto"
    cd "$REPO"
    run "$KIT" work
    [[ "$output" != *"--add-dir"* ]]
}

@test "the project is found from a subdirectory of the checkout" {
    export CLAUDE_KIT_PROJECTS_DIR="$WORK/projects"
    mkdir -p "$WORK/projects/acme-app/work" "$REPO/src/deep"
    cd "$REPO/src/deep"
    run "$KIT" work
    [[ "$output" == *"ARG=$WORK/projects/acme-app/work"* ]]
}

@test "the project is found from a linked worktree inside the checkout" {
    export CLAUDE_KIT_PROJECTS_DIR="$WORK/projects"
    mkdir -p "$WORK/projects/acme-app/work"
    git -C "$REPO" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
    git -C "$REPO" worktree add -q --detach "$REPO/worktrees/feature"
    cd "$REPO/worktrees/feature"
    run "$KIT" work
    [[ "$output" == *"ARG=$WORK/projects/acme-app/work"* ]]
}

@test "outside a git repo it launches plainly" {
    export CLAUDE_KIT_PROJECTS_DIR="$WORK/projects"
    mkdir -p "$WORK/not-a-repo"
    cd "$WORK/not-a-repo"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" != *"--add-dir"* ]]
}

# --- link ---

make_kit_files() {
    mkdir -p "$CLAUDE_KITS_DIR/shared/commands" "$CLAUDE_KITS_DIR/work" "$CLAUDE_KITS_DIR/auto/local"
    echo "shared command" >"$CLAUDE_KITS_DIR/shared/commands/handoff.md"
    echo "work rules" >"$CLAUDE_KITS_DIR/work/CLAUDE.md"
    echo '{}' >"$CLAUDE_KITS_DIR/work/settings.json"
    echo "auto rules" >"$CLAUDE_KITS_DIR/auto/CLAUDE.md"
    echo "// hook" >"$CLAUDE_KITS_DIR/auto/local/notify.js"
}

@test "link links the kit's files and the shared files into its config dir" {
    make_kit_files
    run "$KIT" link work
    [ "$status" -eq 0 ]
    [ "$(readlink "$HOME/.claude-work/CLAUDE.md")" = "$CLAUDE_KITS_DIR/work/CLAUDE.md" ]
    [ "$(readlink "$HOME/.claude-work/settings.json")" = "$CLAUDE_KITS_DIR/work/settings.json" ]
    [ "$(readlink "$HOME/.claude-work/commands/handoff.md")" = "$CLAUDE_KITS_DIR/shared/commands/handoff.md" ]
    [[ "$output" == *"linked work into ~/.claude-work"* ]]
    [[ "$output" == *"  linked CLAUDE.md"* ]]
}

@test "link shows an absolute config dir as is" {
    make_kit_files
    echo "abs $WORK/elsewhere" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" link abs
    [ "$status" -eq 0 ]
    [[ "$output" == *"linked abs into $WORK/elsewhere"* ]]
    [ "$(readlink "$WORK/elsewhere/commands/handoff.md")" = "$CLAUDE_KITS_DIR/shared/commands/handoff.md" ]
}

@test "link creates folders for nested kit files" {
    make_kit_files
    "$KIT" link auto
    [ "$(readlink "$HOME/.claude-auto/local/notify.js")" = "$CLAUDE_KITS_DIR/auto/local/notify.js" ]
}

@test "a kit's own file wins over a shared file at the same path" {
    make_kit_files
    mkdir -p "$CLAUDE_KITS_DIR/work/commands"
    echo "work command" >"$CLAUDE_KITS_DIR/work/commands/handoff.md"
    "$KIT" link work
    [ "$(readlink "$HOME/.claude-work/commands/handoff.md")" = "$CLAUDE_KITS_DIR/work/commands/handoff.md" ]
}

@test "a kit with no folder of its own still gets the shared files" {
    make_kit_files
    rm -r "$CLAUDE_KITS_DIR/auto"
    "$KIT" link auto
    [ "$(readlink "$HOME/.claude-auto/commands/handoff.md")" = "$CLAUDE_KITS_DIR/shared/commands/handoff.md" ]
}

@test "a symlinked folder in shared is linked file by file, through the symlink" {
    make_kit_files
    mkdir -p "$WORK/source/demo/scripts" "$CLAUDE_KITS_DIR/shared/skills"
    echo "skill" >"$WORK/source/demo/SKILL.md"
    echo "script" >"$WORK/source/demo/scripts/run.sh"
    ln -s "$WORK/source/demo" "$CLAUDE_KITS_DIR/shared/skills/demo"
    run "$KIT" link work
    [ "$status" -eq 0 ]
    [ "$(readlink "$HOME/.claude-work/skills/demo/SKILL.md")" = "$CLAUDE_KITS_DIR/shared/skills/demo/SKILL.md" ]
    [ "$(readlink "$HOME/.claude-work/skills/demo/scripts/run.sh")" = "$CLAUDE_KITS_DIR/shared/skills/demo/scripts/run.sh" ]
    [ "$(cat "$HOME/.claude-work/skills/demo/scripts/run.sh")" = "script" ]
}

@test "a symlinked folder in a kit's own folder is linked too" {
    make_kit_files
    mkdir -p "$WORK/source/mine"
    echo "mine" >"$WORK/source/mine/SKILL.md"
    mkdir -p "$CLAUDE_KITS_DIR/work/skills"
    ln -s "$WORK/source/mine" "$CLAUDE_KITS_DIR/work/skills/mine"
    "$KIT" link work
    [ "$(readlink "$HOME/.claude-work/skills/mine/SKILL.md")" = "$CLAUDE_KITS_DIR/work/skills/mine/SKILL.md" ]
}

@test "link leaves out Python caches" {
    make_kit_files
    mkdir -p "$CLAUDE_KITS_DIR/shared/skills/demo/__pycache__" "$CLAUDE_KITS_DIR/shared/skills/demo/.pytest_cache"
    echo "skill" >"$CLAUDE_KITS_DIR/shared/skills/demo/SKILL.md"
    echo "x" >"$CLAUDE_KITS_DIR/shared/skills/demo/__pycache__/cut.cpython-312.pyc"
    echo "x" >"$CLAUDE_KITS_DIR/shared/skills/demo/.pytest_cache/README.md"
    "$KIT" link work
    [ -L "$HOME/.claude-work/skills/demo/SKILL.md" ]
    [ ! -e "$HOME/.claude-work/skills/demo/__pycache__" ]
    [ ! -e "$HOME/.claude-work/skills/demo/.pytest_cache" ]
}

@test "link with no kits links every kit except one using ~/.claude" {
    make_kit_files
    run "$KIT" link
    [ "$status" -eq 0 ]
    [ -L "$HOME/.claude-work/commands/handoff.md" ]
    [ -L "$HOME/.claude-auto/commands/handoff.md" ]
    [ ! -e "$HOME/.claude" ]
}

@test "link twice changes nothing the second time" {
    make_kit_files
    "$KIT" link work
    run "$KIT" link work
    [ "$status" -eq 0 ]
    [ "$(readlink "$HOME/.claude-work/CLAUDE.md")" = "$CLAUDE_KITS_DIR/work/CLAUDE.md" ]
}

@test "link refuses, changing nothing, when a real file sits where a link goes" {
    make_kit_files
    mkdir -p "$HOME/.claude-work"
    echo "hand edited" >"$HOME/.claude-work/settings.json"
    run "$KIT" link work
    [ "$status" -eq 2 ]
    [[ "$output" == *"~/.claude-work/settings.json already exists"* ]]
    [ "$(cat "$HOME/.claude-work/settings.json")" = "hand edited" ]
    [ ! -e "$HOME/.claude-work/CLAUDE.md" ]
}

@test "link refuses, changing nothing, when a link points somewhere else" {
    make_kit_files
    mkdir -p "$HOME/.claude-work"
    ln -s /tmp/elsewhere "$HOME/.claude-work/CLAUDE.md"
    run "$KIT" link work
    [ "$status" -eq 2 ]
    [[ "$output" == *"~/.claude-work/CLAUDE.md already exists"* ]]
    [ "$(readlink "$HOME/.claude-work/CLAUDE.md")" = /tmp/elsewhere ]
    [ ! -e "$HOME/.claude-work/settings.json" ]
    [ ! -e "$HOME/.claude-work/commands" ]
}

@test "link refuses, changing nothing, when a link's parent is not a directory" {
    make_kit_files
    mkdir -p "$HOME/.claude-work"
    echo "not a dir" >"$HOME/.claude-work/commands"
    run "$KIT" link work
    [ "$status" -eq 2 ]
    [[ "$output" == *"~/.claude-work/commands is not a directory"* ]]
    [ ! -e "$HOME/.claude-work/CLAUDE.md" ]
}

@test "link refuses a kit that uses ~/.claude" {
    make_kit_files
    run "$KIT" link main
    [ "$status" -eq 2 ]
    [[ "$output" == *"main uses ~/.claude, Claude Code's default config dir; link does not manage it"* ]]
}

@test "link with an unknown kit fails" {
    make_kit_files
    run "$KIT" link nope
    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown kit 'nope'"* ]]
}

@test "link skips .DS_Store files" {
    make_kit_files
    echo junk >"$CLAUDE_KITS_DIR/work/.DS_Store"
    echo junk >"$CLAUDE_KITS_DIR/shared/commands/.DS_Store"
    "$KIT" link work
    [ ! -e "$HOME/.claude-work/.DS_Store" ] && [ ! -L "$HOME/.claude-work/.DS_Store" ]
    [ ! -e "$HOME/.claude-work/commands/.DS_Store" ] && [ ! -L "$HOME/.claude-work/commands/.DS_Store" ]
}

@test "link handles a tab in a file name" {
    make_kit_files
    echo note >"$CLAUDE_KITS_DIR/work/a"$'\t'"b.md"
    run "$KIT" link work
    [ "$status" -eq 0 ]
    [ "$(readlink "$HOME/.claude-work/a"$'\t'"b.md")" = "$CLAUDE_KITS_DIR/work/a"$'\t'"b.md" ]
}

@test "link does not link kits.conf itself" {
    make_kit_files
    "$KIT" link work
    [ ! -e "$HOME/.claude-work/kits.conf" ] && [ ! -L "$HOME/.claude-work/kits.conf" ]
}

# --- linking on launch ---

@test "launching links a file added to the kits folder since the last link" {
    make_kit_files
    "$KIT" link work
    echo "new command" >"$CLAUDE_KITS_DIR/shared/commands/review.md"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [ "$(readlink "$HOME/.claude-work/commands/review.md")" = "$CLAUDE_KITS_DIR/shared/commands/review.md" ]
    [[ "$output" == *"claude-kit: linked 1 new file into ~/.claude-work: commands/review.md"* ]]
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$HOME/.claude-work"* ]]
}

@test "launching links a file added inside a symlinked folder" {
    make_kit_files
    mkdir -p "$WORK/source/demo/scripts" "$CLAUDE_KITS_DIR/shared/skills"
    echo "skill" >"$WORK/source/demo/SKILL.md"
    ln -s "$WORK/source/demo" "$CLAUDE_KITS_DIR/shared/skills/demo"
    "$KIT" link work
    echo "script" >"$WORK/source/demo/scripts/run.sh"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/.claude-work/skills/demo/scripts/run.sh")" = "script" ]
}

@test "launching says nothing about links when they are all in place" {
    make_kit_files
    "$KIT" link work
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" != *"linked"* ]]
}

@test "launching warns about a file in the way and still starts" {
    make_kit_files
    mkdir -p "$HOME/.claude-work"
    echo "hand edited" >"$HOME/.claude-work/settings.json"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *"claude-kit: ~/.claude-work/settings.json already exists and is not claude-kit's link; not linked"* ]]
    [ "$(cat "$HOME/.claude-work/settings.json")" = "hand edited" ]
    [ -L "$HOME/.claude-work/CLAUDE.md" ]
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$HOME/.claude-work"* ]]
}

@test "launching a kit that uses ~/.claude links nothing" {
    make_kit_files
    run "$KIT" main
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/.claude/commands" ]
}

@test "help says launching links new files" {
    run "$KIT" --help
    [[ "$output" == *"Launching also links any of the kit's files not linked yet"* ]]
}

# --- kits ---

@test "kits prints each kit's name, config dir, extra args and aliases, tab-separated" {
    run "$KIT" kits
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "main"$'\t'"$HOME/.claude"$'\t\t' ]
    [ "${lines[1]}" = "work"$'\t'"$HOME/.claude-work"$'\t\t' ]
    [ "${lines[2]}" = "auto"$'\t'"$HOME/.claude-auto"$'\t'"--permission-mode acceptEdits"$'\t' ]
    [ "${#lines[@]}" -eq 3 ]
}

@test "kits fails like launching does when kits.conf is broken" {
    echo "broken" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" kits
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6:"* ]]
}

@test "kits.conf rejects a kit named kits" {
    echo "kits ~/.claude-kits" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: 'kits' is a claude-kit command and can't be a kit name"* ]]
}

@test "help describes kits" {
    run "$KIT" --help
    [[ "$output" == *"claude-kit kits"* ]]
}

# --- examples/kits ---

example_kits() { echo "$BATS_TEST_DIRNAME/../examples/kits"; }

@test "the example kits folder defines main, work and auto" {
    CLAUDE_KITS_DIR="$(example_kits)"
    export CLAUDE_KITS_DIR
    run "$KIT" kits
    [ "$status" -eq 0 ]
    [ "$(cut -f1 <<<"$output" | tr '\n' ' ')" = "main work auto " ]
}

@test "link sets up the example's work and auto kits and leaves main's ~/.claude alone" {
    CLAUDE_KITS_DIR="$(example_kits)"
    export CLAUDE_KITS_DIR
    run "$KIT" link
    [ "$status" -eq 0 ]
    [ -L "$HOME/.claude-work/settings.json" ]
    [ "$(readlink "$HOME/.claude-auto/CLAUDE.md")" = "$CLAUDE_KITS_DIR/auto/CLAUDE.md" ]
    [ "$(readlink "$HOME/.claude-auto/commands/handoff.md")" = "$CLAUDE_KITS_DIR/shared/commands/handoff.md" ]
    # main's config dir is ~/.claude, which link never manages.
    [ ! -e "$HOME/.claude" ]
}

@test "the example's settings files are valid JSON" {
    command -v python3 >/dev/null || skip "python3 is not installed"
    local file
    for file in "$(example_kits)"/*/settings.json; do
        python3 -I -c 'import json, sys; json.load(open(sys.argv[1]))' "$file"
    done
}

# --- aliases ---

add_aliases() {
    printf '%s\n' "alias cw work" "alias c main" "alias ww work" >>"$CLAUDE_KITS_DIR/kits.conf"
}

@test "kits lists each kit's aliases as a fourth field" {
    add_aliases
    run "$KIT" kits
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "main"$'\t'"$HOME/.claude"$'\t\t'"c" ]
    [ "${lines[1]}" = "work"$'\t'"$HOME/.claude-work"$'\t\t'"cw,ww" ]
    [ "${lines[2]}" = "auto"$'\t'"$HOME/.claude-auto"$'\t'"--permission-mode acceptEdits"$'\t' ]
}

@test "an alias line may come before its kit's line" {
    printf '%s\n' "alias early late" "late ~/.claude-late" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" kits
    [ "$status" -eq 0 ]
    [[ "$output" == *"late"$'\t'"$HOME/.claude-late"$'\t\t'"early"* ]]
}

@test "aliases prints alias definitions that run claude-kit with each kit" {
    add_aliases
    local self
    self="$(cd "$(dirname "$KIT")" && pwd)/claude-kit"
    run "$KIT" aliases
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "alias cw='$self work'" ]
    [ "${lines[1]}" = "alias c='$self main'" ]
    [ "${lines[2]}" = "alias ww='$self work'" ]
}

@test "the printed aliases launch their kit when evaluated" {
    add_aliases
    cd "$REPO"
    run bash -c "shopt -s expand_aliases
eval \"\$('$KIT' aliases)\"
cw --resume"
    [ "$status" -eq 0 ]
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$HOME/.claude-work"* ]]
    [[ "$output" == *"ARG=--resume"* ]]
}

@test "aliases prints nothing when kits.conf defines none" {
    run "$KIT" aliases
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "kits.conf rejects an alias for a kit it doesn't define" {
    echo "alias cx nope" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: alias 'cx' names kit 'nope', which isn't defined"* ]]
}

@test "kits.conf rejects a malformed alias line" {
    echo "alias cw" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: expected 'alias <name> <kit>'"* ]]
}

@test "kits.conf rejects an alias defined twice" {
    printf '%s\n' "alias cw work" "alias cw auto" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 7: alias 'cw' is already defined"* ]]
}

@test "kits.conf rejects an alias name with odd characters" {
    echo "alias c/w work" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: alias name 'c/w' may only use letters, digits, - and _"* ]]
}

@test "kits.conf rejects a kit named aliases" {
    echo "aliases ~/.claude-aliases" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: 'aliases' is a claude-kit command and can't be a kit name"* ]]
}

@test "help describes aliases" {
    run "$KIT" --help
    [[ "$output" == *"claude-kit aliases"* ]]
    [[ "$output" == *"alias <name> <kit>"* ]]
}

@test "the printed aliases work when claude-kit's path has a space and an apostrophe" {
    add_aliases
    mkdir -p "$WORK/it's here"
    cp "$KIT" "$WORK/it's here/claude-kit"
    cd "$REPO"
    CK="$WORK/it's here/claude-kit" run bash -c 'shopt -s expand_aliases
eval "$("$CK" aliases)"
cw --resume'
    [ "$status" -eq 0 ]
    [[ "$output" == *"CLAUDE_CONFIG_DIR=$HOME/.claude-work"* ]]
}

@test "kits.conf rejects an alias name that starts with -" {
    echo "alias -x work" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: alias name '-x' must start with a letter, digit or _"* ]]
}

@test "kits.conf rejects an alias line with more than a name and a kit" {
    echo "alias cw work extra" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: expected 'alias <name> <kit>'"* ]]
}

# --- shared memory ---

@test "with CLAUDE_KIT_MEMORY_DIR set, a kit's auto memory goes to the project's shared folder" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$REPO"
    run "$KIT" work --resume
    [ "$status" -eq 0 ]
    [[ "$output" == *$'ARG=--settings\nARG={"autoMemoryDirectory":"'"$WORK/memory/acme-app/memory"$'"}\nARG=--resume'* ]]
    [ -d "$WORK/memory/acme-app/memory" ]
}

@test "every kit gets the same shared memory folder for a project" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$REPO"
    run "$KIT" main
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK/memory/acme-app/memory"'"'* ]]
    run "$KIT" auto
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK/memory/acme-app/memory"'"'* ]]
}

@test "a linked worktree shares its checkout's memory folder" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    git -C "$REPO" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
    git -C "$REPO" worktree add -q --detach "$WORK/acme-wt"
    cd "$WORK/acme-wt"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK/memory/acme-app/memory"'"'* ]]
}

@test "a submodule gets a memory folder named after itself" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    git init -q "$WORK/lib"
    git -C "$WORK/lib" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
    git -C "$REPO" -c protocol.file.allow=always submodule add -q "$WORK/lib" vendor/lib
    cd "$REPO/vendor/lib"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK/memory/lib/memory"'"'* ]]
}

@test "without CLAUDE_KIT_MEMORY_DIR there is no --settings" {
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" != *"--settings"* ]]
}

@test "outside a git repo there is no shared memory" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    mkdir -p "$WORK/not-a-repo"
    cd "$WORK/not-a-repo"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" != *"--settings"* ]]
    [ ! -e "$WORK/memory" ]
}

@test "the memory folder path is escaped for JSON" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/my \"quoted\" memory"
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK"'/my \"quoted\" memory/acme-app/memory"'* ]]
}

@test "a backslash in the memory folder path is escaped for JSON" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/back\\slash"
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK"'/back\\slash/acme-app/memory"'* ]]
}

@test "CLAUDE_KIT_MEMORY_DIR may start with ~/" {
    export CLAUDE_KIT_MEMORY_DIR=\~/kit-memory
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$HOME/kit-memory/acme-app/memory"'"'* ]]
    [ -d "$HOME/kit-memory/acme-app/memory" ]
}

@test "CLAUDE_KIT_MEMORY_DIR may be ~ itself" {
    export CLAUDE_KIT_MEMORY_DIR=\~
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$HOME/acme-app/memory"'"'* ]]
}

@test "a CLAUDE_KIT_MEMORY_DIR of / gives /<repo>/memory, without a doubled slash" {
    [ "$(id -u)" -ne 0 ] || skip "root can create folders in /"
    export CLAUDE_KIT_MEMORY_DIR=/
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot create the shared memory folder /acme-app/memory "* ]]
}

@test "a relative CLAUDE_KIT_MEMORY_DIR is rejected, creating nothing" {
    export CLAUDE_KIT_MEMORY_DIR="kit-memory"
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"CLAUDE_KIT_MEMORY_DIR 'kit-memory' must start with / or ~/"* ]]
    [ ! -e "$REPO/kit-memory" ]
}

@test "trailing slashes on CLAUDE_KIT_MEMORY_DIR are dropped" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory//"
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK/memory/acme-app/memory"'"'* ]]
}

@test "a CLAUDE_KIT_MEMORY_DIR with a control character is rejected" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/tab"$'\t'"here"
    cd "$REPO"
    run "$KIT" work
    [ "$status" -eq 2 ]
    [[ "$output" == *"CLAUDE_KIT_MEMORY_DIR contains a control character"* ]]
}

@test "a repo name with a control character turns shared memory off with a warning" {
    local odd="$WORK/code/acme"$'\t'"app"
    mkdir -p "$odd"
    git -C "$odd" init -q
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$odd"
    run "$KIT" work
    [ "$status" -eq 0 ]
    [[ "$output" != *"--settings"* ]]
    [[ "$output" == *"claude-kit: the repo name contains a control character, so shared memory is off for this session"* ]]
    [ ! -e "$WORK/memory" ]
}

@test "a shared memory folder that can't be created fails with a claude-kit message" {
    [ "$(id -u)" -ne 0 ] || skip "root can write to a read-only folder"
    mkdir -p "$WORK/locked"
    chmod 500 "$WORK/locked"
    export CLAUDE_KIT_MEMORY_DIR="$WORK/locked"
    cd "$REPO"
    run "$KIT" work
    chmod 700 "$WORK/locked"
    [ "$status" -eq 2 ]
    [[ "$output" == *"claude-kit: cannot create the shared memory folder $WORK/locked/acme-app/memory (CLAUDE_KIT_MEMORY_DIR)"* ]]
}

@test "with --settings in the caller's args, shared memory is skipped with a warning" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$REPO"
    run "$KIT" work --settings /tmp/mine.json
    [ "$status" -eq 0 ]
    [ "$(grep -c -- '^ARG=--settings$' <<<"$output")" -eq 1 ]
    [[ "$output" == *"ARG=/tmp/mine.json"* ]]
    [[ "$output" == *"claude-kit: --settings is already given, so shared memory is off for this session"* ]]
}

@test "with --settings=<file> in the caller's args, shared memory is skipped with a warning" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$REPO"
    run "$KIT" work --settings=/tmp/mine.json
    [ "$status" -eq 0 ]
    [[ "$output" != *"autoMemoryDirectory"* ]]
    [[ "$output" == *"ARG=--settings=/tmp/mine.json"* ]]
    [[ "$output" == *"shared memory is off for this session"* ]]
}

@test "the --settings warning goes to stderr" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$REPO"
    run bash -c '"$1" work --settings /tmp/mine.json 2>"$2"' _ "$KIT" "$WORK/stderr"
    [ "$status" -eq 0 ]
    [[ "$output" != *"shared memory is off"* ]]
    [ "$(cat "$WORK/stderr")" = "claude-kit: --settings is already given, so shared memory is off for this session" ]
}

@test "--settings after -- is prompt text and leaves shared memory on" {
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$REPO"
    run "$KIT" work -- --settings
    [ "$status" -eq 0 ]
    [[ "$output" == *'"autoMemoryDirectory":"'"$WORK/memory/acme-app/memory"'"'* ]]
    [[ "$output" != *"shared memory is off"* ]]
}

@test "with --settings in the kit's extra args, shared memory is skipped with a warning" {
    echo "pinned ~/.claude-pinned --settings /tmp/pinned.json" >>"$CLAUDE_KITS_DIR/kits.conf"
    export CLAUDE_KIT_MEMORY_DIR="$WORK/memory"
    cd "$REPO"
    run "$KIT" pinned
    [ "$status" -eq 0 ]
    [ "$(grep -c -- '^ARG=--settings$' <<<"$output")" -eq 1 ]
    [[ "$output" == *"shared memory is off for this session"* ]]
}

@test "help describes CLAUDE_KIT_MEMORY_DIR" {
    run "$KIT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"CLAUDE_KIT_MEMORY_DIR"* ]]
}

# --- move ---

ID=11111111-2222-3333-4444-555555555555
OLD=aaaaaaaa-2222-3333-4444-555555555555
NEW=bbbbbbbb-2222-3333-4444-555555555555

# Moves to the repo's real path, and swaps in a claude that lists the running sessions in a
# config dir's agents.json, and otherwise records where and how it was started.
move_setup() {
    WORK="$(cd "$WORK" && pwd -P)"
    REPO="$WORK/code/my_app"
    mkdir -p "$REPO" "$HOME/.claude"
    cat >"$CLAUDE_BIN" <<SH
#!/usr/bin/env bash
if [[ "\$*" == "agents --json" ]]; then
    [[ -z "\${CLAUDE_CODE_DISABLE_AGENT_VIEW:-}" ]] || exit 1
    cat "\${CLAUDE_CONFIG_DIR:-\$HOME/.claude}/agents.json" 2>/dev/null || echo '[]'
    exit 0
fi
{ pwd -P; echo "\${CLAUDE_CONFIG_DIR-<unset>}"; printf '%s\n' "\$@"; } >"$WORK/started"
SH
}

# Writes a transcript in config dir $1 for a session that ran in $2, and prints its path.
transcript() {
    local file="$1/projects/${2//[^A-Za-z0-9-]/-}/$ID.jsonl"
    mkdir -p "$(dirname "$file")"
    printf '{"type":"summary"}\n{"cwd":"%s/sub"}\n{"cwd":"%s"}\n' "$2" "$2" >"$file"
    echo "$file"
}

refused() {
    [ "$status" -eq 2 ]
    [ ! -e "$WORK/started" ]
}

@test "move: starts a copy in the other kit, in the session's own folder" {
    move_setup
    file="$(transcript "$HOME/.claude-auto" "$REPO")"
    cd "$WORK"
    run "$KIT" move work "$ID"
    [ "$status" -eq 0 ]
    [ "$(cat "$WORK/started")" = "$REPO"$'\n'"$HOME/.claude-work"$'\n--resume\n'"$file"$'\n--fork-session' ]
    [[ "$output" == *"from auto to work"* ]]
}

@test "move: moves a conversation out of the default config dir" {
    move_setup
    file="$(transcript "$HOME/.claude" "$REPO")"
    run "$KIT" move work "$ID"
    [ "$status" -eq 0 ]
    grep -qxF -- "$file" "$WORK/started"
}

@test "move: passes further arguments on to claude" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    run "$KIT" move work "$ID" -n "new name"
    [ "$status" -eq 0 ]
    [ "$(tail -2 "$WORK/started")" = $'-n\nnew name' ]
}

@test "move: leaves the original transcript as it was" {
    move_setup
    file="$(transcript "$HOME/.claude-auto" "$REPO")"
    before="$(cksum "$file")"
    run "$KIT" move work "$ID"
    [ "$status" -eq 0 ]
    [ "$(cksum "$file")" = "$before" ]
}

@test "move: a folder whose name has a space works" {
    move_setup
    mkdir -p "$WORK/my notes"
    transcript "$HOME/.claude-auto" "$WORK/my notes"
    run "$KIT" move work "$ID"
    [ "$status" -eq 0 ]
    [ "$(head -1 "$WORK/started")" = "$WORK/my notes" ]
}

@test "move: --dry-run says what it would do and starts nothing" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    run "$KIT" move --dry-run work "$ID"
    [ "$status" -eq 0 ]
    [[ "$output" == *"would"*"from auto to work"* ]]
    [ ! -e "$WORK/started" ]
}

@test "move: refuses a session that is still open" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    echo "[{\"sessionId\":\"$ID\"}]" >"$HOME/.claude-auto/agents.json"
    run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"still open"* ]]
}

@test "move: refuses a session that is open under a third kit" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    echo "[{\"sessionId\":\"$ID\"}]" >"$HOME/.claude/agents.json"
    run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"still open"*"main"* ]]
}

@test "move: another open session does not get in the way" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    echo '[{"sessionId":"99999999-2222-3333-4444-555555555555"}]' >"$HOME/.claude-auto/agents.json"
    run "$KIT" move work "$ID"
    [ "$status" -eq 0 ]
}

@test "move: refuses when it cannot tell whether the session is open" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    for bad in 'not json' '{}' ''; do
        printf '%s' "$bad" >"$HOME/.claude-auto/agents.json"
        run "$KIT" move work "$ID"
        refused
        [[ "$output" == *"cannot tell"* ]]
    done
}

@test "move: checks for open sessions with agent view turned off in the shell" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    export CLAUDE_CODE_DISABLE_AGENT_VIEW=1
    run "$KIT" move work "$ID"
    [ "$status" -eq 0 ]
}

@test "move: refuses a kit that does not exist, and names the kits" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    run "$KIT" move wrok "$ID"
    refused
    [[ "$output" == *"unknown kit 'wrok' (known: main work auto)"* ]]
}

@test "move: refuses a session no kit has" {
    move_setup
    run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"no kit has"* ]]
}

@test "move: refuses a session the kit already has, and says how to resume it" {
    move_setup
    transcript "$HOME/.claude-work" "$REPO"
    run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"already"*"claude-kit work --resume $ID"* ]]
}

@test "move: refuses when two kits have the session" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    transcript "$HOME/.claude" "$REPO"
    run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"more than one"* ]]
}

@test "move: refuses when the session's folder is gone" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    rmdir "$REPO"
    run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"folder is gone"* ]]
}

@test "move: refuses when the transcript does not say where the session ran" {
    move_setup
    file="$(transcript "$HOME/.claude-auto" "$REPO")"
    echo '{"type":"summary"}' >"$file"
    run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"cannot tell which folder"* ]]
}

@test "move: refuses anything that is not a full session id" {
    move_setup
    for bad in '*' 11111111 "../$ID"; do
        run "$KIT" move work "$bad"
        refused
        [[ "$output" == *"not a session id"* ]]
    done
}

@test "move: with no kit given, prints the usage and fails" {
    move_setup
    run "$KIT" move
    refused
    [[ "$output" == *"claude-kit move"* ]]
}

# --- without a session id: pick from this folder's conversations ---

# Writes a conversation $2 in config dir $1 that ran in $REPO, with title $3, last used at $4.
conversation() {
    local file="$1/projects/${REPO//[^A-Za-z0-9-]/-}/$2.jsonl"
    mkdir -p "$(dirname "$file")"
    printf '{"type":"user","entrypoint":"cli","cwd":"%s"}\n{"type":"ai-title","aiTitle":"%s"}\n' "$REPO" "$3" >"$file"
    touch -t "$4" "$file"
}

@test "move: lists this folder's conversations from the other kits, newest first" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    conversation "$HOME/.claude" "$NEW" "New talk" 202601020900
    conversation "$HOME/.claude-work" "$ID" "Already in work" 202601030900
    cd "$REPO"
    run "$KIT" move work <<<""
    [ "$status" -eq 0 ]
    [[ "$output" == *"1) "*"main"*"New talk"*"2) "*"auto"*"Old talk"* ]]
    [[ "$output" != *"Already in work"* ]]
}

@test "move: Enter picks the newest" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    conversation "$HOME/.claude" "$NEW" "New talk" 202601020900
    cd "$REPO"
    run "$KIT" move work <<<""
    [ "$status" -eq 0 ]
    grep -q "$NEW" "$WORK/started"
}

@test "move: a number picks that conversation, and further arguments still reach claude" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    conversation "$HOME/.claude" "$NEW" "New talk" 202601020900
    cd "$REPO"
    run "$KIT" move work -n "new name" <<<"2"
    [ "$status" -eq 0 ]
    grep -q "$OLD" "$WORK/started"
    [ "$(tail -2 "$WORK/started")" = $'-n\nnew name' ]
}

@test "move: anything else picks nothing" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    cd "$REPO"
    for bad in 0 2 q 08 "1 1"; do
        run "$KIT" move work <<<"$bad"
        refused
        [[ "$output" == *"nothing picked"* ]]
    done
    run "$KIT" move work </dev/null
    refused
    [[ "$output" == *"nothing picked"* ]]
}

@test "move: leaves out an open conversation and says so" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    conversation "$HOME/.claude" "$NEW" "New talk" 202601020900
    echo "[{\"sessionId\":\"$NEW\"}]" >"$HOME/.claude/agents.json"
    cd "$REPO"
    run "$KIT" move work <<<""
    [ "$status" -eq 0 ]
    [[ "$output" == *"still open"*"New talk"*"main"* ]]
    grep -q "$OLD" "$WORK/started"
}

@test "move: shows your own title first, then Claude's, then the last prompt, then the first" {
    move_setup
    dir="$HOME/.claude-auto/projects/${REPO//[^A-Za-z0-9-]/-}"
    conversation "$HOME/.claude-auto" "$OLD" "Claude title" 202601010900
    file="$dir/$OLD.jsonl"
    cd "$REPO"
    echo '{"type":"custom-title","customTitle":"My title"}' >>"$file"
    run "$KIT" move --dry-run work <<<""
    [[ "$output" == *"My title"* && "$output" != *"Claude title"* ]]
    printf '%s\n' '{"type":"user","entrypoint":"cli","message":{"content":"<command-name>/login"}}' \
        '{"type":"user","message":{"content":[{"type":"text","text":"First\nask"}]}}' >"$file"
    run "$KIT" move --dry-run work <<<""
    [[ "$output" == *"First ask"* ]]
    echo '{"type":"last-prompt","lastPrompt":"Last ask"}' >>"$file"
    run "$KIT" move --dry-run work <<<""
    [[ "$output" == *"Last ask"* && "$output" != *"First ask"* ]]
}

@test "move: leaves out conversations nothing was said in, and subagent files" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    conversation "$HOME/.claude-auto" agent-a0a7f04 "Subagent" 202601030900
    dir="$HOME/.claude-auto/projects/${REPO//[^A-Za-z0-9-]/-}"
    echo '{"type":"user","entrypoint":"cli"}' >"$dir/$NEW.jsonl"
    cd "$REPO"
    run "$KIT" move --dry-run work <<<""
    [ "$status" -eq 0 ]
    [[ "$output" == *"1) "*"Old talk"* && "$output" != *"2) "* && "$output" != *"Subagent"* ]]
}

@test "move: leaves out sessions a script started" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    conversation "$HOME/.claude-auto" "$NEW" "Run by claude -p" 202601020900
    conversation "$HOME/.claude-auto" "$ID" "Run by an old SDK" 202601020900
    dir="$HOME/.claude-auto/projects/${REPO//[^A-Za-z0-9-]/-}"
    sed 's/"cli"/"sdk-cli"/' "$dir/$NEW.jsonl" >"$WORK/t" && cat "$WORK/t" >"$dir/$NEW.jsonl"
    sed 's/"entrypoint":"cli",//' "$dir/$ID.jsonl" >"$WORK/t" && cat "$WORK/t" >"$dir/$ID.jsonl"
    cd "$REPO"
    run "$KIT" move --dry-run work <<<""
    [ "$status" -eq 0 ]
    [[ "$output" == *"1) "*"Old talk"* && "$output" != *"Run by"* ]]
}

@test "move: a very long prompt is cut short" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "$(printf 'long  %.0s' {1..5000})" 202601010900
    cd "$REPO"
    run "$KIT" move --dry-run work <<<""
    [ "$status" -eq 0 ]
    [[ "$output" == *"long long"* ]]
    [ "${#output}" -lt 400 ]
}

@test "move: lists no more than ten" {
    move_setup
    for n in 10 11 12 13 14 15 16 17 18 19 20; do
        conversation "$HOME/.claude-auto" "aaaaaa$n-2222-3333-4444-555555555555" "Talk $n" "2026010109$n"
    done
    cd "$REPO"
    run "$KIT" move --dry-run work <<<""
    [[ "$output" == *"Talk 20"*"10) "*"Talk 11"* && "$output" != *"Talk 10"* ]]
}

@test "move: says so when this folder has no conversation in another kit" {
    move_setup
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    cd "$WORK"
    run "$KIT" move work <<<""
    refused
    [[ "$output" == *"no conversation"*"$WORK"* ]]
}

@test "move: --help prints the usage" {
    move_setup
    run "$KIT" move --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"claude-kit move"* ]]
}

@test "move: the copy starts with the kit's extra args" {
    move_setup
    file="$(transcript "$HOME/.claude-work" "$REPO")"
    run "$KIT" move auto "$ID"
    [ "$status" -eq 0 ]
    [ "$(tail -5 "$WORK/started")" = $'--permission-mode\nacceptEdits\n--resume\n'"$file"$'\n--fork-session' ]
}

@test "move: into a kit using ~/.claude leaves CLAUDE_CONFIG_DIR unset" {
    move_setup
    transcript "$HOME/.claude-work" "$REPO"
    export CLAUDE_CONFIG_DIR=/elsewhere
    run "$KIT" move main "$ID"
    [ "$status" -eq 0 ]
    [ "$(sed -n 2p "$WORK/started")" = "<unset>" ]
}

@test "move: two kits sharing a config dir count as one" {
    move_setup
    echo "twin ~/.claude-auto" >>"$CLAUDE_KITS_DIR/kits.conf"
    conversation "$HOME/.claude-auto" "$OLD" "Old talk" 202601010900
    cd "$REPO"
    run "$KIT" move --dry-run work <<<""
    [ "$status" -eq 0 ]
    [[ "$output" != *"2) "* ]]
    run "$KIT" move twin "$OLD"
    refused
    [[ "$output" == *"already"* ]]
}

@test "move: works with a kits folder given as a relative path" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    mkdir "$CLAUDE_KITS_DIR/work"
    echo hi >"$CLAUDE_KITS_DIR/work/CLAUDE.md"
    cd "$WORK"
    CLAUDE_KITS_DIR=kits run "$KIT" move work "$ID"
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/.claude-work/CLAUDE.md")" = hi ]
}

@test "move: without jq it says so and starts nothing" {
    move_setup
    transcript "$HOME/.claude-auto" "$REPO"
    mkdir "$WORK/nojq"
    for tool in env bash cat dirname basename; do ln -s "$(command -v "$tool")" "$WORK/nojq/$tool"; done
    PATH="$WORK/nojq" run "$KIT" move work "$ID"
    refused
    [[ "$output" == *"jq"* ]]
}

@test "kits.conf rejects a kit named move" {
    echo "move ~/.claude-move" >>"$CLAUDE_KITS_DIR/kits.conf"
    run "$KIT" kits
    [ "$status" -eq 2 ]
    [[ "$output" == *"kits.conf line 6: 'move' is a claude-kit command and can't be a kit name"* ]]
}
