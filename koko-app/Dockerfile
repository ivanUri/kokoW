FROM ubuntu:24.04 AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends libpq5 curl && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/lib/kokowatch \
    && chown -R 65532:65532 /var/lib/kokowatch
WORKDIR /app
COPY zig-out/bin/api /app/api
COPY .env.example /app/.env.example
ENV KOKOW_ENV=production KOKOW_AUTO_MIGRATE=0 KOKOW_STORAGE_PATH=/var/lib/kokowatch
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 CMD ["curl", "--fail", "--silent", "http://127.0.0.1:8080/health"]
USER 65532:65532
ENTRYPOINT ["/app/api"]
