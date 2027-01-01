import Foundation
import Testing

private typealias Store = SlidePictureCache<Int>

// Only a header is needed here. The decoder in these tests counts requests.
// SlidePreviewTests exercises the native decoder with real picture data.
private func header(width: Int = 640, height: Int = 400, color: UInt8 = 0) -> Data {
    var bytes = Data([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82])
    for length in [width, height] {
        bytes.append(contentsOf: [0, 0, UInt8(length >> 8), UInt8(length & 255)])
    }
    bytes.append(Data(repeating: color, count: 32))
    return bytes
}

private actor DecodeCounter {
    var count = 0
    func draw() -> Store.Render {
        count += 1
        return .init(picture: count, bytes: 100)
    }
}

@Test func sharesPictureDataAtTheRequestedPixelSize() async throws {
    let decoder = DecodeCounter()
    let store = Store { _, _ in await decoder.draw() }
    let strip = SlidePictureRequest(header(), pixels: 55)
    let thumbnail = try SlidePictureSize(strip)
    #expect(thumbnail.width == 128 && thumbnail.height == 80 && thumbnail.shrinks)
    let values = await withTaskGroup(of: Int?.self) { group in
        for _ in 0..<30 {
            group.addTask { await store.picture(for: SlidePictureRequest(header(), pixels: 100)) }
        }
        var values: [Int?] = []
        for await item in group { values.append(item) }
        return values
    }
    #expect(values == Array(repeating: 1, count: 30))
    #expect(await store.picture(for: strip) == 1)
    #expect(await store.picture(for: SlidePictureRequest(header(), pixels: 320)) == 2)
    #expect(await store.picture(for: SlidePictureRequest(header(color: 1), pixels: 320)) == 3)

    let small = header(width: 40, height: 23)
    let full = try SlidePictureSize(SlidePictureRequest(small, pixels: 700))
    #expect(full.width == 40 && full.height == 23 && !full.shrinks)
    #expect(await store.picture(for: SlidePictureRequest(small, pixels: 30)) == 4)
    #expect(await store.picture(for: SlidePictureRequest(small, pixels: 700)) == 4)
    #expect(await decoder.count == 4)
}

@Test func rejectsInvalidPictureSizesBeforeDecoding() async {
    let decoder = DecodeCounter()
    let store = Store { _, _ in await decoder.draw() }
    for data in [Data(), header(width: 0), header(height: 16_385),
                 header(width: 4096, height: 4097), header() + Data(count: 4 * 1024 * 1024)] {
        #expect(await store.picture(for: SlidePictureRequest(data, pixels: 15)) == nil)
    }
    #expect(await decoder.count == 0)
}

@Test func pictureBudgetIncludesInputAndEvictsLeastRecentlyUsed() async {
    let decoder = DecodeCounter()
    let cost = header().count + 100
    let store = Store(limit: 2 * cost) { _, _ in await decoder.draw() }
    let a = SlidePictureRequest(header(color: 1), pixels: 32)
    let b = SlidePictureRequest(header(color: 2), pixels: 32)
    let c = SlidePictureRequest(header(color: 3), pixels: 32)
    #expect(await store.picture(for: a) == 1)
    #expect(await store.picture(for: b) == 2)
    #expect(await store.picture(for: a) == 1)
    #expect(await store.picture(for: c) == 3)
    #expect(await store.picture(for: a) == 1)
    #expect(await store.picture(for: b) == 4)
    await store.clear()
    #expect(await store.picture(for: b) == 5)

    let tiny = Store(limit: cost - 1) { _, _ in await decoder.draw() }
    #expect(await tiny.picture(for: a) == 6)
    #expect(await tiny.picture(for: a) == 7)
}

@Test(arguments: [true, false])
func discardsPendingPictureWhenClosingOrLeavingTheSlide(clear: Bool) async {
    let decoder = DecodeCounter()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (gate, release) = AsyncStream<Void>.makeStream()
    let store = Store { _, _ in
        let value = await decoder.draw()
        if value.picture == 1 {
            signal.finish()
            for await _ in gate { break }
        }
        return value
    }
    let request = SlidePictureRequest(header(), pixels: 400)
    let first = Task { await store.picture(for: request) }
    for await _ in started { }
    if clear { await store.clear() } else { first.cancel() }
    #expect(await first.value == nil)
    let replacement = Task { await store.picture(for: request) }
    release.finish()
    #expect(await replacement.value == 2)
    #expect(await store.picture(for: request) == 2)
}
