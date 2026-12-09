#include "include/distributor_flutter/distributor_flutter_plugin.h"

#include <dlfcn.h>
#include <limits.h>
#include <unistd.h>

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

bool IsEnvFlagTruthy(const char* name) {
  const char* raw = std::getenv(name);
  if (raw == nullptr || raw[0] == '\0') {
    return false;
  }
  std::string lower;
  for (const unsigned char* p = reinterpret_cast<const unsigned char*>(raw);
       *p != '\0'; ++p) {
    lower.push_back(static_cast<char>(std::tolower(*p)));
  }
  return lower != "0" && lower != "false" && lower != "no" && lower != "off";
}

std::string DirnameOf(const std::string& path) {
  const auto slash = path.find_last_of('/');
  if (slash == std::string::npos) return {};
  return path.substr(0, slash);
}

void* OpenVelopackLib() {
  Dl_info info{};
  if (dladdr(reinterpret_cast<const void*>(&OpenVelopackLib), &info) != 0 &&
      info.dli_fname != nullptr) {
    const std::string dir = DirnameOf(info.dli_fname);
    if (!dir.empty()) {
      const std::string candidate = dir + "/libvelopack_libc.so";
      if (void* h = dlopen(candidate.c_str(), RTLD_NOW | RTLD_GLOBAL)) {
        return h;
      }
    }
  }

  char exe_buf[PATH_MAX];
  const ssize_t len = readlink("/proc/self/exe", exe_buf, sizeof(exe_buf) - 1);
  if (len > 0) {
    exe_buf[len] = '\0';
    const std::string dir = DirnameOf(std::string(exe_buf));
    if (!dir.empty()) {
      const std::string candidate = dir + "/lib/libvelopack_libc.so";
      if (void* h = dlopen(candidate.c_str(), RTLD_NOW | RTLD_GLOBAL)) {
        return h;
      }
    }
  }

  return dlopen("libvelopack_libc.so", RTLD_NOW | RTLD_GLOBAL);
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

bool EnsureNativeLoggerInstalled(void* handle) {
  BridgeState& state = GetBridgeState();
  {
    std::lock_guard<std::mutex> lock(state.mutex);
    if (state.logger_installed) {
      return true;
    }
  }
  VpkcSetLoggerFn set_logger = nullptr;
  if (handle != nullptr) {
    set_logger =
        reinterpret_cast<VpkcSetLoggerFn>(dlsym(handle, "vpkc_set_logger"));
  } else {
#ifdef RTLD_DEFAULT
    set_logger = reinterpret_cast<VpkcSetLoggerFn>(
        dlsym(RTLD_DEFAULT, "vpkc_set_logger"));
#endif
    if (set_logger == nullptr) {
      void* lib = OpenVelopackLib();
      if (lib != nullptr) {
        set_logger =
            reinterpret_cast<VpkcSetLoggerFn>(dlsym(lib, "vpkc_set_logger"));
      }
    }
  }
  if (set_logger == nullptr) {
    return false;
  }
  set_logger(&DistributorLogTrampoline, nullptr);
  std::lock_guard<std::mutex> lock(state.mutex);
  state.logger_installed = true;
  return true;
}

__attribute__((constructor)) static void DistributorFlutterEarlyStartupHook() {
  if (std::getenv("VELOPACK_DISABLE_AUTO_HOOK") != nullptr) {
    return;
  }
  void* handle = OpenVelopackLib();
  if (handle == nullptr) {
    return;
  }

  EnsureNativeLoggerInstalled(handle);

  const bool disable_auto_apply =
      IsEnvFlagTruthy("VELOPACK_DISABLE_AUTO_APPLY");
  if (disable_auto_apply) {
    auto set_auto_apply = reinterpret_cast<VpkcSetAutoApplyFn>(
        dlsym(handle, "vpkc_app_set_auto_apply_on_startup"));
    if (set_auto_apply != nullptr) {
      set_auto_apply(false);
    }
    BridgeState& state = GetBridgeState();
    std::lock_guard<std::mutex> lock(state.mutex);
    state.auto_apply_disabled = 1;
  }

  auto set_first_run = reinterpret_cast<VpkcSetHookFn>(
      dlsym(handle, "vpkc_app_set_hook_first_run"));
  auto set_restarted = reinterpret_cast<VpkcSetHookFn>(
      dlsym(handle, "vpkc_app_set_hook_restarted"));
  if (set_first_run != nullptr) {
    set_first_run(&DistributorOnFirstRun);
  }
  if (set_restarted != nullptr) {
    set_restarted(&DistributorOnRestarted);
  }

  auto app_run =
      reinterpret_cast<VpkcAppRunFn>(dlsym(handle, "vpkc_app_run"));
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

FLUTTER_PLUGIN_EXPORT void distributor_flutter_get_startup_state(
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

FLUTTER_PLUGIN_EXPORT uint8_t distributor_flutter_set_log_listener(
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

FLUTTER_PLUGIN_EXPORT void distributor_flutter_free_string(char* str) {
  std::free(str);
}

}  // extern "C"

struct _DistributorFlutterPlugin {
  GObject parent_instance;
};

G_DEFINE_TYPE(DistributorFlutterPlugin, distributor_flutter_plugin,
              G_TYPE_OBJECT)

static void distributor_flutter_plugin_class_init(
    DistributorFlutterPluginClass* klass) {}

static void distributor_flutter_plugin_init(DistributorFlutterPlugin* self) {}

void distributor_flutter_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  (void)registrar;
}
