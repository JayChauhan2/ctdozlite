//! Custom frameless Win32 window chrome controller (zero default Windows titlebar).
//! Uses Win32 `SetWindowLongPtrW`, `DwmSetWindowAttribute` (Windows 11 rounded corners),
//! and native `HTCAPTION` drag + minimize / maximize-restore / close.
//! Safe no-op on headless MockWindow or non-Windows platforms.

const std = @import("std");
const builtin = @import("builtin");

const HWND = ?*anyopaque;

const GWL_STYLE: i32 = -16;
const WS_CAPTION: isize = 0x00C00000;
const WS_POPUP: isize = @bitCast(@as(usize, 0x80000000));
const WS_THICKFRAME: isize = 0x00040000;
const WS_MINIMIZEBOX: isize = 0x00020000;
const WS_MAXIMIZEBOX: isize = 0x00010000;
const WS_SYSMENU: isize = 0x00080000;
const WS_VISIBLE: isize = 0x10000000;

const SWP_NOSIZE: u32 = 0x0001;
const SWP_NOMOVE: u32 = 0x0002;
const SWP_NOZORDER: u32 = 0x0004;
const SWP_FRAMECHANGED: u32 = 0x0020;

const SW_MAXIMIZE: i32 = 3;
const SW_MINIMIZE: i32 = 6;
const SW_RESTORE: i32 = 9;

const WM_CLOSE: u32 = 0x0010;
const WM_NCLBUTTONDOWN: u32 = 0x00A1;
const HTCAPTION: usize = 2;

const DWMWA_WINDOW_CORNER_PREFERENCE: u32 = 33;
const DWMWCP_ROUND: u32 = 2;

const win32 = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn GetCurrentProcess() callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn SetProcessWorkingSetSize(hProcess: ?*anyopaque, dwMinimumWorkingSetSize: usize, dwMaximumWorkingSetSize: usize) callconv(.winapi) i32;
    extern "user32" fn GetWindowLongPtrW(hWnd: HWND, nIndex: i32) callconv(.winapi) isize;
    extern "user32" fn SetWindowLongPtrW(hWnd: HWND, nIndex: i32, dwNewLong: isize) callconv(.winapi) isize;
    extern "user32" fn SetWindowPos(
        hWnd: HWND,
        hWndInsertAfter: HWND,
        X: i32,
        Y: i32,
        cx: i32,
        cy: i32,
        uFlags: u32,
    ) callconv(.winapi) i32;
    extern "user32" fn ShowWindow(hWnd: HWND, nCmdShow: i32) callconv(.winapi) i32;
    extern "user32" fn IsZoomed(hWnd: HWND) callconv(.winapi) i32;
    extern "user32" fn ReleaseCapture() callconv(.winapi) i32;
    extern "user32" fn SendMessageW(hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.winapi) isize;
    extern "user32" fn PostMessageW(hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.winapi) i32;
    extern "dwmapi" fn DwmSetWindowAttribute(
        hwnd: HWND,
        dwAttribute: u32,
        pvAttribute: *const anyopaque,
        cbAttribute: u32,
    ) callconv(.winapi) i32;
} else struct {};

pub const WindowChrome = struct {
    hwnd: ?*anyopaque = null,

    pub fn init(native_handle: ?*anyopaque) WindowChrome {
        return .{ .hwnd = native_handle };
    }

    /// Strips the default Win32 caption bar while preserving resize, taskbar minimize,
    /// Aero Snap, and Windows 11 rounded corners.
    pub fn enableFrameless(self: WindowChrome) void {
        if (builtin.os.tag != .windows) return;
        const h = self.hwnd orelse return;
        const cur = win32.GetWindowLongPtrW(h, GWL_STYLE);
        const new_style = (cur & ~WS_CAPTION) | WS_POPUP | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU | WS_VISIBLE;
        _ = win32.SetWindowLongPtrW(h, GWL_STYLE, new_style);
        var pref: u32 = DWMWCP_ROUND;
        _ = win32.DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, &pref, @sizeOf(u32));
        _ = win32.SetWindowPos(h, null, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
    }

    pub fn beginDrag(self: WindowChrome) void {
        if (builtin.os.tag != .windows) return;
        const h = self.hwnd orelse return;
        _ = win32.ReleaseCapture();
        _ = win32.SendMessageW(h, WM_NCLBUTTONDOWN, HTCAPTION, 0);
    }

    pub fn minimize(self: WindowChrome) void {
        if (builtin.os.tag != .windows) return;
        const h = self.hwnd orelse return;
        _ = win32.ShowWindow(h, SW_MINIMIZE);
    }

    pub fn toggleMaximize(self: WindowChrome) void {
        if (builtin.os.tag != .windows) return;
        const h = self.hwnd orelse return;
        const is_max = win32.IsZoomed(h) != 0;
        _ = win32.ShowWindow(h, if (is_max) SW_RESTORE else SW_MAXIMIZE);
    }

    pub fn isMaximized(self: WindowChrome) bool {
        if (builtin.os.tag != .windows) return false;
        const h = self.hwnd orelse return false;
        return win32.IsZoomed(h) != 0;
    }

    pub fn close(self: WindowChrome) void {
        if (builtin.os.tag != .windows) return;
        const h = self.hwnd orelse return;
        _ = win32.PostMessageW(h, WM_CLOSE, 0, 0);
    }
};

/// Reclaims cold one-time startup pages (D3D11 shader compiler, TLS CA bundle, init scratch)
/// back to Windows — matching `ctdozlite` Rust's `mem_compact.rs::trim_process_memory`.
pub fn trimWorkingSet() void {
    if (builtin.os.tag != .windows) return;
    const max_val: usize = std.math.maxInt(usize);
    _ = win32.SetProcessWorkingSetSize(win32.GetCurrentProcess(), max_val, max_val);
}
