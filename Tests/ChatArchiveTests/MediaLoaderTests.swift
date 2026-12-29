import Testing
@testable import ChatArchive

@Suite struct MediaLoaderTests {
    @Test func onlyFilesThatStayLocalAreOpened() {
        for ending in ["jpg", "heic", "webp", "mp4", "opus", "m4a", "pdf", "xlsx", "docx"] {
            #expect(MediaLoader.canOpen(ending), "\(ending)")
        }
        for ending in ["html", "htm", "xhtml", "svg", "webarchive", "webloc", "", "zzz"] {
            #expect(!MediaLoader.canOpen(ending), "\(ending)")
        }
    }
}
