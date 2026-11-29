// Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
//
// בדיקה אבחונית ל-#469: למה ההרשמה לאירועי העלות של Network List Manager נכשלת ב-CI עם
// CONNECT_E_CANNOTCONNECT (0x80040202). היא לא משנה הגדרות ולא מחליפה את בדיקת המוצר: היא
// מדפיסה, לכל צירוף של דירה (MTA או STA), ממשק אירועים ומאזין, את התוצאה של FindConnectionPoint
// ושל Advise, ואת מצב Network List Manager במכונה. הפלט הוא שורות PROBE ו-INFO, והיציאה תמיד 0.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ocidl.h>
#include <netlistmgr.h>
#include <stdio.h>
#include <thread>

namespace {

// מאזין שמממש רק IUnknown: מספיק כדי לבדוק אם Advise מתקבל, והוא מבוטל מיד.
struct BareSink final : IUnknown {
  IID iid;
  LONG refs = 1;
  explicit BareSink(const IID& i) : iid(i) {}
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID r, void** o) override {
    if (r == IID_IUnknown || r == iid) { *o = this; AddRef(); return S_OK; }
    *o = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs); }
  ULONG STDMETHODCALLTYPE Release() override {
    LONG n = InterlockedDecrement(&refs);
    if (!n) delete this;
    return n;
  }
};

// מאזין אמיתי של INetworkConnectionCostEvents, כמו זה של #469.
struct CostSink final : INetworkConnectionCostEvents {
  LONG refs = 1;
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID r, void** o) override {
    if (r == IID_IUnknown || r == __uuidof(INetworkConnectionCostEvents)) { *o = this; AddRef(); return S_OK; }
    *o = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs); }
  ULONG STDMETHODCALLTYPE Release() override {
    LONG n = InterlockedDecrement(&refs);
    if (!n) delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE ConnectionCostChanged(GUID, NLM_CONNECTION_COST) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE ConnectionDataPlanStatusChanged(GUID) override { return S_OK; }
};

struct Case {
  const char* apartment;
  DWORD flags;
  const char* iface;
  IID iid;
  bool real_sink;
};

void RunCase(const Case& c) {
  HRESULT init = CoInitializeEx(nullptr, c.flags);
  if (FAILED(init)) {
    printf("PROBE apartment=%s iface=%s sink=%s init=0x%08lx\n", c.apartment, c.iface,
           c.real_sink ? "real" : "bare", static_cast<unsigned long>(init));
    return;
  }
  IConnectionPointContainer* container = nullptr;
  IConnectionPoint* point = nullptr;
  HRESULT create = CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL,
                                    IID_IConnectionPointContainer, reinterpret_cast<void**>(&container));
  HRESULT find = E_FAIL, advise = E_FAIL;
  DWORD cookie = 0;
  if (SUCCEEDED(create)) find = container->FindConnectionPoint(c.iid, &point);
  if (SUCCEEDED(find)) {
    IUnknown* sink = c.real_sink ? static_cast<IUnknown*>(new CostSink()) : static_cast<IUnknown*>(new BareSink(c.iid));
    advise = point->Advise(sink, &cookie);
    if (SUCCEEDED(advise)) point->Unadvise(cookie);
    sink->Release();
  }
  printf("PROBE apartment=%s iface=%s sink=%s create=0x%08lx find=0x%08lx advise=0x%08lx\n", c.apartment, c.iface,
         c.real_sink ? "real" : "bare", static_cast<unsigned long>(create), static_cast<unsigned long>(find),
         static_cast<unsigned long>(advise));
  if (point) point->Release();
  if (container) container->Release();
  CoUninitialize();
}

void DescribeConnections() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  INetworkListManager* manager = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL, IID_INetworkListManager,
                                reinterpret_cast<void**>(&manager));
  printf("INFO NetworkListManager create=0x%08lx\n", static_cast<unsigned long>(hr));
  if (SUCCEEDED(hr)) {
    NLM_CONNECTIVITY connectivity = NLM_CONNECTIVITY_DISCONNECTED;
    hr = manager->GetConnectivity(&connectivity);
    printf("INFO GetConnectivity hr=0x%08lx value=0x%x\n", static_cast<unsigned long>(hr), static_cast<unsigned>(connectivity));
    IEnumNetworkConnections* connections = nullptr;
    hr = manager->GetNetworkConnections(&connections);
    int count = 0;
    if (SUCCEEDED(hr)) {
      INetworkConnection* connection = nullptr;
      ULONG fetched = 0;
      while (connections->Next(1, &connection, &fetched) == S_OK && fetched == 1) {
        ++count;
        INetworkConnectionCost* cost = nullptr;
        HRESULT qi = connection->QueryInterface(__uuidof(INetworkConnectionCost), reinterpret_cast<void**>(&cost));
        DWORD value = 0;
        HRESULT got = SUCCEEDED(qi) ? cost->GetCost(&value) : qi;
        printf("INFO connection %d: cost interface=0x%08lx GetCost=0x%08lx value=0x%lx\n", count,
               static_cast<unsigned long>(qi), static_cast<unsigned long>(got), static_cast<unsigned long>(value));
        if (cost) cost->Release();
        connection->Release();
      }
      connections->Release();
    }
    printf("INFO GetNetworkConnections hr=0x%08lx connections=%d\n", static_cast<unsigned long>(hr), count);
    manager->Release();
  }
  CoUninitialize();
}

}  // namespace

int main() {
  const Case cases[] = {
      {"MTA", COINIT_MULTITHREADED, "INetworkConnectionCostEvents", __uuidof(INetworkConnectionCostEvents), false},
      {"MTA", COINIT_MULTITHREADED, "INetworkConnectionCostEvents", __uuidof(INetworkConnectionCostEvents), true},
      {"STA", COINIT_APARTMENTTHREADED, "INetworkConnectionCostEvents", __uuidof(INetworkConnectionCostEvents), false},
      {"STA", COINIT_APARTMENTTHREADED, "INetworkConnectionCostEvents", __uuidof(INetworkConnectionCostEvents), true},
      {"MTA", COINIT_MULTITHREADED, "INetworkCostManagerEvents", __uuidof(INetworkCostManagerEvents), false},
      {"STA", COINIT_APARTMENTTHREADED, "INetworkCostManagerEvents", __uuidof(INetworkCostManagerEvents), false},
      {"MTA", COINIT_MULTITHREADED, "INetworkListManagerEvents", __uuidof(INetworkListManagerEvents), false},
      {"STA", COINIT_APARTMENTTHREADED, "INetworkListManagerEvents", __uuidof(INetworkListManagerEvents), false},
  };
  for (const Case& c : cases) {
    std::thread worker([&c] { RunCase(c); });
    worker.join();
  }
  std::thread info(DescribeConnections);
  info.join();
  return 0;
}
