#include "my_application.h"

int main(int argc, char** argv) {
  // GTK3's Wayland EGL path finds no config on Mesa >= 26.3 (no GLES1), so
  // Flutter gets no GL context and renders black. GLX via XWayland works.
  // GDK_BACKEND=wayland still overrides this.
  gdk_set_allowed_backends("x11,wayland");
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
