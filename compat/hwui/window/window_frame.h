// Copyright (C) 2026 The Gesher Authors; SPDX-License-Identifier: Apache-2.0
// Win32 frame geometry and drawing only. No Window, Android events, COM or
// HWND ownership. All calls execute on the caller's existing window thread.
#pragma once
#include <windows.h>
#include <windowsx.h>
#include <atomic>
#include "../../windows/gesher_tokens.h"
namespace gesher::window_presentation {
// The Back bar: an Android navigation bar's Back button under a top-level
// window's client area. It is non-client area, so the client area stays the
// app's display; the X closes the app's task, Back goes one screen back.
constexpr int kBackBarDip = 40;
constexpr LRESULT kHitBack = HTOBJECT;  // the Back button's hit-test code

inline int BackBarHeight(HWND hwnd) {
  return MulDiv(kBackBarDip, static_cast<int>(GetDpiForWindow(hwnd)), 96);
}

// The bar, in window coordinates.
inline RECT BackBarRect(HWND hwnd) {
  RECT client = {}, window = {};
  POINT origin = {0, 0};
  GetClientRect(hwnd, &client);
  ClientToScreen(hwnd, &origin);
  GetWindowRect(hwnd, &window);
  const int left = origin.x - window.left, top = origin.y - window.top + client.bottom;
  return {left, top, left + client.right, top + BackBarHeight(hwnd)};
}

// The Back button: the middle of the bar, as wide as two bar heights.
inline RECT BackButtonRect(HWND hwnd) {
  RECT bar = BackBarRect(hwnd);
  const int h = bar.bottom - bar.top, middle = (bar.left + bar.right) / 2;
  return {middle - h, bar.top, middle + h, bar.bottom};
}

// גשר המיתרים: מראה המסגרת. בהיר או כהה לפי Windows (AppsUseLightTheme), ובניגודיות
// גבוהה רק צבעי המערכת. הצבעים הם הטוקנים של ui/tokens.json, אותם צבעים של מסך
// הפתיחה (compat/shell/splash_paint.cc), כדי שהכותרת והסרגל ימשיכו אותו ישירות.
struct FrameLook {
  bool dark = false;
  bool high_contrast = false;
};

inline FrameLook ReadFrameLook() {
  FrameLook look;
  HIGHCONTRASTW contrast = {};
  contrast.cbSize = sizeof(contrast);
  look.high_contrast = SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) &&
                       (contrast.dwFlags & HCF_HIGHCONTRASTON) != 0;
  DWORD light = 1, size = sizeof(light);
  if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                   L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size) == ERROR_SUCCESS) {
    look.dark = light == 0;
  }
  return look;
}

// המראה הנוכחי נשמר, כדי שציור בזמן ריחוף לא יקרא את הרישום בכל פריים. חלונות
// שונים רצים על חוטים שונים, ולכן הערך הוא סיביות אטומיות. RefreshFrameLook נקרא
// כש-Windows מודיע על החלפת ערכת נושא.
inline std::atomic<int>& FrameLookBits() {
  static std::atomic<int> bits{-1};
  return bits;
}
inline int EncodeFrameLook(const FrameLook& look) { return (look.dark ? 1 : 0) | (look.high_contrast ? 2 : 0); }
inline FrameLook DecodeFrameLook(int bits) { return FrameLook{(bits & 1) != 0, (bits & 2) != 0}; }
inline void RefreshFrameLook() { FrameLookBits().store(EncodeFrameLook(ReadFrameLook())); }
inline FrameLook CurrentFrameLook() {
  int bits = FrameLookBits().load();
  if (bits < 0) {
    bits = EncodeFrameLook(ReadFrameLook());
    FrameLookBits().store(bits);
  }
  return DecodeFrameLook(bits);
}

// תפקידי הצבע של סרגל "חזור". ריחוף: עיגול ב-line וטבעת ב-line-strong (3:1 מול המשטח,
// כך שהמצב נראה גם כשהעיגול עצמו בהיר). לחיצה: עיגול ב-selection, והסמל נשאר ב-ink.
struct BackBarPalette {
  COLORREF fill, line, icon, hot_fill, ring, pressed_fill, pressed_icon;
};
inline BackBarPalette BackBarColors(const FrameLook& look) {
  if (look.high_contrast) {
    // רק צבעי המערכת: ריחוף בטבעת, ולחיצה במילוי Highlight עם HighlightText.
    return {GetSysColor(COLOR_WINDOW),    GetSysColor(COLOR_WINDOWTEXT), GetSysColor(COLOR_WINDOWTEXT),
            GetSysColor(COLOR_WINDOW),    GetSysColor(COLOR_WINDOWTEXT), GetSysColor(COLOR_HIGHLIGHT),
            GetSysColor(COLOR_HIGHLIGHTTEXT)};
  }
  if (look.dark) {
    return {GESHER_SURFACE_DARK, GESHER_LINE_DARK, GESHER_INK_DARK, GESHER_LINE_DARK,
            GESHER_LINE_STRONG_DARK, GESHER_SELECTION_DARK, GESHER_INK_DARK};
  }
  return {GESHER_SURFACE_LIGHT, GESHER_LINE_LIGHT, GESHER_INK_LIGHT, GESHER_LINE_LIGHT,
          GESHER_LINE_STRONG_LIGHT, GESHER_SELECTION_LIGHT, GESHER_INK_LIGHT};
}

// כותרת החלון בצבעי מסך הפתיחה (משטח ודיו), פינות מעוגלות ומצב כהה של DWM. כך אין קפיצה
// בכותרת כשהאפליקציה מחליפה את מסך הפתיחה. ב-Windows 10 ובניגודיות גבוהה נשארת כותרת המערכת.
inline void ApplyFrameCaption(HWND hwnd, const FrameLook& look) {
  if (look.high_contrast) return;
  HMODULE module = LoadLibraryExW(L"dwmapi.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (module == nullptr) return;
  using SetAttribute = HRESULT(WINAPI*)(HWND, DWORD, LPCVOID, DWORD);
  auto set = reinterpret_cast<SetAttribute>(reinterpret_cast<void*>(GetProcAddress(module, "DwmSetWindowAttribute")));
  if (set != nullptr) {
    const BOOL dark = look.dark ? TRUE : FALSE;
    const DWORD corner = 2;  // DWMWCP_ROUND
    const COLORREF caption = look.dark ? GESHER_SURFACE_DARK : GESHER_SURFACE_LIGHT;
    const COLORREF text = look.dark ? GESHER_INK_DARK : GESHER_INK_LIGHT;
    set(hwnd, 20, &dark, sizeof dark);        // DWMWA_USE_IMMERSIVE_DARK_MODE
    set(hwnd, 33, &corner, sizeof corner);    // DWMWA_WINDOW_CORNER_PREFERENCE
    set(hwnd, 35, &caption, sizeof caption);  // DWMWA_CAPTION_COLOR
    set(hwnd, 36, &text, sizeof text);        // DWMWA_TEXT_COLOR
  }
  FreeLibrary(module);
}

// האם ההודעה WM_SETTINGCHANGE היא החלפת ערכת נושא או ניגודיות גבוהה.
inline bool IsThemeSettingChange(WPARAM wparam, LPARAM lparam) {
  return wparam == SPI_SETHIGHCONTRAST ||
         (lparam != 0 && lstrcmpW(reinterpret_cast<LPCWSTR>(lparam), L"ImmersiveColorSet") == 0);
}

// Draw into a caller-owned DC; restore selected GDI objects before returning.
// state: 0 רגיל, 1 ריחוף, 2 לחיצה. הגיאומטריה (40 dip, הסמל והעיגול) לא השתנתה.
inline void DrawBackBar(HDC dc, const RECT& bar, int state, const FrameLook& look) {
  const BackBarPalette c = BackBarColors(look);
  const int h = bar.bottom - bar.top;
  HBRUSH fill = CreateSolidBrush(c.fill);
  FillRect(dc, &bar, fill);
  DeleteObject(fill);
  // קו דק בקצה העליון: הסרגל נפרד מהאפליקציה, כמו שהכותרת נפרדת ממנה למעלה.
  const int stroke = h / 40 > 1 ? h / 40 : 1;
  const RECT top = {bar.left, bar.top, bar.right, bar.top + stroke};
  HBRUSH line = CreateSolidBrush(c.line);
  FillRect(dc, &top, line);
  DeleteObject(line);
  const int cx = (bar.left + bar.right) / 2, cy = (bar.top + bar.bottom) / 2;
  HGDIOBJ old_brush = SelectObject(dc, GetStockObject(NULL_BRUSH));
  HGDIOBJ old_pen = SelectObject(dc, GetStockObject(NULL_PEN));
  if (state) {
    // ריחוף או לחיצה: עיגול מאחורי הכפתור (כמו ה-ripple של אנדרואיד), עם טבעת.
    HBRUSH ripple = CreateSolidBrush(state == 2 ? c.pressed_fill : c.hot_fill);
    HPEN ring = CreatePen(PS_SOLID, stroke, c.ring);
    SelectObject(dc, ripple);
    SelectObject(dc, ring);
    const int r = h * 2 / 5;
    Ellipse(dc, cx - r, cy - r, cx + r + 1, cy + r + 1);
    SelectObject(dc, GetStockObject(NULL_PEN));
    SelectObject(dc, GetStockObject(NULL_BRUSH));
    DeleteObject(ring);
    DeleteObject(ripple);
  }
  // Android's Back: an outlined triangle pointing left.
  const int a = h / 4;
  POINT triangle[3] = {{cx - a * 4 / 5, cy}, {cx + a * 3 / 5, cy - a}, {cx + a * 3 / 5, cy + a}};
  HPEN pen = CreatePen(PS_SOLID, h / 20 > 1 ? h / 20 : 1, state == 2 ? c.pressed_icon : c.icon);
  SelectObject(dc, pen);
  Polygon(dc, triangle, 3);
  SelectObject(dc, old_pen);
  SelectObject(dc, old_brush);
  DeleteObject(pen);
}
inline void DrawBackBar(HDC dc, const RECT& bar, int state) { DrawBackBar(dc, bar, state, CurrentFrameLook()); }

inline void PaintBackBar(HWND hwnd, int state) {
  if (IsIconic(hwnd)) return;
  const RECT bar = BackBarRect(hwnd);
  if (bar.right <= bar.left || bar.bottom <= bar.top) return;
  HDC dc = GetWindowDC(hwnd);
  if (dc == nullptr) return;
  DrawBackBar(dc, bar, state);
  ReleaseDC(hwnd, dc);
}

// Initial frame uses the original system-DPI API. Live resizing below uses
// the window DPI; do not add the Back bar until SetClientSize after creation.
struct InitialFrame {
  DWORD style;
  RECT bounds;
  int x, y;
};
inline InitialFrame BuildInitialFrame(bool popup, int width, int height) {
  InitialFrame frame{popup ? WS_POPUP : WS_OVERLAPPEDWINDOW, {0, 0, width, height},
                     popup ? 0 : CW_USEDEFAULT, popup ? 0 : CW_USEDEFAULT};
  AdjustWindowRectEx(&frame.bounds, frame.style, FALSE, 0);
  return frame;
}

inline RECT ClientFrameRect(HWND hwnd, bool popup, int width, int height) {
  RECT r = {0, 0, width, height};
  AdjustWindowRectExForDpi(&r, static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE)), FALSE,
                         static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_EXSTYLE)),
                         GetDpiForWindow(hwnd));
  if (!popup) r.bottom += BackBarHeight(hwnd);
  return r;
}

// Only called for geometry/hit-test messages on non-popup windows.
// Default Windows chrome, including close/minimize, is always drawn/tested first.
inline LRESULT FrameMessage(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
  LRESULT r = DefWindowProcW(hwnd, msg, wparam, lparam);
  if (msg == WM_NCCALCSIZE) {
    RECT* client = wparam ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                          : reinterpret_cast<RECT*>(lparam);
    client->bottom -= BackBarHeight(hwnd);
    if (client->bottom < client->top) client->bottom = client->top;
  } else if (msg == WM_NCHITTEST) {
    if (r == HTCLIENT || IsIconic(hwnd)) return r;
    RECT window, button = BackButtonRect(hwnd), bar = BackBarRect(hwnd);
    GetWindowRect(hwnd, &window);
    POINT p = {GET_X_LPARAM(lparam) - window.left, GET_Y_LPARAM(lparam) - window.top};
    if (PtInRect(&button, p)) return kHitBack;
    return PtInRect(&bar, p) ? HTNOWHERE : r;
  }
  return r;
}
}  // namespace gesher::window_presentation
