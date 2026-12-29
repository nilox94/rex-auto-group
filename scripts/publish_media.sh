#!/bin/sh
# Publishes the demo to the `media` branch, which README.md links to. The branch is
# a single commit that is replaced on every run, so re-recording never grows the
# history that a clone of `main` downloads (it does not fetch this branch).
#
#   mise run media              # after mise run demo
#   MEDIA_REMOTE=origin sh scripts/publish_media.sh [dir]
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
remote=${MEDIA_REMOTE:-origin}
dir=${1:-$repo/.demo-work/out}

for file in demo.mp4 demo.gif; do
	[ -f "$dir/$file" ] || {
		echo "publish_media: $dir/$file is missing. Run mise run demo first." >&2
		exit 1
	}
done

url=$(git -C "$repo" remote get-url "$remote")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

git init --quiet "$tmp/media"
cp "$dir/demo.mp4" "$dir/demo.gif" "$tmp/media/"
git -C "$tmp/media" checkout --quiet --orphan media
git -C "$tmp/media" add -A
git -C "$tmp/media" commit --quiet -m "Demo media"
git -C "$tmp/media" push --force "$url" media:media
echo "Published to the media branch of $url."
