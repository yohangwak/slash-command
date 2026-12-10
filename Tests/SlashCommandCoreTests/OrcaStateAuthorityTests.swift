import XCTest
@testable import SlashCommandCore

/// Orca 1.4.255+ splits `workspaceSession` into `profile_state_document_parts_meta`; the legacy row in
/// `profile_state_documents` is a stale downgrade copy and must never be used to pick a target.
final class OrcaStateAuthorityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        L10n.use(language: "en", directory: nil)
    }

    func testSplitDomainRefuses() {
        XCTAssertEqual(
            OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":1}"#, partsAnswer: #"{"parts":1}"#),
            false
        )
        XCTAssertEqual(
            OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":1}"#, partsAnswer: #"{"parts":3}"#),
            false
        )

        var queries: [String] = []
        XCTAssertThrowsError(try OrcaState.active { sql in
            queries.append(sql)
            if sql.contains("sqlite_master") {
                return ProcResult(status: 0, out: #"{"table":1}"#, err: "", timedOut: false)
            }
            if sql.contains("profile_state_document_parts_meta") {
                return ProcResult(status: 0, out: #"{"parts":1}"#, err: "", timedOut: false)
            }
            XCTFail("Must not read legacy profile_state_documents row when workspaceSession is split")
            return ProcResult(status: 0, out: #"{"worktree":"r::/w","tab":"t1","host":"local"}"#, err: "", timedOut: false)
        }) { error in
            let slashError = error as? SlashCommandError
            XCTAssertEqual(slashError?.reason, .targetAmbiguous)
            XCTAssertEqual(String(describing: error), OrcaState.unreadableVisibleTabRefusal)
            XCTAssertNotEqual(String(describing: error), "The frontmost Orca tab is not a terminal.")
        }
        XCTAssertEqual(queries.count, 2)
    }

    func testUnreadableAnswerRefuses() {
        XCTAssertNil(OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":1}"#, partsAnswer: ""))
        XCTAssertNil(OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":1}"#, partsAnswer: "not json"))
        XCTAssertNil(OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":1}"#, partsAnswer: nil))
        XCTAssertNil(OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":1}"#, partsAnswer: #"{"parts":false}"#))
        XCTAssertNil(OrcaState.legacyRowIsAuthoritative(tableAnswer: "", partsAnswer: nil))
        XCTAssertNil(OrcaState.legacyRowIsAuthoritative(tableAnswer: "not json", partsAnswer: nil))
        XCTAssertNil(OrcaState.legacyRowIsAuthoritative(tableAnswer: nil, partsAnswer: nil))

        for badParts in [ProcResult(status: 0, out: "", err: "", timedOut: false),
                         ProcResult(status: 0, out: "not json", err: "", timedOut: false),
                         ProcResult(status: 1, out: "", err: "locked", timedOut: false)] {
            var queries: [String] = []
            XCTAssertThrowsError(try OrcaState.active { sql in
                queries.append(sql)
                if sql.contains("sqlite_master") {
                    return ProcResult(status: 0, out: #"{"table":1}"#, err: "", timedOut: false)
                }
                if sql.contains("profile_state_document_parts_meta") {
                    return badParts
                }
                XCTFail("Must not read legacy row when authority check is unreadable")
                return ProcResult(status: 0, out: #"{"worktree":"r::/w","tab":"t1","host":"local"}"#, err: "", timedOut: false)
            }) { error in
                XCTAssertEqual((error as? SlashCommandError)?.reason, .targetAmbiguous)
                XCTAssertEqual(String(describing: error), OrcaState.unreadableVisibleTabRefusal)
            }
            XCTAssertEqual(queries.count, 2)
        }

        // Table-existence query failure also refuses before touching the legacy row.
        var tableFailQueries: [String] = []
        XCTAssertThrowsError(try OrcaState.active { sql in
            tableFailQueries.append(sql)
            return ProcResult(status: 1, out: "", err: "cantopen", timedOut: false)
        }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .targetAmbiguous)
            XCTAssertEqual(String(describing: error), OrcaState.unreadableVisibleTabRefusal)
        }
        XCTAssertEqual(tableFailQueries.count, 1)
    }

    func testOldOrcaWithoutPartsTableProceeds() throws {
        XCTAssertEqual(
            OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":0}"#, partsAnswer: nil),
            true
        )
        XCTAssertEqual(
            OrcaState.legacyRowIsAuthoritative(tableAnswer: "{\"table\":0}\n", partsAnswer: nil),
            true
        )

        var queries: [String] = []
        let active = try OrcaState.active { sql in
            queries.append(sql)
            if sql.contains("sqlite_master") {
                return ProcResult(status: 0, out: "{\"table\":0}\n", err: "", timedOut: false)
            }
            if sql.contains("profile_state_document_parts_meta") {
                XCTFail("Must not query parts table when sqlite_master reports it does not exist")
                return ProcResult(status: 1, out: "", err: "no such table", timedOut: false)
            }
            return ProcResult(status: 0, out: #"{"worktree":"r::/w","tab":"t1","host":"local"}"#, err: "", timedOut: false)
        }
        XCTAssertEqual(active, .init(worktreeID: "r::/w", tabID: "t1"))
        XCTAssertEqual(queries.count, 2)
    }

    func testPartsTableWithoutSessionRowProceeds() throws {
        XCTAssertEqual(
            OrcaState.legacyRowIsAuthoritative(tableAnswer: #"{"table":1}"#, partsAnswer: #"{"parts":0}"#),
            true
        )

        var queries: [String] = []
        let active = try OrcaState.active { sql in
            queries.append(sql)
            if sql.contains("sqlite_master") {
                return ProcResult(status: 0, out: #"{"table":1}"#, err: "", timedOut: false)
            }
            if sql.contains("profile_state_document_parts_meta") {
                return ProcResult(status: 0, out: #"{"parts":0}"#, err: "", timedOut: false)
            }
            return ProcResult(status: 0, out: #"{"worktree":"r::/w","tab":"t2","host":"local"}"#, err: "", timedOut: false)
        }
        XCTAssertEqual(active, .init(worktreeID: "r::/w", tabID: "t2"))
        XCTAssertEqual(queries.count, 3)
    }
}
