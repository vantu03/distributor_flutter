#include "include/velopack_desktop/velopack_desktop_plugin.h"

#include <dlfcn.h>
#include <limits.h>
#include <unistd.h>

#include <cstdlib>
#include <string>

namespace {

using VpkcAppRunFn = void (*)(void*);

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

__attribute__((constructor))
static void VelopackDesktopEarlyStartupHook() {
  if (std::getenv("VELOPACK_DISABLE_AUTO_HOOK") != nullptr) {
    return;
  }
  void* handle = OpenVelopackLib();
  if (handle == nullptr) {
    return;
  }
  auto app_run =
      reinterpret_cast<VpkcAppRunFn>(dlsym(handle, "vpkc_app_run"));
  if (app_run != nullptr) {
    app_run(nullptr);
  }
}

}  // namespace

struct _VelopackDesktopPlugin {
  GObject parent_instance;
};

G_DEFINE_TYPE(VelopackDesktopPlugin, velopack_desktop_plugin, G_TYPE_OBJECT)

static void velopack_desktop_plugin_class_init(
    VelopackDesktopPluginClass* klass) {}

static void velopack_desktop_plugin_init(VelopackDesktopPlugin* self) {}

void velopack_desktop_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  (void)registrar;
}
