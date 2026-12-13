import Foundation
import Testing
@testable import Notch

@Test func draftaNumericRPCIdentifiersRemainNumbers() throws {
    let result = try JSONValue.decodeData(Data(#"[0,1,false,true]"#.utf8))
    #expect(result == .array([.int(0), .int(1), .bool(false), .bool(true)]))
}

@Test func draftaSearchSeparatesTitlesFromMetadata() {
    let id = UUID().uuidString
    let raw = """
    • Title — subtitle — \(id)
      tags: example
      edited: 2026-01-02
      version: opaque
      Example note.
    """
    let content: JSONValue = .object(["content": .array([.object(["type": .string("text"), "text": .string(raw)])])])
    let notes = MCPResultParsing.notes(content)
    #expect(notes.count == 1)
    #expect(notes.first?.title == "Title — subtitle")
    #expect(notes.first?.id == id)
    #expect(MCPResultParsing.entry("    ◦ Project — " + id)?.id == id)
    #expect(MCPResultParsing.entry("No matching notes.") == nil)
}
