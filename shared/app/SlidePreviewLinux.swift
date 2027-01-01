#if os(Linux) && canImport(ShakerMedia)
import Foundation
import Glibc
import ShakerMedia

/// Remove when Isomer's Linux thumbnail API resamples the pixels too.
/// Until then, handing SDL the original would decode it on the UI thread.
enum LinuxSlidePreview {
    static func resized(_ data: Data, width: Int, height: Int) -> Data? {
        guard (1...2048).contains(width), (1...2048).contains(height),
              (try? SlideElement.imageSize(data)) != nil, let render else { return nil }
        return data.withUnsafeBytes { render($0, Int32(width), Int32(height)) }
    }

    // GdkPixbuf is optional. Keep one handle for the lifetime of its registered
    // GObject types. GIO, GObject and GLib are dependencies of this library.
    private static let render: (@Sendable (UnsafeRawBufferPointer, Int32, Int32) -> Data?)? = {
        guard let library = dlopen("libgdk_pixbuf-2.0.so.0", RTLD_NOW | RTLD_LOCAL) else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let address = dlsym(library, name) else { return nil }
            return unsafeBitCast(address, to: type)
        }

        typealias Release = @convention(c) (UnsafeMutableRawPointer?) -> Void
        typealias Input = @convention(c) (UnsafeRawPointer?, Int, Release?) -> OpaquePointer?
        typealias Decode = @convention(c) (OpaquePointer, Int32, Int32, Int32, OpaquePointer?,
                                           UnsafeMutablePointer<OpaquePointer?>?) -> OpaquePointer?
        typealias Dimension = @convention(c) (OpaquePointer) -> Int32
        typealias Strings = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
        typealias Encode = @convention(c) (OpaquePointer, Strings, UnsafeMutablePointer<UInt>,
                                           UnsafePointer<CChar>, Strings?, Strings?,
                                           UnsafeMutablePointer<OpaquePointer?>?) -> Int32
        typealias Unref = @convention(c) (OpaquePointer) -> Void
        guard let input = symbol("g_memory_input_stream_new_from_data", Input.self),
              let decode = symbol("gdk_pixbuf_new_from_stream_at_scale", Decode.self),
              let getWidth = symbol("gdk_pixbuf_get_width", Dimension.self),
              let getHeight = symbol("gdk_pixbuf_get_height", Dimension.self),
              let encode = symbol("gdk_pixbuf_save_to_bufferv", Encode.self),
              let unref = symbol("g_object_unref", Unref.self),
              let release = symbol("g_free", Release.self) else {
            dlclose(library)
            return nil
        }

        return { bytes, width, height in
            // The stream borrows the caller's bytes only inside withUnsafeBytes.
            guard let stream = input(bytes.baseAddress, bytes.count, nil) else { return nil }
            defer { unref(stream) }
            guard let image = decode(stream, width, height, 0, nil, nil) else { return nil }
            defer { unref(image) }
            guard getWidth(image) == width, getHeight(image) == height else { return nil }

            var buffer: UnsafeMutablePointer<CChar>?
            var size: UInt = 0
            defer { release(buffer) }
            guard encode(image, &buffer, &size, "png", nil, nil, nil) != 0,
                  let buffer, size > 0, size <= 17 * 1024 * 1024 else { return nil }
            return Data(bytes: buffer, count: Int(size))
        }
    }()
}
#endif
