FROM alpine:3.21 AS runtime
RUN apk add --no-cache libpq
WORKDIR /app
COPY zig-out/bin/api /app/api
COPY .env.example /app/.env.example
EXPOSE 8080
USER 65532:65532
ENTRYPOINT ["/app/api"]
