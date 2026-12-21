# ctdozlite-gzig (Experimental Native Zalo PC in Zig 0.16 + GZig)

Experimental rewrite of the `ctdozlite` desktop UI & Zalo protocol core in pure **Zig 0.16.0** using **[GZig](https://github.com/ctdoteam1110/GZig)** — zero third-party dependencies, zero Node.js, zero Electron, zero Cargo/Rust.

## Highlights

- **Single-file portable binary:** ~**1.87 MB** (`ReleaseSafe -Dportable=true`) including native Direct3D 11 / OpenGL / Metal GPU SDF renderer, DirectWrite + Windows `IMM32` Vietnamese IME, TLS 1.3 HTTPS client, gzip/zstd decompression, PNG decoder, and AES-128/256-CBC + MD5 crypto.
- **Custom frameless window chrome:** Win32 `WS_CAPTION`-free window with Windows 11 rounded corners, native `HTCAPTION` drag, double-click maximize, and custom 48×48 anti-aliased SDF vector icons.
- **Real Zalo PC login & REST API:**
  - Live HTTPS QR login (`GET /api/login/reqqr` → official 512×512 PNG decoded via `gzig.ImageData.decodePng` → long-poll `waiting` & `pc-status`).
  - `getLoginInfo` (`ParamCipher` v2 + AES-256-CBC), `gzig_session.json` persistence, real `getfriends` multi-host failover, and real encrypted 1-1 messaging (`POST /api/message/sms`) on `gzig.TaskPool`.
  - Built-in **Privacy Guard** (`typing` / `delivered` / `seen` blockers).
- **Verified performance:** **3–7 GPU draw calls**, **0 steady-state heap allocations**, **0 memory leaks** (`DebugAllocator` / `std.testing.allocator`).

## Quickstart (Zig 0.16.0)

```powershell
# Clone GZig beside the repo (matches build.zig.zon `.path = "../../reference/GZig"` or update path to your local GZig)
git clone https://github.com/ctdoteam1110/GZig.git ../reference/GZig

cd gzig
zig build test --summary all
zig build run
```

Build a single-file Windows portable GUI executable:

```powershell
zig build -Doptimize=ReleaseSafe -Dportable=true
.\zig-out\bin\ctdozlite-gzig.exe
```
