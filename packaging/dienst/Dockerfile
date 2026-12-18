# syntax=docker/dockerfile:1
#
# Relaybox-Dienst (rb-dienst) als Container – docs/dienst.md › „Einrichten mit Docker“.
#
# Bauen (aus dem Wurzelordner des Repos):
#   docker build -f packaging/dienst/Dockerfile -t relaybox-dienst .
# Mit KI-CLIs (nach den Installationswegen der Hersteller; ohne Angabe kommt keine ins Bild):
#   docker build -f packaging/dienst/Dockerfile --build-arg MIT_CLAUDE=1 --build-arg MIT_CODEX=1 -t relaybox-dienst .
#
# Das Bild enthält keine Anmeldung, keinen Schlüssel und keinen Pool. Angemeldet wird einmal im laufenden Container
# (rb-dienst anmelden …); die Anmeldungen liegen dann im Datenbereich /home/relaybox.

# ---------------------------------------------------------------------------------------------------------------------
# Stufe 1: rb-dienst und rb mit fest eingebauter Swift-Laufzeit bauen (wie scripts/install-linux.sh)
FROM swift:6.0-jammy AS bau
WORKDIR /src
COPY Package.swift ./
COPY Sources ./Sources
COPY Tests ./Tests
RUN swift build -c release --static-swift-stdlib --product rb-dienst \
 && swift build -c release --static-swift-stdlib --product rb \
 && install -m 0755 .build/release/rb-dienst /usr/local/bin/rb-dienst \
 && install -m 0755 .build/release/rb /usr/local/bin/rb

# ---------------------------------------------------------------------------------------------------------------------
# Stufe 2: schlankes Ubuntu mit git, gh und – auf Wunsch – den KI-CLIs
FROM ubuntu:22.04

ARG MIT_CLAUDE=0
ARG MIT_CODEX=0
ARG MIT_AGY=0
# Benutzer-Nummer des Dienstes: Der Pool-Ordner auf dem Gastrechner muss für sie beschreibbar sein.
ARG RELAYBOX_UID=1000
ARG RELAYBOX_GID=1000

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# git, Zertifikate, curl – und gh aus der Paketquelle von GitHub (https://github.com/cli/cli/blob/trunk/docs/install_linux.md)
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git gnupg \
 && install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL -o /etc/apt/keyrings/githubcli-archive-keyring.gpg https://cli.github.com/packages/githubcli-archive-keyring.gpg \
 && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends gh \
 && rm -rf /var/lib/apt/lists/*

# Die KI-CLIs liegen außerhalb von /home/relaybox (das ist ein Datenbereich und würde sie verdecken). Sie aktualisieren
# sich im Container nicht selbst – neue Fassungen kommen mit einem neu gebauten Bild.
#
# Claude Code: Paketquelle von Anthropic, Kanal „stable“ (https://code.claude.com/docs/en/setup › Install with Linux
# package managers)
RUN if [ "$MIT_CLAUDE" = "1" ]; then \
      curl -fsSL -o /etc/apt/keyrings/claude-code.asc https://downloads.claude.ai/keys/claude-code.asc \
   && echo "deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main" \
        > /etc/apt/sources.list.d/claude-code.list \
   && apt-get update \
   && apt-get install -y --no-install-recommends claude-code \
   && rm -rf /var/lib/apt/lists/* \
   && claude --version; \
    fi
# Codex: das ganze Paket aus dem neuesten Release von OpenAI (https://github.com/openai/codex › Installing) – `codex`
# allein reicht nicht: Es startet für Befehle `codex-code-mode-host` neben sich (RF-67). Eigene Sandbox: siehe
# RELAYBOX_IM_CONTAINER unten.
RUN if [ "$MIT_CODEX" = "1" ]; then \
      case "$(uname -m)" in \
        x86_64) arch=x86_64 ;; \
        aarch64 | arm64) arch=aarch64 ;; \
        *) echo "Codex gibt es nicht für $(uname -m)" >&2; exit 1 ;; \
      esac \
   && dir="$(mktemp -d)" \
   && curl -fsSL -o "$dir/codex.tar.gz" "https://github.com/openai/codex/releases/latest/download/codex-package-${arch}-unknown-linux-musl.tar.gz" \
   && mkdir -p /opt/codex \
   && tar -xzf "$dir/codex.tar.gz" -C /opt/codex \
   && chmod -R a+rX /opt/codex \
   && ln -sf /opt/codex/bin/codex /usr/local/bin/codex \
   && rm -rf "$dir" \
   && codex --version; \
    fi
# Antigravity (agy): Installationsskript von Google (https://antigravity.google/docs/getting-started › CLI). Es legt
# agy nach ~/.local/bin – hier mit HOME=/opt/agy, damit es nicht im Datenbereich landet.
RUN if [ "$MIT_AGY" = "1" ]; then \
      mkdir -p /opt/agy \
   && curl -fsSL https://antigravity.google/cli/install.sh | HOME=/opt/agy bash \
   && chmod -R a+rX /opt/agy \
   && ln -sf /opt/agy/.local/bin/agy /usr/local/bin/agy \
   && agy --version; \
    fi

COPY --from=bau /usr/local/bin/rb-dienst /usr/local/bin/rb-dienst
COPY --from=bau /usr/local/bin/rb /usr/local/bin/rb

# Eigener Benutzer, nie root. Datenbereiche: /pool (Pool-Ordner, vom Sync-Programm des Gastrechners abgeglichen),
# /daten (Arbeitskopien, Protokolle – nur für den Dienst), /home/relaybox (dienst.conf, Zugangscode, Anmeldungen).
RUN groupadd --gid "$RELAYBOX_GID" relaybox \
 && useradd --uid "$RELAYBOX_UID" --gid "$RELAYBOX_GID" --create-home --shell /bin/bash relaybox \
 && install -d -m 0700 -o relaybox -g relaybox /daten \
 && install -d -m 0755 -o relaybox -g relaybox /pool \
 && install -d -m 0700 -o relaybox -g relaybox /home/relaybox/.config /home/relaybox/.config/relaybox

USER relaybox
WORKDIR /home/relaybox
# Dieser Container ist selbst die Grenze: `codex` bekommt beim Bauen und Prüfen `-s danger-full-access`, weil seine
# eigene Sandbox (bubblewrap) ohne Sonderrechte keinen Namensraum anlegen kann (AIRunner.codexWriteSandbox, RF-67).
ENV RELAYBOX_IM_CONTAINER=1
ENV HOME=/home/relaybox \
    PATH=/home/relaybox/.local/bin:/usr/local/bin:/usr/bin:/bin \
    DISABLE_AUTOUPDATER=1 \
    RELAYBOX_DIENST_IM_CONTAINER=ja
VOLUME ["/pool", "/daten", "/home/relaybox"]
# Die Web-Seite: „rb-dienst einrichten“ trägt im Container LAUSCHT="0.0.0.0:8787", LAUSCHT_UEBERALL="ja" und die
# Adresse ein, unter der die Seite aufgerufen wird (ADRESSE); den Port nur auf der VPN-Adresse veröffentlichen –
# siehe compose.yml)
EXPOSE 8787

ENTRYPOINT ["rb-dienst"]
CMD ["start"]
