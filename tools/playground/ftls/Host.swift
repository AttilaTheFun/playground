import SwiftUI
import IsomerFFI

private enum Key: String { case view = "ftls.view.v1" }
private enum Invalid: Error { case program }

private struct Guest {
    let service: any SwiftFFIDispatcher

    static func connect() throws -> Guest {
        swiftFFIRegisterDependencyFactory(key: Key.view.rawValue,
            factory: SwiftFFIDependencyFactory(instance: { Guest(service: $0) }, factory: { Guest(service: $0) }))
        guard let guest = dependencies[Key.view] as? Guest else { throw Invalid.program }
        return guest
    }

    func request(_ args: Int32...) throws -> BridgeValue {
        let bytes = SwiftFFIBlob.encode(.list(args.map { .int32($0) }))
        return try SwiftFFIBlob.decode(service.invoke(bytes))
    }

    func action(_ slot: Int32, _ input: Int) throws -> Int {
        guard case .int32(let value) = try request(slot, Int32(input)) else { throw Invalid.program }
        return Int(value)
    }

    func body() throws -> [Command] {
        guard case .list(let commands) = try request(-1) else { throw Invalid.program }
        return try commands.map(Command.init)
    }
}

private struct Command {
    let name, text: String
    let argument, alignment: Int32
    let spacing: Double?
    init(_ value: BridgeValue) throws {
        guard case .list(let fields) = value, fields.count == 5,
              case .string(let op) = fields[0], case .string(let literal) = fields[1],
              case .int32(let tag) = fields[2], case .int32(let align) = fields[3],
              case .double(let size) = fields[4] else { throw Invalid.program }
        name = op
        text = literal
        argument = tag
        alignment = align
        spacing = size.isNaN ? nil : size
    }
}

private struct Screen: View {
    let guest: Guest
    @State private var number: Int
    @State private var revision = 0

    init(guest: Guest, initial: Int32) {
        self.guest = guest
        _number = State(initialValue: Int(initial))
    }

    var body: some View {
        do {
            _ = revision
            let screen = try render(guest.body(), value: number)
            return AnyView(screen.onAppear {
                let refresh = SwiftFFIClosureHandle { _ in
                    MainActor.assumeIsolated { revision &+= 1 }
                    return SwiftFFIBlob.encode(.void)
                }
                do { _ = try guest.service.invoke(SwiftFFIBlob.encode(refresh.retainedValue())) }
                catch { print("Live refresh failed", error) }
            })
        } catch {
            return AnyView(Text("Live view failed"))
        }
    }

    func render(_ commands: [Command], value: Int) throws -> AnyView {
        let fonts: [Font] = [.largeTitle, .title, .title2, .title3, .headline, .body, .callout,
                             .subheadline, .footnote, .caption, .caption2]
        let colors: [Color] = [.primary, .secondary, .red, .orange, .blue, .green, .purple, .pink]
        var views: [AnyView] = []
        var stacks: [(Command, Int)] = []
        var key = LocalizedStringKey.StringInterpolation(literalCapacity: 0, interpolationCount: 1)
        for op in commands {
            let tag = Int(op.argument)
            switch op.name {
            case "screen", "stateInt": continue
            case "stack": stacks.append((op, views.count))
            case "end":
                guard let (layout, first) = stacks.popLast(), first < views.count else { throw Invalid.program }
                let children = Array(views[first...])
                views.removeSubrange(first...)
                guard (0...2).contains(layout.alignment) else { throw Invalid.program }
                let grouped = ForEach(0..<children.count, id: \.self) { children[$0] }
                if layout.argument == 0 {
                    let alignment: [HorizontalAlignment] = [.center, .leading, .trailing]
                    views.append(AnyView(VStack(alignment: alignment[Int(layout.alignment)], spacing: layout.spacing.map { CGFloat($0) }) { grouped }))
                } else {
                    let alignment: [VerticalAlignment] = [.center, .top, .bottom]
                    views.append(AnyView(HStack(alignment: alignment[Int(layout.alignment)], spacing: layout.spacing.map { CGFloat($0) }) { grouped }))
                }
            case "text":
                views.append(AnyView(tag == 0 ? Text(LocalizedStringKey(op.text)) : Text(verbatim: op.text)))
            case "beginKey": key = .init(literalCapacity: 0, interpolationCount: 1)
            case "keyLiteral": key.appendLiteral(op.text)
            case "keyInt": key.appendInterpolation(value)
            case "endKey": views.append(AnyView(Text(LocalizedStringKey(stringInterpolation: key))))
            case "button":
                views.append(AnyView(Button(op.text) {
                    do { number = try guest.action(op.argument, number) }
                    catch { print("Live action failed", error) }
                }))
            default:
                guard let base = views.popLast() else { throw Invalid.program }
                switch op.name {
                case "inset": views.append(AnyView(base.padding()))
                case "expandBoth": views.append(AnyView(base.frame(maxWidth: .infinity, maxHeight: .infinity)))
                case "navigationTitle": views.append(AnyView(base.navigationTitle(op.text)))
                case "font" where fonts.indices.contains(tag): views.append(AnyView(base.font(fonts[tag])))
                case "color" where colors.indices.contains(tag): views.append(AnyView(base.foregroundColor(colors[tag])))
                case "buttonStyle" where tag == 0: views.append(AnyView(base.buttonStyle(.automatic)))
                case "buttonStyle" where tag == 1: views.append(AnyView(base.buttonStyle(.bordered)))
                case "buttonStyle" where tag == 2: views.append(AnyView(base.buttonStyle(.borderedProminent)))
                default: throw Invalid.program
                }
            }
        }
        guard views.count == 1, stacks.isEmpty, let view = views.first else { throw Invalid.program }
        return view
    }
}

@main
struct LiveApp: App {
    var body: some Scene { WindowGroup { root() } }

    private func root() -> AnyView {
        do {
            let guest = try Guest.connect()
            let program = try guest.body()
            guard program.count >= 2, program[0].name == "screen", program[1].name == "stateInt" else {
                throw Invalid.program
            }
            let screen = Screen(guest: guest, initial: program[1].argument)
                .id(program[0].text + "." + program[1].text + ":Int")
            if program[0].argument != 0 { return AnyView(NavigationStack { screen }) }
            return AnyView(screen)
        } catch {
            print("Live view startup failed", error)
            return AnyView(Text("Missing live view"))
        }
    }
}
