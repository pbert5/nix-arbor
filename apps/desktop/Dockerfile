FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl && \
    curl -fsSL https://xpra.org/gpg.asc -o /etc/apt/keyrings/xpra.asc && \
    echo '4df3209ea4b759f0b5838b60baedb6893ec62df7abad9046462176a6e6a7ed7d  /etc/apt/keyrings/xpra.asc' | sha256sum -c - && \
    echo 'deb [signed-by=/etc/apt/keyrings/xpra.asc] https://xpra.org/ trixie main' >/etc/apt/sources.list.d/xpra.list && \
    apt-get update && apt-get install -y --no-install-recommends \
    xpra-server=7.0-r0-1 xpra-x11 xpra-codecs xpra-codecs-extras xpra-audio-server \
    python3-gi-cairo python3-xdg gir1.2-gtk-3.0 gir1.2-rsvg-2.0 xauth x11-xserver-utils \
    tigervnc-standalone-server dbus-x11 xfce4 xfce4-terminal mousepad xterm \
    fonts-dejavu-core firefox-esr pulseaudio && rm -rf /var/lib/apt/lists/* && \
    useradd --create-home --uid 1000 --shell /bin/bash desktop
RUN apt-get update && apt-get install -y --no-install-recommends openssh-client && rm -rf /var/lib/apt/lists/*
COPY html5/ /usr/share/xpra/www/
COPY start /usr/local/bin/
ENV HOME=/home/desktop XDG_RUNTIME_DIR=/tmp/runtime
USER desktop
ENTRYPOINT ["/usr/local/bin/start"]
