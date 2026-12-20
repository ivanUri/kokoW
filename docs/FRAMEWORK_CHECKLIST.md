# KokoW framework completion checklist

Danh sách này chỉ giữ các hạng mục chưa hoàn thiện. Hạng mục hoàn tất sẽ được
xóa khỏi file theo yêu cầu; bằng chứng được ghi trong `docs/PROGRESS.md` và
architecture ADR tương ứng.

## P0 — framework contract và application runtime

- [ ] JWT/OAuth/password identity provider và password policy; giữ provider
  ngoài core. Bearer/session/API-key policy đã có và được ghi trong evidence.

## P1 — developer experience và vận hành

- [ ] Xác minh native CLI `dev` và cleanup trên Linux/macOS.
- [ ] Xác minh Docker build và chạy `koko-app` trên target container.

## P2 — product-facing extensions

- [ ] Xác định quota tổng và retention cho kho upload khi triển khai ứng dụng.
- [ ] WebSocket heartbeat cho vòng đọc blocking, reconnect/resubscription và lifecycle sự kiện.
- [ ] Xác định chính sách privacy/deletion và kiểm tra redaction trên hệ thống đích.
- [ ] Xác minh native Linux/macOS, quan sát CI coverage-guided fuzz và chạy E2E deployment.
