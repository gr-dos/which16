#!/bin/sh
#
# Test which on GR-DOS itself (MS-DOS 4.00's kernel and COMMAND.COM),
# booted from its release's 1.44 MB floppy in headless QEMU.
#
# Unlike DOSBox-X, which emulates DOS, this is a real DOS kernel on an
# emulated PC, and it does not accept what DOSBox-X lets through: a
# path with two backslashes together, as in "A:\\FOO.COM", is not
# found.  which once built that for every directory that is a root, so
# on real DOS it found nothing in a current directory or PATH entry
# that was one, and tests/run.sh could not show it.  These are the
# lookup cases again, from a root and from a subdirectory.
#
# A: is a copy of the GR-DOS floppy, with which, the fixtures, the
# batch files and the results.  AUTOEXEC.BAT runs the steps, then
# OFF.COM ends QEMU through its isa-debug-exit port.  As in
# tests/run.sh, step N records which's exit status in RN.TXT and its
# standard output in ON.TXT.
#
# The GR-DOS release is downloaded once into build/grdos and checked
# against the SHA-256 below.
#
# Usage: tests/grdos.sh [path/to/which.exe]
# Environment: QEMU (default qemu-system-i386), KEEP=1 to keep the work
#              directory.

set -u

GRDOS_VERSION=0.06
GRDOS_IMAGE=gr-dos-$GRDOS_VERSION-1440k.img
GRDOS_SHA256=b584530434fedbbdf006ef621b24fc244923fa06966999f4f4786ae35cf1ce79
GRDOS_URL=https://github.com/gr-dos/gr-dos/releases/download/v$GRDOS_VERSION/$GRDOS_IMAGE

top=$(cd "$(dirname "$0")/.." && pwd)
exe=${1:-$top/which.exe}
QEMU=${QEMU:-qemu-system-i386}

for t in "$QEMU" curl sha256sum mcopy mmd; do
    command -v "$t" >/dev/null || { echo "$t not found" >&2; exit 2; }
done
[ -f "$exe" ] || { echo "$exe not found" >&2; exit 2; }

cache=$top/build/grdos
mkdir -p "$cache"
if ! { [ -f "$cache/$GRDOS_IMAGE" ] &&
         echo "$GRDOS_SHA256  $cache/$GRDOS_IMAGE" | sha256sum -c --status; }; then
    curl -fsSL -o "$cache/$GRDOS_IMAGE.tmp" "$GRDOS_URL" || exit 2
    echo "$GRDOS_SHA256  $cache/$GRDOS_IMAGE.tmp" | sha256sum -c --quiet || exit 2
    mv "$cache/$GRDOS_IMAGE.tmp" "$cache/$GRDOS_IMAGE"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/grdoswhich.XXXXXX")
pass=0
fail=0
LC_ALL=C
export LC_ALL

# ------------------------------------------------------------------
# fixtures
#
#   a:\       GR-DOS, which.exe (or .com) local.bat qux.exe
#             pre.com pre.exe pre.bat
#   a:\bin1   foo.com foo.exe bar.bat qux.com both.com
#   a:\work   here.exe both.exe

cd "$work" || exit 2
ext=$(echo "${exe##*.}" | tr A-Z a-z)
cp "$cache/$GRDOS_IMAGE" a.img
chmod u+w a.img
echo x > x

cat > rc.bat <<'EOS'
@echo off
if errorlevel 2 goto rc2
if errorlevel 1 goto rc1
echo rc0 >a:\r%1.txt
goto end
:rc1
echo rc1 >a:\r%1.txt
goto end
:rc2
echo rc2 >a:\r%1.txt
:end
EOS

cat > steps.bat <<'EOS'
@echo off
set PATH=A:\BIN1
rem --- in the current directory only, a root
which local >o1.txt
call rc 1
rem --- the current directory before PATH: its .EXE, not PATH's .COM
which qux >o2.txt
call rc 2
which -a qux >o3.txt
call rc 3
rem --- .COM before .EXE before .BAT in one directory
which pre >o4.txt
call rc 4
which -a pre >o5.txt
call rc 5
rem --- not in the current directory: PATH
which foo >o6.txt
call rc 6
which bar >o7.txt
call rc 7
which -a foo >o8.txt
call rc 8
rem --- explicit extension
which pre.exe >o9.txt
call rc 9
which local.com >o10.txt
call rc 10
which FOO.EXE >o11.txt
call rc 11
rem --- explicit directory or drive
which \local >o12.txt
call rc 12
which a:\local >o13.txt
call rc 13
which a:local >o14.txt
call rc 14
which .\foo >o15.txt
call rc 15
which bin1\foo >o16.txt
call rc 16
rem --- missing
which nope >o17.txt
call rc 17
which -s local >o18.txt
call rc 18
rem --- no PATH: the current directory only
set PATH=
which local >o19.txt
call rc 19
which foo >o20.txt
call rc 20
rem --- from a subdirectory, with a root in PATH
set PATH=A:\BIN1;A:\
cd work
\which here >\o21.txt
call \rc 21
\which both >\o22.txt
call \rc 22
\which -a both >\o23.txt
call \rc 23
\which local >\o24.txt
call \rc 24
\which -a pre >\o25.txt
call \rc 25
\which foo >\o26.txt
call \rc 26
\which ..\local >\o27.txt
call \rc 27
set PATH=
\which here >\o28.txt
call \rc 28
\which local >\o29.txt
call \rc 29
cd \
EOS

printf '@echo off\r\ncall steps.bat\r\noff\r\n' > autoexec.bat
# mov al,0; out 0f4h,al: QEMU exits with status 1; int 20h if not
printf '\260\000\346\364\315\040' > off.com
sed -i 's/$/\r/' rc.bat steps.bat

mmd -i a.img ::BIN1 ::WORK
mcopy -o -i a.img "$exe" "::WHICH.$ext"
mcopy -o -i a.img rc.bat steps.bat autoexec.bat off.com ::
for f in LOCAL.BAT QUX.EXE PRE.COM PRE.EXE PRE.BAT BIN1/FOO.COM \
         BIN1/FOO.EXE BIN1/BAR.BAT BIN1/QUX.COM BIN1/BOTH.COM \
         WORK/HERE.EXE WORK/BOTH.EXE; do
    mcopy -i a.img x "::$f"
done

timeout 180 "$QEMU" -display none -no-reboot -m 4 \
    -device isa-debug-exit,iobase=0xf4,iosize=0x01 \
    -drive "file=a.img,if=floppy,index=0,format=raw" \
    -boot a >qemu.log 2>&1
status=$?
mcopy -n -i a.img '::R*.TXT' '::O*.TXT' . 2>/dev/null

# ------------------------------------------------------------------
# checks

ok()     { pass=$((pass + 1)); }
not_ok() { echo "FAIL: $*"; fail=$((fail + 1)); }

# 1 is OFF.COM's exit; anything else is a hang (124) or a crash
if [ "$status" -eq 1 ]; then
    ok
else
    not_ok "QEMU exit status $status, expected 1 (OFF.COM)"
fi

# rc STEP EXPECTED-STATUS
rc() {
    got=$(tr -d ' \r' < "R$1.TXT" 2>/dev/null | sed 's/^rc//')
    if [ "$got" = "$2" ]; then
        ok
    else
        not_ok "step $1: exit status ${got:-missing}, expected $2"
    fi
}

# expect STEP < expected-lines; compares ON.TXT with CRs removed
expect() {
    tr -d '\r' < "O$1.TXT" 2>/dev/null > got.txt
    cat > want.txt
    if [ -f "O$1.TXT" ] && cmp -s got.txt want.txt; then
        ok
    else
        not_ok "step $1: output differs"
        diff want.txt got.txt | sed 's/^/    /'
    fi
}

# in the current directory only
rc 1 0
expect 1 <<'EOS'
a:\local.bat
EOS

# the current directory before PATH
rc 2 0
expect 2 <<'EOS'
a:\qux.exe
EOS
rc 3 0
expect 3 <<'EOS'
a:\qux.exe
a:\bin1\qux.com
EOS

# .COM, .EXE, .BAT
rc 4 0
expect 4 <<'EOS'
a:\pre.com
EOS
rc 5 0
expect 5 <<'EOS'
a:\pre.com
a:\pre.exe
a:\pre.bat
EOS

# PATH
rc 6 0
expect 6 <<'EOS'
a:\bin1\foo.com
EOS
rc 7 0
expect 7 <<'EOS'
a:\bin1\bar.bat
EOS
rc 8 0
expect 8 <<'EOS'
a:\bin1\foo.com
a:\bin1\foo.exe
EOS

# explicit extension
rc 9 0
expect 9 <<'EOS'
a:\pre.exe
EOS
rc 10 1
expect 10 < /dev/null
rc 11 0
expect 11 <<'EOS'
a:\bin1\foo.exe
EOS

# explicit directory or drive
rc 12 0
expect 12 <<'EOS'
a:\local.bat
EOS
rc 13 0
expect 13 <<'EOS'
a:\local.bat
EOS
rc 14 0
expect 14 <<'EOS'
a:\local.bat
EOS
rc 15 1
expect 15 < /dev/null
rc 16 0
expect 16 <<'EOS'
a:\bin1\foo.com
EOS

# missing
rc 17 1
expect 17 < /dev/null
rc 18 0
expect 18 < /dev/null

# no PATH
rc 19 0
expect 19 <<'EOS'
a:\local.bat
EOS
rc 20 1
expect 20 < /dev/null

# from a subdirectory, with a root in PATH
rc 21 0
expect 21 <<'EOS'
a:\work\here.exe
EOS
rc 22 0
expect 22 <<'EOS'
a:\work\both.exe
EOS
rc 23 0
expect 23 <<'EOS'
a:\work\both.exe
a:\bin1\both.com
EOS
rc 24 0
expect 24 <<'EOS'
a:\local.bat
EOS
rc 25 0
expect 25 <<'EOS'
a:\pre.com
a:\pre.exe
a:\pre.bat
EOS
rc 26 0
expect 26 <<'EOS'
a:\bin1\foo.com
EOS
rc 27 0
expect 27 <<'EOS'
a:\local.bat
EOS
rc 28 0
expect 28 <<'EOS'
a:\work\here.exe
EOS
rc 29 1
expect 29 < /dev/null

# ------------------------------------------------------------------

echo "$pass passed, $fail failed"
if [ "$fail" -ne 0 ] || [ "${KEEP:-0}" = 1 ]; then
    echo "work directory: $work"
else
    rm -rf "$work"
fi
[ "$fail" -eq 0 ]
