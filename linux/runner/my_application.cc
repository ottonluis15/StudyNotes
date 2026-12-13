#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "../../native/desktop_pen.h"

static gboolean capture_pen(GSignalInvocationHint*, guint count,
                            const GValue* values, gpointer data) {
  if (count < 2) return TRUE;
  auto* event = static_cast<GdkEvent*>(g_value_get_boxed(&values[1]));
  auto* view = GTK_WIDGET(data);
  if (!event || !gtk_widget_get_realized(view)) return TRUE;
  if (event->type != GDK_MOTION_NOTIFY && event->type != GDK_BUTTON_PRESS &&
      event->type != GDK_BUTTON_RELEASE) return TRUE;
  auto* device = gdk_event_get_source_device(event);
  if (!device) return TRUE;
  const auto source = gdk_device_get_source(device);
  if (source != GDK_SOURCE_PEN && source != GDK_SOURCE_ERASER) return TRUE;
  double x, y, pressure, tilt_x = 0, tilt_y = 0;
  if (!gdk_event_get_root_coords(event, &x, &y)) return TRUE;
  int ox, oy;
  gdk_window_get_origin(gtk_widget_get_window(view), &ox, &oy);
  int scale = gtk_widget_get_scale_factor(view);
  int p = gdk_event_get_axis(event, GDK_AXIS_PRESSURE, &pressure)
              ? static_cast<int>(pressure * 1023) : 1024;
  gdk_event_get_axis(event, GDK_AXIS_XTILT, &tilt_x);
  gdk_event_get_axis(event, GDK_AXIS_YTILT, &tilt_y);
  study_pen::record((x-ox)*scale, (y-oy)*scale, p,
      static_cast<int>(tilt_x*90), static_cast<int>(tilt_y*90), source == GDK_SOURCE_ERASER);
  return TRUE;
}

static void release_pen_hook(GtkWidget*, gpointer data) {
  g_signal_remove_emission_hook(g_signal_lookup("event", GTK_TYPE_WIDGET),
                                static_cast<gulong>(GPOINTER_TO_SIZE(data)));
}

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "study_notes");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));
  auto hook = g_signal_add_emission_hook(g_signal_lookup("event", GTK_TYPE_WIDGET),
      0, capture_pen, view, nullptr);
  g_signal_connect(view, "destroy", G_CALLBACK(release_pen_hook), GSIZE_TO_POINTER(hook));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
