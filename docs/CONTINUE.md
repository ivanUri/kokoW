# Continuation checkpoint

File này chỉ giữ phần việc còn mở. Bằng chứng của các hạng mục đã hoàn tất
nằm trong `docs/PROGRESS.md`, feature matrix và các ADR tương ứng.

## Bắt đầu từ đâu (cập nhật 2026-12-23)

- kokoW: nhánh `feat/phase1-runtime-verification`, chưa push, chưa merge `main`.
- koko-idl (`../koko-idl`): nhánh `fix/quiet-successful-generation`, chưa push.
- Đọc `AGENTS.md` trước. Đổi ranh giới hoặc public API cần ADR (tiếp từ 0068).
- Hỏi chủ repo trước khi push, tag hoặc release.
- Mục tiêu đã chốt: production trên Windows và macOS; app đầu tiên là
  `../koko-webv2`; chưa cần xác thực; license MIT.

## 1. Lỗi đã biết, sửa trước

### Hai server cùng bind được một port

Trên Windows 10, chạy server thứ hai vào port đang dùng vẫn thành công và không
báo gì. `kokow doctor` cũng báo `port 8080 is free` khi server đang chạy ở đó.

- Nguyên nhân: `src/runtime/server.zig` gọi
  `address.listen(io, .{ .reuse_address = true })`. Trong Zig 0.17.1, cờ này đặt
  `SO_REUSEADDR` trên Windows, và cả `SO_REUSEPORT` trên POSIX
  (`std/Io/Threaded.zig`). Linux và macOS chưa được chạy thử.
- Hệ quả: thông báo `cannot listen on ...` và mục tương ứng trong
  `docs/TROUBLESHOOTING.md` không xảy ra với port bận.
- Lưu ý khi sửa: trên POSIX, bỏ hẳn cờ sẽ làm restart lỗi vì `TIME_WAIT`; cần
  `SO_REUSEADDR` mà không có `SO_REUSEPORT`.
- Nghiệm thu: test bind lần hai phải lỗi trên cả ba hệ điều hành; restart ngay
  sau khi dừng vẫn được; `doctor` báo port bận.

## 2. Phần còn thiếu theo plan

### Phase 1: runtime

- [ ] Chạy lại profile `standard` (bị dừng giữa chừng), gồm churn kết nối, và
  `endurance`. Stress concurrency 50 đã PASS.
- [ ] Đưa phép đo tải 1/32/128/256 kết nối vào Performance Lab. Phép đo hiện tại
  làm bằng script tạm, chỉ ghi trong `docs/PROGRESS.md`.
- [ ] ADR-0066 còn câu nói Windows tạo guard thread cho mỗi read; không còn đúng
  sau ADR-0067.
- [ ] Chạy test, smoke và `perf-quick` trên macOS và Linux (cần push để CI chạy).
  Mới chỉ cross-build.

### Phase 2: trải nghiệm dev

- [ ] **App tạo bằng `kokow new` chưa có các bản sửa này.** CLI vẫn pin
  `77b5237` (`tools/cli/src/main.zig`). Sau khi push, chạy
  `node scripts/update-pin.ts <commit>`.
- [ ] Sau khi push koko-idl: cập nhật pin trong `build.zig.zon` của kokoW,
  `koko-app`, `examples/koko-api` và template. Nhánh sửa nằm trên `main`, đi
  trước pin cũ (`1a238fa`) 51 commit, nên phải chạy lại `idl-check`, `koko-app`,
  `examples/koko-api` và `node scripts/cli-smoke.ts`. Chưa chạy việc nào với
  compiler mới.
- [ ] CI cảnh báo khi pin lệch bản release.

### Phase 3: test

- [ ] Test cho log lỗi 500. Code đã có (`logFailure` trong
  `src/core/application.zig`), chưa kiểm tra output trên server thật.
- [ ] Test cho thông báo bind (sau khi sửa mục 1).
- [ ] Unit test `localDependencyPath`; CLI smoke cho khác ổ đĩa và port bận.
- [ ] Job `frontend` trong CI mới được viết, chưa chạy lần nào, kể cả local.

### Phase 4: docs và release

- [ ] `.github/workflows/release.yml` và `scripts/update-pin.ts` chưa chạy lần
  nào.
- [ ] Code mẫu trong `docs/GUIDE.md` chưa được biên dịch thử.
- [ ] `koko-idl` và `koko-webv2` chưa có file LICENSE (hỏi chủ repo).
- [ ] Đổi version `0.1.0-dev`, tag `v0.1.0`.

### Phase 5: đưa koko-webv2 lên production (chưa bắt đầu)

- [ ] Cập nhật submodule `vendor/kokow` (đang ở `2b7f4e8`, vẫn có lỗi treo kết
  nối trên Windows), chạy `zig build test` và `node scripts/check-browser.mjs`.
  Xem lại timeout 5 s trong `src/main.zig`.
- [ ] Log ra file có xoay vòng; `/health` cho supervisor.
- [ ] `deploy/`: Caddyfile, WinSW cho Windows (kiểm chứng Ctrl+C khi stop),
  `launchd` cho macOS, script cài, cập nhật, rollback có smoke.
- [ ] CI build artifact ReleaseSafe cho Windows và macOS.
- [ ] Diễn tập: khởi động cùng hệ thống, kill process, drain, rollback, soak 60
  phút; công bố ngân sách p99, error rate, RAM.
- [ ] Audit dependency và security header.

## 3. Chờ chủ repo hoặc hạ tầng

- Domain và máy có IP công khai: TLS công khai, DNS, gia hạn chứng chỉ, gỡ
  `noindex`.
- Máy Mac thật cho diễn tập; quyền admin Windows; cài Caddy.

## Việc thuộc application hoặc deployment

- JWT/OAuth/password identity providers, TLS, distributed rate-limit
  coordination/telemetry.
- Chính sách WebSocket reconnect, resubscription và lifecycle sự kiện.
  Poll-driven heartbeat đã có; blocking adapter vẫn yêu cầu transport owner có
  cơ chế đánh thức khi idle.

Trình tự hoàn thiện production nằm trong `docs/PRODUCTION_CHECKLIST.md`.
