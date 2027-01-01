ARG BASE
FROM ${BASE}
# Selkies relinks its bundled tools at each login. Keep those links off the
# shared home, leaving user-installed launchers and app data in place.
USER root
RUN sed -i 's|^bin="${HOME}/.local/bin"$|bin="/tmp/selkies-tools"|' /usr/local/bin/selkies-proot && \
    grep -qx 'bin="/tmp/selkies-tools"' /usr/local/bin/selkies-proot && \
    sed -Ei 's@\\?\$HOME/\.local/bin/(proot-apps|proot|ncat|jq)@/tmp/selkies-tools/\1@g' /opt/proot-apps/proot-apps && \
    grep -q '/tmp/selkies-tools/jq' /opt/proot-apps/proot-apps
ENV PATH="${PATH}:/tmp/selkies-tools"
USER 1000
