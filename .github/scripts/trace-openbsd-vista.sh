#!/bin/sh
# Run in an experimental guest, with qdbm installed and the port configured.
set -eu
cd /usr/ports/x11/cde
build=$(make show=WRKBUILD)
logs=/home/cde-ci/diagnostics
phase=$1
failed=0
while read -r dir src obj; do
    cd "$build/$dir"
    if test "$phase" = instrument; then
        # Add only clang's diagnostic flag, and only to this object target.
        printf '\n%s: override CC += -H\n' "$obj" >> Makefile
        continue
    fi
    test "$phase" = probe
    # A failing earlier subdirectory may have prevented this target being reached.
    # Recompile independently after the package attempt, retaining its status.
    trace="$logs/vista-${src%.c}.log"
    status=0
    gmake -j1 -W "$src" V=1 "$obj" > "$trace" 2>&1 || status=$?
    header=$(awk '/^[.]+[[:space:]]+.*\/vista[.]h$/ {print $2; exit}' "$trace")
    if test -n "$header"; then
        printf '%s/%s: %s (object build status %s)\n' "$dir" "$src" "$(realpath "$header")" "$status"
    else
        printf '%s/%s: missing header trace (object build status %s)\n' "$dir" "$src" "$status" >&2
        tail -20 "$trace" >&2
        failed=1
    fi
done <<'TARGETS'
lib/DtSearch/raima alloc.c libraima_la-alloc.lo
lib/DtSearch vstfunct.c libDtSearch_la-vstfunct.lo
programs/dtsr dtsrcreate.c dtsrcreate.o
programs/dtdocbook/dtsr mkdbd.c mkdbd-mkdbd.o
TARGETS
exit "$failed"
