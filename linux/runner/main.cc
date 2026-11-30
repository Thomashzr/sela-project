#include <glib.h>

#include "my_application.h"

int main(int argc, char** argv) {
  // Workaround for Flutter 3.50 Linux Wayland FlViewRendererSubsurface timeout
  // (slow startup / black window on tiling compositors such as niri).
  // Prefer X11/XWayland when DISPLAY is available unless the user explicitly
  // set GDK_BACKEND, falling back to Wayland otherwise.
  if (g_getenv("GDK_BACKEND") == nullptr && g_getenv("DISPLAY") != nullptr) {
    g_setenv("GDK_BACKEND", "x11,wayland", FALSE);
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
