import CShakerZlib
import Foundation

/// The same gzip + unpadded base64url fragment consumed by the browser
/// player. No file name, project metadata, launch state or credentials.
public struct SourceArchive: Sendable {
  public enum Failure: Error { case invalidSource, compression }
  public let fragment: String
  public let compressedBytes: Int

  public init(_ source: Data) throws {
    guard (1...65536).contains(source.count), !source.contains(0),
      String(data: source, encoding: .utf8) != nil
    else { throw Failure.invalidSource }
    var stream = z_stream()
    // 15-bit window, plus 16 to write a gzip header and trailer.
    guard
      deflateInit2_(
        &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8,
        Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
    else { throw Failure.compression }
    defer { deflateEnd(&stream) }
    let limit = Int(deflateBound(&stream, UInt(source.count)))
    var zipped = Data(count: limit)
    let status = source.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
      zipped.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
        // zlib's legacy next_in type predates const. deflate reads input.
        stream.next_in = UnsafeMutablePointer(
          mutating: input.bindMemory(to: UInt8.self).baseAddress)
        stream.avail_in = UInt32(input.count)
        stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
        stream.avail_out = UInt32(output.count)
        defer {
          stream.next_in = nil
          stream.next_out = nil
        }
        return deflate(&stream, Z_FINISH)
      }
    }
    guard status == Z_STREAM_END, stream.avail_in == 0 else { throw Failure.compression }
    compressedBytes = Int(stream.total_out)
    zipped.count = compressedBytes
    let encoded = zipped.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    guard encoded.utf8.count <= 90000 else { throw Failure.compression }
    fragment = "#swift=" + encoded
  }
}
