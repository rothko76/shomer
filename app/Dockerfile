#build
FROM python:3.12.16-slim-trixie@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016 AS builder

WORKDIR /app
COPY --from=ghcr.io/astral-sh/uv:0.13.4 /uv /uvx /bin/
ENV UV_PYTHON_DOWNLOADS=never
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-install-project --no-dev
COPY src ./src
RUN uv sync --locked --no-dev --no-editable

#runtime
FROM python:3.12.16-slim-trixie@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016 AS runtime
WORKDIR /app

# TODO: remove once python:3.12-slim-trixie ships libzstd1 >= 1.5.7+dfsg-1+deb13u1 (CVE-2026-124851),
#       OpenSSL >= 3.5.10-1~deb13u1 (CVE-2026-107494, CVE-2026-124709)
#       and libc6 >= 2.41-12+deb13u6 (CVE-2026-136270)
#       and passwd >= 1:4.17.5-0+deb13u1 (CVE-2026-150246)
RUN apt-get update \
 && apt-get install -y --no-install-recommends --only-upgrade \
      libzstd1 libssl3t64 openssl openssl-provider-legacy \
      libc6 libc-bin \
      login.defs passwd \
 && rm -rf /var/lib/apt/lists/*
COPY --from=builder /app/.venv /app/.venv
RUN groupadd  --gid 10001 shomer \
 && useradd  --uid 10001 --gid shomer --no-create-home --shell /usr/sbin/nologin shomer
USER 10001:10001
ENV PATH="/app/.venv/bin:$PATH"
CMD ["uvicorn", "--factory", "shomer.api:app", "--host", "0.0.0.0", "--port", "8000"]
