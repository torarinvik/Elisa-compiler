# shellcheck shell=bash
# Sourced. Sets stage0_build_environment to the command prefix that builds and checks Stage0 from
# an empty environment, so that only declared inputs reach Go. The receipt records the choice of Go
# toolchain, the tools and the cgo flags, and later checks compare them with the caller's own, so
# those are passed on, as Stage0's Makefile does.
stage0_build_environment=(env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8
	ELISA_CORE="$ELISA_CORE")
for _stage0_variable in GOTOOLCHAIN GO_EXTLINK_ENABLED CC CXX FC AR LD PKG_CONFIG \
	CGO_CFLAGS CGO_CPPFLAGS CGO_CXXFLAGS CGO_FFLAGS CGO_LDFLAGS; do
	if [[ -n "${!_stage0_variable:-}" ]]; then
		stage0_build_environment+=("$_stage0_variable=${!_stage0_variable}")
	fi
done
unset _stage0_variable
