import Foundation
import Testing
@testable import Notch

private let ticket = "20000000-0000-4000-8000-000000000000"
private let session = "10000000-0000-4000-8000-000000000000"

@Test func nestedOrcaReceiptMatchesOnlyItsIntendedChat() throws {
    let raw = """
    {"ok":true,"result":{"status":"accepted","receipt":{"v":1,"kind":"chat",
    "orcaSessionId":"\(session)","requestId":"\(ticket)","delivery":"admitted_submitted"}}}
    """
    let envelope = try JSONDecoder().decode(Orca.Envelope<Orca.Accepted>.self, from: Data(raw.utf8))
    let result = try #require(envelope.result)
    #expect(try result.validatedID(for: session) == ticket)
    #expect(throws: AgentError.self) { try result.validatedID(for: "another-chat") }
}

@Test func completedOrcaTurnRequiresMatchingSessionRequestAndOutcome() throws {
    let raw = """
    {"requestId":"\(ticket)","orcaSessionId":"\(session)","status":"done","turn":"own","outcome":"success"}
    """
    let result = try JSONDecoder().decode(Orca.Receipt.self, from: Data(raw.utf8))
    #expect(result.result(request: ticket, session: session) == .answered)
    #expect(result.result(request: "other", session: session) == .unknown)
    #expect(result.result(request: ticket, session: "other") == .unknown)
    let failure = Orca.Receipt(status: "done", requestId: ticket, orcaSessionId: session, outcome: "failure")
    #expect(failure.result(request: ticket, session: session) == .ended)
}
