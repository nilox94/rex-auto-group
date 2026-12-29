#!/bin/sh
# Runs install.sh against a local fixture repository and a stub rex, in throwaway
# home folders. Offline, and needs neither Rex nor macOS.
#
#   sh tests/install_test.sh
set -u

INSTALL=$(cd "$(dirname "$0")/.." && pwd)/install.sh
MARKED='require("autogroup").setup({}) -- added by the rex-autogroup installer'

passed=0
failed=0
base=

cleanup() {
	[ -n "$base" ] && rm -rf "$base"
}
trap cleanup EXIT

pass() {
	passed=$((passed + 1))
	echo "PASS: $1"
}

fail() {
	failed=$((failed + 1))
	echo "FAIL: $1 -> $2"
}

git_quiet() {
	git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"
}

# A fresh home, a fixture repository tagged v0.1.0 and a stub rex.
setup_case() {
	[ -n "$base" ] && rm -rf "$base"
	base=$(mktemp -d)
	home=$base/home
	remote=$base/remote
	config_dir=$home/.config/rex
	config=$config_dir/init.lua
	checkout=$home/.local/share/rex/autogroup
	mkdir -p "$home" "$base/bin" "$remote/lua/autogroup"
	echo 'return {}' >"$remote/lua/autogroup/init.lua"
	git_quiet -C "$remote" init --quiet
	git_quiet -C "$remote" add -A
	git_quiet -C "$remote" commit --quiet -m first
	git_quiet -C "$remote" tag -a v0.1.0 -m v0.1.0
	printf '#!/bin/sh\nexit 0\n' >"$base/bin/rex"
	chmod +x "$base/bin/rex"
}

failing_rex() {
	printf '#!/bin/sh\necho "error: boom"\nexit 1\n' >"$base/bin/rex"
}

run_install() {
	env HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share" \
		REX_BIN="$base/bin/rex" REX_AUTOGROUP_REPO="$remote" \
		sh "$INSTALL" "$@" >"$base/out" 2>&1
}

count_marked() {
	grep -cxF "$MARKED" "$config" 2>/dev/null || true
}

test_fresh_install() {
	name="fresh install links, adds one line, pins the release"
	setup_case
	if ! run_install; then
		fail "$name" "install failed: $(cat "$base/out")"
		return
	fi
	if [ "$(readlink "$config_dir/autogroup")" != "$checkout/lua/autogroup" ]; then
		fail "$name" "link points at $(readlink "$config_dir/autogroup")"
	elif [ "$(count_marked)" != 1 ]; then
		fail "$name" "init.lua has $(count_marked) marked lines"
	elif grep -q "warning" "$base/out"; then
		fail "$name" "git warned: $(grep warning "$base/out")"
	elif [ "$(git -C "$checkout" describe --tags --exact-match 2>/dev/null)" != v0.1.0 ]; then
		fail "$name" "checkout is not at v0.1.0"
	else
		pass "$name"
	fi
}

test_update() {
	name="second run adds nothing and moves to the newest release"
	setup_case
	run_install || {
		fail "$name" "first run failed"
		return
	}
	git_quiet -C "$remote" commit --quiet --allow-empty -m second
	git_quiet -C "$remote" tag -a v0.2.0 -m v0.2.0
	if ! run_install; then
		fail "$name" "second run failed: $(cat "$base/out")"
	elif [ "$(count_marked)" != 1 ]; then
		fail "$name" "init.lua has $(count_marked) marked lines"
	elif [ "$(git -C "$checkout" describe --tags --exact-match 2>/dev/null)" != v0.2.0 ]; then
		fail "$name" "checkout did not move to v0.2.0"
	else
		pass "$name"
	fi
}

test_uninstall_restores() {
	name="install then uninstall leaves the user's init.lua as it was"
	setup_case
	mkdir -p "$config_dir"
	printf -- '-- mine\nrex.bind("cmd+k", "x")\n' >"$config"
	cp "$config" "$base/orig"
	run_install || {
		fail "$name" "install failed: $(cat "$base/out")"
		return
	}
	run_install --uninstall || {
		fail "$name" "uninstall failed: $(cat "$base/out")"
		return
	}
	if ! cmp -s "$config" "$base/orig"; then
		fail "$name" "init.lua changed"
	elif [ -e "$config_dir/autogroup" ] || [ -L "$config_dir/autogroup" ]; then
		fail "$name" "link is still there"
	elif [ -e "$checkout" ]; then
		fail "$name" "checkout is still there"
	else
		pass "$name"
	fi
}

test_no_trailing_newline() {
	name="an init.lua without a final newline keeps its content"
	setup_case
	mkdir -p "$config_dir"
	printf -- '-- mine' >"$config"
	run_install || {
		fail "$name" "install failed: $(cat "$base/out")"
		return
	}
	first=$(head -n 1 "$config")
	run_install --uninstall || {
		fail "$name" "uninstall failed"
		return
	}
	if [ "$first" != "-- mine" ] || [ "$(cat "$config")" != "-- mine" ]; then
		fail "$name" "content differs: $(cat "$config")"
	else
		pass "$name"
	fi
}

test_failed_check_rolls_back() {
	name="a failing rex config check puts init.lua back"
	setup_case
	mkdir -p "$config_dir"
	printf -- '-- mine' >"$config"
	cp "$config" "$base/orig"
	failing_rex
	if run_install; then
		fail "$name" "install succeeded"
	elif ! cmp -s "$config" "$base/orig"; then
		fail "$name" "init.lua is not as it was"
	else
		pass "$name"
	fi
}

test_failed_check_removes_new_file() {
	name="a failing check removes an init.lua the installer created"
	setup_case
	failing_rex
	if run_install; then
		fail "$name" "install succeeded"
	elif [ -e "$config" ]; then
		fail "$name" "init.lua was left behind"
	else
		pass "$name"
	fi
}

test_already_loads() {
	name="an init.lua that loads autogroup stays, and uninstall keeps the user's line"
	setup_case
	mkdir -p "$config_dir"
	printf 'require("autogroup").setup({ key = false })\n' >"$config"
	cp "$config" "$base/orig"
	run_install || {
		fail "$name" "install failed: $(cat "$base/out")"
		return
	}
	if ! cmp -s "$config" "$base/orig"; then
		fail "$name" "init.lua changed on install"
		return
	fi
	run_install --uninstall || {
		fail "$name" "uninstall failed"
		return
	}
	if ! cmp -s "$config" "$base/orig"; then
		fail "$name" "init.lua changed on uninstall"
	elif ! grep -q "require" "$base/out"; then
		fail "$name" "uninstall did not print the remaining line"
	else
		pass "$name"
	fi
}

test_symlinked_config() {
	name="a symlinked init.lua is not edited, and the link is still made"
	setup_case
	mkdir -p "$config_dir" "$base/dotfiles"
	printf -- '-- dotfiles\n' >"$base/dotfiles/init.lua"
	ln -s "$base/dotfiles/init.lua" "$config"
	cp "$base/dotfiles/init.lua" "$base/orig"
	if ! run_install; then
		fail "$name" "install failed: $(cat "$base/out")"
	elif ! cmp -s "$base/dotfiles/init.lua" "$base/orig"; then
		fail "$name" "the target of the symlink changed"
	elif ! grep -q 'require("autogroup")' "$base/out"; then
		fail "$name" "the line to add was not printed"
	elif [ ! -L "$config_dir/autogroup" ]; then
		fail "$name" "link missing"
	else
		pass "$name"
	fi
}

test_foreign_directory() {
	name="a foreign autogroup directory makes install fail and change nothing"
	setup_case
	mkdir -p "$config_dir/autogroup"
	echo mine >"$config_dir/autogroup/init.lua"
	if run_install; then
		fail "$name" "install succeeded"
	elif [ "$(cat "$config_dir/autogroup/init.lua")" != mine ]; then
		fail "$name" "foreign file changed"
	elif [ -e "$checkout" ] || [ -e "$config" ]; then
		fail "$name" "something was created"
	else
		pass "$name"
	fi
}

test_uninstall_keeps_local_work() {
	name="uninstall keeps a checkout that has a commit of the user's"
	setup_case
	run_install || {
		fail "$name" "install failed"
		return
	}
	git_quiet -C "$checkout" commit --quiet --allow-empty -m mine
	run_install --uninstall || {
		fail "$name" "uninstall failed"
		return
	}
	if [ ! -d "$checkout/.git" ]; then
		fail "$name" "checkout was removed"
	elif [ -L "$config_dir/autogroup" ]; then
		fail "$name" "link was left"
	else
		pass "$name"
	fi
}

test_uninstall_nothing() {
	name="uninstall with nothing installed succeeds"
	setup_case
	if run_install --uninstall; then
		pass "$name"
	else
		fail "$name" "exit status $?: $(cat "$base/out")"
	fi
}

test_unknown_option() {
	name="an unknown option fails"
	setup_case
	if run_install --frobnicate; then
		fail "$name" "exit 0"
	else
		pass "$name"
	fi
}

for t in \
	test_fresh_install \
	test_update \
	test_uninstall_restores \
	test_no_trailing_newline \
	test_failed_check_rolls_back \
	test_failed_check_removes_new_file \
	test_already_loads \
	test_symlinked_config \
	test_foreign_directory \
	test_uninstall_keeps_local_work \
	test_uninstall_nothing \
	test_unknown_option; do
	"$t"
done

echo
echo "Summary: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
