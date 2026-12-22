# Continuation checkpoint

File này chỉ giữ phần việc còn mở. Bằng chứng của các hạng mục đã hoàn tất
nằm trong `docs/PROGRESS.md`, feature matrix và các ADR tương ứng.

## Bắt đầu từ đâu (cập nhật 2026-12-23)

- kokoW và koko-idl: làm trên `main`; `git pull` trước khi bắt đầu.
- Đọc `AGENTS.md` trước. Đổi ranh giới hoặc public API cần ADR (tiếp từ 0069).
- Hỏi chủ repo trước khi push, tag hoặc release.
- Mục tiêu đã chốt: production trên Windows và macOS; app đầu tiên là
  `../koko-webv2`; chưa cần xác thực; license MIT.

## 1. Phần còn thiếu theo plan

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

- [ ] CLI pin `cf1ae16`, chưa có bản sửa port (ADR-0068). Sau khi push, chạy
  `node scripts/update-pin.ts <commit>`.
- [ ] koko-idl đã push (`f0900c4`): cập nhật pin trong `build.zig.zon` của kokoW,
  `koko-app`, `examples/koko-api` và template. Nhánh sửa nằm trên `main`, đi
  trước pin cũ (`1a238fa`) 51 commit, nên phải chạy lại `idl-check`, `koko-app`,
  `examples/koko-api` và `node scripts/cli-smoke.ts`. Chưa chạy việc nào với
  compiler mới. Cho tới lúc đó `api` và `fullstack` còn in `failed command`.
- [ ] CI cảnh báo khi pin lệch bản release.

### Phase 3: test

- [ ] Test cho log lỗi 500. Code đã có (`logFailure` trong
  `src/core/application.zig`), chưa kiểm tra output trên server thật.
- [ ] Unit test `localDependencyPath`; CLI smoke cho khác ổ đĩa.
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

## 2. Chờ chủ repo hoặc hạ tầng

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
