import ShakerMedia
import Testing

@Test func officeLinksSeparateExternalTargetsAndInternalLocations() {
    for value in ["mailto:reader@example.org", "MAILTO:a+b@example.org?Subject=Caf%C3%A9%20%26%20Tea"] {
        #expect(TextRun("Email", link: value).isValid)
        #expect(OfficeLink(value) == .email)
    }
    for value in ["mailto:", "mailto:@example.org", "mailto:a@", "mailto:a..b@example.org",
                  "mailto://user@example.org", "mailto:a@example.org,b@example.org", "mailto:a@.org",
                  "mailto:a@ex ample.org", "mailto:a@example.org#junk", "mailto:a@example.org?body=Hi",
                  "mailto:a@example.org?subject=x&cc=other@example.org", "mailto:a@example.org?subject=%GG",
                  "mailto:a@example.org?subject=Hi%0D%0ABcc:other@example.org", "mailto:a@example.org?subject=%00",
                  "file:///local", "#slide:0", "#slide:01", "#bookmark:../foo"] {
        #expect(OfficeLink(value) == nil, "\(value)")
        #expect(!TextRun("Skip", link: value).isValid)
    }
    #expect(OfficeLink("#slide:3") == .slide(3))
    #expect(OfficeLink("#bookmark:Heading") == .bookmark("Heading"))
    #expect(OfficeLink("#cell:'One sheet'!A1")?.isExternal == false)
}
