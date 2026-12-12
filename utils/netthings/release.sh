#!/bin/bash
# release.sh: publish a netthings image that the tablets install by
# themselves (REQ-NETTHINGS-013, README.md "Publish an update").
#
#   yarn netthings:release --make-key        make the release key (once)
#   yarn netthings:release v0.1.5            show what it does, change nothing
#   yarn netthings:release v0.1.5 --yes      tag, build, sign, publish
#   yarn netthings:release v0.1.5 --urgent --yes
#                                            the same, and the tablets
#                                            install it at the next check
#
# With --yes it does these steps:
#   1. It makes the tag netthings-v0.1.5 on HEAD (main, the same as origin).
#   2. It builds the image at the tag, into ~/.cache/netthings/out-release-v0.1.5.
#   3. It signs the statement "version, size, sha256" of kernel.itb with the
#      release key (ed25519).
#      With --urgent, it also signs the statement plus the line "urgent 1"
#      (kernel.itb.urgent.sig, REQ-NETTHINGS-023).
#   4. It pushes the tag and makes the GitHub Release netthings-v0.1.5 with
#      kernel.itb and kernel.itb.sig (and kernel.itb.urgent.sig). The
#      release is not "Latest".
# house-be gives the newest such release to the tablets
# (/api/house/netthings/latest). Each tablet checks each 15 min, and installs
# a release only from 02:00 to 05:00 UK time. It installs an urgent release
# at the next check.
#
# The release key is $NT_UPDATE_KEY, default
# ~/netthings-linux/secrets/netthings-update.key. It is never in the repo
# and never on a tablet. The public key is utils/netthings/netthings-update.pub
# (in the repo and in each image).
set -euo pipefail
N=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$N/../.." && pwd)
KEY=${NT_UPDATE_KEY:-$HOME/netthings-linux/secrets/netthings-update.key}
PUB=$N/netthings-update.pub
PUB_REL=utils/netthings/netthings-update.pub
REMOTE=origin

say() { echo "release.sh: $*"; }
die() { echo "release.sh: $*" >&2; exit 1; }
# pub_of KEY: the raw public key of a private key, in base64.
pub_of() { openssl pkey -in "$1" -pubout -outform DER | tail -c 32 | base64 -w0; }

VERSION="" YES="" MAKE_KEY="" URGENT=""
for a in "$@"; do
	case $a in
	-y | --yes) YES=1 ;;
	--make-key) MAKE_KEY=1 ;;
	--urgent) URGENT=1 ;;
	-h | --help) sed -n '2,30p' "$0"; exit 0 ;;
	v*) [ -z "$VERSION" ] || die "give one version"; VERSION=$a ;;
	*) die "unknown argument: $a" ;;
	esac
done
command -v openssl >/dev/null || die "openssl is not installed"

if [ -n "$MAKE_KEY" ]; then
	[ ! -e "$KEY" ] || die "$KEY exists already. Do not replace it: the tablets know only its public key."
	mkdir -p "$(dirname "$KEY")"
	chmod 700 "$(dirname "$KEY")"
	(umask 077 && openssl genpkey -algorithm ed25519 -out "$KEY")
	chmod 600 "$KEY"
	pub_of "$KEY" > "$PUB"
	echo >> "$PUB"
	say "private key: $KEY (mode 600). Keep a backup off this PC. Never commit it."
	say "public key:  $PUB"
	say "next: commit $PUB_REL, merge it to main, then: yarn netthings:release vX.Y.Z"
	exit 0
fi

echo "$VERSION" | grep -qE '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' ||
	die "usage: release.sh vX.Y.Z [--urgent] [--yes] | release.sh --make-key"
TAG=netthings-$VERSION
OUT=${NT_CACHE:-$HOME/.cache/netthings}/out-release-$VERSION
for t in git gh docker zig sha256sum; do command -v $t >/dev/null || die "$t is not installed"; done

# ---- checks: nothing changes before they all pass ----------------------------
[ -f "$KEY" ] || die "no release key at $KEY. Make it once: yarn netthings:release --make-key"
[ "$(stat -c %a "$KEY")" = 600 ] || die "$KEY must have mode 600: chmod 600 $KEY"
cd "$REPO"
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || die "check out main first"
git diff --quiet && git diff --cached --quiet || die "the tree has changes: commit them or remove them"
git fetch --quiet --tags "$REMOTE"
[ "$(git rev-parse HEAD)" = "$(git rev-parse "$REMOTE/main")" ] || die "main is not the same as $REMOTE/main: pull or push first"
want=$(pub_of "$KEY")
got=$(git show "HEAD:$PUB_REL" 2>/dev/null | tr -d '\n' || true)
[ "$got" = "$want" ] || die "$PUB_REL on main is not the public key of $KEY. Commit the public key and merge it first."
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "the tag $TAG exists already"
newest=$(git tag -l 'netthings-v*' | sed 's/^netthings-//' | sort -V | tail -n 1)
if [ -n "$newest" ]; then
	[ "$(printf '%s\n%s\n' "$newest" "$VERSION" | sort -V | tail -n 1)" = "$VERSION" ] && [ "$newest" != "$VERSION" ] ||
		die "$VERSION is not newer than the newest tag ($newest)"
fi

say "release $TAG from $(git log -1 --format='%h %s')"
say "  newest tag now: ${newest:-none}"
say "  build into:     $OUT"
say "  sign with:      $KEY"
say "  publish:        tag $TAG on $REMOTE, GitHub Release $TAG (not Latest)"
if [ -n "$URGENT" ]; then
	say "  URGENT: each tablet installs it at its next check, within about 25 min, at any time of day."
else
	say "  The tablets install it in the next night, from 02:00 to 05:00 UK time."
fi
[ -n "$YES" ] || { say "nothing done. Run again with --yes to release."; exit 0; }

# ---- 1. tag, 2. build at the tag ---------------------------------------------
git tag -a "$TAG" -m "netthings $VERSION"
untag() { git tag -d "$TAG" >/dev/null; die "$1: the local tag $TAG is removed, nothing is published"; }
[ "$(git describe --tags --match 'netthings-v*' --dirty)" = "$TAG" ] || untag "git describe does not give $TAG"
mkdir -p "$OUT"
NT_OUT=$OUT "$N/build.sh" || untag "the build failed"
ITB=$OUT/kernel.itb
size=$(stat -c %s "$ITB")
[ "$size" -le 33554432 ] || untag "kernel.itb is larger than kernel-b (32 MiB)"
[ "$(head -c 4 "$ITB" | od -An -tx1 | tr -d ' \n')" = d00dfeed ] || untag "kernel.itb is not a FIT image"

# ---- 3. sign ---------------------------------------------------------------
sha=$(sha256sum "$ITB" | cut -d' ' -f1)
printf 'netthings-update 1\nversion %s\nsize %s\nsha256 %s\n' "$VERSION" "$size" "$sha" > "$OUT/update.txt"
openssl pkeyutl -sign -inkey "$KEY" -rawin -in "$OUT/update.txt" -out "$OUT/update.sig.bin"
openssl pkey -in "$KEY" -pubout -out "$OUT/update-pub.pem"
openssl pkeyutl -verify -pubin -inkey "$OUT/update-pub.pem" -rawin -in "$OUT/update.txt" -sigfile "$OUT/update.sig.bin" >/dev/null ||
	untag "the new signature does not verify"
base64 -w0 "$OUT/update.sig.bin" > "$OUT/kernel.itb.sig"
ASSETS=("$ITB" "$OUT/kernel.itb.sig")
if [ -n "$URGENT" ]; then
	{ cat "$OUT/update.txt"; echo "urgent 1"; } > "$OUT/update-urgent.txt"
	openssl pkeyutl -sign -inkey "$KEY" -rawin -in "$OUT/update-urgent.txt" -out "$OUT/update-urgent.sig.bin"
	openssl pkeyutl -verify -pubin -inkey "$OUT/update-pub.pem" -rawin -in "$OUT/update-urgent.txt" -sigfile "$OUT/update-urgent.sig.bin" >/dev/null ||
		untag "the new urgent signature does not verify"
	base64 -w0 "$OUT/update-urgent.sig.bin" > "$OUT/kernel.itb.urgent.sig"
	ASSETS+=("$OUT/kernel.itb.urgent.sig")
fi

# ---- 4. publish ------------------------------------------------------------
git push "$REMOTE" "$TAG"
gh release create "$TAG" "${ASSETS[@]}" --verify-tag --latest=false \
	--title "netthings $VERSION" \
	--notes "The netthings tablet image $VERSION. Each tablet installs it by itself (utils/netthings/README.md).

\`\`\`
$(cat "$OUT/update.txt")
\`\`\`
${URGENT:+
Urgent: each tablet installs it at its next check, at any time of day.
}
To stop it: \`gh release edit $TAG --prerelease\`, or delete the release."
say "published $TAG ($size bytes, sha256 $sha${URGENT:+, urgent})"
