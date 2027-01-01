#if os(Linux) && canImport(ShakerMedia)
import Foundation
import Glibc
import ShakerMedia

/// Process the file once, before asking for confirmation. Never reopen the
/// path after the user has reviewed the image.
struct LinuxImageSelection: Sendable {
    let name: String
    let data: Data
    let image: RGBImage

    enum Failure: LocalizedError {
        case format, decoder

        var errorDescription: String? {
            switch self {
            case .format: "Choose a 24-bit BMP, PNG or JPEG up to 4 MiB."
            case .decoder: "Install GdkPixbuf to import PNG or JPEG, or choose a 24-bit BMP."
            }
        }
    }

    init(path: String) throws {
        let url = try NativeOfficeFiles.localURL(path)
        name = url.lastPathComponent
        let bytes: Data
        do { bytes = try NativeOfficeFiles.read(url, format: .image) }
        catch OfficeFileIssue.size { throw Failure.format }
        if bytes.starts(with: "BM".utf8) {
            image = try RGBImage(bmp: bytes)
            data = bytes
        } else {
            image = try LinuxSlidePreview.image(bytes)
            data = image.bmp()
        }
    }
}

/// Remove when Isomer's Linux thumbnail API resamples the pixels too.
/// Until then, handing SDL the original would decode it on the UI thread.
enum LinuxSlidePreview {
    static func resized(_ data: Data, width: Int, height: Int) -> Data? {
        guard (1...2048).contains(width), (1...2048).contains(height),
              (try? SlideElement.imageSize(data)) != nil, let render else { return nil }
        let result = data.withUnsafeBytes { render($0, Int32(width), Int32(height), .thumbnail) }
        guard case .png(let bytes) = result else { return nil }
        return bytes
    }

    /// Like ImageIO on Apple platforms, retain the aspect ratio and flatten
    /// alpha on white. Decoding is restricted to a bounded PNG or JPEG.
    static func image(_ bytes: Data) throws -> RGBImage {
        guard let size = try? SlideElement.imageSize(bytes) else { throw LinuxImageSelection.Failure.format }
        guard let render else { throw LinuxImageSelection.Failure.decoder }
        let ratio = min(1.0, 864.0 / Double(max(size.width, size.height)))
        let width = max(1, Int32((Double(size.width) * ratio).rounded()))
        let height = max(1, Int32((Double(size.height) * ratio).rounded()))
        let result = bytes.withUnsafeBytes { render($0, width, height, .editor) }
        guard case .pixels(let image) = result else { throw LinuxImageSelection.Failure.format }
        return image
    }

    private enum Use { case thumbnail, editor }
    private enum Output { case png(Data), pixels(RGBImage) }

    // GdkPixbuf is optional. Keep one handle for the lifetime of its registered
    // GObject types. GIO, GObject and GLib are dependencies of this library.
    private static let render: (@Sendable (UnsafeRawBufferPointer, Int32, Int32, Use) -> Output?)? = {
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

        typealias Orient = @convention(c) (OpaquePointer) -> OpaquePointer?
        typealias Pixels = @convention(c) (OpaquePointer, UnsafeMutablePointer<UInt32>) -> UnsafePointer<UInt8>?
        let orient = symbol("gdk_pixbuf_apply_embedded_orientation", Orient.self)
        let channels = symbol("gdk_pixbuf_get_n_channels", Dimension.self)
        let bits = symbol("gdk_pixbuf_get_bits_per_sample", Dimension.self)
        let row = symbol("gdk_pixbuf_get_rowstride", Dimension.self)
        let pixels = symbol("gdk_pixbuf_get_pixels_with_length", Pixels.self)

        return { bytes, width, height, use in
            // The stream borrows the caller's bytes only inside withUnsafeBytes.
            guard let stream = input(bytes.baseAddress, bytes.count, nil) else { return nil }
            defer { unref(stream) }
            guard let image = decode(stream, width, height, 0, nil, nil) else { return nil }
            defer { unref(image) }
            guard getWidth(image) == width, getHeight(image) == height else { return nil }

            if use == .editor {
                guard let orient, let channels, let row, let pixels, let upright = orient(image) else { return nil }
                defer { unref(upright) }
                let w = Int(getWidth(upright)), h = Int(getHeight(upright)), n = Int(channels(upright))
                let stride = Int(row(upright))
                var length: UInt32 = 0
                guard (1...864).contains(w), (1...864).contains(h), bits?(upright) == 8,
                      n == 3 || n == 4, stride >= w * n, let address = pixels(upright, &length),
                      Int(length) >= (h - 1) * stride + w * n else { return nil }
                let rgba = UnsafeBufferPointer(start: address, count: Int(length))
                var rgb = [UInt8]()
                rgb.reserveCapacity(w * h * 3)
                for y in 0..<h {
                    if Task.isCancelled { return nil }
                    if n == 3 {
                        rgb.append(contentsOf: rgba[(y * stride)..<(y * stride + w * 3)])
                        continue
                    }
                    for x in 0..<w {
                        let p = y * stride + x * 4
                        let alpha = Int(rgba[p + 3])
                        for c in p..<(p + 3) {
                            rgb.append(UInt8(255 - ((255 - Int(rgba[c])) * alpha + 127) / 255))
                        }
                    }
                }
                guard let result = try? RGBImage(width: w, height: h, pixels: rgb) else { return nil }
                return .pixels(result)
            }

            var buffer: UnsafeMutablePointer<CChar>?
            var size: UInt = 0
            defer { release(buffer) }
            guard encode(image, &buffer, &size, "png", nil, nil, nil) != 0,
                  let buffer, size > 0, size <= 17 * 1024 * 1024 else { return nil }
            return .png(Data(bytes: buffer, count: Int(size)))
        }
    }()
}
#endif
