# KokoW framework completion checklist

Danh sách này chỉ giữ các hạng mục chưa hoàn thiện. Hạng mục hoàn tất sẽ được
xóa khỏi file theo yêu cầu; bằng chứng được ghi trong `docs/PROGRESS.md` và
architecture ADR tương ứng.

## P0 — framework contract và application runtime

- [ ] JWT/OAuth/password identity provider và password policy; giữ provider
  ngoài core. Bearer/session/API-key policy đã có và được ghi trong evidence.

## P1 — developer experience và vận hành

- [ ] Structured logging exporter.
- [ ] CLI `dev` watch/rebuild/restart ổn định trên Windows, Linux và macOS với diagnostics rõ ràng.
- [ ] Production template hoàn chỉnh: module/controller/service/repository/DTO, database, auth, tests, Docker và contract workflow.

## P2 — product-facing extensions

- [ ] Pagination, filtering, sorting và API version/deprecation policy.
- [ ] Compression, upload persistence và bounded file workflows.
- [ ] WebSocket heartbeat, reconnect, authentication và application event lifecycle.
- [ ] Audit log, retention, privacy/deletion policy và security redaction audit.
- [ ] Repeatable load/performance gate so sánh high-level với low-level cùng workload.
- [ ] Native Linux/macOS verification, dependency audit, coverage/fuzz campaign và E2E deployment suite.
