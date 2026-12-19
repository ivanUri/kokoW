# Production completion checklist

File này chỉ giữ các hạng mục production chưa hoàn tất. Các hạng mục đã có
implementation và evidence được xóa khỏi checklist; lịch sử xác minh nằm ở
`docs/PROGRESS.md`, `docs/FEATURE_MATRIX.json` và các ADR tương ứng.

## P0 — deployment và identity

- [ ] Xác minh DNS, public TLS, UDP 443 và certificate renewal trên target thật.
- [ ] Chạy native test trên Windows, Linux và macOS; cross-build không được
  tính là runtime verification.
- [ ] Bổ sung identity provider/login flow nếu product yêu cầu; không lưu
  plaintext password.
- [ ] Diễn tập production backup/restore, secret rotation và rollback trên
  target thật.
- [ ] Áp dụng idempotency và quota cho các mutation khác của product ngoài
  API mẫu.
- [ ] Hoàn tất production secret rotation drill và redaction audit.

## P1 — observability và performance

- [ ] Đặt performance budget/SLA theo workload thực tế.
- [ ] Có load-test gate với payload size, timeout và rejection cases.
- [ ] Hoàn thiện E2E suite cho API, auth, database, restart, graceful shutdown
  và browser flow nếu application có frontend.
- [ ] Chạy dependency audit và coverage-guided fuzz campaign phù hợp trong CI.

## P2 — product-facing extensions

- [ ] Compression, upload persistence và bounded upload workflow nếu product
  cần.
- [ ] WebSocket heartbeat, reconnect, authentication và application event
  lifecycle.
- [ ] Pagination, filtering, sorting và API version/deprecation policy.
- [ ] Audit log, data retention và privacy/deletion policy.

## Release gate còn lại

- [ ] P0 không còn mục chưa có owner hoặc acceptance test.
- [ ] `node scripts/architecture.ts` PASS với 0 lỗi trên working tree đầy đủ.
- [ ] Dependency audit và production security gate PASS.
- [ ] Load/performance gate PASS theo SLA đã công bố.
- [ ] E2E auth/database/restart/shutdown PASS trên target deployment.
- [ ] Diễn tập rollback trong staging với hai release thực tế.

## Quy tắc cập nhật

Chỉ xóa một dòng sau khi có implementation, command, toolchain, platform và
kết quả thực tế được ghi trong `docs/PROGRESS.md`. Không suy luận native pass
từ cross-build hoặc chỉ từ source/configuration.
