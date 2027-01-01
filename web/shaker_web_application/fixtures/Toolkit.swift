import Foundation
import ShakerWorkspace

/// Pass this ZIP to browser_modules_test.cjs to test the actual starter.
@main enum ToolkitFixture {
    static func main() throws {
        let files = try ProjectTemplate.toolkit.files(named: "Field Guide")
        FileHandle.standardOutput.write(try ProjectExport.zip(files))
    }
}
