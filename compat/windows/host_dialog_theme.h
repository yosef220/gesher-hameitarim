/* Copyright (C) 2026 The Gesher Authors. SPDX-License-Identifier: Apache-2.0 */
/*
 * Native Gesher-host dialogs. They take their colors from the same design
 * tokens as the Control Center (gesher_tokens.h, generated from ui/tokens.json),
 * light or dark as Windows' app setting says, without changing Windows control
 * classes, accessibility, tab order, or the default-deny behavior of
 * permission/account prompts.
 *
 * Only Gesher-owned chrome is styled. Android application windows, OS common
 * dialogs, and system high-contrast colors are left to their respective owners.
 * This header is shared by C (system-server JNI) and C++ (the shell launcher).
 */
#ifndef GESHER_HOST_DIALOG_THEME_H
#define GESHER_HOST_DIALOG_THEME_H

#include <windows.h>
#include <wchar.h>

#include "gesher_tokens.h"

/* The project defines NOGDI for AOSP code. Includers must undefine it before
 * <windows.h> (as gesher_launch.cc and the -UNOGDI credential targets do). */
#ifdef NOGDI
#error "host_dialog_theme.h needs GDI: undefine NOGDI before including <windows.h>"
#endif

enum { GESHER_HOST_MESSAGE_TEXT = 1901, GESHER_HOST_MESSAGE_HEADING = 1902,
       GESHER_HOST_MESSAGE_ICON = 1903 };
/* The brand_id of a dialog that has no brand line (an id no control has). */
#define GESHER_HOST_NO_BRAND 0xffff
/* Posted after a DPI change so a dialog can rebuild the fonts it owns once the
 * dialog manager has rescaled the dialog font. */
#define GESHER_HOST_REFONT (WM_APP + 0x1e1)

typedef struct {
  HBRUSH surface;
  HBRUSH input;
  BOOL high_contrast;
  BOOL dark;
  /* The fonts of the dialog's own controls, by role (see GesherHostApplyFonts):
   * body text, button labels and the small technical text. */
  HFONT body;
  HFONT button;
  HFONT caption;
} GesherHostTheme;

/* A token role in the theme's mode: GESHER_HOST_ROLE(theme, INK) is
 * GESHER_INK_DARK in dark mode and GESHER_INK_LIGHT otherwise. */
#define GESHER_HOST_ROLE(theme, role) \
  ((theme)->dark ? GESHER_##role##_DARK : GESHER_##role##_LIGHT)

static inline BOOL GesherHostHighContrast(void) {
  HIGHCONTRASTW contrast;
  ZeroMemory(&contrast, sizeof(contrast));
  contrast.cbSize = sizeof(contrast);
  return SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0)
      && (contrast.dwFlags & HCF_HIGHCONTRASTON) != 0;
}

/* Windows' "choose your default app mode" for the current user: dark when
 * AppsUseLightTheme is 0. Without the value (or when it cannot be read) the
 * dialogs are light, as the Control Center is. */
static inline BOOL GesherHostAppsUseDark(void) {
  typedef LONG (WINAPI *GetValueFn)(HKEY, LPCWSTR, LPCWSTR, DWORD, LPDWORD, PVOID, LPDWORD);
  HMODULE module = LoadLibraryExW(L"advapi32.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (module == NULL) return FALSE;
  GetValueFn get_value = (GetValueFn)(void*)GetProcAddress(module, "RegGetValueW");
  DWORD light = 1, size = sizeof(light);
  BOOL dark = get_value != NULL
      && get_value(HKEY_CURRENT_USER,
                   L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                   L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size) == ERROR_SUCCESS
      && light == 0;
  FreeLibrary(module);
  return dark;
}

static inline COLORREF GesherHostTextColor(const GesherHostTheme* theme) {
  return theme->high_contrast ? GetSysColor(COLOR_WINDOWTEXT) : GESHER_HOST_ROLE(theme, INK);
}

/* The brand line and the focus ring: the brand color, which the tokens
 * lighten in dark mode so it keeps its contrast. */
static inline COLORREF GesherHostAccentColor(const GesherHostTheme* theme) {
  return theme->high_contrast ? GetSysColor(COLOR_HOTLIGHT) : GESHER_HOST_ROLE(theme, BRAND);
}

/* DWM attributes are optional: Windows 10 and non-composited desktops retain
 * the normal title bar, and high-contrast overrides are never painted over. */
static inline void GesherHostApplyCaptionFor(HWND window, BOOL dark) {
  if (GesherHostHighContrast()) return;
  HMODULE module = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (module == NULL) return;
  typedef HRESULT (WINAPI *SetAttribute)(HWND, DWORD, LPCVOID, DWORD);
  SetAttribute set_attribute = (SetAttribute)GetProcAddress(module, "DwmSetWindowAttribute");
  if (set_attribute != NULL) {
    const DWORD corner = 2; /* DWMWCP_ROUND, Windows 11; ignored elsewhere. */
    const DWORD immersive_dark = dark ? 1 : 0;
    const COLORREF caption = dark ? GESHER_SURFACE_RAISED_DARK : GESHER_SURFACE_RAISED_LIGHT;
    const COLORREF text = dark ? GESHER_INK_DARK : GESHER_INK_LIGHT;
    set_attribute(window, 20, &immersive_dark, sizeof(immersive_dark)); /* DWMWA_USE_IMMERSIVE_DARK_MODE */
    set_attribute(window, 33, &corner, sizeof(corner)); /* DWMWA_WINDOW_CORNER_PREFERENCE */
    set_attribute(window, 35, &caption, sizeof(caption)); /* DWMWA_CAPTION_COLOR */
    set_attribute(window, 36, &text, sizeof(text)); /* DWMWA_TEXT_COLOR */
  }
  FreeLibrary(module);
}

/* The caption of a host window that has no theme of its own (the launcher's
 * splash fallback): the mode Windows says. */
static inline void GesherHostApplyCaption(HWND window) {
  GesherHostApplyCaptionFor(window, GesherHostAppsUseDark());
}

static inline void GesherHostThemeInit(GesherHostTheme* theme, HWND window) {
  theme->high_contrast = GesherHostHighContrast();
  theme->dark = !theme->high_contrast && GesherHostAppsUseDark();
  /* The dialog is a raised surface; read-only boxes sit on the window surface. */
  theme->surface = theme->high_contrast ? NULL : CreateSolidBrush(GESHER_HOST_ROLE(theme, SURFACE_RAISED));
  theme->input = theme->high_contrast ? NULL : CreateSolidBrush(GESHER_HOST_ROLE(theme, SURFACE));
  GesherHostApplyCaptionFor(window, theme->dark);
}

/* The brushes only: a light/dark or high-contrast switch rebuilds them while the
 * dialog's controls keep using the body font. */
static inline void GesherHostThemeReleaseBrushes(GesherHostTheme* theme) {
  if (theme->surface != NULL) DeleteObject(theme->surface);
  if (theme->input != NULL) DeleteObject(theme->input);
  theme->surface = NULL;
  theme->input = NULL;
}

/* Everything the theme owns, when the dialog is destroyed. */
static inline void GesherHostThemeDispose(GesherHostTheme* theme) {
  GesherHostThemeReleaseBrushes(theme);
  if (theme->body != NULL) DeleteObject(theme->body);
  if (theme->button != NULL) DeleteObject(theme->button);
  if (theme->caption != NULL) DeleteObject(theme->caption);
  theme->body = NULL;
  theme->button = NULL;
  theme->caption = NULL;
}

static inline HBRUSH GesherHostSurface(const GesherHostTheme* theme) {
  return theme->surface != NULL ? theme->surface : GetSysColorBrush(COLOR_WINDOW);
}

static inline HBRUSH GesherHostInput(const GesherHostTheme* theme) {
  return theme->input != NULL ? theme->input : GetSysColorBrush(COLOR_WINDOW);
}

/* The path of a file that sits beside the module holding this code (the
 * installer puts ui-fonts and gesher.ico beside gesher-launch.exe and
 * libgesher_account_crypto.so). Each module compiles its own copy of this
 * static function, so its address names that module. */
static inline BOOL GesherHostBesidePath(const WCHAR* relative, WCHAR* path, SIZE_T capacity) {
  HMODULE module = NULL;
  if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS
                          | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                          (LPCWSTR)(UINT_PTR)&GesherHostBesidePath, &module)) return FALSE;
  DWORD length = GetModuleFileNameW(module, path, (DWORD)capacity);
  if (length == 0 || length >= capacity) return FALSE;
  WCHAR* name = path;
  for (WCHAR* at = path; *at; ++at) if (*at == L'\\' || *at == L'/') name = at + 1;
  SIZE_T room = capacity - (SIZE_T)(name - path);
  if (wcslen(relative) + 1 > room) return FALSE;
  lstrcpyW(name, relative);
  return TRUE;
}

/* One font file into this process's private fonts, from memory: the file is read and
 * closed at once, so an installer update can still replace it while this long-lived
 * process (the Gesher device hosts these dialogs) runs. */
static inline BOOL GesherHostAddFontFile(const WCHAR* path) {
  HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, NULL,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  if (file == INVALID_HANDLE_VALUE) return FALSE;
  LARGE_INTEGER size;
  BOOL ok = GetFileSizeEx(file, &size) && size.QuadPart > 0 && size.QuadPart <= 4 * 1024 * 1024;
  void* data = ok ? HeapAlloc(GetProcessHeap(), 0, (SIZE_T)size.QuadPart) : NULL;
  DWORD read = 0;
  ok = data != NULL && ReadFile(file, data, (DWORD)size.QuadPart, &read, NULL)
      && read == (DWORD)size.QuadPart;
  CloseHandle(file);
  DWORD fonts = 0;
  /* GDI copies the data: the buffer is not needed after the call. */
  if (ok) ok = AddFontMemResourceEx(data, read, NULL, &fonts) != NULL && fonts > 0;
  if (data != NULL) HeapFree(GetProcessHeap(), 0, data);
  return ok;
}

/* The Control Center's fonts (David Libre and IBM Plex Sans Hebrew, from ui-fonts),
 * loaded for this process only. All or nothing: when any file is missing the dialogs
 * keep Segoe UI, as before. Safe to call from several threads; the first one loads. */
static inline BOOL GesherHostLoadFonts(void) {
  static volatile LONG state = 0; /* 0 untried, 1 loading, 2 loaded, 3 unavailable */
  for (;;) {
    LONG seen = InterlockedCompareExchange(&state, 1, 0);
    if (seen == 2) return TRUE;
    if (seen == 3) return FALSE;
    if (seen == 0) break;
    Sleep(1);
  }
  static const WCHAR* const files[] = GESHER_FONT_FILES;
  BOOL ok = TRUE;
  for (SIZE_T i = 0; i < sizeof(files) / sizeof(files[0]) && ok; ++i) {
    WCHAR relative[64], path[MAX_PATH + 64];
    if (lstrlenW(files[i]) + 10 >= 64) { ok = FALSE; break; }
    lstrcpyW(relative, L"ui-fonts\\");
    lstrcatW(relative, files[i]);
    ok = GesherHostBesidePath(relative, path, MAX_PATH + 64) && GesherHostAddFontFile(path);
  }
  InterlockedExchange(&state, ok ? 2 : 3);
  return ok;
}

/* The window's own DPI (per-monitor aware hosts), else the DC's system DPI. */
static inline int GesherHostDpi(HWND window, HDC dc);
static inline BOOL GesherHostIsClass(HWND window, const WCHAR* klass);

/* A font of the type scale (gesher_tokens.h): a size in pixels at 96 DPI, a weight
 * and whether it is the display face. The caller owns it. Without the loaded files
 * it is Segoe UI at the size the dialogs always had. */
static inline HFONT GesherHostTokenFont(HWND window, int size_px, int weight, BOOL display) {
  LOGFONTW font;
  ZeroMemory(&font, sizeof(font));
  HDC dc = GetDC(window);
  int dpi = GesherHostDpi(window, dc);
  if (dc != NULL) ReleaseDC(window, dc);
  const WCHAR* family;
  BOOL bold;
  if (GesherHostLoadFonts()) {
    if (display) {
      if (weight >= 700) { family = GESHER_FONT_DISPLAY_700_GDI_FAMILY; bold = GESHER_FONT_DISPLAY_700_GDI_BOLD; }
      else if (weight >= 500) { family = GESHER_FONT_DISPLAY_500_GDI_FAMILY; bold = GESHER_FONT_DISPLAY_500_GDI_BOLD; }
      else { family = GESHER_FONT_DISPLAY_400_GDI_FAMILY; bold = GESHER_FONT_DISPLAY_400_GDI_BOLD; }
    } else if (weight >= 700) { family = GESHER_FONT_UI_700_GDI_FAMILY; bold = GESHER_FONT_UI_700_GDI_BOLD; }
    else if (weight >= 600) { family = GESHER_FONT_UI_600_GDI_FAMILY; bold = GESHER_FONT_UI_600_GDI_BOLD; }
    else if (weight >= 500) { family = GESHER_FONT_UI_500_GDI_FAMILY; bold = GESHER_FONT_UI_500_GDI_BOLD; }
    else { family = GESHER_FONT_UI_400_GDI_FAMILY; bold = GESHER_FONT_UI_400_GDI_BOLD; }
    font.lfWeight = bold ? FW_BOLD : FW_NORMAL;
  } else {
    family = GESHER_FONT_FALLBACK;
    font.lfWeight = weight >= 700 ? FW_BOLD : weight >= 600 ? FW_SEMIBOLD : weight >= 500 ? FW_MEDIUM : FW_NORMAL;
    if (size_px == GESHER_TYPE_BODY_SIZE) size_px = 12; /* the dialogs' 9 pt Segoe UI */
  }
  lstrcpynW(font.lfFaceName, family, LF_FACESIZE);
  font.lfHeight = -MulDiv(size_px, dpi, 96);
  font.lfCharSet = DEFAULT_CHARSET;
  font.lfQuality = CLEARTYPE_QUALITY;
  return CreateFontIndirectW(&font);
}

/* An owned font for one control, by role. Callers pass the size they have always
 * passed (percent of the dialog font): 140 and up is the dialog's heading (the type
 * scale's section size), 120 to 139 a compact heading that may wrap to two lines,
 * below that the brand line. All David Libre; the body is IBM Plex Sans Hebrew. */
static inline void GesherHostSetFont(HWND control, HFONT* owned, int scale, LONG weight) {
  (void)weight;
  if (control == NULL) return;
  HFONT font = scale >= 140 ? GesherHostTokenFont(control, GESHER_TYPE_SECTION_SIZE, 500, TRUE)
             : scale >= 120 ? GesherHostTokenFont(control, 18, 500, TRUE)
                            : GesherHostTokenFont(control, 15, 700, TRUE);
  if (font == NULL) return;
  SendMessageW(control, WM_SETFONT, (WPARAM)font, TRUE);
  if (*owned != NULL) DeleteObject(*owned);
  *owned = font;
}

typedef struct {
  HFONT body, button, caption;            /* the new fonts */
  HFONT old_body, old_button, old_caption; /* the ones they replace */
  HFONT dialog;                            /* the dialog's own font */
} GesherHostFontCall;

static inline BOOL CALLBACK GesherHostApplyBodyFont(HWND control, LPARAM lparam) {
  GesherHostFontCall* call = (GesherHostFontCall*)lparam;
  HFONT current = (HFONT)SendMessageW(control, WM_GETFONT, 0, 0);
  if (current != NULL && current != call->dialog && current != call->old_body
      && current != call->old_button && current != call->old_caption)
    return TRUE; /* the heading and the brand line own theirs */
  if (current == call->old_caption) {
    SendMessageW(control, WM_SETFONT, (WPARAM)call->caption, TRUE);
    return TRUE;
  }
  /* Owner-drawn buttons are the dialogs' action buttons: their labels are one
   * weight heavier than the body, so they read on both the brand and the surface. */
  BOOL action = GesherHostIsClass(control, L"Button")
      && (GetWindowLongW(control, GWL_STYLE) & BS_TYPEMASK) == BS_OWNERDRAW;
  SendMessageW(control, WM_SETFONT, (WPARAM)(action ? call->button : call->body), TRUE);
  return TRUE;
}

/* The fonts of the type scale for the dialog's controls: body text in the body size,
 * button labels one weight heavier, and the small technical text (see
 * GesherHostUseCaption) in the caption size. Call after the dialog's controls are
 * created, and again on GESHER_HOST_REFONT before the owned heading fonts. */
static inline void GesherHostApplyFonts(HWND dialog, GesherHostTheme* theme) {
  GesherHostFontCall call = {
    GesherHostTokenFont(dialog, GESHER_TYPE_BODY_SIZE, GESHER_TYPE_BODY_WEIGHT, FALSE),
    GesherHostTokenFont(dialog, GESHER_TYPE_BODY_SIZE, 500, FALSE),
    GesherHostTokenFont(dialog, GESHER_TYPE_CAPTION_SIZE, GESHER_TYPE_CAPTION_WEIGHT, FALSE),
    theme->body, theme->button, theme->caption,
    (HFONT)SendMessageW(dialog, WM_GETFONT, 0, 0)};
  if (call.body == NULL || call.button == NULL || call.caption == NULL) {
    if (call.body != NULL) DeleteObject(call.body);
    if (call.button != NULL) DeleteObject(call.button);
    if (call.caption != NULL) DeleteObject(call.caption);
    return;
  }
  EnumChildWindows(dialog, GesherHostApplyBodyFont, (LPARAM)&call);
  if (theme->body != NULL) DeleteObject(theme->body);
  if (theme->button != NULL) DeleteObject(theme->button);
  if (theme->caption != NULL) DeleteObject(theme->caption);
  theme->body = call.body;
  theme->button = call.button;
  theme->caption = call.caption;
}

/* A control whose text is technical (permission identifiers, package names in
 * a list) in the caption size, so a long identifier fits its box. */
static inline void GesherHostUseCaption(HWND control, const GesherHostTheme* theme) {
  if (control != NULL && theme->caption != NULL)
    SendMessageW(control, WM_SETFONT, (WPARAM)theme->caption, TRUE);
}

/* The common controls of a dark dialog take their dark visual styles, so that scroll
 * bars, drop-downs and check boxes are not light slabs on a dark surface. Best
 * effort: without the style the control keeps its normal look. */
static inline BOOL CALLBACK GesherHostThemeOneControl(HWND control, LPARAM lparam) {
  typedef HRESULT (WINAPI *SetThemeFn)(HWND, LPCWSTR, LPCWSTR);
  SetThemeFn set_theme = (SetThemeFn)(void*)lparam;
  WCHAR name[32];
  if (!GetClassNameW(control, name, 32)) return TRUE;
  const WCHAR* style = NULL;
  if (lstrcmpiW(name, L"ComboBox") == 0) style = L"DarkMode_CFD";
  else if (lstrcmpiW(name, L"Edit") == 0 || lstrcmpiW(name, L"ListBox") == 0
           || lstrcmpiW(name, L"Button") == 0) style = L"DarkMode_Explorer";
  if (style != NULL
      && (lstrcmpiW(name, L"Button") != 0
          || (GetWindowLongW(control, GWL_STYLE) & BS_TYPEMASK) != BS_OWNERDRAW))
    set_theme(control, style, NULL);
  return TRUE;
}

static inline void GesherHostThemeControls(HWND dialog, const GesherHostTheme* theme) {
  typedef HRESULT (WINAPI *SetThemeFn)(HWND, LPCWSTR, LPCWSTR);
  if (theme->high_contrast) return;
  HMODULE module = LoadLibraryExW(L"uxtheme.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (module == NULL) return;
  SetThemeFn set_theme = (SetThemeFn)(void*)GetProcAddress(module, "SetWindowTheme");
  if (set_theme != NULL) {
    if (theme->dark) {
      EnumChildWindows(dialog, GesherHostThemeOneControl, (LPARAM)set_theme);
    } else {
      /* Back to the normal styles after a switch from dark. */
      for (HWND child = GetWindow(dialog, GW_CHILD); child != NULL; child = GetWindow(child, GW_HWNDNEXT))
        set_theme(child, NULL, NULL);
    }
  }
  FreeLibrary(module);
}

/* The window's own DPI (per-monitor aware hosts), else the DC's system DPI. */
static inline int GesherHostDpi(HWND window, HDC dc) {
  typedef UINT (WINAPI *GetDpiForWindowFn)(HWND);
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  GetDpiForWindowFn get_dpi = user32 != NULL
      ? (GetDpiForWindowFn)(void*)GetProcAddress(user32, "GetDpiForWindow") : NULL;
  UINT dpi = get_dpi != NULL ? get_dpi(window) : 0;
  return dpi != 0 ? (int)dpi : GetDeviceCaps(dc, LOGPIXELSX);
}

static inline BOOL GesherHostIsClass(HWND window, const WCHAR* klass) {
  WCHAR name[16];
  return window != NULL && GetClassNameW(window, name, 16) && lstrcmpiW(name, klass) == 0;
}

static inline void GesherHostDrawButton(const DRAWITEMSTRUCT* item,
                                        const GesherHostTheme* theme) {
  if (item->CtlType != ODT_BUTTON) return;
  /* IDOK is the single action of a notice or the chooser's selection. A grant
   * (IDYES) is drawn with the same weight as its safe default, Deny. */
  BOOL primary = item->CtlID == IDOK;
  BOOL disabled = (item->itemState & ODS_DISABLED) != 0;
  BOOL pressed = (item->itemState & ODS_SELECTED) != 0;
  /* The focused button is what Enter activates (see DM_GETDEFID below), so mark
   * it even before keyboard cues are shown. */
  BOOL focused = (item->itemState & ODS_FOCUS) != 0;
  int dpi = GesherHostDpi(item->hwndItem, item->hDC);
  COLORREF fill, border, ink;
  if (theme->high_contrast) {
    fill = GetSysColor(primary && !disabled ? COLOR_HIGHLIGHT : COLOR_BTNFACE);
    border = GetSysColor(COLOR_WINDOWFRAME);
    ink = GetSysColor(disabled ? COLOR_GRAYTEXT
                             : primary ? COLOR_HIGHLIGHTTEXT : COLOR_BTNTEXT);
  } else {
    fill = disabled ? GESHER_HOST_ROLE(theme, FILL_DISABLED)
        : primary ? (pressed ? GESHER_HOST_ROLE(theme, BRAND_PRESSED) : GESHER_HOST_ROLE(theme, BRAND))
                  : (pressed ? GESHER_HOST_ROLE(theme, SURFACE_HOVER) : GESHER_HOST_ROLE(theme, SURFACE_RAISED));
    border = primary && !disabled ? fill
        : disabled ? GESHER_HOST_ROLE(theme, LINE)
        : focused ? GESHER_HOST_ROLE(theme, FOCUS) : GESHER_HOST_ROLE(theme, LINE_STRONG);
    ink = disabled ? GESHER_HOST_ROLE(theme, INK_DISABLED)
        : primary ? GESHER_HOST_ROLE(theme, ON_BRAND) : GESHER_HOST_ROLE(theme, INK);
  }
  /* Paint the corners outside the rounded shape with the dialog surface. */
  FillRect(item->hDC, &item->rcItem, GesherHostSurface(theme));
  HBRUSH brush = CreateSolidBrush(fill);
  HPEN pen = CreatePen(PS_INSIDEFRAME,
      MulDiv(focused && !primary && !disabled && !theme->high_contrast ? 2 : 1, dpi, 96), border);
  if (brush != NULL && pen != NULL) {
    HGDIOBJ old_brush = SelectObject(item->hDC, brush);
    HGDIOBJ old_pen = SelectObject(item->hDC, pen);
    RECT bounds = item->rcItem;
    int radius = MulDiv(2 * GESHER_RADIUS_BUTTON, dpi, 96);
    RoundRect(item->hDC, bounds.left, bounds.top, bounds.right, bounds.bottom, radius, radius);
    SelectObject(item->hDC, old_brush);
    SelectObject(item->hDC, old_pen);
  }
  if (brush != NULL) DeleteObject(brush);
  if (pen != NULL) DeleteObject(pen);
  RECT label = item->rcItem;
  InflateRect(&label, -MulDiv(5, dpi, 96), -MulDiv(2, dpi, 96));
  WCHAR text[256] = {0};
  GetWindowTextW(item->hwndItem, text, sizeof(text) / sizeof(text[0]));
  SetBkMode(item->hDC, TRANSPARENT);
  SetTextColor(item->hDC, ink);
  UINT flags = DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX;
  if ((GetWindowLongPtrW(GetParent(item->hwndItem), GWL_EXSTYLE) & WS_EX_RTLREADING) != 0)
    flags |= DT_RTLREADING;
  DrawTextW(item->hDC, text, -1, &label, flags);
  if (focused && (item->itemState & ODS_NOFOCUSRECT) == 0) {
    RECT focus = item->rcItem;
    InflateRect(&focus, -MulDiv(4, dpi, 96), -MulDiv(4, dpi, 96));
    DrawFocusRect(item->hDC, &focus);
  }
}

/* Use only for the host's stock, owner-drawn buttons; Windows still provides
 * keyboard and UIA button behavior (Space, BM_CLICK and, via DM_GETDEFID, Enter). */
static inline INT_PTR GesherHostThemeEvent(HWND dialog, GesherHostTheme* theme,
                                           UINT message, WPARAM wparam, LPARAM lparam,
                                           int brand_id) {
  if (message == DM_GETDEFID) {
    /* The dialog manager only promotes BS_PUSHBUTTON controls to the default
     * button on focus. Keep that for owner-drawn buttons: Enter activates the
     * focused button; elsewhere it uses the dialog's own (safe) default. */
    HWND focus = GetFocus();
    if (focus != NULL && GetParent(focus) == dialog && GesherHostIsClass(focus, L"Button")
        && (GetWindowLongW(focus, GWL_STYLE) & BS_TYPEMASK) == BS_OWNERDRAW
        && IsWindowEnabled(focus)) {
      SetWindowLongPtrW(dialog, DWLP_MSGRESULT,
                        MAKELONG(GetDlgCtrlID(focus), DC_HASDEFID));
      return TRUE;
    }
    return FALSE;
  }
  if (message == WM_DPICHANGED) {
    PostMessageW(dialog, GESHER_HOST_REFONT, 0, 0);
    return FALSE; /* Let the dialog manager rescale the dialog and its layout. */
  }
  if (message == WM_SYSCOLORCHANGE
      || (message == WM_SETTINGCHANGE && wparam == SPI_SETHIGHCONTRAST)
      || (message == WM_SETTINGCHANGE && lparam != 0
          && lstrcmpW((LPCWSTR)lparam, L"ImmersiveColorSet") == 0)) {
    /* Follow a high-contrast or light/dark switch while the dialog is open. */
    GesherHostThemeReleaseBrushes(theme);
    GesherHostThemeInit(theme, dialog);
    GesherHostThemeControls(dialog, theme);
    InvalidateRect(dialog, NULL, TRUE);
    return FALSE;
  }
  if (message == WM_CTLCOLORDLG || message == WM_CTLCOLORSTATIC
      || message == WM_CTLCOLOREDIT || message == WM_CTLCOLORLISTBOX
      || message == WM_CTLCOLORBTN) {
    HDC dc = (HDC)wparam;
    /* Read-only EDITs ask with WM_CTLCOLORSTATIC; they are still input surfaces. */
    BOOL input = message == WM_CTLCOLOREDIT || message == WM_CTLCOLORLISTBOX
        || (message == WM_CTLCOLORSTATIC && GesherHostIsClass((HWND)lparam, L"Edit"));
    SetTextColor(dc, message == WM_CTLCOLORSTATIC
        && GetDlgCtrlID((HWND)lparam) == brand_id
        ? GesherHostAccentColor(theme) : GesherHostTextColor(theme));
    SetBkColor(dc, theme->high_contrast ? GetSysColor(COLOR_WINDOW)
               : input ? GESHER_HOST_ROLE(theme, SURFACE) : GESHER_HOST_ROLE(theme, SURFACE_RAISED));
    return (INT_PTR)(input ? GesherHostInput(theme) : GesherHostSurface(theme));
  }
  if (message == WM_DRAWITEM && lparam != 0) {
    const DRAWITEMSTRUCT* item = (const DRAWITEMSTRUCT*)lparam;
    if (item->CtlType == ODT_BUTTON) {
      GesherHostDrawButton(item, theme);
      return TRUE;
    }
  }
  return FALSE;
}

/* Gesher's icon for a host dialog's title bar and taskbar button: gesher.ico
 * beside the module holding this code. The installer puts it in the same
 * folder as gesher-launch.exe and libgesher_account_crypto.so. Each module
 * compiles its own copy of this static function, so its address names that
 * module. Without the file the dialog keeps working, just without an icon. */
typedef struct {
  HICON big_icon;
  HICON small_icon;
} GesherHostIcons;

static inline void GesherHostLoadIcons(GesherHostIcons* icons) {
  icons->big_icon = NULL;
  icons->small_icon = NULL;
  HMODULE module = NULL;
  if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS
                          | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                          (LPCWSTR)(UINT_PTR)&GesherHostLoadIcons, &module)) return;
  WCHAR path[MAX_PATH + 16];
  DWORD length = GetModuleFileNameW(module, path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return;
  WCHAR* name = path;
  for (WCHAR* at = path; *at; ++at) if (*at == L'\\' || *at == L'/') name = at + 1;
  const WCHAR file[] = L"gesher.ico";
  for (SIZE_T i = 0; i < sizeof(file) / sizeof(file[0]); ++i) name[i] = file[i];
  icons->big_icon = (HICON)LoadImageW(NULL, path, IMAGE_ICON,
      GetSystemMetrics(SM_CXICON), GetSystemMetrics(SM_CYICON), LR_LOADFROMFILE);
  icons->small_icon = (HICON)LoadImageW(NULL, path, IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_LOADFROMFILE);
}

/* DS_MODALFRAME hides only the default icon, not one set with WM_SETICON. */
static inline void GesherHostSetIcons(HWND dialog, const GesherHostIcons* icons) {
  if (icons->big_icon != NULL)
    SendMessageW(dialog, WM_SETICON, ICON_BIG, (LPARAM)icons->big_icon);
  if (icons->small_icon != NULL)
    SendMessageW(dialog, WM_SETICON, ICON_SMALL, (LPARAM)icons->small_icon);
}

/* WM_SETICON does not take ownership: free once the dialog is gone. */
static inline void GesherHostFreeIcons(GesherHostIcons* icons) {
  if (icons->big_icon != NULL) DestroyIcon(icons->big_icon);
  if (icons->small_icon != NULL) DestroyIcon(icons->small_icon);
  icons->big_icon = NULL;
  icons->small_icon = NULL;
}

static inline HWND GesherHostControl(HWND dialog, DWORD extra, const WCHAR* klass,
                                      const WCHAR* text, DWORD style, int id,
                                      int x, int y, int width, int height) {
  RECT bounds = {x, y, x + width, y + height};
  if (!MapDialogRect(dialog, &bounds)) return NULL;
  HWND control = CreateWindowExW(extra, klass, text, WS_CHILD | WS_VISIBLE | style,
      bounds.left, bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top,
      dialog, (HMENU)(INT_PTR)id, GetModuleHandleW(NULL), NULL);
  if (control != NULL)
    SendMessageW(control, WM_SETFONT, SendMessageW(dialog, WM_GETFONT, 0, 0), FALSE);
  return control;
}

typedef struct {
  const WCHAR* title;
  const WCHAR* message;
  const WCHAR* positive;
  const WCHAR* negative;
  BOOL rtl;
  UINT icon;
  BOOL accepted;
  HFONT heading_font;
  HICON icon_image;
  GesherHostTheme theme;
  GesherHostIcons icons;
} GesherHostPromptState;

/* The MessageBox icon kinds a host prompt may show (MB_ICONERROR, ...). */
static inline LPCWSTR GesherHostIconResource(UINT icon) {
  switch (icon & MB_ICONMASK) {
    case MB_ICONERROR: return MAKEINTRESOURCEW(32513); /* IDI_ERROR */
    case MB_ICONQUESTION: return MAKEINTRESOURCEW(32514); /* IDI_QUESTION */
    case MB_ICONWARNING: return MAKEINTRESOURCEW(32515); /* IDI_WARNING */
    case MB_ICONINFORMATION: return MAKEINTRESOURCEW(32516); /* IDI_INFORMATION */
    default: return NULL;
  }
}

/* Load the system icon at the window's DPI (a non-shared copy, owned by the
 * prompt) and show it; called at creation and again after a DPI change. */
static inline void GesherHostSetIcon(HWND dialog, GesherHostPromptState* state) {
  LPCWSTR resource = GesherHostIconResource(state->icon);
  HWND control = GetDlgItem(dialog, GESHER_HOST_MESSAGE_ICON);
  if (resource == NULL || control == NULL) return;
  HDC screen = GetDC(NULL);
  int dpi = GesherHostDpi(dialog, screen);
  if (screen != NULL) ReleaseDC(NULL, screen);
  int size = MulDiv(32, dpi, 96);
  /* System icons load only shared (at the system size); re-extract the copy at
   * this DPI from the original resource, keeping the plain copy as a fallback. */
  HICON shared = (HICON)LoadImageW(NULL, resource, IMAGE_ICON, 0, 0, LR_SHARED | LR_DEFAULTSIZE);
  if (shared == NULL) return;
  HICON image = (HICON)CopyImage(shared, IMAGE_ICON, size, size, LR_COPYFROMRESOURCE);
  if (image == NULL) image = (HICON)CopyImage(shared, IMAGE_ICON, 0, 0, 0);
  if (image == NULL) return;
  SendMessageW(control, STM_SETICON, (WPARAM)image, 0);
  if (state->icon_image != NULL) DestroyIcon(state->icon_image);
  state->icon_image = image;
}

/* Windows EDIT controls use CRLF line breaks; do not mutate input or embed it in
 * a resource template. The window copies this buffer synchronously at creation. */
static inline WCHAR* GesherHostEditCopy(const WCHAR* text) {
  /* Keep the dialog visible for very long (e.g. launch failure) text: show the
   * beginning and mark the cut instead of failing to present anything. */
  SIZE_T length = wcslen(text), extra = 0;
  BOOL cut = length > 32000;
  if (cut) {
    length = 32000;
    if (IS_HIGH_SURROGATE(text[length - 1])) --length;
  }
  for (SIZE_T i = 0; i < length; ++i)
    if (text[i] == L'\n' && (i == 0 || text[i - 1] != L'\r')) ++extra;
  WCHAR* buffer = (WCHAR*)HeapAlloc(GetProcessHeap(), 0,
      (length + extra + 2) * sizeof(WCHAR));
  if (buffer == NULL) return NULL;
  SIZE_T at = 0;
  for (SIZE_T i = 0; i < length; ++i) {
    if (text[i] == L'\n' && (i == 0 || text[i - 1] != L'\r')) buffer[at++] = L'\r';
    buffer[at++] = text[i];
  }
  if (cut) buffer[at++] = 0x2026; /* HORIZONTAL ELLIPSIS */
  buffer[at] = 0;
  return buffer;
}

static inline INT_PTR CALLBACK GesherHostPromptProc(HWND dialog, UINT message,
                                              WPARAM wparam, LPARAM lparam) {
  GesherHostPromptState* state = (GesherHostPromptState*)GetWindowLongPtrW(dialog, DWLP_USER);
  if (message == WM_INITDIALOG) {
    state = (GesherHostPromptState*)lparam;
    SetWindowLongPtrW(dialog, DWLP_USER, (LONG_PTR)state);
    GesherHostThemeInit(&state->theme, dialog);
    DWORD reading = state->rtl ? WS_EX_RTLREADING : 0;
    DWORD align = state->rtl ? SS_RIGHT : SS_LEFT;
    WCHAR* copy = GesherHostEditCopy(state->message);
    if (copy == NULL) { EndDialog(dialog, IDCANCEL); return FALSE; }
    /* The body font first: the message is measured with the font it is shown in. */
    GesherHostApplyFonts(dialog, &state->theme);
    /* Text that fits is ordinary dialog text, which screen readers announce
     * with the dialog like a message box; longer text gets a scrolling,
     * selectable read-only box instead of overflowing. A short message gets a
     * dialog that is only as tall as it needs, up to the 124-unit box. */
    /* Like MessageBox, an error/question icon leads the message (on the right
     * for right-to-left text) and the message takes the remaining width. */
    BOOL has_icon = GesherHostIconResource(state->icon) != NULL;
    int text_x = has_icon && !state->rtl ? 44 : 16;
    int text_width = has_icon ? 272 : 300;
    HWND icon = has_icon
        ? GesherHostControl(dialog, 0, L"STATIC", L"", SS_ICON | SS_CENTERIMAGE,
            GESHER_HOST_MESSAGE_ICON, state->rtl ? 296 : 16, 44, 20, 20) : NULL;
    RECT area = {text_x, 44, text_x + text_width, 168};
    RECT unit = {0, 0, 0, 8};
    BOOL fits = FALSE;
    int text_units = 124;
    HDC dc = MapDialogRect(dialog, &area) && MapDialogRect(dialog, &unit) ? GetDC(dialog) : NULL;
    if (dc != NULL) {
      HFONT measure = state->theme.body != NULL ? state->theme.body : (HFONT)SendMessageW(dialog, WM_GETFONT, 0, 0);
      HGDIOBJ old_font = SelectObject(dc, measure);
      RECT need = {0, 0, area.right - area.left, 0};
      DrawTextW(dc, copy, -1, &need, DT_CALCRECT | DT_WORDBREAK | DT_EDITCONTROL
                | DT_NOPREFIX | (state->rtl ? DT_RTLREADING : 0));
      fits = need.right <= area.right - area.left && need.bottom <= area.bottom - area.top;
      if (fits && unit.bottom > 0) {
        /* Pixels to dialog units (8 vertical units are unit.bottom pixels), rounded up. */
        text_units = (need.bottom * 8 + unit.bottom - 1) / unit.bottom + 4;
        if (text_units < 16) text_units = 16;
        if (text_units > 124) text_units = 124;
      }
      SelectObject(dc, old_font);
      ReleaseDC(dialog, dc);
    }
    const int buttons_top = 44 + text_units + 14;
    HWND heading = GesherHostControl(dialog, reading, L"STATIC", state->title,
        align, GESHER_HOST_MESSAGE_HEADING, 16, 14, 300, 24);
    HWND details = fits
        ? GesherHostControl(dialog, reading, L"STATIC", copy,
            align | SS_NOPREFIX | SS_EDITCONTROL, GESHER_HOST_MESSAGE_TEXT,
            text_x, 44, text_width, text_units)
        : GesherHostControl(dialog, reading, L"EDIT", copy,
            ES_READONLY | ES_MULTILINE | ES_AUTOVSCROLL | WS_VSCROLL | WS_BORDER
            | WS_TABSTOP | (state->rtl ? ES_RIGHT : ES_LEFT),
            GESHER_HOST_MESSAGE_TEXT, text_x, 44, text_width, text_units);
    SecureZeroMemory(copy, (wcslen(copy) + 1) * sizeof(WCHAR));
    HeapFree(GetProcessHeap(), 0, copy);
    /* Create Deny first so Tab order follows the on-screen order. */
    HWND deny = state->negative != NULL
        ? GesherHostControl(dialog, 0, L"BUTTON", state->negative,
            WS_TABSTOP | BS_OWNERDRAW, IDCANCEL, 134, buttons_top, 86, 24) : NULL;
    HWND accept = GesherHostControl(dialog, 0, L"BUTTON", state->positive,
        WS_TABSTOP | BS_OWNERDRAW, state->negative ? IDYES : IDOK, 230, buttons_top, 86, 24);
    /* The icon is decorative: a notice is still shown if only it fails. */
    (void)icon;
    if (!heading || !details || !accept || (state->negative && !deny)) {
      EndDialog(dialog, IDCANCEL);
      return FALSE;
    }
    GesherHostApplyFonts(dialog, &state->theme);
    GesherHostSetFont(heading, &state->heading_font, 145, FW_SEMIBOLD);
    GesherHostSetIcon(dialog, state);
    GesherHostThemeControls(dialog, &state->theme);
    {
      /* Fit the window to the content, keeping its center. */
      RECT client = {0, 0, 332, buttons_top + 24 + 14};
      RECT now_window, now_client;
      if (MapDialogRect(dialog, &client) && GetWindowRect(dialog, &now_window)
          && GetClientRect(dialog, &now_client)) {
        int frame_height = (now_window.bottom - now_window.top) - (now_client.bottom - now_client.top);
        int height = client.bottom + frame_height;
        int center = now_window.top + (now_window.bottom - now_window.top) / 2;
        SetWindowPos(dialog, NULL, now_window.left, center - height / 2,
                     now_window.right - now_window.left, height, SWP_NOZORDER | SWP_NOACTIVATE);
      }
    }
    SendMessageW(dialog, DM_SETDEFID, deny ? IDCANCEL : IDOK, 0);
    GesherHostSetIcons(dialog, &state->icons);
    // A host prompt may originate on a background system-server thread. Request
    // the foreground once, but never keep the dialog permanently topmost.
    if (!SetForegroundWindow(dialog)) {
      FLASHWINFO flash = {sizeof(flash), dialog, FLASHW_TRAY, 3, 0};
      FlashWindowEx(&flash);
    }
    SetFocus(deny ? deny : accept);
    /* The system sound MessageBox plays for the same icon kind. Without an
     * icon kind the prompt stays silent (no production caller uses that). */
    if (has_icon) MessageBeep(state->icon & MB_ICONMASK);
    return FALSE;
  }
  if (state == NULL) return FALSE;
  if (message == WM_DESTROY) {
    if (state->heading_font != NULL) DeleteObject(state->heading_font);
    if (state->icon_image != NULL) {
      SendDlgItemMessageW(dialog, GESHER_HOST_MESSAGE_ICON, STM_SETICON, 0, 0);
      DestroyIcon(state->icon_image);
    }
    GesherHostThemeDispose(&state->theme);
    SetWindowLongPtrW(dialog, DWLP_USER, 0);
    return TRUE;
  }
  if (message == GESHER_HOST_REFONT) {
    GesherHostApplyFonts(dialog, &state->theme);
    GesherHostSetFont(GetDlgItem(dialog, GESHER_HOST_MESSAGE_HEADING),
                      &state->heading_font, 145, FW_SEMIBOLD);
    GesherHostSetIcon(dialog, state);
    return TRUE;
  }
  if (message == WM_CLOSE) { EndDialog(dialog, IDCANCEL); return TRUE; }
  if (message == WM_COMMAND) {
    int command = LOWORD(wparam);
    if (command == IDCANCEL || command == IDYES || command == IDOK) {
      state->accepted = command == IDYES || (command == IDOK && state->negative == NULL);
      EndDialog(dialog, command);
      return TRUE;
    }
  }
  return GesherHostThemeEvent(dialog, &state->theme, message, wparam, lparam,
                              GESHER_HOST_MESSAGE_HEADING);
}

/* A no/deny result (including Esc, X, and creation failures) is always false.
 * For informational windows, the caller ignores the return value. `icon` is a
 * MessageBox icon kind (MB_ICONERROR, MB_ICONQUESTION, ...) or 0 for none; it
 * selects the system icon and sound, as MessageBox does. */
static inline BOOL GesherHostPrompt(const WCHAR* title, const WCHAR* message,
                                     const WCHAR* positive, const WCHAR* negative,
                                     BOOL rtl, HWND owner, UINT icon) {
  if (title == NULL || message == NULL || positive == NULL) return FALSE;
  GesherHostPromptState state;
  ZeroMemory(&state, sizeof(state));
  state.title = title;
  state.message = message;
  state.positive = positive;
  state.negative = negative;
  state.rtl = rtl;
  state.icon = icon;
  union { DWORD align; WORD words[256]; } buffer = {0};
  DLGTEMPLATE* layout = (DLGTEMPLATE*)buffer.words;
  layout->style = WS_POPUP | WS_CAPTION | WS_SYSMENU | DS_MODALFRAME | DS_CENTER | DS_SETFONT;
  layout->dwExtendedStyle = rtl ? WS_EX_RTLREADING : 0;
  layout->cx = 332;
  layout->cy = 218;
  WORD* at = (WORD*)(layout + 1);
  *at++ = 0;
  *at++ = 0;
  SIZE_T chars = wcslen(title) + 1;
  const WCHAR font[] = L"Segoe UI";
  if ((SIZE_T)(at - buffer.words) + chars + 1 + sizeof(font) / sizeof(font[0])
      > sizeof(buffer.words) / sizeof(buffer.words[0])) return FALSE;
  for (SIZE_T i = 0; i < chars; ++i) *at++ = title[i];
  *at++ = 9;
  for (SIZE_T i = 0; i < sizeof(font) / sizeof(font[0]); ++i) *at++ = font[i];
  GesherHostLoadIcons(&state.icons);
  DialogBoxIndirectParamW(GetModuleHandleW(NULL), layout, owner, GesherHostPromptProc,
                          (LPARAM)&state);
  GesherHostFreeIcons(&state.icons);
  return state.accepted;
}
#endif /* GESHER_HOST_DIALOG_THEME_H */
