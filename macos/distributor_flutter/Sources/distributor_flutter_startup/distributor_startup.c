#include "distributor_flutter_startup.h"

#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*vpkc_app_run_fn)(void*);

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

__attribute__((constructor))
static void distributor_flutter_early_startup_hook(void) {
  if (getenv("VELOPACK_DISABLE_AUTO_HOOK") != NULL) {
    return;
  }
  void* handle = open_velopack_dylib();
  if (handle == NULL) {
    return;
  }
  vpkc_app_run_fn app_run = (vpkc_app_run_fn)dlsym(handle, "vpkc_app_run");
  if (app_run != NULL) {
    app_run(NULL);
  }
}

void distributor_flutter_startup_keepalive(void) {}
