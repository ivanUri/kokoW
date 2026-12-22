# Continuation checkpoint

File này chỉ giữ phần việc còn mở. Bằng chứng của các hạng mục đã hoàn tất
nằm trong `docs/PROGRESS.md`, feature matrix và các ADR tương ứng.

## Việc còn mở

- JWT/OAuth/password identity providers, TLS, distributed rate-limit
  coordination/telemetry remain application/deployment-owned.
- WebSocket reconnect, resubscription và lifecycle sự kiện cần chính sách
  ứng dụng. Poll-driven heartbeat đã có; blocking adapter vẫn yêu cầu transport
  owner có cơ chế đánh thức khi idle.
- Chọn hạn mức tải trên workload và host đích.

The production completion sequence is tracked in
`docs/PRODUCTION_CHECKLIST.md`; public identity, TLS and deployment drills are
remaining application/deployment work rather than hidden core dependencies.
