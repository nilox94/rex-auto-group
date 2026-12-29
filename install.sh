#!/bin/sh
# Installs the latest release of rex-autogroup, or updates to it:
#
#   curl -fsSL https://raw.githubusercontent.com/nilox94/rex-autogroup/main/install.sh | sh
#
# Removes it, and only what this script added:
#
#   curl -fsSL https://raw.githubusercontent.com/nilox94/rex-autogroup/main/install.sh | sh -s -- --uninstall
#
# The checkout goes to ${XDG_DATA_HOME:-~/.local/share}/rex/autogroup, a link named autogroup
# into the folder of Rex's init.lua, and one marked line into init.lua itself, unless that is a
# symlink or already loads autogroup.
#
# Adapted from the things.rex installer by nikbrunner (MIT).
set -eu

REPO=${REX_AUTOGROUP_REPO:-https://github.com/nilox94/rex-autogroup}
MARK='-- added by the rex-autogroup installer'
LINE='require("autogroup").setup({})'

config=${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}
folder=$(dirname "$config")
link=$folder/autogroup
checkout=${XDG_DATA_HOME:-$HOME/.local/share}/rex/autogroup
target=$checkout/lua/autogroup

fail() {
	printf 'rex-autogroup: %s\n' "$*" >&2
	exit 1
}

find_rex() {
	for rex in "${REX_BIN:-}" "$(command -v rex || true)" \
		"$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"; do
		if [ -n "$rex" ] && [ -x "$rex" ]; then
			return
		fi
	done
	fail "Rex is not here. Get it from https://www.superlogical.com/rex and start it once."
}

is_our_link() {
	[ -L "$link" ] && [ "$(readlink "$link")" = "$target" ]
}

is_our_checkout() {
	[ -d "$checkout/.git" ] && [ "$(git -C "$checkout" config remote.origin.url)" = "$REPO" ]
}

is_symlinked() {
	path=$config
	while [ "$path" != "$HOME" ] && [ "$path" != / ] && [ "$path" != . ]; do
		if [ -L "$path" ]; then
			return
		fi
		path=$(dirname "$path")
	done
	return 1
}

# Commits or edits of yours in the checkout, which an update or a removal must not lose.
has_local_work() {
	[ -n "$(git -C "$checkout" status --porcelain)" ] ||
		[ -n "$(git -C "$checkout" log HEAD --not --remotes --tags --oneline)" ]
}

check_machine() {
	git --version >/dev/null 2>&1 || fail "git is missing. xcode-select --install adds it."
	find_rex
}

check_places() {
	if { [ -e "$link" ] || [ -L "$link" ]; } && ! is_our_link; then
		fail "$link is something else. Move it away and run this again."
	fi
	if [ -e "$checkout" ] && ! is_our_checkout; then
		fail "$checkout is not a checkout of $REPO. Move it away and run this again."
	fi
}

# Removes the lines this script added. Removes the file when that leaves it empty.
remove_lines() {
	grep -vF -e "$MARK" "$config" >"$tmp/init.lua" || [ $? -eq 1 ] || return 1
	if [ -s "$tmp/init.lua" ]; then
		cat "$tmp/init.lua" >"$config"
	else
		rm "$config"
	fi
}

by_hand() {
	cat <<-EOF
		$config $1, so it stays as it is. Add this line:

		    $LINE

	EOF
}

add_line() {
	added=
	if grep -Eq "require[ (]*['\"]autogroup['\"]" "$config" 2>/dev/null; then
		echo "$config loads autogroup already and stays as it is."
	elif is_symlinked; then
		by_hand "is behind a symlink"
	else
		if [ -s "$config" ] && [ -n "$(tail -c 1 "$config")" ]; then
			echo >>"$config"
		fi
		printf '%s\n' "$LINE $MARK" >>"$config"
		added=yes
		echo "Added the require line to $config."
	fi
}

latest_release() {
	git ls-remote --tags --refs --sort=-version:refname "$REPO" 'v*' | sed -n '1s|.*refs/tags/||p'
}

install() {
	check_machine
	check_places
	version=$(latest_release)
	if [ ! -d "$checkout" ]; then
		mkdir -p "$(dirname "$checkout")"
		# Cloning an annotated tag with --branch makes git warn, so clone main and move to the tag.
		git clone --quiet --single-branch --branch main "$REPO" "$checkout" || fail "$REPO could not be cloned."
	fi
	if has_local_work; then
		fail "$checkout has changes of yours, so it stays as it is."
	fi
	if [ -n "$version" ]; then
		git -C "$checkout" fetch --quiet origin "refs/tags/$version:refs/tags/$version" || fail "$checkout could not be updated."
		git -c advice.detachedHead=false -C "$checkout" checkout --quiet --detach "$version" || fail "$checkout could not be updated."
	else
		git -C "$checkout" checkout --quiet main || fail "$checkout could not be updated."
		git -C "$checkout" pull --quiet --ff-only origin main || fail "$checkout could not be updated."
	fi
	mkdir -p "$folder"
	is_our_link || ln -s "$target" "$link"
	echo "rex-autogroup ${version:-main}, $(git -C "$checkout" log -1 --format='%h from %cs') is in $checkout."

	if [ -e "$config" ]; then
		cp "$config" "$tmp/init.orig"
		had_config=yes
	else
		had_config=
	fi
	add_line

	if [ -e "$config" ] && ! "$rex" config check "$config" >"$tmp/check" 2>&1; then
		grep -i '^error' "$tmp/check" >&2 || true
		if [ "$added" ]; then
			if [ "$had_config" ]; then
				cat "$tmp/init.orig" >"$config"
			else
				rm "$config"
			fi
			fail "rex config check fails with the new line in $config, so it is out again."
		fi
		fail "rex config check finds errors in $config."
	fi
	echo "Now choose Reload Config in Rex's command palette, or run: rex config reload"
}

uninstall() {
	if is_our_link; then
		rm "$link"
		echo "Removed $link."
	fi
	if [ -f "$config" ] && ! is_symlinked && grep -qF -e "$MARK" "$config"; then
		remove_lines
		echo "Removed the installer's line from $config."
	fi
	if is_our_checkout; then
		if has_local_work; then
			echo "$checkout has changes of yours, so it stays."
		else
			rm -rf "$checkout"
			echo "Removed $checkout."
		fi
	fi
	if grep -nw autogroup "$config" 2>/dev/null; then
		echo "$config still has these lines about autogroup. Take out the ones for rex-autogroup before you reload Rex."
	fi
}

main() {
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	case "${1:-}" in
	'') install ;;
	--uninstall) uninstall ;;
	*) fail "unknown option $1. The only one is --uninstall." ;;
	esac
}

main "$@"
