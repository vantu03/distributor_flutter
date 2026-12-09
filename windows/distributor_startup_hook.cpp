#include <windows.h>

#include <cctype>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>

namespace {

constexpr size_t kLogRingCapacity = 256;
constexpr size_t kMaxLevelLength = 31;
constexpr size_t kMaxMessageLength = 2047;
constexpr size_t kVersionBufferSize = 128;

using VpkcAppRunFn = void (*)(void*);
using VpkcSetAutoApplyFn = void (*)(bool);
using VpkcHookCallbackFn = void (*)(void*, const char*);
using VpkcSetHookFn = void (*)(VpkcHookCallbackFn);
using VpkcLogCallbackFn = void (*)(void*, const char*, const char*);
using VpkcSetLoggerFn = void (*)(VpkcLogCallbackFn, void*);
using DartLogListenerFn = void (*)(char*, char*);

struct BufferedLogEntry {
  char level[kMaxLevelLength + 1];
  char message[kMaxMessageLength + 1];
};

struct BridgeState {
  std::mutex mutex;
  bool logger_installed = false;
  uint8_t auto_hook_ran = 0;
  uint8_t is_first_run = 0;
  uint8_t is_restarted = 0;
  uint8_t auto_apply_disabled = 0;
  char first_run_version[kVersionBufferSize] = {};
  char restarted_version[kVersionBufferSize] = {};
  DartLogListenerFn log_listener = nullptr;
  BufferedLogEntry log_ring[kLogRingCapacity] = {};
  size_t log_head = 0;
  size_t log_count = 0;
};

BridgeState& GetBridgeState() {
  static BridgeState* state = new BridgeState();
  return *state;
}

void CopyTruncated(char* dest, size_t dest_size, const char* src) {
  if (dest_size == 0) return;
  if (src == nullptr) {
    dest[0] = '\0';
    return;
  }
  const size_t max_copy = dest_size - 1;
  size_t len = 0;
  while (len < max_copy && src[len] != '\0') {
    ++len;
  }
  if (len > 0) {
    std::memcpy(dest, src, len);
  }
  dest[len] = '\0';
}

char* AllocCopyCapped(const char* src, size_t max_len) {
  const char* safe = src != nullptr ? src : "";
  size_t len = 0;
  while (len < max_len && safe[len] != '\0') {
    ++len;
  }
  char* copy = static_cast<char*>(std::malloc(len + 1));
  if (copy == nullptr) {
    return nullptr;
  }
  if (len > 0) {
    std::memcpy(copy, safe, len);
  }
  copy[len] = '\0';
  return copy;
}

bool IsEnvPresent(const char* name) {
  char* value = nullptr;
  size_t len = 0;
  if (_dupenv_s(&value, &len, name) == 0 && value != nullptr) {
    std::free(value);
    return true;
  }
  return false;
}

bool IsEnvFlagTruthy(const char* name) {
  char* value = nullptr;
  size_t len = 0;
  if (_dupenv_s(&value, &len, name) != 0 || value == nullptr) {
    return false;
  }
  std::string lower;
  for (const unsigned char* p = reinterpret_cast<const unsigned char*>(value);
       *p != '\0'; ++p) {
    lower.push_back(static_cast<char>(std::tolower(*p)));
  }
  std::free(value);
  if (lower.empty()) {
    return false;
  }
  return lower != "0" && lower != "false" && lower != "no" && lower != "off";
}

HMODULE LoadVelopackDll() {
  wchar_t exe_path[MAX_PATH * 4];
  const auto capacity =
      static_cast<DWORD>(sizeof(exe_path) / sizeof(exe_path[0]));
  const DWORD written = GetModuleFileNameW(nullptr, exe_path, capacity);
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

void DistributorLogTrampoline(void* /*user_data*/, const char* level,
                              const char* message) {
  BridgeState& state = GetBridgeState();
  std::lock_guard<std::mutex> lock(state.mutex);

  const size_t slot =
      state.log_count < kLogRingCapacity
          ? (state.log_head + state.log_count) % kLogRingCapacity
          : state.log_head;
  if (state.log_count < kLogRingCapacity) {
    ++state.log_count;
  } else {
    state.log_head = (state.log_head + 1) % kLogRingCapacity;
  }
  CopyTruncated(state.log_ring[slot].level, sizeof(state.log_ring[slot].level),
                level);
  CopyTruncated(state.log_ring[slot].message,
                sizeof(state.log_ring[slot].message), message);

  if (state.log_listener != nullptr) {
    char* owned_level = AllocCopyCapped(level, kMaxLevelLength);
    char* owned_message = AllocCopyCapped(message, kMaxMessageLength);
    if (owned_level != nullptr && owned_message != nullptr) {
      state.log_listener(owned_level, owned_message);
    } else {
      std::free(owned_level);
      std::free(owned_message);
    }
  }
}

void DistributorOnFirstRun(void* /*user_data*/, const char* version) {
  BridgeState& state = GetBridgeState();
  std::lock_guard<std::mutex> lock(state.mutex);
  state.is_first_run = 1;
  CopyTruncated(state.first_run_version, sizeof(state.first_run_version),
                version);
}

void DistributorOnRestarted(void* /*user_data*/, const char* version) {
  BridgeState& state = GetBridgeState();
  std::lock_guard<std::mutex> lock(state.mutex);
  state.is_restarted = 1;
  CopyTruncated(state.restarted_version, sizeof(state.restarted_version),
                version);
}

bool EnsureNativeLoggerInstalled(HMODULE mod) {
  BridgeState& state = GetBridgeState();
  {
    std::lock_guard<std::mutex> lock(state.mutex);
    if (state.logger_installed) {
      return true;
    }
  }
  HMODULE handle = mod;
  if (handle == nullptr) {
    handle = GetModuleHandleW(L"velopack_libc.dll");
  }
  if (handle == nullptr) {
    handle = LoadVelopackDll();
  }
  if (handle == nullptr) {
    return false;
  }
  auto set_logger = reinterpret_cast<VpkcSetLoggerFn>(
      GetProcAddress(handle, "vpkc_set_logger"));
  if (set_logger == nullptr) {
    return false;
  }
  set_logger(&DistributorLogTrampoline, nullptr);
  std::lock_guard<std::mutex> lock(state.mutex);
  state.logger_installed = true;
  return true;
}

struct DistributorAutoStartupHook {
  DistributorAutoStartupHook() {
    if (IsEnvPresent("VELOPACK_DISABLE_AUTO_HOOK")) {
      return;
    }
    HMODULE mod = LoadVelopackDll();
    if (mod == nullptr) {
      return;
    }

    EnsureNativeLoggerInstalled(mod);

    if (IsEnvFlagTruthy("VELOPACK_DISABLE_AUTO_APPLY")) {
      auto set_auto_apply = reinterpret_cast<VpkcSetAutoApplyFn>(
          GetProcAddress(mod, "vpkc_app_set_auto_apply_on_startup"));
      if (set_auto_apply != nullptr) {
        set_auto_apply(false);
      }
      BridgeState& state = GetBridgeState();
      std::lock_guard<std::mutex> lock(state.mutex);
      state.auto_apply_disabled = 1;
    }

    auto set_first_run = reinterpret_cast<VpkcSetHookFn>(
        GetProcAddress(mod, "vpkc_app_set_hook_first_run"));
    auto set_restarted = reinterpret_cast<VpkcSetHookFn>(
        GetProcAddress(mod, "vpkc_app_set_hook_restarted"));
    if (set_first_run != nullptr) {
      set_first_run(&DistributorOnFirstRun);
    }
    if (set_restarted != nullptr) {
      set_restarted(&DistributorOnRestarted);
    }

    auto app_run =
        reinterpret_cast<VpkcAppRunFn>(GetProcAddress(mod, "vpkc_app_run"));
    if (app_run != nullptr) {
      app_run(nullptr);
      BridgeState& state = GetBridgeState();
      std::lock_guard<std::mutex> lock(state.mutex);
      state.auto_hook_ran = 1;
    }

    if (set_first_run != nullptr) {
      set_first_run(nullptr);
    }
    if (set_restarted != nullptr) {
      set_restarted(nullptr);
    }
  }
};

DistributorAutoStartupHook g_distributor_auto_startup_hook;

}  // namespace

extern "C" {

typedef struct distributor_startup_state_t {
  uint8_t auto_hook_ran;
  uint8_t is_first_run;
  uint8_t is_restarted;
  uint8_t auto_apply_disabled;
  char first_run_version[kVersionBufferSize];
  char restarted_version[kVersionBufferSize];
} distributor_startup_state_t;

__declspec(dllexport) void distributor_flutter_get_startup_state(
    distributor_startup_state_t* out_state) {
  if (out_state == nullptr) return;
  BridgeState& state = GetBridgeState();
  std::lock_guard<std::mutex> lock(state.mutex);
  out_state->auto_hook_ran = state.auto_hook_ran;
  out_state->is_first_run = state.is_first_run;
  out_state->is_restarted = state.is_restarted;
  out_state->auto_apply_disabled = state.auto_apply_disabled;
  std::memcpy(out_state->first_run_version, state.first_run_version,
              kVersionBufferSize);
  std::memcpy(out_state->restarted_version, state.restarted_version,
              kVersionBufferSize);
}

__declspec(dllexport) uint8_t distributor_flutter_set_log_listener(
    DartLogListenerFn listener, uint8_t replay_buffered) {
  if (listener != nullptr && !EnsureNativeLoggerInstalled(nullptr)) {
    return 0;
  }
  BridgeState& state = GetBridgeState();
  std::lock_guard<std::mutex> lock(state.mutex);
  state.log_listener = listener;
  if (listener != nullptr && replay_buffered != 0) {
    for (size_t i = 0; i < state.log_count; ++i) {
      const size_t idx = (state.log_head + i) % kLogRingCapacity;
      char* owned_level =
          AllocCopyCapped(state.log_ring[idx].level, kMaxLevelLength);
      char* owned_message =
          AllocCopyCapped(state.log_ring[idx].message, kMaxMessageLength);
      if (owned_level != nullptr && owned_message != nullptr) {
        listener(owned_level, owned_message);
      } else {
        std::free(owned_level);
        std::free(owned_message);
      }
    }
  }
  return 1;
}

__declspec(dllexport) void distributor_flutter_free_string(char* str) {
  std::free(str);
}

}  // extern "C"
