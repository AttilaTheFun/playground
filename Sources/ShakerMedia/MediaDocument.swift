import Foundation

/// One whole Swift source file. A host should use ordinary text editing for files
/// outside this grammar so that unrelated declarations or comments cannot be lost.
public enum MediaDocument: Equatable, Sendable {
    case image(ImageRecipe)
    case audio(AudioRecipe)
    case deck(Deck)
    case document(Document)
    case spreadsheet(Spreadsheet)

    public static let resourceByteLimit = MediaBytes.resourceLimit

    /// The authored input followed by the derived asset, if present.
    public var resourcePaths: [String] {
        switch self {
        case .image(let image): image.resourcePaths
        case .audio(let audio): audio.resourcePaths
        case .deck(let deck): deck.resourcePaths
        case .document(let document): document.resourcePaths
        case .spreadsheet: []
        }
    }

    public var resourcePath: String? {
        switch self {
        case .image(let image): image.resourcePath
        case .audio(let audio): audio.resourcePath
        case .deck, .document, .spreadsheet: nil
        }
    }

    public func resolving(_ read: (String) throws -> Data) throws -> Self {
        switch self {
        case .image(let image): .image(try image.resolving(read))
        case .audio(let audio): .audio(try audio.resolving(read))
        case .deck(let deck): .deck(try deck.resolving(read))
        case .document(let doc): .document(try doc.resolving(read))
        case .spreadsheet: self
        }
    }

    public init(swiftSource: String, resolving read: (String) throws -> Data) throws {
        self = try Self(swiftSource: swiftSource).resolving(read)
    }

    static func validatePath(_ path: String, suffix: String) throws {
        guard path.utf8.count <= 2048 else { throw MediaFailure.invalidResource }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count <= 65,
              path.lowercased().hasSuffix(suffix),
              !path.utf8.contains(where: { "\\\"%:?#".utf8.contains($0) }),
              path.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              components.allSatisfy({
                  !$0.isEmpty && $0.utf8.count <= 255 && !$0.hasPrefix(".") && !$0.hasSuffix(".")
                      && !$0.hasPrefix(" ") && !$0.hasSuffix(" ")
              }),
              (components.count >= 2 && components[0] == "Resources")
                || (components.count >= 4 && components[0] == "Sources" && components[2] == "Resources")
        else { throw MediaFailure.invalidResource }
    }

    public func swiftSource() throws -> String {
        switch self {
        case .image(let recipe): try recipe.swiftSource()
        case .audio(let recipe): try recipe.swiftSource()
        case .deck(let deck): try deck.swiftSource()
        case .document(let doc): try doc.swiftSource()
        case .spreadsheet(let book): try book.swiftSource()
        }
    }

    public init(swiftSource: String) throws {
        guard swiftSource.utf8.count <= 8_388_608 else { throw MediaFailure.limit }
        var reader = RecipeReader(bytes: Array(swiftSource.utf8)[...])
        try reader.expect("import ShakerEditor")
        try reader.expect("import ShakerMedia")
        if reader.take("#Editor(\"Image\")") {
            self = .image(try reader.recipe())
        } else if reader.take("#Editor(\"Deck\")") {
            self = .deck(try reader.deck())
        } else if reader.take("#Editor(\"Document\")") {
            self = .document(try reader.document())
        } else if reader.take("#Editor(\"Spreadsheet\")") {
            self = .spreadsheet(try reader.spreadsheet())
        } else {
            try reader.expect("#Editor(\"Audio\")")
            self = .audio(try reader.recipe())
        }
        reader.skip()
        guard reader.bytes.isEmpty else { throw MediaFailure.invalidSource }
    }
}

private protocol RecipeSyntax: MediaInput {
    static var mediaName: String { get }
    var literal: String { get }
    static func literal(_ effect: Effect) -> String
    static func read(from reader: inout RecipeReader) throws -> Self
    static func readEffect(from reader: inout RecipeReader) throws -> Effect
}

private extension MediaRecipe where Input: RecipeSyntax {
    var effectList: String {
        effects.isEmpty ? "[]" : "[\n" + effects.map {
            "            " + Input.literal($0) + ",\n"
        }.joined() + "        ]"
    }

    func swiftSource() throws -> String {
        try validate()
        return """
        import ShakerEditor
        import ShakerMedia

        #Editor("\(Input.mediaName)") {
            \(Input.mediaName)Recipe(
                source: \(source.literal),
                effects: \(effectList),
                frozen: \(frozen?.literal ?? "nil")
            )
        }

        """
    }
}

public extension MediaRecipe where Input == AudioInput {
    /// A standalone Swift function for a library target that depends only on
    /// ShakerMedia. The name "Latch" produces makeLatch(). The arguments
    /// default to the current patch and the effect order is preserved.
    func swiftFactory(named name: String) throws -> String {
        guard !isFrozen else { throw MediaFailure.frozen }
        guard case .synthesized(let sound) = source else { throw MediaFailure.invalidSpectrum }
        guard (1...64).contains(name.utf8.count), let first = name.utf8.first, (65...90).contains(first),
              name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) })
        else { throw MediaFailure.invalidSoundName }
        try validate()
        return """
        import ShakerMedia

        public func make\(name)(
            semitones: Double = \(sound.semitones),
            noiseGain: Double = \(sound.noiseGain)
        ) -> AudioRecipe {
            AudioRecipe(
                source: \(sound.literal(parameterized: true)),
                effects: \(effectList)
            )
        }

        """
    }
}

struct RecipeReader {
    var bytes: ArraySlice<UInt8>

    mutating func skip() { bytes = bytes.drop(while: { [9, 10, 13, 32].contains($0) }) }
    mutating func take(_ token: String) -> Bool {
        skip()
        guard bytes.starts(with: token.utf8) else { return false }
        bytes = bytes.dropFirst(token.utf8.count)
        return true
    }
    mutating func expect(_ token: String) throws {
        if !take(token) { throw MediaFailure.invalidSource }
    }

    mutating func number<T: LosslessStringConvertible>() throws -> T {
        skip()
        let value = bytes.prefix { (48...57).contains($0) || [45, 43, 46, 69, 101].contains($0) }
        guard value.count <= 32, let n = T(String(decoding: value, as: UTF8.self)) else { throw MediaFailure.invalidSource }
        bytes = bytes.dropFirst(value.count)
        return n
    }

    mutating func blob(limit: Int = 3_300_000) throws -> String {
        try expect("\"")
        let raw = bytes.prefix(while: { $0 != 34 })
        guard raw.count <= limit, raw.count < bytes.count else { throw MediaFailure.invalidSource }
        bytes = bytes.dropFirst(raw.count + 1)
        return String(decoding: raw, as: UTF8.self)
    }

    mutating func scalar() throws -> Double {
        try expect("(")
        let number: Double = try number()
        try expect(")")
        return number
    }

    fileprivate mutating func recipe<Input: RecipeSyntax>() throws -> MediaRecipe<Input> {
        try expect("{")
        try expect(Input.mediaName + "Recipe(")
        try expect("source:")
        let source = try Input.read(from: &self)
        try expect(",")
        try expect("effects:")
        try expect("[")
        var effects = [Input.Effect]()
        while !take("]") {
            guard effects.count < 24 else { throw MediaFailure.limit }
            effects.append(try Input.readEffect(from: &self))
            if !take(",") { try expect("]"); break }
        }
        try expect(",")
        try expect("frozen:")
        let frozen = take("nil") ? nil : try Input.read(from: &self)
        try expect(")")
        try expect("}")
        let model = MediaRecipe(source: source, effects: effects, frozen: frozen)
        return try model.checked()
    }
}

extension ImageInput: RecipeSyntax {
    fileprivate static let mediaName = "Image"

    fileprivate var literal: String {
        switch self {
        case let .resource(path): ".resource(\"\(path)\")"
        case let .gradient(w, h, a, b): ".gradient(width: \(w), height: \(h), first: \(a), last: \(b))"
        case let .rgb(w, h, data): ".rgb(width: \(w), height: \(h), base64: \"\(data)\")"
        case .vector(let vector): ".vector(\(vector.literal(indent: "        ")))"
        }
    }

    fileprivate static func literal(_ effect: ImageEffect) -> String {
        switch effect {
        case .brightness(let value): ".brightness(\(value))"
        case .contrast(let value): ".contrast(\(value))"
        case .saturation(let value): ".saturation(\(value))"
        case .invert: ".invert"
        case .mirror: ".mirror"
        case .rotateRight: ".rotateRight"
        case .trace(let settings): ".trace(\(settings.literal))"
        case let .crop(x, y, w, h): ".crop(x: \(x), y: \(y), width: \(w), height: \(h))"
        }
    }

    fileprivate static func read(from r: inout RecipeReader) throws -> Self {
        if r.take(".vector(") {
            let vector = try r.vectorImage()
            try r.expect(")")
            return .vector(vector)
        }
        if r.take(".resource(") {
            let path = try r.blob(limit: 2048)
            try r.expect(")")
            return .resource(path)
        }
        let gradient = r.take(".gradient(")
        if !gradient { try r.expect(".rgb(") }
        try r.expect("width:")
        let w: Int = try r.number()
        try r.expect(",")
        try r.expect("height:")
        let h: Int = try r.number()
        try r.expect(",")
        let result: Self
        if gradient {
            try r.expect("first:")
            let a: UInt32 = try r.number()
            try r.expect(",")
            try r.expect("last:")
            result = .gradient(width: w, height: h, first: a, last: try r.number())
        } else {
            try r.expect("base64:")
            result = .rgb(width: w, height: h, base64: try r.blob())
        }
        try r.expect(")")
        return result
    }

    fileprivate static func readEffect(from r: inout RecipeReader) throws -> ImageEffect {
        if r.take(".brightness") { return .brightness(try r.scalar()) }
        if r.take(".contrast") { return .contrast(try r.scalar()) }
        if r.take(".saturation") { return .saturation(try r.scalar()) }
        if r.take(".mirror") { return .mirror }
        if r.take(".rotateRight") { return .rotateRight }
        if r.take(".trace(") {
            let settings = try r.traceSettings()
            try r.expect(")")
            return .trace(settings)
        }
        if r.take(".crop(") {
            try r.expect("x:")
            let x: Int = try r.number()
            try r.expect(",")
            try r.expect("y:")
            let y: Int = try r.number()
            try r.expect(",")
            try r.expect("width:")
            let width: Int = try r.number()
            try r.expect(",")
            try r.expect("height:")
            let height: Int = try r.number()
            try r.expect(")")
            return .crop(x: x, y: y, width: width, height: height)
        }
        try r.expect(".invert")
        return .invert
    }
}

extension AudioInput: RecipeSyntax {
    fileprivate static let mediaName = "Audio"

    fileprivate var literal: String {
        switch self {
        case let .resource(path): ".resource(\"\(path)\")"
        case let .tone(f, d, wave): ".tone(frequency: \(f), duration: \(d), wave: .\(wave.rawValue))"
        case let .synthesized(sound): sound.literal()
        case let .wav(data): ".wav(base64: \"\(data)\")"
        }
    }

    fileprivate static func literal(_ effect: AudioEffect) -> String {
        switch effect {
        case .gain(let value): ".gain(\(value))"
        case .fadeIn(let value): ".fadeIn(\(value))"
        case .fadeOut(let value): ".fadeOut(\(value))"
        case .reverse: ".reverse"
        case .reconstruct(let detail): ".reconstruct(.\(detail.rawValue))"
        case let .trim(a, b): ".trim(start: \(a), end: \(b))"
        }
    }

    fileprivate static func read(from r: inout RecipeReader) throws -> Self {
        if r.take(".resource(") {
            let path = try r.blob(limit: 2048)
            try r.expect(")")
            return .resource(path)
        }
        if r.take(".wav(") {
            try r.expect("base64:")
            let base64 = try r.blob()
            try r.expect(")")
            return .wav(base64: base64)
        }
        if r.take(".synthesized(") {
            let patch = try r.spectralSound()
            try r.expect(")")
            return .synthesized(patch)
        }
        try r.expect(".tone(")
        try r.expect("frequency:")
        let f: Double = try r.number()
        try r.expect(",")
        try r.expect("duration:")
        let duration: Double = try r.number()
        try r.expect(",")
        try r.expect("wave:")
        guard let wave = Waveform.allCases.first(where: { r.take("." + $0.rawValue) })
        else { throw MediaFailure.invalidSource }
        try r.expect(")")
        return .tone(frequency: f, duration: duration, wave: wave)
    }

    fileprivate static func readEffect(from r: inout RecipeReader) throws -> AudioEffect {
        if r.take(".gain") { return .gain(try r.scalar()) }
        if r.take(".fadeIn") { return .fadeIn(try r.scalar()) }
        if r.take(".fadeOut") { return .fadeOut(try r.scalar()) }
        if r.take(".reverse") { return .reverse }
        if r.take(".reconstruct(") {
            guard let detail = SpectralSound.Detail.allCases.first(where: { r.take("." + $0.rawValue) })
            else { throw MediaFailure.invalidSource }
            try r.expect(")")
            return .reconstruct(detail)
        }
        try r.expect(".trim(")
        try r.expect("start:")
        let start: Double = try r.number()
        try r.expect(",")
        try r.expect("end:")
        let end: Double = try r.number()
        try r.expect(")")
        return .trim(start: start, end: end)
    }
}
