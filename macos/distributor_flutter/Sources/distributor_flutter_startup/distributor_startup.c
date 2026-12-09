#include "distributor_flutter_startup.h"

#include <ctype.h>
#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define DISTRIBUTOR_LOG_RING_CAPACITY 256
#define DISTRIBUTOR_MAX_LEVEL_LENGTH 31
#define DISTRIBUTOR_MAX_MESSAGE_LENGTH 2047
#define DISTRIBUTOR_VERSION_BUFFER_SIZE 128

typedef void (*vpkc_app_run_fn)(void*);
typedef void (*vpkc_set_auto_apply_fn)(bool);
typedef void (*vpkc_hook_callback_fn)(void*, const char*);
typedef void (*vpkc_set_hook_fn)(vpkc_hook_callback_fn);
typedef void (*vpkc_log_callback_fn)(void*, const char*, const char*);
typedef void (*vpkc_set_logger_fn)(vpkc_log_callback_fn, void*);

typedef struct distributor_buffered_log_entry_t {
  char level[DISTRIBUTOR_MAX_LEVEL_LENGTH + 1];
  char message[DISTRIBUTOR_MAX_MESSAGE_LENGTH + 1];
} distributor_buffered_log_entry_t;

static pthread_mutex_t g_bridge_mutex = PTHREAD_MUTEX_INITIALIZER;
static bool g_logger_installed = false;
static distributor_startup_state_t g_startup_state = {0};
static distributor_dart_log_listener_t g_log_listener = NULL;
static distributor_buffered_log_entry_t
    g_log_ring[DISTRIBUTOR_LOG_RING_CAPACITY];
static size_t g_log_head = 0;
static size_t g_log_count = 0;

static void copy_truncated(char* dest, size_t dest_size, const char* src) {
  if (dest_size == 0) return;
  if (src == NULL) {
    dest[0] = '\0';
    return;
  }
  size_t max_copy = dest_size - 1;
  size_t len = 0;
  while (len < max_copy && src[len] != '\0') {
    ++len;
  }
  if (len > 0) {
    memcpy(dest, src, len);
  }
  dest[len] = '\0';
}

static char* alloc_copy_capped(const char* src, size_t max_len) {
  const char* safe = src != NULL ? src : "";
  size_t len = 0;
  while (len < max_len && safe[len] != '\0') {
    ++len;
  }
  char* copy = (char*)malloc(len + 1);
  if (copy == NULL) {
    return NULL;
  }
  if (len > 0) {
    memcpy(copy, safe, len);
  }
  copy[len] = '\0';
  return copy;
}

static bool is_env_flag_truthy(const char* name) {
  const char* raw = getenv(name);
  if (raw == NULL || raw[0] == '\0') {
    return false;
  }
  char lower[16];
  size_t i = 0;
  while (i < sizeof(lower) - 1 && raw[i] != '\0') {
    lower[i] = (char)tolower((unsigned char)raw[i]);
    ++i;
  }
  lower[i] = '\0';
  return strcmp(lower, "0") != 0 && strcmp(lower, "false") != 0 &&
         strcmp(lower, "no") != 0 && strcmp(lower, "off") != 0;
}

static void* open_velopack_dylib(void) {
  const char* rpath_candidates[] = {
      "@rpath/velopack_libc.framework/velopack_libc",
      "@rpath/libvelopack_libc.dylib",
      "@rpath/velopack_libc_osx.dylib",
  };
  for (size_t i = 0; i < sizeof(rpath_candidates) / sizeof(rpath_candidates[0]);
       ++i) {
    void* handle = dlopen(rpath_candidates[i], RTLD_NOW | RTLD_GLOBAL);
    if (handle != NULL) {
      return handle;
    }
  }

  uint32_t size = 0;
  _NSGetExecutablePath(NULL, &size);
  if (size == 0 || size > PATH_MAX * 2) {
    return NULL;
  }
  char* exe_path = (char*)malloc(size);
  if (exe_path == NULL) {
    return NULL;
  }
  void* result = NULL;
  if (_NSGetExecutablePath(exe_path, &size) == 0) {
    char* slash = strrchr(exe_path, '/');
    if (slash != NULL) {
      *slash = '\0';
      const char* rel_candidates[] = {
          "/../Frameworks/velopack_libc.framework/velopack_libc",
          "/../Frameworks/libvelopack_libc.dylib",
          "/../Frameworks/velopack_libc_osx.dylib",
      };
      for (size_t i = 0;
           i < sizeof(rel_candidates) / sizeof(rel_candidates[0]); ++i) {
        size_t need = strlen(exe_path) + strlen(rel_candidates[i]) + 1;
        char* full = (char*)malloc(need);
        if (full != NULL) {
          snprintf(full, need, "%s%s", exe_path, rel_candidates[i]);
          result = dlopen(full, RTLD_NOW | RTLD_GLOBAL);
          free(full);
          if (result != NULL) {
            break;
          }
        }
      }
    }
  }
  free(exe_path);
  return result;
}

static void distributor_log_trampoline(void* user_data, const char* level,
                                       const char* message) {
  (void)user_data;
  pthread_mutex_lock(&g_bridge_mutex);

  size_t slot = g_log_count < DISTRIBUTOR_LOG_RING_CAPACITY
                    ? (g_log_head + g_log_count) % DISTRIBUTOR_LOG_RING_CAPACITY
                    : g_log_head;
  if (g_log_count < DISTRIBUTOR_LOG_RING_CAPACITY) {
    ++g_log_count;
  } else {
    g_log_head = (g_log_head + 1) % DISTRIBUTOR_LOG_RING_CAPACITY;
  }
  copy_truncated(g_log_ring[slot].level, sizeof(g_log_ring[slot].level), level);
  copy_truncated(g_log_ring[slot].message, sizeof(g_log_ring[slot].message),
                 message);

  if (g_log_listener != NULL) {
    char* owned_level = alloc_copy_capped(level, DISTRIBUTOR_MAX_LEVEL_LENGTH);
    char* owned_message =
        alloc_copy_capped(message, DISTRIBUTOR_MAX_MESSAGE_LENGTH);
    if (owned_level != NULL && owned_message != NULL) {
      g_log_listener(owned_level, owned_message);
    } else {
      free(owned_level);
      free(owned_message);
    }
  }

  pthread_mutex_unlock(&g_bridge_mutex);
}

static void distributor_on_first_run(void* user_data, const char* version) {
  (void)user_data;
  pthread_mutex_lock(&g_bridge_mutex);
  g_startup_state.is_first_run = 1;
  copy_truncated(g_startup_state.first_run_version,
                 DISTRIBUTOR_VERSION_BUFFER_SIZE, version);
  pthread_mutex_unlock(&g_bridge_mutex);
}

static void distributor_on_restarted(void* user_data, const char* version) {
  (void)user_data;
  pthread_mutex_lock(&g_bridge_mutex);
  g_startup_state.is_restarted = 1;
  copy_truncated(g_startup_state.restarted_version,
                 DISTRIBUTOR_VERSION_BUFFER_SIZE, version);
  pthread_mutex_unlock(&g_bridge_mutex);
}

static bool ensure_native_logger_installed(void* handle) {
  pthread_mutex_lock(&g_bridge_mutex);
  bool already = g_logger_installed;
  pthread_mutex_unlock(&g_bridge_mutex);
  if (already) {
    return true;
  }

  vpkc_set_logger_fn set_logger = NULL;
  if (handle != NULL) {
    set_logger = (vpkc_set_logger_fn)dlsym(handle, "vpkc_set_logger");
  } else {
    set_logger = (vpkc_set_logger_fn)dlsym(RTLD_DEFAULT, "vpkc_set_logger");
    if (set_logger == NULL) {
      void* lib = open_velopack_dylib();
      if (lib != NULL) {
        set_logger = (vpkc_set_logger_fn)dlsym(lib, "vpkc_set_logger");
      }
    }
  }
  if (set_logger == NULL) {
    return false;
  }
  set_logger(&distributor_log_trampoline, NULL);

  pthread_mutex_lock(&g_bridge_mutex);
  g_logger_installed = true;
  pthread_mutex_unlock(&g_bridge_mutex);
  return true;
}

__attribute__((constructor)) static void
distributor_flutter_early_startup_hook(void) {
  if (getenv("VELOPACK_DISABLE_AUTO_HOOK") != NULL) {
    return;
  }
  void* handle = open_velopack_dylib();
  if (handle == NULL) {
    return;
  }

  ensure_native_logger_installed(handle);

  if (is_env_flag_truthy("VELOPACK_DISABLE_AUTO_APPLY")) {
    vpkc_set_auto_apply_fn set_auto_apply = (vpkc_set_auto_apply_fn)dlsym(
        handle, "vpkc_app_set_auto_apply_on_startup");
    if (set_auto_apply != NULL) {
      set_auto_apply(false);
    }
    pthread_mutex_lock(&g_bridge_mutex);
    g_startup_state.auto_apply_disabled = 1;
    pthread_mutex_unlock(&g_bridge_mutex);
  }

  vpkc_set_hook_fn set_first_run =
      (vpkc_set_hook_fn)dlsym(handle, "vpkc_app_set_hook_first_run");
  vpkc_set_hook_fn set_restarted =
      (vpkc_set_hook_fn)dlsym(handle, "vpkc_app_set_hook_restarted");
  if (set_first_run != NULL) {
    set_first_run(&distributor_on_first_run);
  }
  if (set_restarted != NULL) {
    set_restarted(&distributor_on_restarted);
  }

  vpkc_app_run_fn app_run = (vpkc_app_run_fn)dlsym(handle, "vpkc_app_run");
  if (app_run != NULL) {
    app_run(NULL);
    pthread_mutex_lock(&g_bridge_mutex);
    g_startup_state.auto_hook_ran = 1;
    pthread_mutex_unlock(&g_bridge_mutex);
  }

  if (set_first_run != NULL) {
    set_first_run(NULL);
  }
  if (set_restarted != NULL) {
    set_restarted(NULL);
  }
}

__attribute__((used)) __attribute__((visibility("default"))) void
distributor_flutter_get_startup_state(distributor_startup_state_t* out_state) {
  if (out_state == NULL) return;
  pthread_mutex_lock(&g_bridge_mutex);
  memcpy(out_state, &g_startup_state, sizeof(distributor_startup_state_t));
  pthread_mutex_unlock(&g_bridge_mutex);
}

__attribute__((used)) __attribute__((visibility("default"))) uint8_t
distributor_flutter_set_log_listener(distributor_dart_log_listener_t listener,
                                     uint8_t replay_buffered) {
  if (listener != NULL && !ensure_native_logger_installed(NULL)) {
    return 0;
  }
  pthread_mutex_lock(&g_bridge_mutex);
  g_log_listener = listener;
  if (listener != NULL && replay_buffered != 0) {
    for (size_t i = 0; i < g_log_count; ++i) {
      size_t idx = (g_log_head + i) % DISTRIBUTOR_LOG_RING_CAPACITY;
      char* owned_level =
          alloc_copy_capped(g_log_ring[idx].level, DISTRIBUTOR_MAX_LEVEL_LENGTH);
      char* owned_message = alloc_copy_capped(g_log_ring[idx].message,
                                              DISTRIBUTOR_MAX_MESSAGE_LENGTH);
      if (owned_level != NULL && owned_message != NULL) {
        listener(owned_level, owned_message);
      } else {
        free(owned_level);
        free(owned_message);
      }
    }
  }
  pthread_mutex_unlock(&g_bridge_mutex);
  return 1;
}

__attribute__((used)) __attribute__((visibility("default"))) void
distributor_flutter_free_string(char* str) {
  free(str);
}

__attribute__((used)) __attribute__((visibility("default"))) void
distributor_flutter_startup_keepalive(void) {
  volatile uintptr_t keep_get_state =
      (uintptr_t)&distributor_flutter_get_startup_state;
  volatile uintptr_t keep_set_logger =
      (uintptr_t)&distributor_flutter_set_log_listener;
  volatile uintptr_t keep_free_string =
      (uintptr_t)&distributor_flutter_free_string;
  (void)keep_get_state;
  (void)keep_set_logger;
  (void)keep_free_string;
}
