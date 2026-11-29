#!/usr/bin/env bash
# Run in the private VM directory. Keep verification material in diagnostics.
set -euo pipefail
export LC_ALL=C
series=${1:?expected NetBSD release series}
logs=${2:?expected diagnostics directory}
cdn=https://cdn.netbsd.org/pub/NetBSD
signer=271133262BF35CB50D4F504689261E17F5EF49FF
download() {
    curl --fail --verbose --show-error --location --retry 3 --connect-timeout 20 \
        --max-time 1800 --proto '=https' --proto-redir '=https' "$@"
}

# The index contains links to both formal and prerelease distributions.
case "$series" in
    10|11) ;;
    *) echo "Unknown NetBSD series: $series" >&2; exit 2 ;;
esac
download "$cdn/" -o "$logs/release-index.html"
version=$(sed -nE "s!.*href=\"NetBSD-($series(\\.[0-9]+)+)/\".*!\\1!p" \
    "$logs/release-index.html" | sort -Vu | tail -1)
[[ $version =~ ^$series(\.[0-9]+)+$ ]] || { echo "No formal NetBSD $series release in index" >&2; exit 1; }
root="$cdn/NetBSD-$version"
image="NetBSD-$version-amd64-live.img.gz"
signed="$cdn/security/hashes/NetBSD-${version}_hashes.asc"
key_url="$cdn/security/PGP/security-officer@netbsd.org.asc"
mkdir -m 700 gnupg
download "$signed" -o "$logs/release-hashes.asc"
download "$key_url" -o "$logs/security-officer.asc"
gpg --batch --homedir "$PWD/gnupg" --dearmor -o officer.gpg "$logs/security-officer.asc"
gpgv --homedir "$PWD/gnupg" --keyring "$PWD/officer.gpg" --status-fd 1 \
    --output hashes "$logs/release-hashes.asc" > "$logs/signature.status"
awk -v key="$signer" '$1=="[GNUPG:]" && $2=="VALIDSIG" && $NF==key {n++} END {exit n!=1}' \
    "$logs/signature.status"

base_set=$(awk -v prefix="(NetBSD-$version/amd64/binary/sets/" \
    '$1=="SHA512" && index($2,prefix)==1 {
        name=substr($2,length(prefix)+1); sub(/\)$/,"",name)
        if (name=="base.tar.xz" || name=="base.tgz") print name
    }' hashes)
[[ $base_set == base.tar.xz || $base_set == base.tgz ]]
{
    echo "Requested series: $series"
    echo "NetBSD version: $version"
    echo "Signed manifest: $signed"
    echo "Security Officer fingerprint: $signer"
} > "$logs/image.txt"

fetch_verified() {
    local path=$1 output=$2 digest
    digest=$(awk -v name="(NetBSD-$version/$path)" '$1=="SHA512" && $2==name {print $4}' hashes)
    [[ $digest =~ ^[0-9a-f]{128}$ ]] || { echo "Missing or ambiguous SHA512 for $path" >&2; return 1; }
    download "$root/$path" -o "$output"
    printf '%s  %s\n' "$digest" "$output" | sha512sum -c -
    printf '%s\nSHA512 %s\n%s bytes\n' "$root/$path" "$digest" "$(stat -c %s "$output")" >> "$logs/image.txt"
}
fetch_verified "images/$image" live.img.gz
fetch_verified "amd64/binary/sets/$base_set" base.set
echo "$version" > version
