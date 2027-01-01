import Foundation
@_spi(Office) import ShakerMedia
import Testing

@Test func officeArchiveChecksInputSizeAndMemberCountBeforeDecoding() throws {
    func rejected(_ data: Data, containing expected: String) {
        do {
            _ = try OfficeArchive.read(data)
            Issue.record("The reader accepted an oversized Office archive.")
        } catch {
            #expect(error.localizedDescription.contains(expected))
        }
    }
    rejected(Data(count: (32 << 20) + 1), containing: "33,554,433 bytes")

    // The two ZIP32 entry counts describe the same directory. Check the
    // limit before trying to read any of the declared directory entries.
    var archive = try OfficeArchive.write(["slide.xml": Data()])
    let end = archive.count - 22
    archive.replaceSubrange((end + 8)..<(end + 12), with: [1, 16, 1, 16])
    rejected(archive, containing: "4,097 entries")
}

@Test func powerpointWarnsAboutMacrosAndLeavesPrivatePackageMetadataBehind() throws {
    let clean = try Deck.starter.pptx()
    var parts = try OfficeArchive.read(clean)
    let path = "ppt/_rels/presentation.xml.rels"
    let links = String(decoding: try #require(parts[path]), as: UTF8.self)
    let macro = """
        <Relationship Id="rMacro" Target="vbaProject.bin"
         Type="http://schemas.microsoft.com/office/2006/relationships/vbaProject"/>
        """
    parts[path] = Data(links.replacingOccurrences(of: "</Relationships>", with: macro + "</Relationships>").utf8)
    parts["ppt/vbaProject.bin"] = Data("OmittedProjectMarker".utf8)
    parts["docProps/core.xml"] = Data("""
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"
            xmlns:dc="http://purl.org/dc/elements/1.1/">
          <dc:creator>PrivateCreatorMarker</dc:creator>
          <dc:identifier>file:///local/PrivateFileMarker.pptx</dc:identifier>
        </cp:coreProperties>
        """.utf8)

    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    #expect(result.warnings.contains { $0.contains("macros") })
    let exported = try result.deck.pptx()
    let files = try OfficeArchive.read(exported)
    #expect(files["ppt/vbaProject.bin"] == nil)
    #expect(files["docProps/core.xml"] == nil)
    #expect(exported == clean)
    let pdf = try result.deck.pdf()
    for marker in ["PrivateCreatorMarker", "PrivateFileMarker", "OmittedProjectMarker"] {
        #expect(pdf.range(of: Data(marker.utf8)) == nil)
    }
}
