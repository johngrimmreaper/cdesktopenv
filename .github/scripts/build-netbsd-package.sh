#!/bin/sh
# Run inside the guest. Scope the Git distfile and build metadata to wm/cde.
set -eu
set -o pipefail
export LC_ALL=C PATH=/usr/pkg/sbin:/usr/pkg/bin:/usr/sbin:/usr/bin:/sbin:/bin
cd /var/tmp/cde-ci
ci=$PWD
logs=$ci/diagnostics
mkdir -p "$logs" "$ci/packages"
sha=$1
tree=$2
revision=$(cat pkgsrc.revision)
for id in "$sha" "$tree" "$revision"; do
    case "$id" in ''|*[!0-9a-f]*) exit 1 ;; esac
    test "${#id}" -eq 40
done
for archive in cde-source.tar.gz pkgsrc.tar.gz; do
    expected=$(awk -v file="$archive" '$2==file {print $1}' SHA256)
    test "$(cksum -a SHA256 -q "$archive")" = "$expected"
done
echo "Extracting pkgsrc trunk $revision"
tar -xzf pkgsrc.tar.gz
cd pkgsrc/wm/cde
cp -R Makefile options.mk PLIST distinfo files patches "$logs/"
srcfile=cde-git-$sha.tar.gz
dist=$ci/pkgsrc/distfiles
mkdir -p "$dist"
mv "$ci/cde-source.tar.gz" "$dist/$srcfile"
archive_sha=$(cksum -a SHA256 -q "$dist/$srcfile")
# Keep the official patch checksums. Add only the privately exported distfile.
cp distinfo "$ci/distinfo"
{
    printf 'BLAKE2s (%s) = %s\n' "$srcfile" "$(openssl dgst -blake2s256 -r "$dist/$srcfile" | awk '{print $1}')"
    printf 'SHA512 (%s) = %s\n' "$srcfile" "$(cksum -a SHA512 -q "$dist/$srcfile")"
    printf 'Size (%s) = %s bytes\n' "$srcfile" "$(stat -f %z "$dist/$srcfile")"
} >> "$ci/distinfo"
cat >> /etc/mk.conf <<MK
BATCH=YES
MAKE_JOBS=$(sysctl -n hw.ncpu)
.if \${.CURDIR} == "$PWD"
DISTFILES=$srcfile
DISTINFO_FILE=$ci/distinfo
WRKSRC=\${WRKDIR}/cde
CHECK_FILES=yes
CDE_COMMIT=$sha
CDE_SOURCE_TREE=$tree
CDE_ARCHIVE_SHA256=$archive_sha
PKGSRC_REVISION=$revision
BUILD_DEFS+= CDE_COMMIT CDE_SOURCE_TREE CDE_ARCHIVE_SHA256 PKGSRC_REVISION
.endif
MK
cp /etc/mk.conf "$ci/distinfo" "$ci/SHA256" "$logs/"
# bmake expands an expression supplied to -V, including nested pkgsrc variables.
value() { make -V "\${$1}"; }
wrksrc=$(value WRKSRC)
collect() {
    rc=$?
    trap - EXIT
    set +e
    df -h > "$logs/disk.txt"
    pkg_info -a -I > "$logs/dependency-inventory.txt"
    if test -d "$wrksrc"; then
        (cd "$wrksrc" && find . -type f \( -name '*.rej' -o -name config.log \) \
            -exec pax -rw -pe '{}' "$logs" \;)
    fi
    exit "$rc"
}
trap collect EXIT
{
    for var in PKGNAME PKGPATH PREFIX GNU_CONFIGURE_PREFIX X11_TYPE X11BASE \
        MOTIF_TYPE MOTIFBASE PKG_OPTIONS USE_BUILTIN.iconv CONFIGURE_ARGS \
        DISTFILES WRKSRC SPECIAL_PERMS DEPENDS TOOL_DEPENDS BUILD_DEPENDS; do
        printf '%s=%s\n' "$var" "$(value "$var")"
    done
    make show-options
    printf 'pkgsrc trunk: %s\nCDE commit: %s\nCDE source tree: %s\n' "$revision" "$sha" "$tree"
} | tee "$logs/recipe.txt"
phase() {
    label=$1; shift
    start=$(date +%s)
    status=0
    "$@" 2>&1 | tee "$logs/$label.log" || status=$?
    printf '%s\t%s\t%s\n' "$label" "$(($(date +%s) - start))" "$status" >> "$logs/timings.tsv"
    return "$status"
}

phase checksum make checksum
# Check the recipe's extract hooks and patches before spending hours building
# dependencies. Its cookies live in a separate WRKOBJDIR from the real build.
# A future patch hook may need a non-base tool; the full build can supply it.
probe="$ci/patch-check"
if phase patch-check make WRKOBJDIR="$probe" SKIP_DEPENDS=yes patch; then
    rm -r "$probe"
elif test -d "$probe" && test -n "$(find "$probe" -type f -name '*.rej' -print | head -1)"; then
    (cd "$probe" && find . -type f -name '*.rej' -exec pax -rw -pe '{}' "$logs" \;)
    echo "The native patch phase produced rejects; see patch-check.log." >&2
    exit 1
else
    echo "Patch probe needs the normal dependency environment; continuing with make depends."
fi

# The official live image has no swap. Permit larger native compiler links.
dd if=/dev/zero of="$ci/swap" bs=1m count=4096
chmod 600 "$ci/swap"
swapctl -a "$ci/swap"
phase dependencies make depends
phase motif-build sh "$ci/report-netbsd-motif.sh" build "$logs"
phase extract make extract
# pkgsrc's post-extract installs the files its own substitutions and install hooks use.
cmp files/startcde.sh "$wrksrc/pkgsrc/startcde"
phase patch make patch
phase configure make configure
phase build make build
phase stage make stage-install
phase package make package
pkg=$(value PKGNAME)
file=$(value PKGFILE)
test -s "$file"
test "$(pkg_info -Q CDE_COMMIT "$file")" = "$sha"
test "$(pkg_info -Q PKGSRC_REVISION "$file")" = "$revision"
if pkg_info -qe "$pkg"; then echo "CDE already installed" >&2; exit 1; fi
phase install pkg_add "$file"
test "$(pkg_info -e "$pkg")" = "$pkg"
test "$(pkg_info -Q PKGPATH "$pkg")" = wm/cde
test "$(pkg_info -Q CDE_SOURCE_TREE "$pkg")" = "$tree"
test "$(pkg_info -Q CDE_ARCHIVE_SHA256 "$pkg")" = "$archive_sha"
pkg_info -B "$pkg" > "$logs/package-build-info.txt"
pkg_info -qL "$pkg" > "$logs/installed-files.txt"
phase integrity pkg_admin check "$pkg"
prefix=$(value GNU_CONFIGURE_PREFIX)
for name in dtterm dtwm dtksh; do
    bin="$prefix/bin/$name"
    grep -Fx "$bin" "$logs/installed-files.txt"
    test -x "$bin"
    stat -f '%Sp %Su:%Sg %N' "$bin"
    ldd "$bin" > "$logs/$name-ldd.txt"
    if grep -Ei 'not found|cannot find' "$logs/$name-ldd.txt"; then exit 1; fi
done
phase motif-install sh "$ci/report-netbsd-motif.sh" install "$logs" "$prefix/bin/dtwm"
phase smoke "$prefix/bin/dtksh" -c 'typeset -i n=6; (( n *= 7 )); print -r -- "$n"; (( n == 42 ))'
grep -Fx 42 "$logs/smoke.log"
phase deinstall pkg_delete "$pkg"
if pkg_info -qe "$pkg" || test -e "$prefix/bin/dtwm"; then exit 1; fi
cp "$file" "$ci/packages/"
cksum -a SHA256 "$file" > "$logs/package.sha256"
stat -f '%z %N' "$file" > "$logs/package-size.txt"
