FROM ubuntu:24.04 AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends libpq5 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY zig-out/bin/api /app/api
COPY .env.example /app/.env.example
EXPOSE 8080
USER 65532:65532
ENTRYPOINT ["/app/api"]
