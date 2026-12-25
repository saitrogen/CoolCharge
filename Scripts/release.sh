#!/bin/zsh
# zsh Scripts/release.sh             dry run: test, build, DMG, checksum, signed appcast in dist/
# zsh Scripts/release.sh --publish   the same, then publish a GitHub release
#
# See docs/RELEASING.md. A dry run also accepts COOLCHARGE_SIGNING_KEY and the
# build-app.sh overrides.
set -euo pipefail

project_dir="${0:A:h:h}"
repo="saitrogen/CoolCharge"
repo_url="https://github.com/$repo"
source_plist="$project_dir/Resources/Info.plist"
built_plist="$project_dir/CoolCharge.app/Contents/Info.plist"
dist_dir="$project_dir/dist"

die() {
  print -u2 "error: $1"
  exit 1
}

publish=false
case "$*" in
  "") ;;
  --publish) publish=true ;;
  *) die "usage: release.sh [--publish]" ;;
esac

cd "$project_dir"

if $publish; then
  for name in COOLCHARGE_VERSION COOLCHARGE_BUILD COOLCHARGE_FEED_URL COOLCHARGE_PUBLIC_KEY; do
    [[ -z "${(P)name:-}" ]] || die "$name is set; overrides are for dry runs only"
  done
fi

key_file="${COOLCHARGE_SIGNING_KEY:-$HOME/.config/coolcharge/sparkle_ed25519.key}"
export COOLCHARGE_SIGNING_KEY="$key_file"

plist_value() {
  plutil -extract "$1" raw "$2"
}
version="${COOLCHARGE_VERSION:-$(plist_value CFBundleShortVersionString "$source_plist")}"
build="${COOLCHARGE_BUILD:-$(plist_value CFBundleVersion "$source_plist")}"
public_key="${COOLCHARGE_PUBLIC_KEY:-$(plist_value SUPublicEDKey "$source_plist")}"
minimum_system="$(plist_value LSMinimumSystemVersion "$source_plist")"
tag="v$version"

[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || die "version '$version' is not X.Y.Z"
[[ "$build" =~ '^[0-9]+$' ]] || die "build number '$build' is not a whole number"
[[ "$public_key" != *@* ]] || die "SUPublicEDKey is still the placeholder. See docs/RELEASING.md"
[[ -f "$key_file" ]] || die "no signing key at $key_file. See docs/RELEASING.md"
derived_key="$(swift "$project_dir/Scripts/generate-update-key.swift" --public-key)"
[[ "$derived_key" == "$public_key" ]] || die "SUPublicEDKey does not match the signing key at $key_file"

# The CHANGELOG section for this version becomes the release notes.
notes="$(awk -v version="$version" '
  /^## / { found = ($2 == version); next }
  found { print }
' "$project_dir/CHANGELOG.md")"
[[ -n "${notes//[[:space:]]/}" ]] || die "CHANGELOG.md has no '## $version' section"
[[ "$notes" != *']]>'* ]] || die "release notes must not contain ']]>'"

check_publishable() {
  [[ "$(git branch --show-current)" == "main" ]] || die "publish from the main branch"
  [[ -z "$(git status --porcelain)" ]] || die "the working tree is not clean"
  [[ "$(git remote get-url origin)" == *[:/]$repo(|.git) ]] || die "origin is not $repo"
  git fetch --quiet origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse FETCH_HEAD)" ]] || die "main is not equal to origin/main"
  ! git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null || die "tag $tag already exists locally"
  local remote_tag releases
  remote_tag="$(git ls-remote --tags origin "refs/tags/$tag")"
  [[ -z "$remote_tag" ]] || die "tag $tag already exists on origin"
  # Draft releases have no tag yet, so look for one by name too.
  releases="$(gh release list --repo "$repo" --limit 1000 --json tagName --jq '.[].tagName')"
  ! print -r -- "$releases" | grep -Fx -- "$tag" >/dev/null \
    || die "a release (maybe a draft) for $tag already exists"

  # Sparkle compares build numbers, so each release needs a higher one than the last.
  local feed status_code previous
  feed="$(mktemp "${TMPDIR:-/tmp}/coolcharge-feed.XXXXXX")"
  status_code="$(curl --silent --show-error --location --output "$feed" --write-out '%{http_code}' \
    "$repo_url/releases/latest/download/appcast.xml")"
  case "$status_code" in
    200)
      previous="$(sed -n 's:.*<sparkle\:version>\([0-9]*\)</sparkle\:version>.*:\1:p' "$feed" | sort -n | tail -1)"
      [[ -n "$previous" ]] || die "cannot read the build number from the published appcast"
      (( build > previous )) || die "build $build must be higher than the published build $previous"
      ;;
    404) ;;
    *) die "cannot check the published appcast (HTTP $status_code)" ;;
  esac
  rm -f "$feed"
}
if $publish; then
  check_publishable
fi

swift test --disable-sandbox -j 3 --only-use-versions-from-resolved-file

# Replace only this version; older DMGs in dist/ stay.
rm -f "$dist_dir/CoolCharge-$version.dmg" "$dist_dir/CoolCharge-$version.dmg.sha256" "$dist_dir/appcast.xml"
zsh "$project_dir/Scripts/package-dmg.sh"

[[ "$(plist_value CFBundleShortVersionString "$built_plist")" == "$version" ]] || die "built app has the wrong version"
[[ "$(plist_value CFBundleVersion "$built_plist")" == "$build" ]] || die "built app has the wrong build number"
[[ "$(plist_value SUPublicEDKey "$built_plist")" == "$public_key" ]] || die "built app has the wrong public key"

sign_update="$project_dir/.build/artifacts/sparkle/Sparkle/bin/sign_update"
[[ -x "$sign_update" ]] || die "Sparkle's sign_update is missing at $sign_update"

dmg_name="CoolCharge-$version.dmg"
dmg_path="$dist_dir/$dmg_name"
appcast="$dist_dir/appcast.xml"
signature="$("$sign_update" --ed-key-file "$key_file" -p "$dmg_path")"
length="$(stat -f %z "$dmg_path")"

cat > "$appcast" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>CoolCharge</title>
    <item>
      <title>CoolCharge $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum_system</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description sparkle:format="markdown"><![CDATA[
$notes
]]></description>
      <enclosure url="$repo_url/releases/download/$tag/$dmg_name" length="$length" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
# Signs the feed itself (SURequireSignedFeed); any later edit to it breaks the signature.
"$sign_update" --ed-key-file "$key_file" "$appcast" >/dev/null

xmllint --noout "$appcast"
"$sign_update" --ed-key-file "$key_file" --verify "$dmg_path" "$signature"
"$sign_update" --ed-key-file "$key_file" --verify "$appcast"
(cd "$dist_dir" && shasum -a 256 -c "$dmg_name.sha256")

if ! $publish; then
  print "Dry run complete. Nothing was published. Files are in $dist_dir"
  exit 0
fi

# Tests and the build take a while; make sure nothing moved in the meantime.
check_publishable
notes_file="$(mktemp "${TMPDIR:-/tmp}/coolcharge-notes.XXXXXX")"
print -r -- "$notes" > "$notes_file"
assets=("$dmg_path" "$dmg_path.sha256" "$appcast")

# Upload everything to a draft first: a public "latest" release without appcast.xml
# would break update checks for every installed copy.
gh release create "$tag" $assets \
  --repo "$repo" \
  --draft \
  --target "$(git rev-parse HEAD)" \
  --title "CoolCharge $version" \
  --notes-file "$notes_file"

uploaded="$(gh release view "$tag" --repo "$repo" --json assets \
  --jq '.assets[] | select(.state == "uploaded") | "\(.name) \(.size)"')"
for asset in $assets; do
  print -r -- "$uploaded" | grep -Fx -- "${asset:t} $(stat -f %z "$asset")" >/dev/null \
    || die "${asset:t} did not upload completely; the release is still a draft"
done

gh release edit "$tag" --repo "$repo" --draft=false --latest
rm -f "$notes_file"
print "Published $repo_url/releases/tag/$tag"
