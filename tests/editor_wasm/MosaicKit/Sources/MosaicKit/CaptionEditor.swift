import ShakerEditor

/// This editor has no access to the picture or palette of a client badge.
@Editable public struct Caption {
    @Editable(value: "") public var caption: String
    @Editable(value: true) public var showsCaption: Bool
}

public struct CaptionEditor: Editor {
    @Editing var label: Caption
    private var context: EditorContext?

    public init(editing: EditorBinding<Caption>, context: EditorContext) {
        self.init(editing: editing)
        self.context = context
    }
}

#if canImport(SwiftUI)
import SwiftUI

extension CaptionEditor {
    public var body: some View {
        VStack {
            if context?.allows("caption") != false {
                TextField("Caption", text: $label.caption)
            }
            if context?.allows("showsCaption") != false {
                Toggle("Show caption", isOn: $label.showsCaption)
            }
        }.padding()
    }
}
#endif
