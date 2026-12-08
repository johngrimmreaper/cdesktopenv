#!/bin/sh
# Run as root in the disposable guest after the local package is installed.
set -eu
cd /usr/ports/x11/cde
prefix=$(make show=PREFIX)
stage=$(make show=WRKINST)
xbin=$(make show=X11BASE)/bin
package=$(make show=FULLPKGNAME)

for name in dtlogin dtsession dtappgather dtterm; do
    test -x "$prefix/bin/$name"
    stat -f '%Sp %Su:%Sg %N' "$stage$prefix/bin/$name" "$prefix/bin/$name"
done
for name in dtappgather dtsession; do
    test "$(stat -f '%u:%Lp' "$prefix/bin/$name")" = 0:4755
done
test ! -u "$prefix/bin/dtterm"
test "$(stat -f '%Lp' "$prefix/bin/dtmail")" = 0
"$prefix/bin/dtksh" -c 'test "$((6 * 7))" = 42'
test -s "$prefix/share/terminfo/d/dtterm"
grep -F "$xbin/sessreg" "$prefix/config/Xstartup" | grep -F -- '-x '
grep -F "$xbin/sessreg" "$prefix/config/Xreset" | grep -F -- '-x '
grep -F "$xbin/X" "$prefix/config/Xservers"
for script in config/Xfailsafe config/Xsetup bin/Xsession; do
    grep -F "$xbin" "$prefix/$script" >/dev/null
done
pkg_delete -I "$package"
test ! -e "$prefix/bin/dtlogin"
echo "CDE package installation, permissions, runtime paths, dtksh, and removal checked."
