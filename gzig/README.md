# ctdozlite-gzig

Bản thử nghiệm **ctdozlite** viết thuần **Zig 0.16.0** — không Electron, không Node.js, không thư viện ngoài.

> **Note:** Sử dụng framework UI nhà trồng **[GZig](https://github.com/ctdoteam1110/GZig)** (GPU SDF Direct3D 11 / OpenGL / Metal, hỗ trợ gõ Tiếng Việt IME, frameless window).

## Điểm nổi bật

- **~1.87 MB** portable single-file `.exe` (`ReleaseSafe`), **3–7 GPU draw calls**, **0 steady-state heap allocations**.
- **Đăng nhập QR Zalo thật**, đồng bộ danh bạ (`getfriends`), gửi tin nhắn mã hóa AES-CBC thật (`POST /api/message/sms`) và **Privacy Guard** (`typing` / `delivered` / `seen`).

## Chạy thử (Zig 0.16.0)

```powershell
git clone https://github.com/ctdoteam1110/GZig.git ../reference/GZig
cd gzig
zig build run
```
