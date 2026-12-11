# Standalone smoketest image, independent of the main multi-stage
# Dockerfile. Used to re-verify an already-packaged release binary (e.g.
# extracted from a release tarball into ./dist/git) with no dependency on
# the build pipeline that produced it - proves the exact bytes being shipped
# work, not just an intermediate copy.
#
# Build from the repo root with the binary staged at ./dist/git, passing the
# same pinned base image the main Dockerfile uses (deliberately no default
# here, so the two can't silently drift - the build fails if it's omitted):
#   docker build -f smoketest/Dockerfile \
#     --build-arg ALPINE_IMAGE="$(sed -n 's/^ARG ALPINE_IMAGE=//p' Dockerfile)" \
#     -t gitcloud-git-static-smoketest .
ARG ALPINE_IMAGE
FROM ${ALPINE_IMAGE}

# No `git` package installed: any hidden dynamic dependency or PATH
# fallback to a system git would otherwise mask a real gap.
RUN apk add --no-cache file

COPY scripts/smoketest.sh /usr/local/bin/smoketest.sh
RUN chmod +x /usr/local/bin/smoketest.sh

COPY --chmod=755 dist/git /git-bin/git

ENTRYPOINT ["smoketest.sh"]
CMD ["/git-bin/git"]
