// Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
//
// תצוגה מקדימה של מסגרת החלון וסרגל "חזור", לביקורת עם צילומי מסך.
//
// יוצר חלונות עליונים אמיתיים (WS_OVERLAPPEDWINDOW), עם אותן פונקציות מסגרת של המוצר
// (compat/hwui/window/window_frame.h): חישוב השטח, ה-hit-test, הציור של הסרגל והכותרת.
// באזור הלקוח מצויר מסך דמה של אפליקציה, לשם הקשר בלבד. כל צילום הוא החלון כולו, כולל
// הכותרת של DWM. המצב הכהה נקבע בערך AppsUseLightTheme של המשתמש כמו ש-Windows קובע
// אותו, וחוזר למה שהיה בסוף. ניגודיות גבוהה מדומה בקביעת המראה ישירות (הצבעים הם צבעי
// המערכת של הריצה, לא ערכת ניגודיות גבוהה אמיתית).
//
// עם -DPREVIEW_BEFORE הכלי נבנה מול window_frame.h הישן (גרסה 1.2.2), לתמונות "לפני".
//
// שימוש: window-frame-preview.exe תיקיית_פלט
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdio>
#include <string>
#ifdef PREVIEW_BEFORE
#include "window_frame_before.h"
#else
#include "../../compat/hwui/window/window_frame.h"
#endif

namespace view = gesher::window_presentation;

namespace {

constexpr wchar_t kPersonalize[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr wchar_t kBackStateProp[] = L"PreviewBackState";
constexpr wchar_t kDarkProp[] = L"PreviewAppDark";

std::wstring g_directory;
int g_captured = 0;
int g_failures = 0;
// ניגודיות גבוהה מדומה: Windows שולח WM_SETTINGCHANGE אחרי שהכלי כותב לרישום, וה-handler (כמו במוצר)
// קורא מחדש את המראה האמיתי. במצב המדומה המראה הכפוי נשמר.
#ifndef PREVIEW_BEFORE
bool g_forced_contrast = false;
#endif

// מצב הכהה/בהיר של מסך הדמה: לפי החלון (לא לפי הרישום), כדי שהחלפה חיה לא תשנה אותו.
LRESULT CALLBACK Proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
  switch (msg) {
    case WM_NCCALCSIZE:
    case WM_NCHITTEST:
      return view::FrameMessage(hwnd, msg, wparam, lparam);
    case WM_NCPAINT:
    case WM_NCACTIVATE: {
      const LRESULT r = DefWindowProcW(hwnd, msg, wparam, lparam);
      view::PaintBackBar(hwnd, static_cast<int>(reinterpret_cast<intptr_t>(GetPropW(hwnd, kBackStateProp))));
      return r;
    }
#ifndef PREVIEW_BEFORE
    case WM_SETTINGCHANGE:
      // אותו טיפול כמו ב-Window::HandleMessage של המוצר.
      if (view::IsThemeSettingChange(wparam, lparam)) {
        view::RefreshFrameLook();
        if (g_forced_contrast) view::FrameLookBits().store(view::EncodeFrameLook(view::FrameLook{false, true}));
        view::ApplyFrameCaption(hwnd, view::CurrentFrameLook());
        view::PaintBackBar(hwnd, static_cast<int>(reinterpret_cast<intptr_t>(GetPropW(hwnd, kBackStateProp))));
      }
      return DefWindowProcW(hwnd, msg, wparam, lparam);
#endif
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC dc = BeginPaint(hwnd, &ps);
      RECT client;
      GetClientRect(hwnd, &client);
      const bool dark = GetPropW(hwnd, kDarkProp) != nullptr;
      // מסך דמה של אפליקציית אנדרואיד: רקע, סרגל כותרת ושלוש שורות. לא חלק מהמוצר.
      const COLORREF background = dark ? RGB(0x1b, 0x1b, 0x1b) : RGB(0xff, 0xff, 0xff);
      const COLORREF bar = dark ? RGB(0x2c, 0x2c, 0x2c) : RGB(0xe8, 0xea, 0xed);
      const COLORREF text = dark ? RGB(0x4a, 0x4a, 0x4a) : RGB(0xc9, 0xcd, 0xd2);
      HBRUSH brush = CreateSolidBrush(background);
      FillRect(dc, &client, brush);
      DeleteObject(brush);
      const int dip = MulDiv(1, static_cast<int>(GetDpiForWindow(hwnd)), 96);
      RECT header = {0, 0, client.right, 56 * dip};
      brush = CreateSolidBrush(bar);
      FillRect(dc, &header, brush);
      DeleteObject(brush);
      brush = CreateSolidBrush(text);
      for (int row = 0; row < 3; ++row) {
        RECT line = {24 * dip, (96 + row * 40) * dip, client.right - (row == 2 ? 120 : 24) * dip, (112 + row * 40) * dip};
        FillRect(dc, &line, brush);
      }
      DeleteObject(brush);
      EndPaint(hwnd, &ps);
      return 0;
    }
    default:
      return DefWindowProcW(hwnd, msg, wparam, lparam);
  }
}

void Pump(DWORD milliseconds) {
  const ULONGLONG end = GetTickCount64() + milliseconds;
  MSG message;
  while (GetTickCount64() < end) {
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&message);
      DispatchMessageW(&message);
    }
    Sleep(10);
  }
}

// מצלם את החלון כולו, כולל שורת הכותרת, ל-BMP של 32 ביט.
bool Capture(HWND window, const std::wstring& name) {
  RECT bounds;
  if (!GetWindowRect(window, &bounds)) return false;
  const int width = bounds.right - bounds.left, height = bounds.bottom - bounds.top;
  if (width <= 0 || height <= 0) return false;
  HDC screen = GetDC(nullptr);
  HDC memory = CreateCompatibleDC(screen);
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* pixels = nullptr;
  HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  bool ok = false;
  if (bitmap != nullptr && pixels != nullptr) {
    HGDIOBJ old = SelectObject(memory, bitmap);
    // PW_RENDERFULLCONTENT (2): גם מה ש-DWM מצייר, כמו צבע הכותרת.
    if (PrintWindow(window, memory, 2)) {
      for (int i = 0; i < width * height; ++i) static_cast<DWORD*>(pixels)[i] |= 0xff000000u;
      const std::wstring path = g_directory + L"\\" + name + L".bmp";
      HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (file != INVALID_HANDLE_VALUE) {
        BITMAPFILEHEADER header = {};
        const DWORD size = static_cast<DWORD>(width) * static_cast<DWORD>(height) * 4;
        DWORD written = 0;
        header.bfType = 0x4d42;
        header.bfOffBits = sizeof(header) + sizeof(info.bmiHeader);
        header.bfSize = header.bfOffBits + size;
        ok = WriteFile(file, &header, sizeof(header), &written, nullptr) &&
             WriteFile(file, &info.bmiHeader, sizeof(info.bmiHeader), &written, nullptr) &&
             WriteFile(file, pixels, size, &written, nullptr) && written == size;
        CloseHandle(file);
      }
    }
    SelectObject(memory, old);
  }
  if (bitmap != nullptr) DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(nullptr, screen);
  return ok;
}

void SetAppsLight(DWORD light) {
  HKEY key;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kPersonalize, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    RegSetValueExW(key, L"AppsUseLightTheme", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&light), sizeof(light));
    RegCloseKey(key);
  }
}

// חלון בגודל Android של 360 על 480 dip באזור הלקוח, ואחריו הסרגל, כמו ב-Window::Run.
HWND OpenWindow(bool dark) {
  auto frame = view::BuildInitialFrame(false, 360, 480);
  HWND hwnd = CreateWindowExW(0, L"GesherFramePreview", L"מוביט", frame.style, 80, 60, frame.bounds.right - frame.bounds.left,
                              frame.bounds.bottom - frame.bounds.top, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  if (hwnd == nullptr) return nullptr;
  if (dark) SetPropW(hwnd, kDarkProp, reinterpret_cast<HANDLE>(1));
  const RECT bounds = view::ClientFrameRect(hwnd, false, 360, 480);
  SetWindowPos(hwnd, nullptr, 0, 0, bounds.right - bounds.left, bounds.bottom - bounds.top,
               SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
#ifndef PREVIEW_BEFORE
  view::ApplyFrameCaption(hwnd, view::CurrentFrameLook());
#endif
  ShowWindow(hwnd, SW_SHOW);
  SetForegroundWindow(hwnd);
  return hwnd;
}

void SetState(HWND hwnd, int state) {
  if (state != 0) {
    SetPropW(hwnd, kBackStateProp, reinterpret_cast<HANDLE>(static_cast<intptr_t>(state)));
  } else {
    RemovePropW(hwnd, kBackStateProp);
  }
  view::PaintBackBar(hwnd, state);
}

void Shoot(HWND hwnd, const std::wstring& name) {
  Pump(700);
  // DWM מצייר מחדש את אזור הכותרת אחרי הציור הראשון; מציירים שוב את הסרגל, ואז מצלמים.
  view::PaintBackBar(hwnd, static_cast<int>(reinterpret_cast<intptr_t>(GetPropW(hwnd, kBackStateProp))));
  Pump(200);
  if (Capture(hwnd, name)) {
    ++g_captured;
    wprintf(L"צולם: %ls\n", name.c_str());
  } else {
    ++g_failures;
    fwprintf(stderr, L"הצילום נכשל: %ls\n", name.c_str());
  }
}

const wchar_t* StateName(int state) { return state == 2 ? L"pressed" : state == 1 ? L"hot" : L"idle"; }

}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc != 2) {
    fwprintf(stderr, L"שימוש: window-frame-preview.exe תיקיית_פלט\n");
    return 2;
  }
  // הלוג בעברית: פלט UTF-8, כדי שלא יוצג כסימני שאלה.
  _setmode(_fileno(stdout), _O_U8TEXT);
  _setmode(_fileno(stderr), _O_U8TEXT);
  g_directory = argv[1];
  CreateDirectoryW(g_directory.c_str(), nullptr);
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  WNDCLASSW wc = {};
  wc.lpfnWndProc = Proc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  wc.lpszClassName = L"GesherFramePreview";
  if (!RegisterClassW(&wc)) return 3;

  DWORD original = 1, size = sizeof(original);
  const bool had = RegGetValueW(HKEY_CURRENT_USER, kPersonalize, L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &original, &size) ==
                   ERROR_SUCCESS;
#ifdef PREVIEW_BEFORE
  const std::wstring prefix = L"before-";
  const int modes = 2;  // הקוד הישן לא מכיר ניגודיות גבוהה
#else
  const std::wstring prefix = L"";
  const int modes = 3;
#endif
  for (int mode = 0; mode < modes; ++mode) {
    const bool dark = mode == 1;
    const wchar_t* modeName = mode == 0 ? L"light" : mode == 1 ? L"dark" : L"contrast";
    SetAppsLight(dark ? 0 : 1);
#ifndef PREVIEW_BEFORE
    g_forced_contrast = mode == 2;
    if (g_forced_contrast) {
      view::FrameLookBits().store(view::EncodeFrameLook(view::FrameLook{false, true}));
    } else {
      view::RefreshFrameLook();
    }
#endif
    for (int state = 0; state < 3; ++state) {
      HWND hwnd = OpenWindow(dark);
      if (hwnd == nullptr) {
        ++g_failures;
        fwprintf(stderr, L"לא נפתח חלון: %ls\n", modeName);
        continue;
      }
      SetState(hwnd, state);
      Shoot(hwnd, prefix + L"frame-" + modeName + L"-" + StateName(state));
      DestroyWindow(hwnd);
      Pump(100);
    }
  }

#ifndef PREVIEW_BEFORE
  g_forced_contrast = false;
  // החלפה חיה: החלון נפתח באחד המצבים, Windows מחליף את ההגדרה והחלון מתעדכן בלי להיפתח מחדש.
  for (int direction = 0; direction < 2; ++direction) {
    const bool toDark = direction == 0;
    SetAppsLight(toDark ? 1 : 0);
    view::RefreshFrameLook();
    HWND hwnd = OpenWindow(!toDark);
    if (hwnd == nullptr) {
      ++g_failures;
      continue;
    }
    Pump(500);
    SetAppsLight(toDark ? 0 : 1);
    // Windows שולח את ההודעה לכל החלונות העליונים כשהערכה מתחלפת.
    SendMessageW(hwnd, WM_SETTINGCHANGE, 0, reinterpret_cast<LPARAM>(L"ImmersiveColorSet"));
    Shoot(hwnd, toDark ? L"live-light-to-dark" : L"live-dark-to-light");
    DestroyWindow(hwnd);
    Pump(100);
  }
#endif

  if (had) {
    SetAppsLight(original);
  } else {
    HKEY key;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kPersonalize, 0, KEY_SET_VALUE, &key) == ERROR_SUCCESS) {
      RegDeleteValueW(key, L"AppsUseLightTheme");
      RegCloseKey(key);
    }
  }
  wprintf(L"סך הצילומים: %d, כשלים: %d\n", g_captured, g_failures);
#ifdef PREVIEW_BEFORE
  const int expected = 6;
#else
  const int expected = 11;
#endif
  return g_failures == 0 && g_captured >= expected ? 0 : 1;
}
