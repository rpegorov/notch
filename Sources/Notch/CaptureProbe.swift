import Foundation

/// A read-only round trip against the installed MCP server. Print counts, never note text.
enum CaptureProbe {
    static func check(query: String) async throws -> Bool {
        let session = try await DraftaMCPClient.launched()
        do {
            let notebooks = try await session.callTool("list_notebooks", arguments: DraftaToolParams.listNotebooks())
            let found = try await session.callTool("search_notes", arguments: DraftaToolParams.searchNotes(
                query: query, notebook: nil, tag: nil, limit: 3))
            let notes = MCPResultParsing.notes(found)
            let ids = notes.filter { UUID(uuidString: $0.id) != nil }
            print("Drafta: notebooks=\(MCPResultParsing.stringList(notebooks).count), matches=\(notes.count), valid IDs=\(ids.count)")
            if let note = ids.first {
                let data = try await session.callTool("read_note", arguments: DraftaToolParams.readNote(note: note.id))
                guard !MCPResultParsing.joinedText(data).isEmpty else {
                    await session.close()
                    return false
                }
            }
            await session.close()
            return notes.count == ids.count
        } catch {
            await session.close()
            throw error
        }
    }
}
