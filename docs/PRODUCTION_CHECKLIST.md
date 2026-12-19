# Checklist hoàn thiện backend production

Checklist này phân biệt rõ phần framework KokoW phải hoàn thiện với phần mà
từng ứng dụng backend phải tự quyết định. Một mục chỉ được đánh dấu `[x]`
khi có implementation và evidence kiểm thử tương ứng.

## 0. Baseline hiện tại

- [x] Architecture boundary và module ownership.
- [x] Application builder, immutable runtime và typed DI.
- [x] Routing, route groups và middleware chain.
- [x] HTTP/1 parser, keep-alive, chunked body và streaming response.
- [x] Deadline, cancellation, bounded worker pool và backpressure.
- [x] Koko IDL typed route, versioned HTTP mapping và field validation.
- [x] OpenAPI 3.1 và TypeScript client generation có drift check.
- [x] Swagger UI tùy chọn cho dev/staging; example mặc định không expose
  `/docs` hoặc `/openapi.json` trong production.
- [x] Optional WebSocket post-upgrade protocol adapter.
- [x] Unit, conformance, security-boundary, bounded-fuzz và benchmark baseline.

Evidence: `zig build test`, `zig build -Dwith-idl=true idl-check`,
`zig build -Dwith-websocket=true websocket-check`,
`node scripts/architecture.ts`, and the `serveWithShutdown` runtime regression
test.

## 1. P0 - Blocker trước khi public deploy

### Transport và shutdown

- [x] TLS/HTTPS qua Caddy, HTTP/1.1, HTTP/2 và HTTP/3 qua edge; gate cục bộ
  xác minh CA và phiên bản HTTP thực tế. Native TLS/QUIC không thuộc scope này.
- [ ] Xác minh DNS, TLS public, UDP 443 và renew certificate trên target thật.
- [x] `ShutdownController` ngừng accept connection mới, đánh thức listener và
  drain request/task đã nhận trước khi `serveWithShutdown` trả về.
- [x] OS signal bridge (SIGTERM/SIGINT, Windows console Ctrl-C/Break); service
  stop callback do host cung cấp.
- [x] Configured drain deadline hủy queued/socket I/O và cooperative token.
- [x] Unit systemd mẫu đặt hard deadline; cần diễn tập với supervisor đích.
- [x] Native HTTP upgrade path cho WebSocket; kiểm tra `Upgrade`, `Connection`,
  origin, subprotocol và authentication trước khi chuyển protocol.
- [ ] Cross-platform native tests trên Windows, Linux và macOS; cross-build
  không được xem là runtime verification.

Acceptance: server có thể chạy HTTPS, shutdown không làm mất request đã nhận,
và test timeout/close được ghi nhận trên các target hỗ trợ.

### Identity và application security

- [x] Generic authentication/authorization gate fail-closed: missing/invalid
  credentials return 401, denied policy returns 403, and handlers receive only
  an authorized principal.
- [x] Concrete authentication adapter: bearer/session/API key theo policy ứng
  dụng.
- [x] API mẫu nhận bearer ngẫu nhiên có hạn qua secret file, cô lập CRUD theo owner.
- [ ] Identity provider/dòng đăng nhập cho người dùng cuối nếu product cần; không tự lưu plaintext password.
- [x] Session/cookie policy, CSRF protection cho browser flows và secure cookie
  defaults.
- [x] Framework limits cho body, headers, connections, workers, queue và
  request/write timeout.
- [x] URI, upload và per-user quota limits: target/body/multipart limits are
  bounded by the framework and the PostgreSQL example enforces per-owner write
  quota (`src/http/request.zig`, `src/http/multipart.zig`,
  `examples/koko-api/src/security/write_policy.zig`).
- [x] Bounded rate-limit gate theo application key (IP/user/route) với
  response `429` và `Retry-After` ổn định; distributed coordination và
  telemetry production vẫn do application cung cấp.

Acceptance: có threat-model test cases cho unauthenticated, unauthorized,
expired credential, replay, oversized input và abuse burst.

### Data và reliability

- [x] Storage interface có bounded connection pool, transaction, acquire
  timeout/cancellation và migration contract; query timeout/retry policy vẫn do
  concrete driver/application cung cấp.
- [x] PostgreSQL `libpq` adapter thực tế, migration/versioning và curl API
  example đã có; live credentialed smoke local đã chạy pass.
- [x] Disposable PostgreSQL backup/restore gate và release migration.
- [ ] Actual production backup/restore, rotation và rollback drill.
- [x] POST của API mẫu chống tạo trùng trong 24 giờ trên PostgreSQL, kể cả qua nhiều process.
- [ ] Áp dụng chính sách idempotency và quota thực tế cho các mutation khác của product.
- [x] Error taxonomy không làm lộ stack trace, SQL, secret hoặc internal path in
  the API example (`examples/koko-api/src/http/errors.zig`); hostile/error
  response coverage is exercised by `sdk-smoke.ts` and HTTP integration tests.
- [x] Framework configuration có startup validation và safe defaults cho các
  limit/timeout hiện được hỗ trợ.
- [x] Process-only config và bounded mounted-file secret loader; không nhận
  secret qua argv trong production example.
- [ ] Production secret rotation drill và redaction audit.

Acceptance: một ứng dụng mẫu chạy với database thật, restart không mất dữ liệu,
và lỗi dependency được phân loại deterministic.

## 2. P1 - Production operability

### Observability

- [x] Framework request event hook có request ID, method, normalized path,
  status và duration; query/body không đi vào record. Application sink vẫn
  phải cung cấp structured-log redaction/export policy.
- [x] Process-local atomic metrics cho request count, status class, tổng latency,
  accepted/active connections, queue, rejection và timeout đã có; exporter
  production và alert policy vẫn cần nối tiếp.
- [x] W3C `traceparent` được validate, propagate vào `Context` và đưa vào
  request event record; span creation/exporter downstream vẫn do application.
- [x] Health/readiness lifecycle state `starting/ready/draining/stopped/failed`
  và safe liveness/readiness response helper đã có; route registration vẫn do
  application/deployment wiring.
- [x] Alert thresholds và runbook cho saturation, error spike, latency và
  dependency failure (`docs/DEPLOYMENT.md`, Alert thresholds and response).

Acceptance: operator có thể phát hiện request latency/error/queue saturation
chỉ bằng telemetry, không cần debug log thủ công.

### Performance và compatibility

- [ ] Đặt performance budget/SLA theo workload thực tế.
- [x] Benchmark baseline có concurrency, keep-alive, latency percentile và raw
  host/toolchain context.
- [ ] Load test production gate có payload size, timeout và rejection
  cases.
- [x] So sánh Debug/ReleaseSafe và ghi host/toolchain/raw result trong
  `docs/PROGRESS.md`; current Windows x64 verification is 132/132 in both modes.
- [ ] E2E suite cho API, auth, database, restart, graceful shutdown và browser
  flow nếu có frontend.
- [x] Security-boundary regression và bounded-fuzz suites chạy trong build.
- [ ] Dependency audit và coverage-guided fuzz campaign trong CI phù hợp.

Acceptance: SLA được ghi trong docs và CI/release gate fail khi regression vượt
ngưỡng đã thống nhất.

## 3. P2 - Feature completeness theo sản phẩm

- [x] HTTP/2 và HTTP/3 trên edge Caddy; runtime KokoW vẫn là HTTP/1.1.
- [x] Buffered multipart/form-data và embedded static assets với ETag/HEAD.
- [x] File streaming và single byte range từ regular-file handle.
- [ ] Compression và upload persistence nếu cần.
- [ ] WebSocket heartbeat, reconnect, authentication và application event
  lifecycle.
- [x] Named routes, trailing wildcard routes, automatic `OPTIONS/Allow`,
  validated CORS policy, safe unreserved path normalization, bounded query
  parsing và compiled route ordering đã có; dynamic route registry vẫn là phần
  application/product-specific.
- [ ] Pagination, filtering, sorting và API version/deprecation policy.
- [ ] Audit log, data retention và privacy/deletion policy.
- [x] CLI, package/release versioning và compatibility policy (`docs/CLI.md`,
  `scripts/cli-smoke.ts`, pinned framework/IDL revisions in generated projects).

## 4. Release gate

Trước mỗi production release, tất cả điều kiện sau phải đạt:

- [ ] P0 không còn mục chưa có owner hoặc acceptance test.
- [x] `zig build fmt` PASS.
- [x] `zig build test --summary all` PASS.
- [x] `zig build test -Doptimize=ReleaseSafe --summary all` PASS.
- [x] Contract/codegen drift checks PASS.
- [x] `node scripts/architecture.ts` PASS với 0 lỗi.
- [x] Existing security-boundary tests PASS.
- [ ] Dependency audit và production security gate PASS.
- [x] Benchmark baseline PASS.
- [ ] Load/performance gate PASS theo SLA đã công bố.
- [x] Existing API/example smoke PASS.
- [ ] E2E auth/database/restart/shutdown PASS trên target deployment.
- [x] Diễn tập riêng với hai binary ReleaseSafe, TLS/HTTP/3, phân quyền DB,
  xoay bearer, rollback, graceful SIGTERM và restore vào DB mới.
- [ ] Diễn tập rollback trong môi trường staging với hai release thực tế.
- [x] Runbook, migration plan và backup recovery procedure đã được documented
  and reviewed in `docs/DEPLOYMENT.md`, `examples/koko-api/restore-smoke.ts` và
  the staged rollout smoke.

## 5. Thứ tự triển khai khuyến nghị

1. TLS + graceful shutdown.
2. Authentication/authorization + secrets/configuration.
3. Storage adapter + migration/backup/recovery.
4. Rate limiting + security regression suite.
5. Observability exporters/tracing + health/readiness routes + runbook.
6. Load/E2E/cross-platform gates.
7. Feature-specific additions như HTTP/2, upload và WebSocket application
   lifecycle.

Không đánh dấu toàn bộ backend là production-ready chỉ vì framework gates đã
PASS; các mục security, data, vận hành và deployment vẫn phải có owner cùng
evidence riêng.


## Khi nào mở public một ứng dụng KokoW?

- **Ứng dụng và dữ liệu:** thiết lập identity, quyền theo tài nguyên/tenant,
  quota và chính sách duplicate/idempotency cho mutation. Thử cả truy cập
  bị từ chối; không mở trực tiếp các CRUD của ứng dụng mẫu.
- **Đúng artifact, đúng môi trường:** CI trên SHA định phát hành phải đạt;
  staging dùng cùng binary/schema, chạy e2e auth/CRUD, HTTPS hostname và
  HTTP/3 qua firewall/load balancer thật (nếu công bố hỗ trợ).
- **Khả năng vận hành:** người trực nhận được cảnh báo lỗi/latency/dependency;
  có dashboard, quy trình secret rotation, backup ngoài máy và phục hồi,
  shutdown/rollback dưới supervisor thật. Chốt ngưỡng tải tối thiểu và
  kiểm tra giới hạn trước launch; tối ưu hiệu năng là công việc riêng.

Một bài test loopback hoặc trang Swagger không thay thế các bước này.
