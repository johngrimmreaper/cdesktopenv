#!/bin/sh
# Run from wm/cde after pkgsrc has installed the selected Motif provider.
set -eu
phase=$1 logs=$2
type=$(make -V '${MOTIF_TYPE}')
base=$(make -V '${BUILDLINK_PREFIX.motif}')
if test -z "$base"; then base=$(make -V '${MOTIFBASE}'); fi
if test -z "$base"; then
    provider=$(make -V '${BUILDLINK_PKGSRCDIR.motif}')
    test -n "$provider"
    name=$(make -C "$provider" -V '${PKGNAME}')
    header=$(pkg_info -qL "$name" | awk '/\/include\/Xm\/Xm[.]h$/ {print}')
    test -f "$header"
    base=${header%/include/Xm/Xm.h}
fi
x11=$(make -V '${X11BASE}')
header=$(realpath "$base/include/Xm/Xm.h")
case "$phase" in
    build) label=Build; library=$(realpath "$base/lib/libXm.so") ;;
    install)
        label=Installed
        ldd "$3" > "$logs/dtwm-ldd.txt"
        resolved=$(awk '$(NF-1)=="=>" && $NF ~ /\/libXm[.]so([.][0-9]+)*$/ {print $NF}' "$logs/dtwm-ldd.txt")
        test -n "$resolved"
        library=$(realpath "$resolved")
        ;;
    *) exit 2 ;;
esac
test -f "$header" && test -f "$library"
if pkg=$(pkg_info -Fe "$library" 2>/dev/null); then
    header_pkg=$(pkg_info -Fe "$header")
    test "$header_pkg" = "$pkg"
    origin=$(pkg_info -Q PKGPATH "$pkg")
    test -n "$origin"
    pkg_version=${pkg##*-}
    revision=0
    case "$pkg_version" in *nb[0-9]*) revision=${pkg_version##*nb} ;; esac
else
    # mk/motif.buildlink3.mk can also select a system installation.
    test "$type" != motif
    pkg='system Motif'
    header_pkg=$pkg
    origin='not applicable'
    pkg_version='not applicable'
    revision='not applicable'
fi
stem=$logs/motif-$phase
cc -E -dM -x c -I"$base/include" -I"$x11/include" -include "$header" /dev/null |
    awk '$2 ~ /^Xm(VERSION|REVISION|UPDATE_LEVEL|VERSION_STRING)$/' > "$stem.macros"
version=$(awk '
    $2=="XmVERSION" {a=$3} $2=="XmREVISION" {b=$3} $2=="XmUPDATE_LEVEL" {c=$3}
    END {if(a=="" || b=="" || c=="") exit 1; print a "." b "." c}' "$stem.macros")
printf '%s\n' "$pkg" "$header_pkg" "$origin" "$library" "$version" > "$stem.identity"
{
    printf '%s\t%s\n' 'Motif implementation' "$type" 'Motif package' "$pkg" \
        'Package version' "$pkg_version" 'Package revision (nb)' "$revision" \
        'Epoch' 'not applicable' 'Package origin' "$origin" 'Motif version' "$version" \
        'Header' "$header" 'Header package' "$header_pkg" 'Library' "$library"
    if test "$phase" = install; then
        matches=no
        if cmp -s "$logs/motif-build.identity" "$stem.identity"; then matches=yes; fi
        printf '%s\t%s\n' 'dtwm libXm' "$resolved" 'Matches build' "$matches"
    fi
    awk '{key=$2; sub(/^#define [^ ]+ /,""); printf "%s\t%s\n",key,$0}' "$stem.macros"
} > "$stem.txt"
{
    printf '### Motif: %s\n\n| Field | Value |\n|---|---|\n' "$label"
    awk -F '\t' '{printf "| %s | %s |\n",$1,$2}' "$stem.txt"
    printf '\n'
} > "$stem.md"
cat "$stem.txt"
if test "$phase" = install; then test "$matches" = yes; fi
