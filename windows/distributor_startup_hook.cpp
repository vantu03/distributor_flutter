#include <windows.h>

#include <cstdlib>
#include <string>

namespace {

using VpkcAppRunFn = void (*)(void*);

bool IsAutoHookDisabled() {
  char* value = nullptr;
  size_t len = 0;
  if (_dupenv_s(&value, &len, "VELOPACK_DISABLE_AUTO_HOOK") == 0 &&
      value != nullptr) {
    std::free(value);
    return true;
  }
  return false;
}

HMODULE LoadVelopackDll() {
  wchar_t exe_path[MAX_PATH * 4];
  const DWORD written = GetModuleFileNameW(
      nullptr, exe_path, static_cast<DWORD>(sizeof(exe_path) / sizeof(wchar_t)));
  if (written > 0) {
    std::wstring dir(exe_path, written);
    const auto sep = dir.find_last_of(L"\\/");
    if (sep != std::wstring::npos) {
      dir.resize(sep + 1);
      const std::wstring candidate = dir + L"velopack_libc.dll";
      if (HMODULE mod = LoadLibraryW(candidate.c_str())) {
        return mod;
      }
    }
  }
  return LoadLibraryW(L"velopack_libc.dll");
}

struct DistributorAutoStartupHook {
  DistributorAutoStartupHook() {
    if (IsAutoHookDisabled()) {
      return;
    }
    HMODULE mod = LoadVelopackDll();
    if (mod == nullptr) {
      return;
    }
    auto app_run =
        reinterpret_cast<VpkcAppRunFn>(GetProcAddress(mod, "vpkc_app_run"));
    if (app_run != nullptr) {
      app_run(nullptr);
    }
  }
};

DistributorAutoStartupHook g_distributor_auto_startup_hook;

}  // namespace
