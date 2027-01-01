#define XUTIL_DEFINE_FUNCTIONS
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/XTest.h>
#include <stdlib.h>
#include <string.h>
#include <png.h>

// Only the private Xvfb display is passed here. SDL creates one visible
// top-level window per test, centered at (40, 90) at its initial size.
static inline int resizeApplication(Display *display, int width, int height) {
    Window root, parent, *windows;
    unsigned int count;
    if (!XQueryTree(display, DefaultRootWindow(display), &root, &parent, &windows, &count)) return 0;
    int resized = 0;
    for (unsigned int i = 0; i < count; i++) {
        XWindowAttributes attributes;
        if (XGetWindowAttributes(display, windows[i], &attributes) &&
            attributes.map_state == IsViewable && attributes.width > 300) {
            XMoveResizeWindow(display, windows[i], 40, 90, width, height);
            resized++;
        }
    }
    if (windows) XFree(windows);
    XSync(display, 0);
    return resized;
}

static inline int saveCapture(XImage *frame, const char *path) {
    if (frame->bits_per_pixel != 32 || frame->byte_order != LSBFirst || frame->red_mask != 0xff0000) return 0;
    png_image image = {0};
    image.version = PNG_IMAGE_VERSION;
    image.width = frame->width;
    image.height = frame->height;
    image.format = PNG_FORMAT_BGR;
    unsigned char *rgb = malloc(PNG_IMAGE_SIZE(image));
    if (!rgb) return 0;
    for (int y = 0; y < frame->height; y++) {
        for (int x = 0; x < frame->width; x++) {
            memcpy(rgb + (y * frame->width + x) * 3, frame->data + y * frame->bytes_per_line + x * 4, 3);
        }
    }
    int success = png_image_write_to_file(&image, path, 0, rgb, 0, NULL);
    free(rgb);
    return success;
}
