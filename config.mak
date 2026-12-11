# Build configuration for upstream git's own Makefile, copied verbatim into
# the source tree as config.mak (git's Makefile `-include`s it after its
# defaults). This file is the single source of truth for how the binary is
# built: the Dockerfile uses it, and package-release.sh embeds it unchanged
# in every release's BUILD.md.
#
# Scope is exactly what GitCloud needs - see AGENTS.md.

# Keep upstream's default optimization level (its default is `-g -O2 -Wall`;
# setting CFLAGS replaces that wholesale, so -O2 must be restated here).
# -static -no-pie for a classic fully-static executable, the same binary type
# shipped since the first release. -no-pie is required on newer Alpine,
# whose gcc turns a bare -static into static-pie (empirically confirmed on
# 3.23; 3.20 did not). LDFLAGS also strips (-s) to shrink the binary. The
# Dockerfile's build stage and the smoketest re-verify the result regardless.
CFLAGS = -O2 -static -no-pie
LDFLAGS = -static -no-pie -s

# No network transports (GitCloud is local-only).
NO_OPENSSL = 1
NO_CURL = 1
NO_EXPAT = 1

# No git-svn, git-send-email, gitk, git-gui.
NO_PERL = 1
NO_PYTHON = 1
NO_TCLTK = 1

# No message translation; musl's iconv is a stub anyway and pulling it in
# risks a dependency we don't need.
NO_GETTEXT = 1
NO_ICONV = 1

# musl's regex lacks REG_STARTEND; without this the build fails outright
# (empirically confirmed, not optional on musl).
NO_REGEX = NeedsStartEnd

# git's optional Rust components need cargo, which isn't installed. Upstream
# states Rust becomes mandatory in git 3.0, at which point this goes away.
NO_RUST = 1

prefix = /dist
