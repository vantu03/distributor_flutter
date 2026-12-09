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
  const auto capacity =
      static_cast<DWORD>(sizeof(exe_path) / sizeof(exe_path[0]));
  const DWORD written = GetModuleFileNameW(
      nullptr, exe_path, capacity);
  if (written == 0 || written >= capacity) {
    return nullptr;
  }
  std::wstring dir(exe_path, written);
  const auto sep = dir.find_last_of(L"\\/");
  if (sep == std::wstring::npos) {
    return nullptr;
  }
  dir.resize(sep + 1);
  const std::wstring candidate = dir + L"velopack_libc.dll";
  return LoadLibraryExW(candidate.c_str(), nullptr,
                        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                            LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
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
