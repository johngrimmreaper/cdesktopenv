#!/usr/bin/env bash
# Run in the private VM directory. Keep verification material in diagnostics.
set -euo pipefail
export LC_ALL=C
series=${1:?expected NetBSD series}
logs=${2:?expected diagnostics directory}
cdn=https://cdn.netbsd.org/pub/NetBSD
signer=271133262BF35CB50D4F504689261E17F5EF49FF
download() {
    curl --fail --verbose --show-error --location --retry 3 --connect-timeout 20 \
        --max-time 1800 --proto '=https' --proto-redir '=https' "$@"
}
die() { echo "$*" >&2; exit 1; }

verify_signature() {
    local label=$1
    shift
    if [[ ! -f officer.gpg ]]; then
        mkdir -m 700 gnupg
        download "$cdn/security/PGP/security-officer@netbsd.org.asc" -o "$logs/security-officer.asc"
        gpg --batch --homedir "$PWD/gnupg" --dearmor -o officer.gpg "$logs/security-officer.asc"
    fi
    gpgv --homedir "$PWD/gnupg" --keyring "$PWD/officer.gpg" --status-fd 1 "$@" > "$logs/$label.status"
    awk -v key="$signer" '$1=="[GNUPG:]" && $2=="VALIDSIG" && $NF==key {n++} END {exit n!=1}' \
        "$logs/$label.status" || die "Unexpected signer for $label"
    echo "Verified $label with NetBSD Security Officer $signer" >> "$logs/image.txt"
}

# Dated HEAD builds publish one SHA512 manifest per directory. Use an
# advertised OpenPGP signature if supplied, and record the verification used.
snapshot_manifest() {
    local directory=$1 label=$2 ext signature signed=false
    local index="$logs/$label-index.html" sums="$logs/$label-SHA512"
    download "$root/$directory/" -o "$index"
    download "$root/$directory/SHA512" -o "$sums"
    echo "SHA512 manifest: $root/$directory/SHA512" >> "$logs/image.txt"
    if [[ $(head -1 "$sums") == '-----BEGIN PGP SIGNED MESSAGE-----' ]]; then
        verify_signature "$label-signature" --output "$label.hashes" "$sums"
        signed=true
    else
        cp "$sums" "$label.hashes"
    fi
    for ext in asc sig gpg sign; do
        if grep -Fq "href=\"SHA512.$ext\"" "$index"; then
            signature="$logs/$label-SHA512.$ext"
            download "$root/$directory/SHA512.$ext" -o "$signature"
            if grep -aqF -- '-----BEGIN PGP SIGNED MESSAGE-----' "$signature"; then
                verify_signature "$label-$ext" --output "$label.signed" "$signature"
                cmp "$label.signed" "$label.hashes"
                rm "$label.signed"
            else
                verify_signature "$label-$ext" "$signature" "$sums"
            fi
            signed=true
        fi
    done
    if [[ $signed == false ]]; then
        echo "Verification for $label: official SHA512 over HTTPS (unsigned manifest)" >> "$logs/image.txt"
    fi
}

echo "Requested series: $series" > "$logs/image.txt"
case "$series" in
    10|11)
        download "$cdn/" -o "$logs/release-index.html"
        version=$(sed -nE "s!.*href=\"NetBSD-($series(\\.[0-9]+)+)/\".*!\\1!p" \
            "$logs/release-index.html" | sort -Vu | tail -1)
        [[ $version =~ ^$series(\.[0-9]+)+$ ]] || die "No formal NetBSD $series release in index"
        root="$cdn/NetBSD-$version"
        image="NetBSD-$version-amd64-live.img.gz"
        signed="$cdn/security/hashes/NetBSD-${version}_hashes.asc"
        download "$signed" -o "$logs/release-hashes.asc"
        verify_signature release-signature --output release.hashes "$logs/release-hashes.asc"
        echo "Signed manifest: $signed" >> "$logs/image.txt"
        image_hashes=release.hashes
        set_hashes=release.hashes
        image_prefix="NetBSD-$version/images/"
        set_prefix="NetBSD-$version/amd64/binary/sets/"
        ;;
    current)
        head_url=https://nycdn.netbsd.org/pub/NetBSD-daily/HEAD
        dated=$(download "$head_url/latest/" -o "$logs/snapshot-index.html" -w '%{url_effective}')
        snapshot=${dated%/}
        snapshot=${snapshot##*/}
        [[ $snapshot =~ ^[0-9]{14}Z$ && $dated == "$head_url/$snapshot/" ]] || \
            die "HEAD/latest did not resolve to a dated NetBSD snapshot: $dated"
        root=${dated%/}
        echo "Snapshot: $snapshot" >> "$logs/image.txt"
        snapshot_manifest images images
        snapshot_manifest amd64/binary/sets sets
        image=$(sed -nE 's!.*href="(NetBSD-[0-9][0-9A-Za-z._-]*-amd64-live\.img\.gz)".*!\1!p' "$logs/images-index.html")
        [[ $image =~ ^NetBSD-([0-9]+(\.[0-9]+)+([_-]?[A-Za-z][A-Za-z0-9._-]*)?)-amd64-live\.img\.gz$ ]] || \
            die "Expected exactly one amd64 live image in $root/images/"
        version=${BASH_REMATCH[1]}
        image_hashes=images.hashes
        set_hashes=sets.hashes
        image_prefix=
        set_prefix=
        ;;
    *) die "Unknown NetBSD series: $series" ;;
esac
echo "NetBSD version: $version" >> "$logs/image.txt"

base_set=$(awk -v prefix="($set_prefix" '$1=="SHA512" && index($2,prefix)==1 {
    name=substr($2,length(prefix)+1); sub(/\)$/,"",name)
    if (name=="base.tar.xz" || name=="base.tgz") print name
}' "$set_hashes")
[[ $base_set == base.tar.xz || $base_set == base.tgz ]] || die "Missing or ambiguous amd64 base set"

fetch_verified() {
    local path=$1 output=$2 manifest=$3 entry=$4 digest
    digest=$(awk -v name="($entry)" '$1=="SHA512" && $2==name {print $4}' "$manifest")
    [[ $digest =~ ^[0-9a-f]{128}$ ]] || die "Missing or ambiguous SHA512 for $entry"
    download "$root/$path" -o "$output"
    printf '%s  %s\n' "$digest" "$output" | sha512sum -c -
    printf '%s\nSHA512 %s\n%s bytes\n' "$root/$path" "$digest" "$(stat -c %s "$output")" >> "$logs/image.txt"
}
fetch_verified "images/$image" live.img.gz "$image_hashes" "$image_prefix$image"
fetch_verified "amd64/binary/sets/$base_set" base.set "$set_hashes" "$set_prefix$base_set"
echo "$version" > version
