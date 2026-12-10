# Reproduzierbarer Swift-6-Entwicklungs- & Verifikations-Container für Ollama Companion (iOS)
# Enthält Swift 6.0, SQLite3/FTS5, llvm-cov, SwiftLint (SAST), Gitleaks (Secrets) & Python 3
FROM swift:6.0-noble

ARG SWIFTLINT_VERSION=0.57.1
ARG GITLEAKS_VERSION=8.21.2

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        libsqlite3-dev \
        pkg-config \
        python3 \
        unzip \
    && rm -rf /var/lib/apt/lists/*

# Install SwiftLint static Linux binary (x86_64 / aarch64)
RUN ARCH="$(uname -m)" \
    && if [ "${ARCH}" = "aarch64" ] || [ "${ARCH}" = "arm64" ]; then \
         SL_ASSET="swiftlint_linux_arm64.zip"; \
       else \
         SL_ASSET="swiftlint_linux.zip"; \
       fi \
    && curl -fsSL "https://github.com/realm/SwiftLint/releases/download/${SWIFTLINT_VERSION}/${SL_ASSET}" -o /tmp/swiftlint.zip \
    && unzip -q /tmp/swiftlint.zip -d /usr/local/bin \
    && chmod +x /usr/local/bin/swiftlint \
    && rm -f /tmp/swiftlint.zip

# Install Gitleaks static Linux binary (x86_64 / aarch64)
RUN ARCH="$(uname -m)" \
    && if [ "${ARCH}" = "aarch64" ] || [ "${ARCH}" = "arm64" ]; then \
         GL_ARCH="arm64"; \
       else \
         GL_ARCH="x64"; \
       fi \
    && curl -fsSL "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_${GL_ARCH}.tar.gz" -o /tmp/gitleaks.tar.gz \
    && tar -xzf /tmp/gitleaks.tar.gz -C /usr/local/bin gitleaks \
    && chmod +x /usr/local/bin/gitleaks \
    && rm -f /tmp/gitleaks.tar.gz

RUN mkdir -p /swift-cache && chmod 1777 /swift-cache

WORKDIR /workspace

CMD ["bash", "-lc", "./scripts/verify-inside-container.sh"]
