#!/bin/sh
set -eu

PROGRAM="$(basename "$0")"
ZIG_EXE=zig

case "${PROGRAM}" in
ar | *-ar)
	case "${ZIG_TARGET:-}" in
	*-macos* | *-maccatalyst* | *-darwin* | *-ios* | *-tvos* | *-watchos*)
		exec ${ZIG_EXE} ar --format=darwin "$@" ;;
	esac
	exec ${ZIG_EXE} ar "$@" ;;
dlltool | *-dlltool) exec ${ZIG_EXE} dlltool "$@" ;;
lib | *-lib)         exec ${ZIG_EXE} lib "$@" ;;
ranlib | *-ranlib)
	# libtool on OpenBSD passes -t to touch the symbol-map timestamp, which
	# zig's ranlib does not support. Drop it and keep every other argument.
	n=$#
	while [ "$n" -gt 0 ]; do
		arg=$1
		shift
		[ "${arg}" = "-t" ] || set -- "$@" "${arg}"
		n=$((n - 1))
	done
	exec ${ZIG_EXE} ranlib "$@"
	;;
objcopy | *-objcopy) exec ${ZIG_EXE} objcopy "$@" ;;
objdump | *-objdump) exec ${ZIG_EXE} objdump "$@" ;;
rc | windres | *-rc | *-windres) exec ${ZIG_EXE} rc "$@" ;;
strip | *-strip)
	tmpfile="$1$(mktemp -d --dry-run .strip.XXXX)"
	${ZIG_EXE} objcopy -S "$1" "${tmpfile}" || true
	if [ $? -eq 0 ] && [ -s "${tmpfile}" ] && [ "$(file -b --mime-type "${tmpfile}")" = "application/x-executable" ]; then
		exec mv "${tmpfile}" "$1"
	else
		echo "WARNING: unable to strip $1"
		rm "${tmpfile}" || true
	fi
	;;
*cc | *c++ | *g++ | *clang | *clang++)
	if ! test "${ZIG_TARGET+1}"; then
		case "${PROGRAM}" in
		cc | c++ | gcc | g++ | clang | clang++) ;;  # leave unset as zig detects native target + libc
		*-cc)      ZIG_TARGET="${PROGRAM%-cc}" ;;
		*-gcc)     ZIG_TARGET="${PROGRAM%-gcc}" ;;
		*-c++)     ZIG_TARGET="${PROGRAM%-c++}" ;;
		*-g++)     ZIG_TARGET="${PROGRAM%-g++}" ;;
		*-clang)   ZIG_TARGET="${PROGRAM%-clang}" ;;
		*-clang++) ZIG_TARGET="${PROGRAM%-clang++}" ;;
		esac
	fi

	## Zig doesn't properly handle these flags so we have to rewrite/ignore.
	## None of these affect the actual compilation target.
	## https://github.com/ziglang/zig/issues/9948
	for argv in "$@"; do
		case "${argv}" in
		-Wp,-MD,*) set -- "$@" "-MD" "-MF" "$(echo "${argv}" | sed 's/^-Wp,-MD,//')" ;;
		-Wl,--warn-common | -Wl,--verbose | -Wl,-Map,* | -Wl,-sectcreate,* | -Wl,-syslibroot,*) ;;
		--target=*) ;;
		*) set -- "$@" "${argv}" ;;
		esac
		shift
	done

	# Determine zig subcommand; c++ for anything that's a C++ compiler, cc otherwise
	case "${PROGRAM}" in
	*c++ | *g++ | *clang++) ZIG_CMD=c++ ;;
	*)                      ZIG_CMD=cc  ;;
	esac

# Zig 0.18 dev renamed some triples. Rename only when this zig knows the new
# names, checked once per zig version.
if [ -n "${ZIG_TARGET:-}" ]; then
zig_triples="${TMPDIR:-/tmp}/zig-as-llvm-triples-$(${ZIG_EXE} version)"
if [ ! -s "${zig_triples}" ]; then
if ${ZIG_EXE} targets | grep -q '"aarch64be"'; then echo new; else echo old; fi >"${zig_triples}.$$"
mv -f "${zig_triples}.$$" "${zig_triples}"
fi
if [ "$(cat "${zig_triples}")" = new ]; then
ZIG_TARGET=$(printf '%s\n' "${ZIG_TARGET}" | sed -E \
-e 's/^aarch64_be-/aarch64be-/' \
-e 's/-(linux)-(gnu|musl)eabihf/-\1-\2/' \
-e 's/-(linux)-(gnu|musl)eabi/-\1-\2sf/' \
-e 's/-(linux)-(gnu|musl)abi64/-\1-\2/' \
-e 's/-(linux)-(gnu|musl)abin32/-\1-\2n32/' \
-e 's/-(netbsd|openbsd|freebsd)-eabihf$/-\1-none/' \
-e 's/-(netbsd|openbsd|freebsd)-eabi$/-\1-sf/')
fi
fi
	# i386 NetBSD LLVM keeps only 4-byte stack alignment there but NetBSD's libc stores SSE to the stack.
	case "${ZIG_TARGET:-}" in x86-netbsd*) set -- "$@" -mstackrealign -mstack-alignment=16 ;; esac

	if [ -n "${ZIG_TARGET:-}" ]; then
		set -- "${ZIG_CMD}" --target="${ZIG_TARGET}" "$@"
	else
		set -- "${ZIG_CMD}" "$@"
	fi

	exec ${ZIG_EXE} "${@}"
	;;
*)
	if test -h "$0"; then
		exec "$(dirname "$0")/$(readlink "$0")" "$@"
	fi
	echo "ERROR: '${PROGRAM}' is not supported by this zig wrapper" >&2
	exit 1
	;;
esac
